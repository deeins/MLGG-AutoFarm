"""Build a relic table (name / description / auto-tag / occurrence) for manual rating.

Sources:
  bot/dist/actions.log        -> relic names actually seen, with occurrence counts
  .tmp/samples/t_*.txt        -> captured relic screens (HeadText + Detail/DetailText)
  bot/logs/**                 -> older captures (if any)

Output: bot/data/relics.xlsx
"""
import glob
import json
import os
import re
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
LOG = os.path.join(ROOT, 'bot', 'dist', 'actions.log')
SAMPLES = glob.glob(os.path.join(ROOT, '.tmp', 'samples_utf8', 't_*.txt')) + \
          glob.glob(os.path.join(ROOT, 'bot', 'logs', '**', 'current_texts*.txt'), recursive=True)

TAG_RE = re.compile(r'<[^>]*>')

CARD_HEAD = re.compile(r'Relics/Container/RelicCard ?(\(\d\))?/Container/HeadText$')
CARD_DETAIL = re.compile(r'Relics/Container/RelicCard ?(\(\d\))?/Container/Detail/DetailText$')


def strip_tags(s):
    s = TAG_RE.sub('', s)
    s = re.sub(r'<[^>]*$', '', s)   # 引擎在 60 字处截断，可能留下残缺标签
    return s.strip()


def collect_cards():
    """name -> description, from captured texts."""
    cards = {}
    for path in SAMPLES:
        heads, details = {}, {}
        try:
            with open(path, encoding='utf-8', errors='replace') as fh:
                for line in fh:
                    line = line.rstrip('\n')
                    idx = line.rfind(' | ')
                    if idx < 0:
                        continue
                    text, node = line[:idx], line[idx + 3:]
                    if CARD_HEAD.search(node):
                        heads[node[:-len('/HeadText')]] = strip_tags(text)
                    elif CARD_DETAIL.search(node):
                        details[node[:-len('/Detail/DetailText')]] = strip_tags(text)
        except OSError:
            continue
        for key, name in heads.items():
            desc = details.get(key, '')
            if name and (name not in cards or len(desc) > len(cards[name])):
                cards[name] = desc
    return cards


def collect_names():
    """name -> times clicked as a relic pick."""
    counts = {}
    if not os.path.exists(LOG):
        return counts
    with open(LOG, encoding='utf-8', errors='replace') as fh:
        for line in fh:
            if 'rule=relic_pick' not in line:
                continue
            m = re.search(r'click="([^"]*)"', line)
            if not m:
                continue
            name = m.group(1).strip()
            if name:
                counts[name] = counts.get(name, 0) + 1
    return counts


# keep in sync with RELIC_RULES in bot/scripts/logic.lua
AUTO_RULES = [
    ('revive', ['复活', '苏生', '复生', '再生', '再起', '不屈']),
    ('growth', ['成长', '每场战斗', '每次战斗', '战斗后', '累积', '层数']),
    ('defense', ['最大HP', '护盾', '减伤', '受到伤害', '防御', '恢复', '回复', '治疗']),
    ('offense', ['攻击力', '暴击', '伤害', '增幅', '技能', 'AP']),
    ('economy', ['龙宫矿', '报酬', '掉落', '金币']),
]


def auto_tag(name, desc):
    text = (name or '') + ' ' + (desc or '')
    hits = []
    for tag, kws in AUTO_RULES:
        for kw in kws:
            if kw in text:
                hits.append(tag)
                break
    return ','.join(hits)


MECH_RULES = [
    ("全局成长", ["探索中", "可叠加", "每场战斗", "累积", "技能等级提升"]),
    ("休息协同", ["休息时"]),
    ("获得永久", ["获得时", "最大HP+"]),
    ("开场增益", ["战斗开始时", "第1回合", "第2回合", "第3回合", "首领战"]),
    ("战斗中", ["战斗中", "主动技能", "首次攻击", "受到伤害"]),
    ("PP消耗", ["消耗PP"]),
    ("敌方削弱", ["敌方全体"]),
]


def mech_tag(desc):
    hits = []
    for tag, kws in MECH_RULES:
        for kw in kws:
            if kw in (desc or ''):
                hits.append(tag)
                break
    return ','.join(hits)


def main():
    cards = collect_cards()
    names = collect_names()
    all_names = sorted(set(cards) | set(names))

    rows = []
    for name in all_names:
        desc = cards.get(name, '')
        rows.append({
            'name': name,
            'desc': desc,
            'auto': auto_tag(name, desc),
            'mech': mech_tag(desc),
            'seen': names.get(name, 0),
        })
    # 有描述的排前面（方便先评），其次按出现次数
    rows.sort(key=lambda r: (0 if r['desc'] else 1, -r['seen'], r['name']))

    out_dir = os.path.join(ROOT, 'bot', 'data')
    os.makedirs(out_dir, exist_ok=True)

    with open(os.path.join(out_dir, 'relics.json'), 'w', encoding='utf-8') as fh:
        json.dump(rows, fh, ensure_ascii=False, indent=2)

    print(f'names={len(all_names)} with_desc={sum(1 for r in rows if r["desc"])}')

    from openpyxl import Workbook
    from openpyxl.styles import Alignment, Font, PatternFill, Border, Side
    from openpyxl.utils import get_column_letter
    from openpyxl.worksheet.datavalidation import DataValidation

    wb = Workbook()
    ws = wb.active
    ws.title = '遗物评级'

    headers = ['名称', '描述（游戏内原文，未超 60 字）', '机制标签', '自动分类', '被选中次数', '评级', '备注']
    widths = [18, 72, 22, 16, 12, 10, 28]
    head_fill = PatternFill('solid', fgColor='1F4E79')
    thin = Side(style='thin', color='BFBFBF')
    border = Border(left=thin, right=thin, top=thin, bottom=thin)

    for col, (h, w) in enumerate(zip(headers, widths), start=1):
        c = ws.cell(row=1, column=col, value=h)
        c.font = Font(bold=True, color='FFFFFF')
        c.fill = head_fill
        c.alignment = Alignment(horizontal='center', vertical='center')
        c.border = border
        ws.column_dimensions[get_column_letter(col)].width = w

    for i, row in enumerate(rows, start=2):
        values = [row['name'], row['desc'], row['mech'], row['auto'], row['seen'], '', '']
        for col, v in enumerate(values, start=1):
            c = ws.cell(row=i, column=col, value=v)
            c.border = border
            c.alignment = Alignment(vertical='top', wrap_text=(col in (2, 3)))

    last = len(rows) + 1
    ws.freeze_panes = 'A2'
    ws.auto_filter.ref = f'A1:G{last}'

    dv = DataValidation(type='list', formula1='"S,A,B,C,D,E,F"', allow_blank=True,
                        showDropDown=False)
    dv.error = '填 S/A/B/C/D/E/F'
    dv.errorTitle = '评级'
    ws.add_data_validation(dv)
    dv.add(f'F2:F{last}')

    # ---- 说明页 ----
    help_ws = wb.create_sheet('评级说明')
    lines = [
        ('遗物评级表', ''),
        ('', ''),
        ('怎么用', '在「遗物评级」页的「评级」列填 S/A/B/C/D/E/F，可以留空表示没判断；'),
        ('', '「备注」写特殊条件，比如「只在前期」「队伍残血才选」「和X一起才强」。'),
        ('', '填完跑 python research/relics/apply_ratings.py --write，会转成 logic.lua 里的 RELIC_TABLE。'),
        ('', ''),
        ('评级 → 权重', 'S=120 复活/保命/质变，A=80 稳定强收益，B=50 正常收益，C=25 收益偏弱，'),
        ('', 'D=10 用处不大，E=5 纯负面/无效果/依赖休息，F=0 绝对不选'),
        ('', ''),
        ('自动分类说明', 'revive 复活/苏生/再生/不屈；growth 成长/每场战斗；'),
        ('', 'defense 最大HP/护盾/减伤/恢复；offense 攻击/暴击/伤害/增幅；'),
        ('', 'economy 龙宫矿/报酬。自动分类只是关键词命中，可能有误判（比如「再生之光照耀」会被算成 revive）。'),
        ('', ''),
        ('描述为什么是空的', '描述来自游戏里遗物三选一界面的卡片文本，只在真的遇到过时才有。'),
        ('', '新 DLL 每次进界面都会自动抓 dist/capture_*.txt，跑几局后重跑本脚本就能补全。'),
        ('', ''),
        ('重建方法', 'python research/relics/build_table.py'),
    ]
    for i, (a, b) in enumerate(lines, start=1):
        help_ws.cell(row=i, column=1, value=a).font = Font(bold=(i == 1 or a != ''))
        help_ws.cell(row=i, column=2, value=b)
    help_ws.column_dimensions['A'].width = 16
    help_ws.column_dimensions['B'].width = 100

    out = os.path.join(out_dir, 'relics.xlsx')
    wb.save(out)
    print('saved', os.path.relpath(out, ROOT))


if __name__ == '__main__':
    sys.exit(main())
