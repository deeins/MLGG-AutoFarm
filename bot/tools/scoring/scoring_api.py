#!/usr/bin/env python3
"""评分表 JSON 接口：给 Qt 配置器（或任何前端）读写三张评分表。

用法：
    python bot/tools/scoring/scoring_api.py dump    --table relics
    python bot/tools/scoring/scoring_api.py preview --table routes  --json -
    python bot/tools/scoring/scoring_api.py apply   --table chars   --json edits.json --sync

约定：
    * stdout 只输出一个 JSON 对象；日志/诊断一律走 stderr。
    * JSON 按 UTF-8 读写，不受 Windows 代码页影响。
    * 退出码：0 成功 / 2 参数错 / 3 文件缺失 / 5 sync 失败 / 6 校验失败 /
              7 写回失败 / 8 文件已过期 / 9 文件被占用。

apply 的写回流程（保证「UI 校验 == 命令行校验」）：
    复制原文件 → 写临时文件 → 用现有 *_apply.read_xlsx() 校验
    → 有错删临时文件（原文件不动）→ 备份 → 原子替换。
"""

import argparse
import io
import json
import os
import re
import shutil
import subprocess
import sys

# 嵌入式 Python（._pth 模式）不会把脚本目录放进 sys.path，这里显式加一下
# 让 `import common / route_spec` 在打包运行时也能找到。
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tempfile
import time
from contextlib import redirect_stderr, redirect_stdout

import char_apply
import common
import relic_apply
import route_apply

# ---------------------------------------------------------------- 常量

XLSX = {
    'relics': common.XLSX_RELICS,
    'routes': common.XLSX_ROUTES,
    'chars': common.XLSX_CHARS,
}
IMPORT = {
    'relics': ('relic_apply.py', '--write'),
    'routes': ('route_apply.py', '--write'),
    'chars': ('char_apply.py', '--write'),
}
TITLES = {'relics': '遗物评分', 'routes': '路线评分', 'chars': '角色评分'}

SHEET_RELIC = '遗物评级'
SHEET_ROUTE_BASE = '路线基础分'
SHEET_ROUTE_PARAMS = '路线加权'
SHEET_ROUTE_SWITCHES = '开关'
SHEET_CHARS = '角色评分'
SHEET_CHAR_RULES = '评分规则'

GRADES = ['S', 'A', 'B', 'C', 'D', 'E', 'F']
ROLES = ['dps', 'tank', 'support', 'control']
TIERS = ['EX', 'SS', 'S+', 'S', 'A', 'B', 'C', 'D', '—']

BACKUP_DIR = os.path.join(common.DATA, '.backup')
KEEP_BACKUPS = 30

EXIT_OK = 0
EXIT_ARGS = 2
EXIT_MISSING = 3
EXIT_SYNC = 5
EXIT_INVALID = 6
EXIT_WRITE = 7
EXIT_STALE = 8
EXIT_LOCKED = 9


class ApiError(Exception):
    def __init__(self, code, message, errors=None, extra=None):
        super().__init__(message)
        self.code = code
        self.message = message
        self.errors = errors or []
        self.extra = extra or {}


# ---------------------------------------------------------------- 工具


def emit(obj, code=EXIT_OK):
    data = json.dumps(obj, ensure_ascii=False).encode('utf-8')
    sys.stdout.buffer.write(data + b'\n')
    sys.stdout.buffer.flush()
    raise SystemExit(code)


def read_payload(arg):
    if arg == '-':
        raw = sys.stdin.buffer.read()
    else:
        with io.open(arg, 'rb') as fh:
            raw = fh.read()
    if not raw.strip():
        return {}
    try:
        return json.loads(raw.decode('utf-8-sig'))
    except ValueError as exc:
        raise ApiError(EXIT_ARGS, '请求 JSON 解析失败：%s' % exc)


def text(value):
    return '' if value is None else str(value).strip()


def to_bool(value):
    if isinstance(value, bool):
        return value
    word = text(value).lower()
    if word in ('true', '1', 'yes', 'y', '是', '开', 'on'):
        return True
    if word in ('false', '0', 'no', 'n', '否', '关', 'off', ''):
        return False
    raise ValueError(value)


def to_number(value):
    if isinstance(value, bool):
        raise ValueError(value)
    if isinstance(value, (int, float)):
        return value
    s = text(value).replace(',', '').replace('，', '')
    if not s:
        raise ValueError(value)
    return float(s) if ('.' in s or 'e' in s.lower()) else int(s)


def same(a, b, kind):
    """比较单元格当前值与新值（都先归一化）。"""
    if kind == 'bool':
        try:
            return to_bool(a) == to_bool(b)
        except ValueError:
            return False
    if kind in ('int', 'number'):
        try:
            x, y = to_number(a), to_number(b)
        except ValueError:
            return False
        if kind == 'int':
            return round(float(x)) == round(float(y))
        return abs(float(x) - float(y)) < 1e-9
    return text(a) == text(b)


def normalize(value, kind):
    if kind == 'bool':
        return to_bool(value)
    if kind == 'int':
        return int(round(float(to_number(value))))
    if kind == 'number':
        n = to_number(value)
        return int(n) if float(n).is_integer() else float(n)
    return text(value)


# ---------------------------------------------------------------- dump：遗物

RELIC_MATCH = {
    'name': ('名称',),
    'desc': ('描述',),
    'mech': ('机制标签',),
    'auto': ('自动分类',),
    'seen': ('被选中次数', '被选择次数'),
    'grade': ('评级',),
    'note': ('备注',),
}
RELIC_ORDER = ['name', 'desc', 'mech', 'auto', 'seen', 'grade', 'note']
RELIC_TITLES = {
    'name': '名称', 'desc': '描述', 'mech': '机制标签', 'auto': '自动分类',
    'seen': '被选择次数', 'grade': '评级', 'note': '备注',
}
RELIC_WIDTH = {'name': 18, 'desc': 60, 'mech': 20, 'auto': 14, 'seen': 10, 'grade': 8, 'note': 28}
# 这些「扩展列」默认不在 UI 里展示（ID 之类属于内部数据）
RELIC_HIDDEN_EXTRAS = {'ID', '稀有度', '最高稀有度'}


def _relic_header(ws):
    header = [text(c.value) for c in ws[1]]
    idx = {}
    for role, names in RELIC_MATCH.items():
        for i, h in enumerate(header):
            if any(h == n or (n == '描述' and h.startswith('描述')) for n in names):
                idx[role] = i
                break
    extras = []
    used = set(idx.values())
    for i, h in enumerate(header):
        if i in used or not h:
            continue
        extras.append(('x%d' % (i + 1), h, i))
    return header, idx, extras


def dump_relics(wb, wbf=None):
    ws = wb[SHEET_RELIC]
    _header, idx, extras = _relic_header(ws)
    for required in ('name', 'grade'):
        if required not in idx:
            raise ApiError(EXIT_INVALID, '「%s」页缺少列：%s' % (SHEET_RELIC, RELIC_TITLES[required]))

    columns = []
    for role in RELIC_ORDER:
        if role not in idx:
            continue
        if role == 'grade':
            # rank 越大越强：降序排列时 S 在最前（S → F）
            columns.append({'key': 'grade', 'title': '评级', 'type': 'enum',
                            'enum': GRADES,
                            'rank': {g: len(GRADES) - i for i, g in enumerate(GRADES)},
                            'width': 8, 'readonly': False})
        elif role == 'note':
            columns.append({'key': 'note', 'title': '备注', 'type': 'text',
                            'width': 28, 'readonly': False})
        else:
            columns.append({'key': role, 'title': RELIC_TITLES[role],
                            'type': 'int' if role == 'seen' else 'text',
                            'width': RELIC_WIDTH[role], 'readonly': True})
    for key, title, _i in extras:
        columns.append({'key': key, 'title': title, 'type': 'text',
                        'width': 16, 'readonly': True,
                        'hidden': title in RELIC_HIDDEN_EXTRAS})

    rows = []
    for r in range(2, ws.max_row + 1):
        name = text(ws.cell(r, idx['name'] + 1).value)
        if not name:
            continue
        row = {'__row': r, 'name': name}
        for role, i in idx.items():
            row[role] = ws.cell(r, i + 1).value
        for key, _title, i in extras:
            row[key] = ws.cell(r, i + 1).value
        rows.append(row)

    return [{'name': SHEET_RELIC, 'key': 'name', 'columns': columns, 'rows': rows,
             'default_sort': {'key': 'grade', 'order': 'desc'}}]


# ---------------------------------------------------------------- dump：路线


def _simple_sheet(ws, key_col, columns, writable_key):
    rows = []
    for r in range(2, ws.max_row + 1):
        key = text(ws.cell(r, key_col + 1).value)
        if not key:
            continue
        row = {'__row': r}
        for col in columns:
            row[col['key']] = ws.cell(r, col['_index'] + 1).value
        rows.append(row)
    return rows


def dump_routes(wb, wbf=None):
    import route_spec as RS

    sheets = []

    # 路线基础分
    ws = wb[SHEET_ROUTE_BASE]
    columns = [
        {'key': 'kind', 'title': '路线类型', 'type': 'text', 'width': 20, 'readonly': True, '_index': 0},
        {'key': 'label', 'title': '名称', 'type': 'text', 'width': 16, 'readonly': True, '_index': 1},
        {'key': 'score', 'title': '基础分', 'type': 'int', 'width': 10, 'readonly': False,
         'min': RS.BASE_RANGE[0], 'max': RS.BASE_RANGE[1], '_index': 2},
        {'key': 'doc', 'title': '什么时候会修正', 'type': 'text', 'width': 60, 'readonly': True, '_index': 3},
        {'key': 'note', 'title': '备注', 'type': 'text', 'width': 30, 'readonly': False, '_index': 4},
    ]
    sheets.append({'name': SHEET_ROUTE_BASE, 'key': 'kind', 'columns': columns,
                   'rows': _simple_sheet(ws, 0, columns, 'score')})

    # 路线加权
    ws = wb[SHEET_ROUTE_PARAMS]
    columns = [
        {'key': 'group', 'title': '分组', 'type': 'text', 'width': 18, 'readonly': True, '_index': 0},
        {'key': 'param', 'title': '参数', 'type': 'text', 'width': 24, 'readonly': True, '_index': 1},
        {'key': 'value', 'title': '数值', 'type': 'number', 'width': 10, 'readonly': False,
         'min': -100, 'max': 999, '_index': 2},
        {'key': 'doc', 'title': '作用', 'type': 'text', 'width': 56, 'readonly': True, '_index': 3},
        {'key': 'note', 'title': '备注', 'type': 'text', 'width': 30, 'readonly': False, '_index': 4},
    ]
    sheets.append({'name': SHEET_ROUTE_PARAMS, 'key': 'param', 'columns': columns,
                   'rows': _simple_sheet(ws, 1, columns, 'value'),
                   'ranges': {k: list(RS.param_range(k)) for k in RS.ALL_KEYS}})

    # 开关
    ws = wb[SHEET_ROUTE_SWITCHES]
    columns = [
        {'key': 'key', 'title': '开关', 'type': 'text', 'width': 18, 'readonly': True, '_index': 0},
        {'key': 'value', 'title': '值', 'type': 'bool', 'width': 10, 'readonly': False, '_index': 1},
        {'key': 'doc', 'title': '作用', 'type': 'text', 'width': 60, 'readonly': True, '_index': 2},
        {'key': 'note', 'title': '备注', 'type': 'text', 'width': 30, 'readonly': False, '_index': 3},
    ]
    sheets.append({'name': SHEET_ROUTE_SWITCHES, 'key': 'key', 'columns': columns,
                   'rows': _simple_sheet(ws, 0, columns, 'value')})
    return sheets


# ---------------------------------------------------------------- dump：角色


CHAR_COLS = [
    # (key, 表头, 类型, 只读, 宽度)
    # 权限约定：键/说明/派生字段只读（开发者维护），用户只能改评级、特殊加成、备注、启用。
    ('mid', '角色ID', 'int', True, 10),
    ('title', '称号', 'text', True, 26),
    ('name', '名字', 'text', True, 14),
    ('aliases', '别名', 'text', True, 18),
    ('role', '主定位', 'enum', True, 10),
    ('w_dps', '输出权重', 'number', True, 10),
    ('w_tank', '坦克权重', 'number', True, 10),
    ('w_support', '辅助权重', 'number', True, 10),
    ('w_control', '控制权重', 'number', True, 10),
    ('tier', '评级', 'enum', False, 8),
    ('rating', '评分', 'int', True, 8),
    ('special', '特殊加成', 'int', False, 10),
    ('notes', '备注', 'text', False, 30),
    ('enabled', '启用', 'bool', False, 8),
]

# 数字列的输入范围（UI 限制 + 导入校验用）
CHAR_RANGES = {
    'w_dps': (0, 1), 'w_tank': (0, 1), 'w_support': (0, 1), 'w_control': (0, 1),
    'rating': (0, 100),
    'special': (-50, 50),
}


def _char_layout(ws):
    """按表头名定位列（用户可能在 Excel 里插列，比如「总分」）。"""
    header = [text(c.value) for c in ws[1]]
    idx = {}
    for key, title, _t, _ro, _w in CHAR_COLS:
        if title in header:
            idx[key] = header.index(title)
    missing = [title for key, title, *_ in CHAR_COLS if key not in idx]
    if missing:
        raise ApiError(EXIT_INVALID, '「%s」页缺少列：%s' % (SHEET_CHARS, '、'.join(missing)))
    used = set(idx.values())
    extras = [('x%d' % (i + 1), h, i)
              for i, h in enumerate(header) if h and i not in used]
    return header, idx, extras


def _eval_sum_formula(ws, formula):
    """把 ``=SUM(K2:L2)`` 这类公式算成值。

    工作簿是 openpyxl 写的，没有 Excel 缓存值，``data_only=True`` 读出来是空的；
    这里按公式引用的区域，从同一行/列取数求和（只支持 SUM 单区域，够用了）。
    """
    if not isinstance(formula, str):
        return formula
    m = re.match(r'^\s*=\s*SUM\(\s*([^)]+)\)\s*$', formula, re.I)
    if not m:
        return None
    try:
        from openpyxl.utils import range_boundaries
        min_col, min_row, max_col, max_row = range_boundaries(m.group(1))
    except Exception:
        return None
    total = 0.0
    for rr in range(min_row, max_row + 1):
        for cc in range(min_col, max_col + 1):
            v = ws.cell(rr, cc).value
            if isinstance(v, (int, float)) and not isinstance(v, bool):
                total += v
    return int(total) if float(total).is_integer() else total


def dump_chars(wb, wbf=None):
    sheets = []

    ws = wb[SHEET_CHARS]
    header, idx, extras = _char_layout(ws)
    total_col = header.index('总分') if '总分' in header else None
    total_key = next((key for key, title, _i in extras if title == '总分'), None)
    columns = []
    for key, title, kind, readonly, width in CHAR_COLS:
        col = {'key': key, 'title': title, 'type': kind, 'width': width,
               'readonly': readonly}
        if key == 'mid':
            # 内部主键，UI 里不展示（行身份用 __row，写回不受影响）
            col['hidden'] = True
        if key in CHAR_RANGES:
            col['min'], col['max'] = CHAR_RANGES[key]
        if key == 'rating':
            # 派生列：值 = 该行评级查「评分规则」里的评级分，UI 只读
            col['derived'] = 'tier'
        if key == 'role':
            col['enum'] = ROLES
        if key == 'tier':
            col['enum'] = TIERS
            col['rank'] = {t: i for i, t in enumerate(TIERS)}
        columns.append(col)
    for key, title, _i in extras:
        col = {'key': key, 'title': title, 'type': 'text', 'width': 16, 'readonly': True}
        if title == '总分':
            col['type'] = 'number'
            col['width'] = 10
        columns.append(col)
    # 「总分」放在「特殊加成」后面（和 Excel 一致）；它不在 CHAR_COLS 里，默认会被排到最后
    if total_key:
        total_def = next((c for c in columns if c['key'] == total_key), None)
        if total_def is not None:
            columns.remove(total_def)
            at = next((i for i, c in enumerate(columns) if c['key'] == 'special'),
                      len(columns) - 1)
            columns.insert(at + 1, total_def)

    fx_ws = wbf[SHEET_CHARS] if (wbf is not None and total_col is not None) else None
    rows = []
    for r in range(2, ws.max_row + 1):
        mid = ws.cell(r, idx['mid'] + 1).value
        if mid in (None, ''):
            continue
        row = {'__row': r}
        for key, _t, _k, _ro, _w in CHAR_COLS:
            row[key] = ws.cell(r, idx[key] + 1).value
        for key, _title, i in extras:
            row[key] = ws.cell(r, i + 1).value
        if fx_ws is not None and total_key and row.get(total_key) in (None, ''):
            row[total_key] = _eval_sum_formula(ws, fx_ws.cell(r, total_col + 1).value)
        rows.append(row)

    sheet = {'name': SHEET_CHARS, 'key': 'mid', 'columns': columns, 'rows': rows,
             'note': '「权重」列暂未实装：仅作记录，不参与评分；默认按「总分」降序。'}
    if total_key:
        sheet['default_sort'] = {'key': total_key, 'order': 'desc'}
    sheets.append(sheet)

    ws = wb[SHEET_CHAR_RULES]
    columns = [
        {'key': 'group', 'title': '分组', 'type': 'text', 'width': 12, 'readonly': True, '_index': 0},
        {'key': 'key', 'title': '名称', 'type': 'text', 'width': 14, 'readonly': True, '_index': 1},
        {'key': 'value', 'title': '分值', 'type': 'int', 'width': 10, 'readonly': True,
         'min': 0, 'max': 100, '_index': 2},
        {'key': 'doc', 'title': '说明', 'type': 'text', 'width': 40, 'readonly': True, '_index': 3},
    ]
    sheets.append({'name': SHEET_CHAR_RULES, 'key': 'key', 'columns': columns,
                   'rows': _simple_sheet(ws, 1, columns, 'value')})
    return sheets


DUMPERS = {'relics': dump_relics, 'routes': dump_routes, 'chars': dump_chars}


def strip_private(sheets):
    """去掉 schema 里的 _index（前端不需要）。"""
    for sheet in sheets:
        for col in sheet['columns']:
            col.pop('_index', None)
    return sheets


# ---------------------------------------------------------------- apply：写单元格


def _set_if_changed(ws, row, col_index, payload_key, current, value, kind, changes, sheet, key, title):
    new = normalize(value, kind)
    if same(current, value, kind):
        return False
    ws.cell(row, col_index + 1, new)
    old = current
    if kind == 'bool':
        old = to_bool(current) if current is not None else None
    elif kind in ('int', 'number'):
        try:
            old = normalize(current, kind) if current not in (None, '') else None
        except ValueError:
            old = None
    changes.append({'sheet': sheet, 'row': row, 'key': key, 'column': payload_key,
                    'title': title, 'old': old, 'new': new})
    return True


def _verify(ws, row, col_index, expected, label):
    current = text(ws.cell(row, col_index + 1).value)
    if text(expected) != current:
        raise ApiError(EXIT_STALE, '第 %d 行的 %s 变了（%r → %r），请刷新后重试'
                       % (row, label, expected, current))


def apply_relics(wb, payload):
    ws = wb[SHEET_RELIC]
    _header, idx, _extras = _relic_header(ws)
    changes = []
    for row in payload.get('sheets', {}).get(SHEET_RELIC, []):
        r = int(row.get('__row') or 0)
        if r < 2 or r > ws.max_row:
            raise ApiError(EXIT_STALE, '行礼器越界：%r' % row.get('__row'))
        _verify(ws, r, idx['name'], row.get('name'), '名称')
        name = text(row.get('name'))
        if 'grade' in row:
            value = text(row['grade']).upper()
            if value not in GRADES:
                raise ApiError(EXIT_INVALID, '「%s」的评级 %r 不认识（只能是 %s）'
                               % (name, row['grade'], '/'.join(GRADES)))
            _set_if_changed(ws, r, idx['grade'], 'grade',
                            ws.cell(r, idx['grade'] + 1).value, value, 'text',
                            changes, SHEET_RELIC, name, '评级')
        if 'note' in row and 'note' in idx:
            _set_if_changed(ws, r, idx['note'], 'note',
                            ws.cell(r, idx['note'] + 1).value, row['note'], 'text',
                            changes, SHEET_RELIC, name, '备注')
    return changes


def apply_route_sheets(wb, payload):
    changes = []
    sheets = payload.get('sheets', {})

    specs = [
        (SHEET_ROUTE_BASE, 0, 'kind', 2, 'score', 'int', '基础分', 4),
        (SHEET_ROUTE_PARAMS, 1, 'param', 2, 'value', 'number', '数值', 4),
        (SHEET_ROUTE_SWITCHES, 0, 'key', 1, 'value', 'bool', '值', 3),
    ]
    for sheet_name, key_col, key_field, val_col, val_field, kind, title, note_col in specs:
        ws = wb[sheet_name]
        for row in sheets.get(sheet_name, []):
            r = int(row.get('__row') or 0)
            if r < 2 or r > ws.max_row:
                raise ApiError(EXIT_STALE, '行礼器越界：%r' % row.get('__row'))
            _verify(ws, r, key_col, row.get(key_field), title)
            key = text(row.get(key_field))
            if val_field in row:
                _set_if_changed(ws, r, val_col, val_field,
                                ws.cell(r, val_col + 1).value, row[val_field], kind,
                                changes, sheet_name, key, title)
            if 'note' in row:
                _set_if_changed(ws, r, note_col, 'note',
                                ws.cell(r, note_col + 1).value, row['note'], 'text',
                                changes, sheet_name, key, '备注')
    return changes


def apply_char_sheets(wb, payload):
    changes = []
    sheets = payload.get('sheets', {})

    ws = wb[SHEET_CHARS]
    _header, idx, _extras = _char_layout(ws)
    writable = [(key, title, kind) for key, title, kind, readonly, _w in CHAR_COLS
                if not readonly]
    for row in sheets.get(SHEET_CHARS, []):
        r = int(row.get('__row') or 0)
        if r < 2 or r > ws.max_row:
            raise ApiError(EXIT_STALE, '行礼器越界：%r' % row.get('__row'))
        _verify(ws, r, idx['mid'], row.get('mid'), '角色ID')
        key = text(row.get('mid'))
        for field, title, kind in writable:
            if field not in row:
                continue
            if kind == 'enum':
                value = text(row[field])
                allowed = ROLES if field == 'role' else TIERS
                if value not in allowed:
                    raise ApiError(EXIT_INVALID, '角色 %s 的%s %r 不认识（只能是 %s）'
                                   % (key, title, row[field], '/'.join(allowed)))
            _set_if_changed(ws, r, idx[field], field,
                            ws.cell(r, idx[field] + 1).value, row[field], kind,
                            changes, SHEET_CHARS, key, title)

    ws = wb[SHEET_CHAR_RULES]
    for row in sheets.get(SHEET_CHAR_RULES, []):
        r = int(row.get('__row') or 0)
        if r < 2 or r > ws.max_row:
            raise ApiError(EXIT_STALE, '行礼器越界：%r' % row.get('__row'))
        if text(ws.cell(r, 1).value) != text(row.get('group')) or \
           text(ws.cell(r, 2).value) != text(row.get('key')):
            raise ApiError(EXIT_STALE, '第 %d 行的评分规则变了，请刷新后重试' % r)
        key = '%s/%s' % (text(row.get('group')), text(row.get('key')))
        # 评分规则只读：数值由开发者维护，UI 不应发送修改
        if 'value' in row and not same(ws.cell(r, 3).value, row['value'], 'int'):
            raise ApiError(EXIT_INVALID, '「评分规则」是只读的（%s），要改请改源表' % key)
    return changes


APPLIERS = {'relics': apply_relics, 'routes': apply_route_sheets, 'chars': apply_char_sheets}


# ---------------------------------------------------------------- 校验 / 备份 / 同步


def validate(table, path):
    """用生产 reader 校验临时文件；返回错误列表（空=通过）。"""
    buf = io.StringIO()
    try:
        with redirect_stdout(buf), redirect_stderr(buf):
            if table == 'relics':
                old = relic_apply.XLSX
                relic_apply.XLSX = path
                try:
                    _rows, bad = relic_apply.read_xlsx()
                finally:
                    relic_apply.XLSX = old
                for name, why in bad:
                    buf.write('%s：%s\n' % (name, why))
            elif table == 'routes':
                route_apply.read_xlsx(path)
            else:
                char_apply.read_xlsx(path)
    except SystemExit:
        pass
    except ApiError:
        raise
    except Exception as exc:          # noqa: BLE001 - 校验器内部异常也要变成错误列表
        buf.write('校验异常：%s\n' % exc)
    return [line.strip() for line in buf.getvalue().splitlines() if line.strip()]


def lock_file(path):
    return os.path.join(os.path.dirname(path), '~$' + os.path.basename(path))


def make_backup(path):
    """备份到表格同目录的 .backup/，只保留最近 KEEP_BACKUPS 份。"""
    backup_dir = os.path.join(os.path.dirname(path), '.backup')
    os.makedirs(backup_dir, exist_ok=True)
    stem = os.path.splitext(os.path.basename(path))[0]
    stamp = time.strftime('%Y%m%d-%H%M%S')
    dst = os.path.join(backup_dir, '%s-%s.xlsx' % (stem, stamp))
    n = 1
    while os.path.exists(dst):
        dst = os.path.join(backup_dir, '%s-%s-%d.xlsx' % (stem, stamp, n))
        n += 1
    shutil.copy2(path, dst)
    _prune_backups(backup_dir, stem)
    return dst


def _prune_backups(backup_dir, stem):
    try:
        items = sorted(
            (os.path.join(backup_dir, f) for f in os.listdir(backup_dir)
             if f.startswith(stem + '-') and f.endswith('.xlsx')),
            key=os.path.getmtime)
    except OSError:
        return
    for old in items[:-KEEP_BACKUPS]:
        try:
            os.remove(old)
        except OSError:
            pass


def run_sync(table, allow_drop=False):
    script = os.path.join(os.path.dirname(os.path.abspath(__file__)), IMPORT[table][0])
    cmd = [sys.executable, script] + list(IMPORT[table][1:])
    if allow_drop and table == 'relics':
        cmd.append('--allow-drop')
    res = subprocess.run(cmd, cwd=common.ROOT, capture_output=True,
                         text=True, encoding='utf-8', errors='replace')
    log = ((res.stdout or '') + (res.stderr or '')).strip()
    return {'ran': True, 'code': res.returncode, 'log': log}


# ---------------------------------------------------------------- 主流程


def resolve_xlsx(table, override):
    path = os.path.abspath(override or XLSX[table])
    if not os.path.exists(path):
        raise ApiError(EXIT_MISSING, '找不到表格：%s' % common.rel(path))
    return path


def do_dump(args):
    from openpyxl import load_workbook
    path = resolve_xlsx(args.table, args.xlsx)
    # data_only=True：只读显示用缓存值（比如「总分」这种公式列），避免把 =K2+L2 原样吐给 UI
    wb = load_workbook(path, data_only=True)
    # 公式列没有缓存值（文件是 openpyxl 写的），用公式工作簿算出来
    wbf = load_workbook(path, data_only=False)
    sheets = strip_private(DUMPERS[args.table](wb, wbf))
    emit({
        'ok': True,
        'table': args.table,
        'title': TITLES[args.table],
        'xlsx': common.rel(path),
        'mtime_ns': str(os.stat(path).st_mtime_ns),
        'writable': True,
        'sheets': sheets,
    })


def _build_edits(table, path, payload):
    """把编辑写进临时文件并校验；返回 (changes, tmp_path)。"""
    from openpyxl import load_workbook

    current_ns = os.stat(path).st_mtime_ns
    sent_ns = payload.get('mtime_ns')
    if isinstance(sent_ns, str) and sent_ns.strip():
        try:
            sent_ns = int(sent_ns)
        except ValueError:
            sent_ns = None
    if sent_ns not in (None, 0, current_ns):
        raise ApiError(EXIT_STALE, '表格已被其它程序修改，请刷新后重试')
    if os.path.exists(lock_file(path)):
        raise ApiError(EXIT_LOCKED, '表格正被 Excel 占用，请先关闭 Excel')

    wb = load_workbook(path)
    changes = APPLIERS[table](wb, payload)
    if not changes:
        return [], None

    fd, tmp = tempfile.mkstemp(suffix='.xlsx', prefix='.scoring-',
                               dir=os.path.dirname(path))
    os.close(fd)
    try:
        wb.save(tmp)
        errors = validate(table, tmp)
        if errors:
            raise ApiError(EXIT_INVALID, '校验未通过，未写入', errors=errors)
    except ApiError:
        if os.path.exists(tmp):
            os.remove(tmp)
        raise
    except Exception:
        if os.path.exists(tmp):
            os.remove(tmp)
        raise
    return changes, tmp


def do_preview(args):
    payload = read_payload(args.json)
    path = resolve_xlsx(args.table, args.xlsx)
    changes, tmp = _build_edits(args.table, path, payload)
    if tmp and os.path.exists(tmp):
        os.remove(tmp)
    emit({'ok': True, 'changes': changes, 'errors': []})


def do_apply(args):
    payload = read_payload(args.json)
    path = resolve_xlsx(args.table, args.xlsx)
    changes, tmp = _build_edits(args.table, path, payload)

    if not changes:
        emit({'ok': True, 'written': common.rel(path), 'backup': None,
              'changes': [], 'sync': {'ran': False}})

    backup = make_backup(path)
    try:
        os.replace(tmp, path)
    except OSError as exc:
        if os.path.exists(tmp):
            os.remove(tmp)
        raise ApiError(EXIT_WRITE, '写回失败：%s' % exc)

    result = {
        'ok': True,
        'written': common.rel(path),
        'backup': common.rel(backup),
        'changes': changes,
        'sync': {'ran': False},
    }
    if args.sync:
        info = run_sync(args.table, bool(payload.get('allow_drop')))
        result['sync'] = info
        if info['code'] != 0:
            result['ok'] = False
            tail = info['log'].strip().splitlines()
            result['error'] = '写回成功，但重建脚本失败（退出码 %d）。%s' % (
                info['code'], tail[-1] if tail else '')
            emit(result, EXIT_SYNC)
    emit(result)


def _check_dups(rows, key, label, errors):
    seen = {}
    for row in rows:
        value = text(row.get(key))
        if not value:
            continue
        if value in seen:
            errors.append('%s 重复：%r（第 %d 行和第 %d 行）'
                          % (label, value, seen[value], row['__row']))
        else:
            seen[value] = row['__row']


def do_sync(args):
    info = run_sync(args.table, bool(getattr(args, 'allow_drop', False)))
    emit({'ok': info['code'] == 0, 'sync': info},
         0 if info['code'] == 0 else EXIT_SYNC)


def do_check(args):
    """校验表格：先用生产 reader 跑结构校验，再查重复键/范围/评分一致性。"""
    import route_spec as RS

    tables = [args.table] if args.table else sorted(XLSX)
    results = {}
    failed = 0
    for table in tables:
        path = resolve_xlsx(table, args.xlsx if args.table else None)
        errors = []
        warnings = []
        try:
            errors.extend(validate(table, path))
        except Exception as exc:  # 读文件都可能失败
            errors.append('校验失败：%s' % exc)
        if not errors:
            from openpyxl import load_workbook
            wb = load_workbook(path, data_only=True)
            wbf = load_workbook(path, data_only=False)
            sheets = DUMPERS[table](wb, wbf)

            if table == 'chars':
                char_sheet = sheets[0]
                rules = {row['key']: row['value'] for row in sheets[1]['rows']
                         if row['group'] == '评级'}
                _check_dups(char_sheet['rows'], 'mid', '角色ID', errors)
                _check_dups(char_sheet['rows'], 'title', '称号', errors)
                for row in char_sheet['rows']:
                    tier = text(row.get('tier'))
                    rating = row.get('rating')
                    if tier in rules and isinstance(rating, (int, float)) \
                            and int(rating) != int(rules[tier]):
                        warnings.append('角色「%s」评分 %s 与评级 %s 的规则值 %s 不一致'
                                        % (row.get('title'), rating, tier, rules[tier]))
                    special = row.get('special')
                    if isinstance(special, (int, float)) \
                            and not (-50 <= special <= 50):
                        errors.append('角色「%s」特殊加成 %s 超出 -50~50'
                                      % (row.get('title'), special))

            elif table == 'routes':
                for row in sheets[0]['rows']:
                    value = row.get('score')
                    if isinstance(value, (int, float)) and not (0 <= value <= 100):
                        errors.append('路线 %s 的基础分 %s 超出 0~100'
                                      % (row.get('kind'), value))
                for row in sheets[1]['rows']:
                    param = row.get('param')
                    value = row.get('value')
                    if not isinstance(value, (int, float)):
                        continue
                    low, high = RS.param_range(param)
                    if not (low <= value <= high):
                        errors.append('参数 %s 的值 %s 超出 %s~%s'
                                      % (param, value, low, high))

            elif table == 'relics':
                _check_dups(sheets[0]['rows'], 'name', '遗物名称', errors)

        if errors:
            failed += 1
        results[table] = {'ok': not errors, 'errors': errors, 'warnings': warnings}

    emit({'ok': failed == 0, 'tables': results}, 0 if failed == 0 else EXIT_INVALID)


def main():
    parser = argparse.ArgumentParser(description='评分表 JSON 接口')
    sub = parser.add_subparsers(dest='cmd', required=True)

    def add_common(p):
        p.add_argument('--table', required=True, choices=sorted(XLSX))
        p.add_argument('--xlsx', default=None, help='覆盖表格路径（测试用）')

    p = sub.add_parser('dump', help='导出 schema + 数据')
    add_common(p)
    p.set_defaults(func=do_dump)

    p = sub.add_parser('preview', help='校验编辑并给出 diff（不落盘）')
    add_common(p)
    p.add_argument('--json', default='-', help='请求 JSON（- 表示 stdin）')
    p.set_defaults(func=do_preview)

    p = sub.add_parser('apply', help='写回 xlsx，可选重建 Lua')
    add_common(p)
    p.add_argument('--json', default='-', help='请求 JSON（- 表示 stdin）')
    p.add_argument('--sync', action='store_true', help='写回后跑导入脚本重建 dist')
    p.set_defaults(func=do_apply)

    p = sub.add_parser('sync', help='只跑导入脚本重建 Lua（不写 xlsx）')
    p.add_argument('--table', required=True, choices=sorted(XLSX))
    p.add_argument('--allow-drop', action='store_true',
                   help='允许删除 Excel 里已没有的条目（遗物表）')
    p.set_defaults(func=do_sync)

    p = sub.add_parser('check', help='校验表格（结构 + 重复键 + 范围 + 评分一致性）')
    p.add_argument('--table', default=None, choices=sorted(XLSX))
    p.add_argument('--xlsx', default=None, help='覆盖表格路径（测试用）')
    p.set_defaults(func=do_check)

    args = parser.parse_args()
    try:
        args.func(args)
    except ApiError as exc:
        sys.stderr.write(exc.message + '\n')
        for line in exc.errors:
            sys.stderr.write('  ' + line + '\n')
        body = {'ok': False, 'error': exc.message, 'errors': exc.errors}
        body.update(exc.extra)
        emit(body, exc.code)


if __name__ == '__main__':
    main()
