"""把 bot/data/scoring/relics.xlsx 的评级写回 RELIC_TABLE（bot/scripts/maze/50_decision.lua）。

用法：
    python bot/tools/scoring/relic_apply.py            # 预览：会改哪些条目，不写文件
    python bot/tools/scoring/relic_apply.py --write    # 写入 + 自动合成 dist/logic.lua
    python bot/tools/scoring/relic_apply.py --ask      # 预览后在本窗口确认再写（启动器用）
    python bot/tools/scoring/relic_apply.py --force-grades   # 忽略手调分数，全按评级重算

手调分数的保留规则：
    生成的表里，评级后面带 * 的条目（例如 -- A*）表示这条的分数是手调的，不按评级重算。
    重导时只要 Excel 里这条的评级没变（还是 A），就继续用手调分；
    一旦改了评级（比如 A → B），* 失效，改按新评级算分。
    想取消手调：把那一行的 * 删掉再跑，或用 --force-grades 全部按评级重算。
"""
import argparse
import io
import os
import re
import sys

# 嵌入式 Python（._pth 模式）不会把脚本目录放进 sys.path，这里显式加一下
# 让 `import common / route_spec` 在打包运行时也能找到。
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import common

XLSX = common.XLSX_RELICS
LUA_SRC = common.LUA_DECISION
LUA_MID = os.path.join(os.path.dirname(LUA_SRC), '46_relic_mid.lua')
RELIC_LIST = os.path.join(common.ROOT, 'bot', 'dist', 'relics_list.txt')

SHEET = '遗物评级'
COL_NAME, COL_DESC, COL_GRADE, COL_NOTE, COL_ID = 0, 1, 5, 6, 7

# 与 50_decision.lua 的 RELIC_TAGS 保持一致；生成 RELIC_TAGS_BY_MID 用
RELIC_TAG_KEYWORDS = {
    'revive': ['复活', '苏生', '复生', '不屈', '免死', '再起', '復活', '蘇生'],
    'heal': ['恢复', '回复', '治疗', '治愈', '完全恢复', '最大HP', '回復', '治癒'],
    'defense': ['护盾', '减伤', '受到伤害', '防御', '装甲', '降低', 'シールド', '軽減', '被ダメージ'],
    'speed': ['速度', '行动', '行動'],
    'attack': ['攻击力', '暴击', '技能威力', '威力', '增幅', '伤害', '攻撃力', '会心', 'ダメージ'],
    'growth': ['成长', '每场战斗', '每次战斗', '战斗后', '累积', '层数', '成長', '戦闘後', '蓄積', 'スタック'],
    'economy': ['龙宫矿', '报酬', '掉落', '龍宮鉱', '報酬', 'ドロップ'],
}

# 评级 → 权重。改这里要同步改 xlsx 的「评级说明」页。
# 顺序必须单调：S > A > B > C > D > E > F
GRADE_SCORE = {'S': 120, 'A': 80, 'B': 50, 'C': 25, 'D': 10, 'E': 5, 'F': 0}

BEGIN = '-- >>> RELIC_TABLE'
END = '-- <<< RELIC_TABLE'
HEADER = '  （由 bot/tools/scoring/relic_apply.py 从 data/scoring/relics.xlsx 生成，别手改；评级后带 * 的是手调分数）'

ENTRY = re.compile(
    r'^\s*\["((?:[^"\\]|\\.)*)"\]\s*=\s*\{\s*score\s*=\s*(\d+)(.*?)\}\s*,?\s*'
    r'(?:--\s*(\S+))?\s*$')
NOTE_RE = re.compile(r'note\s*=\s*"((?:[^"\\]|\\.)*)"')


# ---------------- 读 Excel ----------------

def read_relic_ids():
    """relics_list.txt：官方中文版遗物 ID + 名字，给旧 xlsx 兜底（新建骨架表时没有 ID 列）。"""
    out = {}
    if not os.path.exists(RELIC_LIST):
        return out
    with open(RELIC_LIST, encoding='utf-8', errors='replace') as fh:
        for line in fh:
            f = line.rstrip('\n').split('\t')
            if len(f) < 4 or not f[0].isdigit():
                continue
            rid = int(f[0])
            for part in re.split(r'\s*/\s*', f[3]):
                nm = re.sub(r'^[A-Za-z]+\s*:\s*', '', part).strip()
                if nm:
                    out[nm] = rid
    return out


def read_xlsx():
    from openpyxl import load_workbook
    if not os.path.exists(XLSX):
        raise SystemExit('找不到 %s，先跑：python bot/tools/scoring/relic_build.py'
                         % common.rel(XLSX))
    wb = load_workbook(XLSX, data_only=True)
    if SHEET not in wb.sheetnames:
        raise SystemExit('relics.xlsx 里没有「%s」页（现有：%s）'
                         % (SHEET, '、'.join(wb.sheetnames)))
    ws = wb[SHEET]
    id_fallback = read_relic_ids()

    rows, dups, bad = {}, [], []
    for row in ws.iter_rows(min_row=2, values_only=True):
        name = (row[COL_NAME] or '').strip() if len(row) > COL_NAME and row[COL_NAME] else ''
        desc = (row[COL_DESC] or '').strip() if len(row) > COL_DESC and row[COL_DESC] else ''
        grade = (row[COL_GRADE] or '').strip().upper() if len(row) > COL_GRADE else ''
        note = (row[COL_NOTE] or '').strip() if len(row) > COL_NOTE else ''
        rid = 0
        if len(row) > COL_ID and row[COL_ID] is not None:
            try:
                rid = int(row[COL_ID])
            except (TypeError, ValueError):
                rid = 0
        if not rid and name:
            rid = id_fallback.get(name, 0)
        if not name:
            continue
        if name in rows:
            dups.append(name)
            continue
        if not grade:
            bad.append((name, '评级为空'))
            continue
        # 兼容 'S/E' 这类组合写法：取斜杠前的主评级
        main = grade.split('/')[0].strip()
        if main not in GRADE_SCORE:
            bad.append((name, '评级 %r 不认识' % grade))
            continue
        rows[name] = (main, note, rid, desc)
    if dups:
        raise SystemExit('Excel 里有重名遗物，先改掉：' + '、'.join(dups))
    return rows, bad


# ---------------- 读现有 Lua 表 ----------------

def read_lua_table():
    """返回 (整段文本, 表块, {name: (score, note, marker, manual)})；没有标记返回 (src, None, {})。"""
    src = common.read_text(LUA_SRC)
    m = re.search(re.escape(BEGIN) + r'.*?' + re.escape(END), src, re.S)
    if not m:
        return src, None, {}
    table = {}
    for line in m.group(0).splitlines():
        mm = ENTRY.match(line)
        if not mm:
            continue
        name = mm.group(1).replace('\\"', '"').replace('\\\\', '\\')
        nm = NOTE_RE.search(mm.group(3) or '')
        note = nm.group(1).replace('\\"', '"').replace('\\\\', '\\') if nm else ''
        marker = (mm.group(4) or '').strip()
        manual = marker.endswith('*')
        table[name] = (int(mm.group(2)), note, marker.rstrip('*'), manual)
    return src, m.group(0), table


# ---------------- 生成 Lua 块 ----------------

def pad(s, width):
    """按显示宽度补空格：中日韩字符占 2 格。"""
    w = sum(2 if ord(ch) > 0x2E80 else 1 for ch in s)
    return s + ' ' * max(0, width - w)


def build_block(entries):
    lines = [BEGIN + HEADER, 'local RELIC_TABLE = {']
    for name, score, grade, note, manual, _rid, _desc in sorted(entries, key=lambda e: (-e[1], e[0])):
        note_part = ', note = %s' % common.lua_str(note) if note else ''
        lines.append('    [%s] = { score = %d%s },   -- %s%s'
                     % (common.lua_str(name), score, note_part, grade,
                        '*' if manual else ''))
    lines.append('}')
    lines.append(END)
    return '\n'.join(lines)


MID_BEGIN = '-- >>> RELIC_SCORE_BY_MID'
MID_END = '-- <<< RELIC_SCORE_BY_MID'


def relic_tags_of(name, desc):
    text = (name or '') + ' ' + (desc or '')
    out = []
    for tag, kws in RELIC_TAG_KEYWORDS.items():
        for kw in kws:
            if kw in text:
                out.append(tag)
                break
    return out


def build_mid_block(entries):
    """ID -> 分数 / ID -> 标签。日文/汉化版名字会变，但 MazeRelicMaster.Id 不变。"""
    by_id = {}
    tags_by_id = {}
    for name, score, _grade, _note, _manual, rid, desc in entries:
        if not rid or rid <= 0:
            continue
        by_id[rid] = max(by_id.get(rid, -1), score)
        tags = relic_tags_of(name, desc)
        if tags:
            tags_by_id[rid] = tags

    lines = [MID_BEGIN,
             '-- 由 bot/tools/scoring/relic_apply.py 从 relics.xlsx 的 ID 列生成，别手改。',
             '-- 遗物名会随版本/汉化变化，评分和标签都按 MazeRelicMaster.Id 走。',
             'RELIC_SCORE_BY_MID = {']
    for rid in sorted(by_id):
        lines.append('    [%d] = %d,' % (rid, by_id[rid]))
    lines.append('}')
    lines.append('')
    lines.append('RELIC_TAGS_BY_MID = {')
    for rid in sorted(tags_by_id):
        body = ', '.join('%s = true' % t for t in tags_by_id[rid])
        lines.append('    [%d] = { %s },' % (rid, body))
    lines.append('}')
    lines.append(MID_END)
    return '\n'.join(lines) + '\n'


# ---------------- 主流程 ----------------

def check_grade_order():
    """评级分必须严格递减，防止 D/E 这种后来加的档位把顺序写反。"""
    order = ['S', 'A', 'B', 'C', 'D', 'E', 'F']
    for hi, lo in zip(order, order[1:]):
        if GRADE_SCORE[hi] <= GRADE_SCORE[lo]:
            raise SystemExit('GRADE_SCORE 顺序错了：%s=%d 必须 > %s=%d'
                             % (hi, GRADE_SCORE[hi], lo, GRADE_SCORE[lo]))


def main():
    check_grade_order()
    ap = argparse.ArgumentParser(description='把 relics.xlsx 的评级导入 RELIC_TABLE')
    ap.add_argument('--write', action='store_true', help='写入 lua 并合成 dist')
    ap.add_argument('--ask', action='store_true', help='预览后在本窗口确认再写（启动器用）')
    ap.add_argument('--force-grades', action='store_true', help='忽略手调分数，全部按评级算')
    ap.add_argument('--allow-drop', action='store_true', help='允许删除 Excel 里已没有的条目')
    ap.add_argument('--no-sync', action='store_true', help='只写 lua，不跑 sync_scripts.ps1')
    args = ap.parse_args()

    rows, bad = read_xlsx()
    src, old_block, old = read_lua_table()
    if old_block is None:
        print('!! %s 里找不到 %s ... %s 标记' % (common.rel(LUA_SRC), BEGIN, END))
        return 3

    for name, why in bad:
        print('  skip %s：%s' % (name, why))

    # 合并：Excel 定名字/评级/备注/ID，带 * 的手调分数保留
    entries, kept = [], []
    for name, (grade, note, rid, desc) in rows.items():
        mapped = GRADE_SCORE[grade]
        score = mapped
        manual = False
        prev = old.get(name)
        if prev is not None and not args.force_grades:
            prev_score, _prev_note, prev_grade, prev_manual = prev
            if prev_manual and prev_grade == grade:
                score = prev_score
                manual = True
                kept.append((name, grade, mapped, prev_score))
            elif prev_manual and prev_grade != grade:
                print('  手调作废：%s 评级 %s → %s，按新评级算 %d'
                      % (name, prev_grade or '?', grade, mapped))
        entries.append((name, score, grade, note, manual, rid, desc))

    gone = sorted(set(old) - set(rows))
    added = sorted(set(rows) - set(old))

    changed = []
    for name, score, grade, note, manual, rid, desc in entries:
        prev = old.get(name)
        if prev is not None and prev[0] != score:
            changed.append((name, prev, score, grade))
    changed.sort(key=lambda c: (c[1][0], -c[2]))

    print('Excel：%d 条评级（%d 条有问题已跳过）' % (len(rows), len(bad)))
    print('%s：现有 %d 条' % (common.rel(LUA_SRC), len(old)))
    if kept:
        print('\n保留手调分数（评级没变，所以不按评级重算）：')
        for name, grade, mapped, score in sorted(kept, key=lambda k: -k[3]):
            print('  = %s %d  （评级 %s 映射 %d）' % (pad(name, 16), score, grade, mapped))
    if changed:
        print('\n分数变化：%d 条' % len(changed))
        for name, prev, score, grade in changed:
            mark = '↑' if score > prev[0] else '↓'
            if prev[2] == grade:
                why = '评级 %s 改分' % grade
            else:
                why = '评级 %s → %s' % (prev[2] or '?', grade)
            print('  %s %s %3d → %3d   （%s）'
                  % (mark, pad(name, 16), prev[0], score, why))
    if added:
        print('\n新增：' + '、'.join(added))
    if gone:
        print('\nExcel 里已没有（会从表里删掉）：' + '、'.join(gone))
        if not args.allow_drop:
            print('  !! 确认要删就加 --allow-drop；否则先去 Excel 补回这些条目')
            return 4

    new_block = build_block(entries)
    new_mid_block = build_mid_block(entries)
    old_mid = common.read_text(LUA_MID) if os.path.exists(LUA_MID) else ''
    mid_changed = new_mid_block != old_mid
    if new_block == old_block and not mid_changed:
        print('\n表内容没有变化，不用写。')
        return 0
    if mid_changed:
        ids = len([1 for _n, _s, _g, _no, _m, rid, _d in entries if rid and rid > 0])
        print('\n遗物 ID 映射：%d 条（%s）' % (ids, common.rel(LUA_MID)))

    if not args.write:
        if not args.ask:
            print('\n（预览模式，没写文件。加 --write 才会写入并合成 dist/logic.lua）')
            return 0
        if not common.ask('\n确认写入 RELIC_TABLE / RELIC_SCORE_BY_MID 并合成 dist/logic.lua？[y/N] '):
            print('已取消，没有写任何文件。')
            return 0

    if '\r\n' in src:
        print('警告：源文件是 CRLF，写入时会保持 CRLF')
    out = src[:src.index(old_block)] + new_block + src[src.index(old_block) + len(old_block):]
    common.write_text(out, LUA_SRC)
    print('\n已写入 ' + common.rel(LUA_SRC))
    if mid_changed:
        common.write_text(new_mid_block, LUA_MID)
        print('已写入 ' + common.rel(LUA_MID))
    return common.sync_dist(args.no_sync)


if __name__ == '__main__':
    sys.exit(main())
