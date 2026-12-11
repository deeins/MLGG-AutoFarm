"""把 40_config.lua 里当前的路线评分导成 bot/data/scoring/routes.xlsx。

用法：
    python bot/tools/scoring/route_export.py            # 生成（已存在会覆盖）
    python bot/tools/scoring/route_export.py --ask      # 覆盖前先确认（启动器用）

这个表是从 Lua「导出」的当前值，用来点开改；改完用 route_apply.py 导回去。
"""
import argparse
import os
import sys

# 嵌入式 Python（._pth 模式）不会把脚本目录放进 sys.path，这里显式加一下
# 让 `import common / route_spec` 在打包运行时也能找到。
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import common
import route_spec as S


def build_workbook(state, notes=None):
    from openpyxl import Workbook
    from openpyxl.styles import Alignment, Font, PatternFill, Border, Side
    from openpyxl.utils import get_column_letter
    from openpyxl.worksheet.datavalidation import DataValidation

    notes = notes or {}
    wb = Workbook()
    head_fill = PatternFill('solid', fgColor='1F4E79')
    thin = Side(style='thin', color='BFBFBF')
    border = Border(left=thin, right=thin, top=thin, bottom=thin)
    wrap = Alignment(vertical='top', wrap_text=True)

    def style_header(ws, widths):
        for col, (name, w) in enumerate(zip(widths[0], widths[1]), start=1):
            c = ws.cell(row=1, column=col, value=name)
            c.font = Font(bold=True, color='FFFFFF')
            c.fill = head_fill
            c.alignment = Alignment(horizontal='center', vertical='center')
            c.border = border
            ws.column_dimensions[get_column_letter(col)].width = w
        ws.freeze_panes = 'A2'
        ws.auto_filter.ref = 'A1:%s%d' % (get_column_letter(len(widths[0])), ws.max_row)

    # ---- 1. 路线基础分 ----
    ws = wb.active
    ws.title = '路线基础分'
    header = ['路线类型', '名称', '基础分', '什么时候会修正', '备注']
    for i, row in enumerate([header] + [
            [name, label, state['routes'].get(name), doc, notes.get(('base', name), '')]
            for name, label, doc in S.ROUTE_TYPES] + [
            [S.DEFAULT_KEY, S.DEFAULT_LABEL, state['routes'].get(S.DEFAULT_KEY), S.DEFAULT_DOC,
             notes.get(('base', S.DEFAULT_KEY), '')]],
            start=1):
        for col, v in enumerate(row, start=1):
            c = ws.cell(row=i, column=col, value=v)
            c.border = border
            if i > 1 and col == 3:
                c.alignment = Alignment(horizontal='center')
            elif col == 4:
                c.alignment = wrap
    style_header(ws, (header, [20, 18, 10, 62, 30]))

    # ---- 2. 路线加权参数 ----
    ws2 = wb.create_sheet('路线加权')
    header2 = ['分组', '参数', '数值', '作用', '备注']
    rows2 = []
    for group, key, doc, _kind in S.PARAMS:
        rows2.append([group, key, state['scalars'].get(key), doc,
                      notes.get(('params', key), '')])
    for i, row in enumerate([header2] + rows2, start=1):
        for col, v in enumerate(row, start=1):
            c = ws2.cell(row=i, column=col, value=v)
            c.border = border
            if i > 1 and col == 3:
                c.alignment = Alignment(horizontal='center')
            elif col == 4:
                c.alignment = wrap
    style_header(ws2, (header2, [18, 24, 10, 56, 30]))

    # ---- 3. 开关 ----
    ws3 = wb.create_sheet('开关')
    header3 = ['开关', '值', '作用', '备注']
    rows3 = [[key, bool(state['scalars'].get(key)), doc, notes.get(('switch', key), '')]
             for key, doc in S.SWITCHES]
    for i, row in enumerate([header3] + rows3, start=1):
        for col, v in enumerate(row, start=1):
            c = ws3.cell(row=i, column=col, value=v)
            c.border = border
            if i > 1 and col == 2:
                c.alignment = Alignment(horizontal='center')
    style_header(ws3, (header3, [18, 10, 60, 30]))
    dv = DataValidation(type='list', formula1='"TRUE,FALSE"', allow_blank=False,
                        showDropDown=False)
    dv.error = '填 TRUE 或 FALSE'
    dv.errorTitle = '开关'
    ws3.add_data_validation(dv)
    dv.add('B2:B%d' % (len(rows3) + 1))

    # ---- 4. 说明 ----
    ws4 = wb.create_sheet('说明')
    lines = [
        ('路线评分表（从 40_config.lua 导出）', ''),
        ('', ''),
        ('怎么用', '改「路线基础分」或「路线加权」里的数值 → 保存 → 双击 bot\\tools\\导入路线评分.cmd。'),
        ('', '导入脚本只改 40_config.lua 里对应字段的数字，注释和格式都不动，改完自动重建 dist。'),
        ('', '想撤销就重新导出一次（导出会覆盖本文件），或者用导入预览里看到的方向改回去。'),
        ('', ''),
        ('评分公式', '最终分 = 基础分 + 下面这些修正，分数最高的那张卡会被点。'),
        ('', ''),
        ('RISKY_BATTLE', '满血（均血≥risky_full_hp 且 最低血≥risky_full_min_hp）→ +risky_full_bonus'),
        ('', '中等血量（均血≥risky_mid_hp 且 最低血≥risky_mid_min_hp）→ +risky_mid_bonus'),
        ('', '否则 → -risky_low_penalty'),
        ('', 'Boss 窗口内且均血 < risky_boss_hp → -risky_boss_penalty'),
        ('', '首 Boss 前 且（区域≥risk_early_avoid_area 或 前期失败率≥risk_early_fail_rate）'),
        ('', '        且 队伍不算强（均血<risk_early_hp 或 最低血<risk_early_min_hp 或 没有复活/精英增幅/欧米伽之门）'),
        ('', '        → -risk_early_penalty'),
        ('', '有复活类遗物 → +risky_revive_bonus；有欧米伽之门/黄金像 → +risky_synergy_bonus；'),
        ('', '有精英增幅 → +risky_elite_bonus'),
        ('', ''),
        ('REST', '均血<rest_low_hp → +rest_low_bonus；高难区且 rest_low_hp≤均血<rest_mid_hp → +rest_mid_bonus；'),
        ('', '均血≥rest_high_hp → -rest_high_penalty；Boss 前且均血<rest_boss_hp → +rest_boss_bonus'),
        ('', ''),
        ('BATTLE', '均血 ≥ battle_safe_hp → +battle_safe_bonus'),
        ('EVENT', '均血 < event_low_hp → -event_low_penalty'),
        ('HELP', '区域≥help_hard_area 且 help_hard_only=TRUE 时 +help_bonus'),
        ('', ''),
        ('注意', 'Boss 判定那 4 个参数（boss_*）同时影响遗物评分里的「Boss 前」加成，改之前想一下。'),
        ('', 'help_on=FALSE 时，高难区仍可能把外援当候选（现有代码行为）；要彻底关掉请同时关 help_hard_only。'),
        ('', '开关关掉某类路线后，那一类不再被主动点，会交回 rules.txt 走游戏默认项。'),
        ('', ''),
        ('重新导出', 'python bot/tools/scoring/route_export.py'),
    ]
    for i, (a, b) in enumerate(lines, start=1):
        ws4.cell(row=i, column=1, value=a).font = Font(bold=(i == 1 or a != ''))
        ws4.cell(row=i, column=2, value=b)
    ws4.column_dimensions['A'].width = 16
    ws4.column_dimensions['B'].width = 110
    return wb


def _read_notes(path):
    """导出会覆盖工作簿，先把用户写的「备注」按 (页, 键) 读出来保留。"""
    if not os.path.exists(path):
        return {}
    try:
        from openpyxl import load_workbook
        wb = load_workbook(path, data_only=True)
    except Exception:
        return {}

    specs = [('路线基础分', 0, 'base'), ('路线加权', 1, 'params'), ('开关', 0, 'switch')]
    notes = {}
    for sheet_name, key_col, prefix in specs:
        if sheet_name not in wb.sheetnames:
            continue
        ws = wb[sheet_name]
        header = [c.value for c in ws[1]]
        if '备注' not in header:
            continue
        note_col = header.index('备注') + 1
        for r in range(2, ws.max_row + 1):
            key = ws.cell(r, key_col + 1).value
            note = ws.cell(r, note_col).value
            if key and note:
                notes[(prefix, str(key).strip())] = str(note).strip()
    return notes


def main():
    ap = argparse.ArgumentParser(description='导出路线评分表')
    ap.add_argument('--out', default=S.XLSX)
    ap.add_argument('--ask', action='store_true', help='覆盖已有 Excel 前先确认（启动器用）')
    args = ap.parse_args()

    text = S.read_text()
    state = S.parse_lua(text)
    if state['missing']:
        print('!! 40_config.lua 里找不到这些字段：' + '、'.join(state['missing']))
        return 2

    if args.ask and os.path.exists(args.out):
        print('目标已存在：' + common.rel(args.out))
        print('重新导出会用 40_config.lua 的当前值覆盖整张表，')
        print('你在 Excel 里改过但还没导入的内容会丢。')
        if not common.ask('继续导出？[y/N] '):
            print('已取消，没有覆盖。')
            return 0

    out_dir = os.path.dirname(args.out)
    if out_dir and not os.path.isdir(out_dir):
        os.makedirs(out_dir)
    wb = build_workbook(state, _read_notes(args.out))
    wb.save(args.out)
    print('已导出 %s' % common.rel(args.out))
    print('  路线类型 %d 个 + 默认分，加权参数 %d 个，开关 %d 个'
          % (len(S.ROUTE_TYPES), len(S.PARAMS), len(S.SWITCHES)))
    return 0


if __name__ == '__main__':
    sys.exit(main())
