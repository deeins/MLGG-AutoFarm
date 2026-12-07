"""评分表脚本的公共部分：路径、Lua 字符串转义、Excel 表头样式、同步 dist。

三个评分表（遗物 / 路线 / 角色）的脚本都放在 bot/tools/scoring/ 下，
数据都在 bot/data/scoring/ 下，改完统一走 sync_scripts.ps1 重建 dist/logic.lua。
"""

import io
import os
import shutil
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..', '..'))
BOT = os.path.join(ROOT, 'bot')
SCRIPTS = os.path.join(BOT, 'scripts')
MAZE = os.path.join(SCRIPTS, 'maze')
DATA = os.path.join(BOT, 'data', 'scoring')
SYNC = os.path.join(BOT, 'tools', 'sync_scripts.ps1')

LUA_DECISION = os.path.join(MAZE, '50_decision.lua')   # RELIC_TABLE
LUA_CONFIG = os.path.join(MAZE, '40_config.lua')       # MAZE 路线参数
LUA_HELPER_META = os.path.join(MAZE, '45_helper_meta.lua')  # 角色评分

XLSX_RELICS = os.path.join(DATA, 'relics.xlsx')
XLSX_ROUTES = os.path.join(DATA, 'routes.xlsx')
XLSX_CHARS = os.path.join(DATA, 'characters.xlsx')


def rel(path):
    return os.path.relpath(path, ROOT)


def read_text(path):
    """读 lua：容忍 BOM，保留原有换行符。"""
    with io.open(path, encoding='utf-8-sig', newline='') as fh:
        return fh.read()


def write_text(text, path):
    """写 lua：不写 BOM，换行符按 text 里原有的来。"""
    with io.open(path, 'w', encoding='utf-8', newline='') as fh:
        fh.write(text)


def lua_str(value):
    s = '' if value is None else str(value)
    out = []
    for ch in s:
        if ch == '\\':
            out.append('\\\\')
        elif ch == '"':
            out.append('\\"')
        elif ch == '\n':
            out.append('\\n')
        elif ch == '\r':
            out.append('\\r')
        elif ch == '\t':
            out.append('\\t')
        else:
            out.append(ch)
    return '"' + ''.join(out) + '"'


def lua_key(key):
    """Lua 表键：合法标识符直接写，其它（SR+、—、Cute 以外）用 ["..."]。"""
    s = str(key)
    if s and (s[0].isalpha() or s[0] == '_') and all(c.isalnum() or c == '_' for c in s):
        return s
    return '[' + lua_str(s) + ']'


def style_sheet(ws, header, widths, wrap_cols=()):
    """统一的表头样式：深蓝底白字、边框、列宽、冻结首行、自动筛选。"""
    from openpyxl.styles import Alignment, Font, PatternFill, Border, Side
    from openpyxl.utils import get_column_letter

    head_fill = PatternFill('solid', fgColor='1F4E79')
    thin = Side(style='thin', color='BFBFBF')
    border = Border(left=thin, right=thin, top=thin, bottom=thin)

    for col, (name, width) in enumerate(zip(header, widths), start=1):
        c = ws.cell(row=1, column=col, value=name)
        c.font = Font(bold=True, color='FFFFFF')
        c.fill = head_fill
        c.alignment = Alignment(horizontal='center', vertical='center')
        c.border = border
        ws.column_dimensions[get_column_letter(col)].width = width

    for row in ws.iter_rows(min_row=2, max_row=ws.max_row, max_col=len(header)):
        for c in row:
            c.border = border
            c.alignment = Alignment(vertical='top',
                                    wrap_text=(c.column in wrap_cols))

    ws.freeze_panes = 'A2'
    ws.auto_filter.ref = 'A1:%s%d' % (get_column_letter(len(header)), ws.max_row)


def ask(prompt):
    try:
        ans = input(prompt)
    except (EOFError, KeyboardInterrupt):
        return False
    return ans.strip().lower() in ('y', 'yes', '是')


def sync_dist(no_sync=False):
    """重建并部署 dist/logic.lua。返回退出码（0 成功）。"""
    if no_sync:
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
