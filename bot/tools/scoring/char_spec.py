"""角色评分表的结构定义：characters.xlsx <-> maze/45_helper_meta.lua 的 HELPER_META / HELPER_SCORE_CFG。

- 「角色评分」页：每个角色一行（评级、评分、定位权重、特殊加成）
- 「评分规则」页：四张全局换算表（主定位 / 稀有度 / 评级 / 属性）
- 「说明」页：怎么用 + 评分公式
"""

import common

XLSX = common.XLSX_CHARS
LUA_OUT = common.LUA_HELPER_META

SHEET_CHARS = '角色评分'
SHEET_RULES = '评分规则'
SHEET_HELP = '说明'

ROLES = ['dps', 'tank', 'support', 'control']
ROLE_CN = {'dps': '输出', 'tank': '坦克', 'support': '辅助', 'control': '控制'}

TIERS = ['EX', 'SS', 'S+', 'S', 'A', 'B', 'C', 'D', '—']

# 四张全局表：分组 → [(键, 默认值, 说明)]
RULE_GROUPS = [
    ('主定位', [
        ('dps', 50, '输出'),
        ('tank', 30, '坦克'),
        ('support', 20, '辅助'),
        ('control', 25, '控制'),
        ('unknown', 20, '没识别出定位时的兜底'),
    ]),
    ('稀有度', [
        ('R', 5, ''),
        ('R+', 8, ''),
        ('SR', 12, ''),
        ('SR+', 15, ''),
        ('SSR', 30, ''),
        ('SSR+', 35, ''),
        ('UR', 40, ''),
        ('UR+', 45, ''),
        ('LR', 50, 'LR+1~5 与 LR 同档'),
        ('unknown', 20, '稀有度读不到时'),
    ]),
    ('评级', [
        ('EX', 50, 'GameKee LR 榜'),
        ('SS', 50, ''),
        ('S+', 45, ''),
        ('S', 40, ''),
        ('A', 30, ''),
        ('B', 15, ''),
        ('C', 5, ''),
        ('D', 0, ''),
        ('—', 0, '未评级（版本里一律当弱，给 0）'),
    ]),
    ('属性', [
        ('Cute', 0, '可爱'),
        ('Smart', 0, '聪慧'),
        ('Shy', 0, '害羞'),
        ('Aggressive', 0, '勇猛'),
        ('Comical', 0, '逗趣'),
        ('Clever', 0, '机敏'),
    ]),
]

# Excel 里「角色评分」页的列（顺序即列顺序）
HEADER = ['角色ID', '称号', '名字', '别名', '主定位',
          '输出权重', '坦克权重', '辅助权重', '控制权重',
          '评级', '评分', '特殊加成', '备注', '启用']
WIDTHS = [10, 26, 14, 18, 10, 10, 10, 10, 10, 8, 8, 10, 40, 8]

COL_MID, COL_TITLE, COL_NAME, COL_ALIAS, COL_ROLE = 0, 1, 2, 3, 4
COL_WEIGHTS = 5          # 5..8 依次是 dps/tank/support/control
COL_TIER, COL_RATING, COL_SPECIAL, COL_NOTES, COL_ENABLED = 9, 10, 11, 12, 13

RULE_GROUP_ORDER = [g[0] for g in RULE_GROUPS]
RULE_KEYS = [(g, k) for g, items in RULE_GROUPS for k, _d, _doc in items]
RULE_DEFAULTS = {(g, k): d for g, items in RULE_GROUPS for k, d, _doc in items}
RULE_DOC = {(g, k): doc for g, items in RULE_GROUPS for k, _d, doc in items}

# 读表时按表头名定位列（用户可能在 Excel 里插列，比如「总分」）。
COL_NAME_MAP = {
    'mid': '角色ID', 'title': '称号', 'name': '名字', 'alias': '别名',
    'role': '主定位', 'tier': '评级', 'rating': '评分', 'special': '特殊加成',
    'notes': '备注', 'enabled': '启用',
}
WEIGHT_TITLE = {
    'dps': '输出权重', 'tank': '坦克权重',
    'support': '辅助权重', 'control': '控制权重',
}


def cfg_from_rules(rules):
    """把 {(分组, 键): 值} 变成 Lua 用的四张表。"""
    out = {'role': {}, 'rarity': {}, 'tier': {}, 'attr': {}}
    name_map = {'主定位': 'role', '稀有度': 'rarity', '评级': 'tier', '属性': 'attr'}
    for (group, key), value in rules.items():
        out[name_map[group]][key] = value
    return out


def tier_default_rating(tier, tier_score):
    return tier_score.get(tier, 20)


def lua_cfg_block(cfg):
    """HELPER_SCORE_CFG 的 Lua 文本。"""
    names = [('role', '主定位'), ('rarity', '稀有度'), ('tier', '评级'), ('attr', '属性')]
    lines = ['-- 评分规则（characters.xlsx 的「评分规则」页）', 'HELPER_SCORE_CFG = {']
    for field, cn in names:
        table = cfg.get(field) or {}
        parts = []
        for key, value in table.items():
            parts.append('%s = %s' % (common.lua_key(key), _num(value)))
        lines.append('    %s = { %s },   -- %s' % (field, ', '.join(parts), cn))
    lines.append('}')
    return '\n'.join(lines)


def _num(value):
    f = float(value)
    if abs(f - round(f)) < 1e-9:
        return str(int(round(f)))
    return '%g' % f
