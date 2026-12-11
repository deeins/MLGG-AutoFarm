"""路线评分表的结构定义：Excel 的每一行 <-> bot/scripts/maze/40_config.lua 里 MAZE 的一个字段。

导出（route_export.py）和导入（route_apply.py）都从这里取字段清单，
所以加新参数只要在这里加一行，Excel 和导入逻辑都会自动带上。
"""

import re

import common

ROOT = common.ROOT
CONFIG_LUA = common.LUA_CONFIG
XLSX = common.XLSX_ROUTES

# 路线类型 → (显示名, 什么时候会被修正)。顺序就是 Excel 里的行顺序。
ROUTE_TYPES = [
    ('BATTLE', '普通战斗', '均血 ≥ battle_safe_hp 时加 battle_safe_bonus'),
    ('RISKY_BATTLE', '风险战斗', '按血量三档加减；Boss 前 / 高难前期 / 遗物协同另有修正'),
    ('BOSS_BATTLE', 'Boss 战', '结束后给「增援」；本身没有额外修正'),
    ('REST', '休息', '低血、高难中等血量、Boss 前加成；血满则扣分'),
    ('EVENT', '事件', '低于 event_low_hp 时扣分'),
    ('SHOP', '迷宫内商店', '能买遗物；本身没有额外修正'),
    ('HELP', '外援', '高难区域命中才加 help_bonus（见「路线加权」里的说明）'),
]

DEFAULT_KEY = 'route_default_score'
DEFAULT_LABEL = '（未知/其它类型）'
DEFAULT_DOC = '不在上表里的路线类型用这个分'

# (分组, 键, 作用, 类型) —— 类型：int / float
PARAMS = [
    ('RISKY 风险战', 'risky_full_hp', '满血判定：均血 ≥ 此值', 'int'),
    ('RISKY 风险战', 'risky_full_min_hp', '满血判定：最低血 ≥ 此值', 'int'),
    ('RISKY 风险战', 'risky_mid_hp', '中等血量：均血 ≥ 此值', 'int'),
    ('RISKY 风险战', 'risky_mid_min_hp', '中等血量：最低血 ≥ 此值', 'int'),
    ('RISKY 风险战', 'risky_full_bonus', '满血时的加成', 'int'),
    ('RISKY 风险战', 'risky_mid_bonus', '中等血量时的加成', 'int'),
    ('RISKY 风险战', 'risky_low_penalty', '残血时的扣分', 'int'),
    ('RISKY 风险战', 'risky_boss_hp', 'Boss 前：均血 < 此值就扣分', 'int'),
    ('RISKY 风险战', 'risky_boss_penalty', 'Boss 前的扣分', 'int'),
    ('RISKY 风险战', 'risky_revive_bonus', '已持有复活类遗物时的加成', 'int'),
    ('RISKY 风险战', 'risky_synergy_bonus', '持有欧米伽之门/黄金像时的加成', 'int'),
    ('RISKY 风险战', 'risky_elite_bonus', '持有精英增幅时的加成', 'int'),

    ('RISK_EARLY 避战', 'risk_early_avoid_area', '区域 ≥ 此值算高难', 'int'),
    ('RISK_EARLY 避战', 'risk_early_min_runs', '至少打过几局才开始看胜率', 'int'),
    ('RISK_EARLY 避战', 'risk_early_fail_rate', '前期失败率 ≥ 此值算低胜率（0~1）', 'float'),
    ('RISK_EARLY 避战', 'risk_early_hp', '前期均血 ≥ 此值才算「够强」', 'int'),
    ('RISK_EARLY 避战', 'risk_early_min_hp', '前期最低血 ≥ 此值才算「够强」', 'int'),
    ('RISK_EARLY 避战', 'risk_early_penalty', '首 Boss 前避战的扣分', 'int'),

    ('REST 休息', 'rest_low_hp', '均血 < 此值 → 低血加成', 'int'),
    ('REST 休息', 'rest_mid_hp', '高难区：均血 < 此值（且 ≥ 低血线）→ 中等加成', 'int'),
    ('REST 休息', 'rest_high_hp', '均血 ≥ 此值 → 扣分（血满不用休息）', 'int'),
    ('REST 休息', 'rest_low_bonus', '低血加成', 'int'),
    ('REST 休息', 'rest_mid_bonus', '高难中等血量加成', 'int'),
    ('REST 休息', 'rest_high_penalty', '血满时的扣分', 'int'),
    ('REST 休息', 'rest_boss_hp', 'Boss 前：均血 < 此值 → 加成', 'int'),
    ('REST 休息', 'rest_boss_bonus', 'Boss 前的加成', 'int'),

    ('BATTLE 战斗', 'battle_safe_hp', '均血 ≥ 此值算「安全」', 'int'),
    ('BATTLE 战斗', 'battle_safe_bonus', '安全时的加成', 'int'),

    ('EVENT 事件', 'event_low_hp', '均血 < 此值 → 扣分', 'int'),
    ('EVENT 事件', 'event_low_penalty', '低血时的扣分', 'int'),

    ('HELP 外援', 'help_bonus', 'help_hard_only=TRUE 且高难区时加的分', 'int'),
    ('HELP 外援', 'help_hard_area', '区域 ≥ 此值才算高难', 'int'),

    ('BOSS 判定', 'boss_interval', '每几层一个 Boss（地图层）', 'int'),
    ('BOSS 判定', 'boss_progress_mod', 'Boss 在进度分子上的取模基数', 'int'),
    ('BOSS 判定', 'boss_map_offset', '进度分子与地图层的差值', 'int'),
    ('BOSS 判定', 'boss_window_start', '从第几格起算「Boss 窗口」', 'int'),
]

# 开关：Excel 里填 TRUE / FALSE
SWITCHES = [
    ('route_on', '路线决策总开关（关掉就完全交回 rules.txt）'),
    ('event_on', '事件格：关掉时 EVENT 永远不进候选'),
    ('help_on', '外援格：关掉时 HELP 不进候选（高难区见下方说明）'),
    ('help_hard_only', '外援加成只在高难区生效（关掉会让 help_bonus 完全失效）'),
    ('shop_on', '商店格：关掉时 SHOP 永远不进候选'),
]

ALL_KEYS = [k for _g, k, _d, _t in PARAMS]
KIND = dict((k, t) for _g, k, _d, t in PARAMS)
GROUP = dict((k, g) for g, k, _d, _t in PARAMS)
DOC = dict((k, d) for _g, k, d, _t in PARAMS)

TRUE_WORDS = {'true', '1', 'yes', 'y', '是', '开', 'on'}
FALSE_WORDS = {'false', '0', 'no', 'n', '否', '关', 'off'}

SWITCHES_KEYS = set(k for k, _d in SWITCHES)

# ---- 数值范围（UI 输入限制 + 导入校验） ----
# 口径：路线分在 0~100 量级；加成/扣分允许 -100~100；血量阈值 0~100；比率 0~1。
BASE_RANGE = (0, 100)
BONUS_RANGE = (-100, 100)


def param_range(key):
    """按参数语义给出合理区间。"""
    if key == 'risk_early_fail_rate':
        return (0.0, 1.0)
    if key.endswith('_area'):
        return (1, 999)
    if key.endswith('_min_runs'):
        return (0, 999)
    if key.endswith('_hp'):
        return (0, 100)
    if key.startswith('boss_'):
        return (0, 100)
    return BONUS_RANGE


def read_text(path=None):
    return common.read_text(path or CONFIG_LUA)


def write_text(text, path=None):
    common.write_text(text, path or CONFIG_LUA)


def _num_pat(key):
    return re.compile(r'(?m)^([ \t]*)' + re.escape(key)
                      + r'([ \t]*=[ \t]*)(-?\d+(?:\.\d+)?)([ \t]*,)')


def parse_lua(text):
    """返回 {'scalars': {key: value}, 'routes': {KIND: score}, 'missing': [...]}。"""
    scalars, missing = {}, []
    for key in ALL_KEYS:
        m = _num_pat(key).search(text)
        if not m:
            missing.append(key)
            continue
        raw = float(m.group(3))
        scalars[key] = raw if KIND[key] == 'float' else int(raw)
    for key, _doc in SWITCHES:
        m = re.search(r'(?m)^([ \t]*)' + re.escape(key) + r'([ \t]*=[ \t]*)(true|false)([ \t]*,)', text)
        if m:
            scalars[key] = (m.group(3) == 'true')
        else:
            missing.append(key)

    routes = {}
    m = re.search(r'(?m)^([ \t]*route_score[ \t]*=[ \t]*\{)([^}]*)(\})', text)
    if m:
        for name, val in re.findall(r'([A-Z_]+)[ \t]*=[ \t]*(-?\d+)', m.group(2)):
            routes[name] = int(val)
    for name, _label, _doc in ROUTE_TYPES:
        if name not in routes:
            missing.append('route_score.' + name)
    m = _num_pat(DEFAULT_KEY).search(text)
    if m:
        routes[DEFAULT_KEY] = int(float(m.group(3)))
    else:
        missing.append(DEFAULT_KEY)
    return {'scalars': scalars, 'routes': routes, 'missing': missing}


def format_value(key, value):
    if key in SWITCHES_KEYS:
        return 'true' if value else 'false'
    if KIND.get(key) == 'float':
        return ('%g' % float(value))
    return str(int(round(float(value))))


def set_scalar(text, key, value):
    """把 text 里 key 的数值改成 value，返回 (新文本, 是否找到)。"""
    pat = _num_pat(key)
    if not pat.search(text):
        return text, False
    new = pat.sub(lambda m: m.group(1) + key + m.group(2)
                  + format_value(key, value) + m.group(4), text, count=1)
    return new, True


def set_switch(text, key, value):
    pat = re.compile(r'(?m)^([ \t]*)' + re.escape(key)
                     + r'([ \t]*=[ \t]*)(true|false)([ \t]*,)')
    if not pat.search(text):
        return text, False
    new = pat.sub(lambda m: m.group(1) + key + m.group(2)
                  + ('true' if value else 'false') + m.group(4), text, count=1)
    return new, True


def set_route_score(text, kind, value):
    m = re.search(r'(?m)^([ \t]*route_score[ \t]*=[ \t]*\{)([^}]*)(\})', text)
    if not m:
        return text, False
    body = m.group(2)
    pat = re.compile(r'([A-Z_]+)([ \t]*=[ \t]*)(-?\d+)')
    found = [False]

    def repl(mm):
        if mm.group(1) != kind:
            return mm.group(0)
        found[0] = True
        return kind + mm.group(2) + str(int(value))

    body2 = pat.sub(repl, body)
    if not found[0]:
        return text, False
    return text[:m.start(2)] + body2 + text[m.end(2):], True
