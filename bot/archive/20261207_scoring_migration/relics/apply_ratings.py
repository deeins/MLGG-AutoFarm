"""把 bot/data/relics.xlsx 的评级写回 RELIC_TABLE（bot/scripts/maze/50_decision.lua）。

用法：
    python research/relics/apply_ratings.py                 # 预览：列出会变哪些条目，不写文件
    python research/relics/apply_ratings.py --write         # 写入 + 自动合成 dist/logic.lua
    python research/relics/apply_ratings.py --ask           # 预览后确认再写（双击 .cmd 用的就是这个）
    python research/relics/apply_ratings.py --write --force-grades
                                                            # 连手工微调过的分数也按评级覆盖
    python research/relics/apply_ratings.py --write --allow-drop
                                                            # 允许删掉 Excel 里已没有的旧条目

手调分数的保留规则：
    生成的表里，评级后面带 * 的条目（例如 -- A*）表示这条的分数是手调的，
    不按评级重算。重导时只要 Excel 里这条的评级没变（还是 A），就继续用手调分；
    一旦改了评级（比如 A → B），* 失效，改按新评级算分。
    想取消手调：把那一行的 * 删掉再跑，或用 --force-grades 全部按评级重算。
"""
import argparse
import io
import os
import re
import shutil
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
XLSX = os.path.join(ROOT, 'bot', 'data', 'relics.xlsx')
LUA_SRC = os.path.join(ROOT, 'bot', 'scripts', 'maze', '50_decision.lua')
SYNC = os.path.join(ROOT, 'bot', 'tools', 'sync_scripts.ps1')

SHEET = '遗物评级'
COL_NAME, COL_GRADE, COL_NOTE = 0, 5, 6

# 评级 → 权重。改这里要同步改 xlsx 的「评级说明」页。
# 顺序必须单调：S > A > B > C > D > E > F
GRADE_SCORE = {'S': 120, 'A': 80, 'B': 50, 'C': 25, 'D': 10, 'E': 5, 'F': 0}

BEGIN = '-- >>> RELIC_TABLE'
END = '-- <<< RELIC_TABLE'
HEADER = '  （由 research/relics/apply_ratings.py 从 relics.xlsx 生成，别手改；评级后带 * 的是手调分数）'

ENTRY = re.compile(
    r'^\s*\["((?:[^"\\]|\\.)*)"\]\s*=\s*\{\s*score\s*=\s*(\d+)(.*?)\}\s*,?\s*'
    r'(?:--\s*(\S+))?\s*$')
NOTE_RE = re.compile(r'note\s*=\s*"((?:[^"\\]|\\.)*)"')


# ---------------- 读 Excel ----------------

def read_xlsx():
    from openpyxl import load_workbook
    if not os.path.exists(XLSX):
        raise SystemExit('找不到 %s，先跑 build_table.py' % XLSX)
    wb = load_workbook(XLSX, data_only=True)
    if SHEET not in wb.sheetnames:
        raise SystemExit('relics.xlsx 里没有「%s」页（现有：%s）'
                         % (SHEET, '、'.join(wb.sheetnames)))
    ws = wb[SHEET]

    rows, dups, bad = {}, [], []
    for row in ws.iter_rows(min_row=2, values_only=True):
        name = (row[COL_NAME] or '').strip() if len(row) > COL_NAME and row[COL_NAME] else ''
        grade = (row[COL_GRADE] or '').strip().upper() if len(row) > COL_GRADE else ''
        note = (row[COL_NOTE] or '').strip() if len(row) > COL_NOTE else ''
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
        rows[name] = (main, note)
    if dups:
        raise SystemExit('Excel 里有重名遗物，先改掉：' + '、'.join(dups))
    return rows, bad


# ---------------- 读现有 Lua 表 ----------------

def read_lua_table():
    """返回 (整段文本, {name: (score, note, marker)})；没有标记时返回 (None, {})。"""
    with io.open(LUA_SRC, encoding='utf-8-sig') as fh:
        src = fh.read()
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
        # 评级后带 * 表示这一条的分数是手调的，重导时不要按评级重算
        marker = (mm.group(4) or '').strip()
        manual = marker.endswith('*')
        grade = marker.rstrip('*')
        table[name] = (int(mm.group(2)), note, grade, manual)
    return src, m.group(0), table


# ---------------- 生成 Lua 块 ----------------

def lua_escape(s):
    s = s.replace('\\', '\\\\').replace('"', '\\"')
    return s.replace('\r', '\\r').replace('\n', '\\n').replace('\t', '\\t')


def pad(s, width):
    """按显示宽度补空格：中日韩字符占 2 格。"""
    w = sum(2 if ord(ch) > 0x2E80 else 1 for ch in s)
    return s + ' ' * max(0, width - w)


def build_block(entries):
    lines = [BEGIN + HEADER, 'local RELIC_TABLE = {']
    for name, score, grade, note, manual in sorted(entries, key=lambda e: (-e[1], e[0])):
        note_part = ', note = "%s"' % lua_escape(note) if note else ''
        lines.append('    ["%s"] = { score = %d%s },   -- %s%s'
                     % (lua_escape(name), score, note_part, grade, '*' if manual else ''))
    lines.append('}')
    lines.append(END)
    return '\n'.join(lines)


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
    ap.add_argument('--ask', action='store_true',
                    help='预览后在本窗口确认再写（给双击启动器用）')
    ap.add_argument('--force-grades', action='store_true', help='忽略手调分数，全部按评级算')
    ap.add_argument('--allow-drop', action='store_true', help='允许删除 Excel 里已没有的条目')
    ap.add_argument('--no-sync', action='store_true', help='只写 lua，不跑 sync_scripts.ps1')
    args = ap.parse_args()

    rows, bad = read_xlsx()
    src, old_block, old = read_lua_table()
    if old_block is None:
        print('!! %s 里找不到 %s ... %s 标记' % (os.path.relpath(LUA_SRC, ROOT), BEGIN, END))
        return 3

    for name, why in bad:
        print('  skip %s：%s' % (name, why))

    # 合并：Excel 定名字/评级/备注，带 * 的手调分数保留
    entries, kept = [], []
    for name, (grade, note) in rows.items():
        mapped = GRADE_SCORE[grade]
        score = mapped
        manual = False
        prev = old.get(name)
        if prev is not None and not args.force_grades:
            prev_score, _prev_note, prev_grade, prev_manual = prev
            # 手调标记还在、且 Excel 评级没改过 → 继续用手调分
            if prev_manual and prev_grade == grade:
                score = prev_score
                manual = True
                kept.append((name, grade, mapped, prev_score))
            elif prev_manual and prev_grade != grade:
                print('  手调作废：%s 评级 %s → %s，按新评级算 %d'
                      % (name, prev_grade or '?', grade, mapped))
        entries.append((name, score, grade, note, manual))

    gone = sorted(set(old) - set(rows))
    added = sorted(set(rows) - set(old))

    # 逐条比对分数变化
    changed = []
    for name, score, grade, note, manual in entries:
        prev = old.get(name)
        if prev is not None and prev[0] != score:
            changed.append((name, prev, score, grade))
    changed.sort(key=lambda c: (c[1][0], -c[2]))

    print('Excel：%d 条评级（%d 条有问题已跳过）' % (len(rows), len(bad)))
    print('%s：现有 %d 条' % (os.path.relpath(LUA_SRC, ROOT), len(old)))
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
    if new_block == old_block:
        print('\n表内容没有变化，不用写。')
        return 0

    if not args.write:
        if not args.ask:
            print('\n（预览模式，没写文件。加 --write 才会写入并合成 dist/logic.lua）')
            return 0
        # --ask：给双击启动器用，预览完在同一个窗口里确认
        try:
            ans = input('\n确认写入 RELIC_TABLE 并合成 dist/logic.lua？[y/N] ')
        except (EOFError, KeyboardInterrupt):
            ans = ''
        if ans.strip().lower() not in ('y', 'yes', '是'):
            print('已取消，没有写任何文件。')
            return 0

    if '\\r\\n' in src or '\r\n' in src:
        print('警告：源文件是 CRLF，写入时会转成 LF')
    out = src[:src.index(old_block)] + new_block + src[src.index(old_block) + len(old_block):]
    with io.open(LUA_SRC, 'w', encoding='utf-8', newline='\n') as fh:
        fh.write(out)
    print('\n已写入 ' + os.path.relpath(LUA_SRC, ROOT))

    if args.no_sync:
        print('按 --no-sync 跳过合成；记得自己跑 bot/tools/sync_scripts.ps1')
        return 0

    ps = shutil.which('powershell') or shutil.which('pwsh')
    if not ps:
        print('!! 找不到 powershell，dist/logic.lua 没更新，手动跑 bot/tools/sync_scripts.ps1')
        return 5
    print('合成 dist/logic.lua ...')
    res = subprocess.run([ps, '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', SYNC])
    if res.returncode != 0:
        print('!! 合成失败（退出码 %d），dist/logic.lua 可能没更新' % res.returncode)
        return 5
    return 0


if __name__ == '__main__':
    sys.exit(main())
