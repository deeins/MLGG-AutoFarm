"""角色评分数据自检：characters.xlsx <-> 45_helper_meta.lua <-> character_masters.tsv。

跑法：
    python bot/tools/scoring/tests/check_char_data.py

检查项：
    1. 两张表的角色集合、逐字段（称号/名字/定位/权重/评级/评分/特殊/备注）一致；
    2. 与游戏导出的 character_masters.tsv 交叉校验（角色ID/称号/名字）；
    3. 别名规则：唯一名字必须进 aliases，重名不进；
    4. HELPER_SCORE_CFG 与「评分规则」页一致；
    5. 按 helper_score 的算法抽样排名，方便肉眼确认数据是否合理。

不是 unittest（不参与 CI），是导完数据后手动跑一次的健康检查。
有问题时退出码 1。
"""

import io
import os
import re
import sys
from collections import Counter

HERE = os.path.dirname(os.path.abspath(__file__))
SCORING = os.path.dirname(HERE)
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(SCORING)))

sys.path.insert(0, SCORING)
import char_spec as S  # noqa: E402

from openpyxl import load_workbook  # noqa: E402

XLSX = S.XLSX
LUA = S.LUA_OUT
MASTERS = os.path.join(ROOT, 'bot', 'dist', 'character_masters.tsv')


def unescape(s):
    out, i = [], 0
    esc = {'n': '\n', 'r': '\r', 't': '\t', '"': '"', '\\': '\\'}
    while i < len(s):
        if s[i] == '\\' and i + 1 < len(s):
            out.append(esc.get(s[i + 1], s[i + 1]))
            i += 2
        else:
            out.append(s[i])
            i += 1
    return ''.join(out)


BLOCK = re.compile(
    r'\{\s*mid = (\d+), pattern = ("(?:[^"\\]|\\.)*"), title = ("(?:[^"\\]|\\.)*"), '
    r'name = ("(?:[^"\\]|\\.)*"), role = ("(?:[^"\\]|\\.)*"),\s*'
    r'roles = \{([^}]*)\},\s*'
    r'tier = ("(?:[^"\\]|\\.)*"), rating = (-?\d+), special = (-?\d+),\s*'
    r'aliases = \{([^}]*)\},\s*'
    r'notes = ("(?:[^"\\]|\\.)*"),', re.S)


def parse_lua(path):
    text = io.open(path, encoding='utf-8').read()
    recs = {}
    for m in BLOCK.finditer(text):
        recs[int(m.group(1))] = {
            'title': unescape(m.group(3)[1:-1]),
            'name': unescape(m.group(4)[1:-1]),
            'role': unescape(m.group(5)[1:-1]),
            'roles': {k: float(v) for k, v in re.findall(r'(\w+) = ([\d.]+)', m.group(6))},
            'tier': unescape(m.group(7)[1:-1]),
            'rating': int(m.group(8)),
            'special': int(m.group(9)),
            'aliases': [unescape(a) for a in re.findall(r'"((?:[^"\\]|\\.)*)"', m.group(10))],
            'notes': unescape(m.group(11)[1:-1]),
        }
    cfg_text = text[text.index('HELPER_SCORE_CFG'):]
    cfg = {}
    for field, body in re.findall(r'^    (\w+) = \{([^}]*)\},', cfg_text, re.M):
        vals = {}
        for km in re.finditer(r'\["([^"]+)"\] = (-?\d+)|([A-Za-z_]\w*) = (-?\d+)', body):
            vals[km.group(1) or km.group(3)] = int(km.group(2) or km.group(4))
        cfg[field] = vals
    return text, recs, cfg


def read_xlsx():
    wb = load_workbook(XLSX, data_only=True)
    ws = wb[S.SHEET_CHARS]
    header = [('' if c.value is None else str(c.value).strip()) for c in ws[1]]
    C = {k: header.index(t) for k, t in S.COL_NAME_MAP.items() if t in header}
    W = {r: header.index(t) for r, t in S.WEIGHT_TITLE.items() if t in header}
    missing = [t for t in list(S.COL_NAME_MAP.values()) + list(S.WEIGHT_TITLE.values())
               if t not in header]
    if missing:
        print('!! characters.xlsx 缺少列：' + '、'.join(missing))
        raise SystemExit(1)

    rows, disabled = {}, 0
    for r in range(2, ws.max_row + 1):
        mid = ws.cell(r, C['mid'] + 1).value
        if mid in (None, ''):
            continue
        if ws.cell(r, C['enabled'] + 1).value is False:
            disabled += 1
            continue
        mid = int(float(mid))
        roles = {}
        for role, idx in W.items():
            v = ws.cell(r, idx + 1).value
            if v not in (None, '') and float(v) > 0:
                roles[role] = float(v)
        rows[mid] = {
            'title': (ws.cell(r, C['title'] + 1).value or '').strip(),
            'name': (ws.cell(r, C['name'] + 1).value or '').strip(),
            'role': (ws.cell(r, C['role'] + 1).value or '').strip().lower(),
            'roles': roles,
            'tier': (ws.cell(r, C['tier'] + 1).value or '—').strip() or '—',
            'rating': int(round(float(ws.cell(r, C['rating'] + 1).value or 0))),
            'special': int(round(float(ws.cell(r, C['special'] + 1).value or 0))),
            'notes': (ws.cell(r, C['notes'] + 1).value or '').strip(),
            'aliases': [a.strip() for a in (ws.cell(r, C['alias'] + 1).value or '').split('|')
                        if a.strip()],
        }

    rules = {}
    ws2 = wb[S.SHEET_RULES]
    for r in range(2, ws2.max_row + 1):
        g = (ws2.cell(r, 1).value or '').strip()
        k = (ws2.cell(r, 2).value or '').strip()
        v = ws2.cell(r, 3).value
        if g and k:
            rules[(g, k)] = int(round(float(v)))
    return rows, rules, disabled


def read_masters():
    out = {}
    if not os.path.exists(MASTERS):
        return out
    with io.open(MASTERS, encoding='utf-8') as fh:
        for line in fh:
            cols = line.rstrip('\n').split('\t')
            if len(cols) >= 3 and cols[0].strip().isdigit():
                out[int(cols[0])] = {
                    'title': cols[1],
                    'name': cols[2],
                    'rarity': cols[7] if len(cols) > 7 else '',
                    'power': int(cols[8]) if len(cols) > 8 and cols[8].isdigit() else 0,
                }
    return out


def main():
    text, lua, cfg = parse_lua(LUA)
    xlsx, rules, disabled = read_xlsx()
    masters = read_masters()
    problems = []

    print('==== 基本 ====')
    print('xlsx 启用 %d 条（禁用 %d）| lua %d 条 | HELPER_META_COUNT = %s'
          % (len(xlsx), disabled, len(lua),
             re.search(r'HELPER_META_COUNT = (\d+)', text).group(1)))
    if set(xlsx) != set(lua):
        problems.append('角色ID 集合不一致：仅在 xlsx %s，仅在 lua %s'
                        % (sorted(set(xlsx) - set(lua)), sorted(set(lua) - set(xlsx))))

    print('\n==== xlsx <-> lua 逐字段 ====')
    n = 0
    for mid in sorted(set(xlsx) & set(lua)):
        a, b = xlsx[mid], lua[mid]
        for f in ('title', 'name', 'role', 'tier', 'rating', 'special', 'notes'):
            if a[f] != b[f]:
                n += 1
                problems.append('mid=%d %s：xlsx=%r lua=%r' % (mid, f, a[f], b[f]))
        if a['roles'] != b['roles']:
            n += 1
            problems.append('mid=%d roles：xlsx=%r lua=%r' % (mid, a['roles'], b['roles']))
        missing = [x for x in a['aliases'] if x not in b['aliases']]
        if missing:
            n += 1
            problems.append('mid=%d aliases 丢了：%r' % (mid, missing))
    print('不一致：%d' % n)

    if masters:
        print('\n==== 与 character_masters.tsv 交叉 ====')
        miss = sorted(set(lua) - set(masters))
        extra = sorted(set(masters) - set(lua))
        if miss or extra:
            problems.append('总表差异：lua 多 %s，总表多 %s' % (miss, extra))
        bad = 0
        for mid in sorted(set(lua) & set(masters)):
            if lua[mid]['title'] != masters[mid]['title']:
                bad += 1
                problems.append('mid=%d 称号不一致：lua=%r 总表=%r'
                                % (mid, lua[mid]['title'], masters[mid]['title']))
            if lua[mid]['name'] and lua[mid]['name'] != masters[mid]['name']:
                bad += 1
                problems.append('mid=%d 名字不一致：lua=%r 总表=%r'
                                % (mid, lua[mid]['name'], masters[mid]['name']))
        print('总表 %d 条 | 不一致：%d' % (len(masters), bad))
    else:
        print('\n（跳过总表交叉：找不到 %s）' % os.path.relpath(MASTERS, ROOT))

    print('\n==== 别名规则 ====')
    counts = Counter(r['name'] for r in lua.values() if r['name'])
    dups = {k for k, v in counts.items() if v > 1}
    bad_alias = 0
    for mid, r in lua.items():
        if not r['name']:
            continue
        if r['name'] in dups and r['name'] in r['aliases']:
            bad_alias += 1
            problems.append('mid=%d 重名 %r 不该进别名' % (mid, r['name']))
        if r['name'] not in dups and r['name'] not in r['aliases']:
            bad_alias += 1
            problems.append('mid=%d 唯一名 %r 应自动进别名' % (mid, r['name']))
    print('重名角色名 %d 个 | 规则问题 %d' % (len(dups), bad_alias))

    print('\n==== 评分规则 ====')
    name_map = {'主定位': 'role', '稀有度': 'rarity', '评级': 'tier', '属性': 'attr'}
    bad_rule = 0
    for (g, k), v in rules.items():
        got = cfg.get(name_map[g], {}).get(k)
        if got != v:
            bad_rule += 1
            problems.append('规则 %s/%s：xlsx=%s lua=%s' % (g, k, v, got))
    print('规则项 %d | 不一致 %d' % (len(rules), bad_rule))

    print('\n==== 实际评分抽样（helper_score，不含队伍状态）====')
    def rar_key(s):
        up = s.upper().replace('PLUS', '+')
        base = re.match(r'^([A-Z]+)', up)
        base = base.group(1) if base else 'UNKNOWN'
        key = base if base == 'LR' or '+' not in up else base + '+'
        return key if key in cfg['rarity'] else (base if base in cfg['rarity'] else 'unknown')

    scored = []
    for mid, r in lua.items():
        m = masters.get(mid, {})
        s = (cfg['role'].get(r['role'], cfg['role'].get('unknown', 20))
             + cfg['rarity'].get(rar_key(m.get('rarity', '')), cfg['rarity'].get('unknown', 20))
             + r['rating'] + m.get('power', 0) / 1000.0 + r['special'])
        scored.append((round(s, 1), r['title'], r['rating'], r['special'], m.get('rarity', '')))
    scored.sort(reverse=True)
    for s in scored[:5]:
        print('  %6.1f  %-20s rating=%-3d special=%-3d %s' % s)
    print('  ...')
    for s in scored[-3:]:
        print('  %6.1f  %-20s rating=%-3d special=%-3d %s' % s)

    print('\n==== 结果 ====')
    if problems:
        print('发现 %d 处问题：' % len(problems))
        for p in problems:
            print('  !! ' + p)
        return 1
    print('全部一致，未发现问题。')
    return 0


if __name__ == '__main__':
    sys.exit(main())
