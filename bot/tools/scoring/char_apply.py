"""把 bot/data/scoring/characters.xlsx 生成 bot/scripts/maze/45_helper_meta.lua。

用法：
    python bot/tools/scoring/char_apply.py            # 预览：只报告会写什么，不落盘
    python bot/tools/scoring/char_apply.py --write    # 写入 lua + 合成 dist/logic.lua
    python bot/tools/scoring/char_apply.py --ask      # 预览后确认再写（启动器用）
    python bot/tools/scoring/char_apply.py --no-sync  # 只写 lua，不重建 dist

生成内容：HELPER_META（每个角色一条）+ HELPER_SCORE_CFG（四张全局评分表）。
"""
import argparse
import os
import sys

# 嵌入式 Python（._pth 模式）不会把脚本目录放进 sys.path，这里显式加一下
# 让 `import common / route_spec` 在打包运行时也能找到。
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from collections import Counter
from datetime import datetime

import common
import char_spec as S


def _num(value):
    f = float(value)
    if abs(f - round(f)) < 1e-9:
        return str(int(round(f)))
    return '%g' % f


def _text(v):
    return '' if v is None else str(v).strip()


def _to_bool(v):
    if isinstance(v, bool):
        return v
    word = _text(v).lower()
    if word in ('1', 'true', 'yes', 'y', '是', '开', 'on', ''):
        return True
    if word in ('0', 'false', 'no', 'n', '否', '关', 'off'):
        return False
    raise ValueError(v)


def read_xlsx(path=None):
    from openpyxl import load_workbook
    path = path or S.XLSX
    if not os.path.exists(path):
        raise SystemExit('找不到 %s' % common.rel(path))
    wb = load_workbook(path, data_only=True)
    for name in (S.SHEET_CHARS, S.SHEET_RULES):
        if name not in wb.sheetnames:
            raise SystemExit('characters.xlsx 里缺少「%s」页（现有：%s）'
                             % (name, '、'.join(wb.sheetnames)))

    # ---- 评分规则 ----
    rules = {}
    errors = []
    for row in wb[S.SHEET_RULES].iter_rows(min_row=2, values_only=True):
        group = _text(row[0] if len(row) > 0 else None)
        key = _text(row[1] if len(row) > 1 else None)
        if not group and not key:
            continue
        if group not in S.RULE_GROUP_ORDER:
            errors.append('「%s」页有未知分组：%r' % (S.SHEET_RULES, group))
            continue
        if (group, key) not in S.RULE_DEFAULTS:
            errors.append('「%s」页 %s 组里有未知名称：%r' % (S.SHEET_RULES, group, key))
            continue
        val = row[2] if len(row) > 2 else None
        try:
            rules[(group, key)] = int(round(float(val)))
        except (TypeError, ValueError):
            errors.append('「%s」页 %s / %s 的分值不是数字：%r'
                          % (S.SHEET_RULES, group, key, val))
    for group, key in S.RULE_KEYS:
        if (group, key) not in rules:
            errors.append('「%s」页缺少：%s / %s' % (S.SHEET_RULES, group, key))
    if errors:
        _fail(errors)

    tier_score = {k: v for (g, k), v in rules.items() if g == '评级'}

    # ---- 角色 ----
    # 列位置按表头名解析：表格可能被人插列（比如「总分」），写死列号会错位。
    ws = wb[S.SHEET_CHARS]
    header = [_text(c.value) for c in ws[1]]
    need = list(S.COL_NAME_MAP.values()) + list(S.WEIGHT_TITLE.values())
    missing = [t for t in need if t not in header]
    if missing:
        _fail(['「%s」页缺少列：%s' % (S.SHEET_CHARS, '、'.join(missing))])
    C = {k: header.index(t) for k, t in S.COL_NAME_MAP.items()}
    W = {r: header.index(t) for r, t in S.WEIGHT_TITLE.items()}

    def cell(row, key):
        i = C[key]
        return row[i] if len(row) > i else None

    def wcell(row, role):
        i = W[role]
        return row[i] if len(row) > i else None

    records = []
    for row in ws.iter_rows(min_row=2, values_only=True):
        title = _text(cell(row, 'title'))
        mid_raw = cell(row, 'mid')
        if not title and mid_raw in (None, ''):
            continue
        try:
            mid = int(float(mid_raw))
        except (TypeError, ValueError):
            errors.append('角色「%s」的 角色ID 不是数字：%r' % (title or '?', mid_raw))
            continue
        if not title:
            errors.append('角色ID %s 缺「称号」（HELPER_META 靠它匹配）' % mid)
            continue
        raw_enabled = cell(row, 'enabled')
        try:
            enabled = _to_bool(raw_enabled if raw_enabled is not None else True)
        except ValueError as exc:
            errors.append('角色 %s 的「启用」不是 TRUE/FALSE：%r' % (title, exc.args[0]))
            continue
        if not enabled:
            continue

        role = _text(cell(row, 'role')).lower() or 'dps'
        if role not in S.ROLES:
            errors.append('角色「%s」的主定位不认识：%r（只能是 %s）'
                          % (title, role, '/'.join(S.ROLES)))
            continue

        weights = {}
        bad_w = False
        for r in S.ROLES:
            v = wcell(row, r)
            if v in (None, ''):
                weights[r] = 0.0
                continue
            try:
                weights[r] = float(v)
            except (TypeError, ValueError):
                errors.append('角色「%s」的 %s 权重不是数字：%r' % (title, r, v))
                bad_w = True
        if bad_w:
            continue
        if not any(w > 0 for w in weights.values()):
            weights[role] = 1.0
        weights = {k: v for k, v in weights.items() if v > 0}

        tier = _text(cell(row, 'tier')) or '—'
        if tier not in S.TIERS:
            errors.append('角色「%s」的评级不认识：%r（只能是 %s）'
                          % (title, tier, '/'.join(S.TIERS)))
            continue

        rating_raw = cell(row, 'rating')
        if rating_raw in (None, ''):
            rating = S.tier_default_rating(tier, tier_score)
        else:
            try:
                rating = int(round(float(rating_raw)))
            except (TypeError, ValueError):
                errors.append('角色「%s」的评分不是数字：%r' % (title, rating_raw))
                continue

        special_raw = cell(row, 'special')
        try:
            special = 0 if special_raw in (None, '') else int(round(float(special_raw)))
        except (TypeError, ValueError):
            errors.append('角色「%s」的特殊加成不是数字：%r' % (title, special_raw))
            continue

        aliases = [a.strip() for a in _text(cell(row, 'alias')).split('|') if a.strip()]
        records.append({
            'mid': mid,
            'title': title,
            'name': _text(cell(row, 'name')),
            'aliases': aliases,
            'role': role,
            'roles': weights,
            'tier': tier,
            'rating': rating,
            'special': special,
            'notes': _text(cell(row, 'notes')),
        })

    if errors:
        _fail(errors)

    mids = [r['mid'] for r in records]
    if len(mids) != len(set(mids)):
        dup = [k for k, v in Counter(mids).items() if v > 1]
        _fail(['角色ID 重复：%s' % '、'.join(str(x) for x in dup)])
    titles = [r['title'] for r in records]
    if len(titles) != len(set(titles)):
        dup = [k for k, v in Counter(titles).items() if v > 1]
        _fail(['称号重复（HELPER_META 按称号匹配会串）：%s' % '、'.join(dup)])

    records.sort(key=lambda r: r['mid'])
    return records, S.cfg_from_rules(rules)


def _fail(errors):
    print('Excel 有问题，没有生成 lua：')
    for e in errors[:40]:
        print('  !! ' + e)
    if len(errors) > 40:
        print('  ... 共 %d 条问题' % len(errors))
    raise SystemExit(6)


def build_lua(records, cfg):
    name_counts = Counter(r['name'] for r in records if r['name'])
    lines = [
        '-- ============================================================',
        '-- AUTO-GENERATED by bot/tools/scoring/char_apply.py',
        '-- source: bot/data/scoring/characters.xlsx；生成时间 %s'
        % datetime.now().strftime('%Y-%m-%d %H:%M:%S'),
        '-- 不要手改；改 xlsx 后双击 bot/tools/导入角色评分.cmd。',
        '-- ============================================================',
        '',
        'HELPER_META_COUNT = %d' % len(records),
        '',
        'HELPER_META = {',
    ]
    for r in records:
        roles = ', '.join('%s = %.2f' % (k, float(v)) for k, v in sorted(r['roles'].items()))
        match_aliases = list(r['aliases'])
        # 角色名只在全表唯一时才作为匹配别名，避免同名多版本串角色
        if r['name'] and name_counts[r['name']] == 1 and r['name'] not in match_aliases:
            match_aliases.append(r['name'])
        aliases = ', '.join(common.lua_str(a) for a in match_aliases)
        lines.append('    {')
        lines.append(
            '        mid = %d, pattern = %s, title = %s, name = %s, role = %s,'
            % (r['mid'], common.lua_str(r['title']), common.lua_str(r['title']),
               common.lua_str(r['name']), common.lua_str(r['role'])))
        lines.append('        roles = { %s },' % roles)
        lines.append('        tier = %s, rating = %d, special = %d,'
                     % (common.lua_str(r['tier']), r['rating'], r['special']))
        lines.append('        aliases = { %s },' % aliases)
        lines.append('        notes = %s,' % common.lua_str(r['notes']))
        lines.append('    },')
    lines.append('}')
    lines.append('')
    lines.append(S.lua_cfg_block(cfg))
    lines.append('')
    return '\n'.join(lines)


def _body(text):
    """去掉头部注释和生成时间，只比较数据部分。"""
    idx = text.find('HELPER_META_COUNT')
    return text[idx:] if idx >= 0 else text


def main():
    ap = argparse.ArgumentParser(description='把 characters.xlsx 生成 45_helper_meta.lua')
    ap.add_argument('--write', action='store_true', help='写入 lua 并合成 dist')
    ap.add_argument('--ask', action='store_true', help='确认后再写（启动器用）')
    ap.add_argument('--no-sync', action='store_true', help='只写 lua，不重建 dist')
    ap.add_argument('--xlsx', default=S.XLSX, help='源表（测试用）')
    ap.add_argument('--out', default=S.LUA_OUT, help='目标 lua（测试用）')
    args = ap.parse_args()

    records, cfg = read_xlsx(args.xlsx)
    text = build_lua(records, cfg)

    old = common.read_text(args.out) if os.path.exists(args.out) else ''
    same = _body(old) == _body(text)
    counts = Counter(r['role'] for r in records)

    print('Excel：角色 %d 条（%s），评分规则 %d 组 / %d 项'
          % (len(records),
             '、'.join('%s %d' % (k, counts[k]) for k in S.ROLES if counts[k]),
             len(S.RULE_GROUPS), len(S.RULE_KEYS)))
    print('目标：%s' % common.rel(args.out))

    if same:
        print('\n内容没有变化，不用写。')
        return 0

    if not args.write:
        if not args.ask:
            print('\n（预览模式，没写文件。加 --write 才会生成并合成 dist/logic.lua）')
            return 0
        if not common.ask('\n确认生成 45_helper_meta.lua 并重建 dist/logic.lua？[y/N] '):
            print('已取消，没有写任何文件。')
            return 0

    common.write_text(text, args.out)
    print('\n已写入 ' + common.rel(args.out))
    return common.sync_dist(args.no_sync)


if __name__ == '__main__':
    sys.exit(main())
