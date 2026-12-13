-- ============================================================
-- 五、迷宫决策循环
--   引擎每次扫描都会驱动本文件的 run()（协程，内部可 wait），
--   所以「路线选哪条 / 遗物选哪张 / 事件选哪个」全部写在这里，
--   改完存盘即生效，不需要重编译插件。规则（rules.txt）继续负责
--   战斗跳过、结算、商店这些固定流程。
--
--   决策时读到的界面数据：
--     队伍血量   CharacterIconContainer/Hp/Text (TMP)  → "95%"
--     队伍 EX    CharacterIconContainer/Ex/Text (TMP)  → "100%"
--     迷宫深度   ProgressPercent/ProgressText          → "<size=50>9</size>/15"
--     遗物候选   Relics/Container/RelicCard (n)/Container/HeadText + Detail/DetailText
--     已持有遗物 ScrollView Variant Relic/Content/<n>（只有图标和 ×N）
-- ============================================================

-- ===== 调参入口 =====
-- 决策阈值统一在 MAZE 的“决策阈值”段；路线基础分在 route_score；遗物分在 RELIC_TABLE。
-- 逻辑里尽量不要再写裸数字，新增阈值先加到 MAZE，再引用。
local MAZE = {
    -- 抓界面：默认关闭（全界面 capture 会反复扫 UI + 写文件，战斗时明显卡）
    capture = false,
    -- 详细日志：默认关闭；需要排查时改 true（只写 BepInEx，不写 maze.log）
    verbose = false,
    capture_max = 120,
    capture_skip = { ["-"] = true, [""] = true },

    -- 决策开关。关掉就完全不干预，交回 rules.txt（旧行为）
    relic_on = true,
    route_on = true,

    -- 事件格子还没做事件选项处理（ItemSelection/HelpDecision），
    -- 先不主动进 EVENT，免得卡住；等事件逻辑写完再开
    event_on = false,
    -- 外援（HELP）：地图 HELP 格和 BOSS 后的支援是同一套界面，
    -- 都能借到自己的其他角色/社团成员，所以 HELP 仍然值得走。
    help_on = true,
    -- 开始迷宫前预取社团成员角色（已加入社团时进成员列表，调用社团预评分快照）
    club_prefetch = true,
    -- HELP 路线在高难的额外权重（基础 40 + 45 = 85 > BATTLE 65）
    help_bonus = 45,
    -- 支援界面：默认不自动点「离开」，先停在界面做决策
    helper_auto_leave = true,
    -- 类型/属性槽优先级（屏幕从左到右：物理/EN/敏捷）
    helper_type_priority = { "Physical", "EN", "Agility" },
    helper_try_all_types = true,
    -- 迷宫内商店：卖遗物，高难局必须买（用户实测：买遗物 + 打 Boss 增援才能过 110）
    shop_on = true,
    -- 只买分数不低于这个值的遗物
    shop_min_score = 70,
    -- 最多花掉当前矿的这一比例：商店只买「必要」的，
    -- 大头留给结算后的调装商店升永久等级（用户要求）
    shop_spend_ratio = 0.6,
    -- 每次进店最多买几件
    shop_max_buys = 2,
    -- 队伍均血低于这个值，回复/减伤类才算「必要」
    shop_need_hp = 80,
    -- 高难区域（>=100）时，血量低于这个值就买回复类（实测 生命核心 是通关关键）
    shop_need_hp_hard = 90,
    -- 每局迷宫商店最多花多少矿（剩下的留给结算后的调装升级）
    run_spend_cap = 600,
    -- 高难区域（>= help_hard_area）才考虑进外援节点
    help_hard_only = true,
    help_hard_area = 100,
    -- 外援判据（最小版）：满员 + 近满血 + 候选明显弱 → 跳过不换
    helper_healthy_hp = 80,      -- 最低血 >= 此值算「近满血」
    helper_min_level = 50,       -- 外援候选最低等级；低于此等级不选（1级R卡等）
    helper_pool_top_n = 4,       -- 属性/类型池：仓库角色取战力最高的前 N 个求和
    helper_club_pool_weight = 10, -- 社团角色无法预知战力：每个社团出现次数折算的池分数
    heal_healthy_hp = 90,        -- 全队最低 HP >= 此值时，回复类遗物降权
    heal_healthy_mult = 0.5,     -- 满血时回复类评分倍率（只保留最大HP等副价值）
    helper_skip_score = 150,     -- 候选分 < 此值算「明显弱」（仅在满员+近满血时跳过）
    helper_replace_margin = 0,   -- 满员+近满血时，候选 core 必须 > 最弱成员 core + 此值才换
    helper_own_fallback = false, -- 支援卡编入失败时是否改用未编队自有角色（卡索引可能错位，默认关）
    helper_same_mid_penalty = 15, -- 同 master 已在队里时每个同名成员的软惩罚（不是硬禁止）
    formation_replace_margin = 0, -- 编队界面：同位置可用角色 priority 必须 > 当前成员 + 此值才替换
    -- 已废弃：风险战现在由 choose_route 按队伍血量动态评分，不再看区域
    risky_hard = false,
    -- 已废弃：协同遗物加成保留在 choose_route 里
    risky_synergy = false,
    -- 每 N 局回迷宫主界面做一次区域校验（0 = 不校验，跟随游戏当前区域）
    -- 实测：选了 110 后游戏仍然在 111 开跑（只能从当前最高区域开始），所以默认关闭
    area_check_every = 1,
    party_max = 5,               -- 队伍总人数上限（含支援位）；达到 5 后不再补空位
    -- 队伍存活人数 <= 此值时直接撤退（路线/准备/MazeTop）
    retreat_on = true,
    retreat_at = 3,
    -- 每次脚本重载后，第一次到出击准备界面时回主界面校验一次区域（用于切回 110 这种整10区域）
    area_check_once = false,
    -- 已通关的关卡可以「跳过战斗」，省时间（未通关的点了无效，所以只点 enabled 的按钮）
    skip_on = true,
    -- 战斗开始后等多久再点 Skip；默认 1.0 秒。
    -- skip_boss=false 时会自动至少等 2.5 秒，给 Boss 血条/关卡信息出现时间。
    skip_initial_delay = 1.0,
    -- BOSS 战也跳过：实测「支援」是在 BOSS 战结束后才出现的，
    -- 等 BOSS 没有意义；未通关的关卡 Skip 按钮 enabled=false，不会误点。
    -- 想恢复“BOSS 不跳过”就改成 false。
    skip_boss = true,

    -- 遗物都没有关键词命中时的保底：点第几张（1=左，2=中，3=右）
    relic_fallback = 3,

    -- 路线类型基础分（越大越想走）。可被队伍状态修正
    -- RISKY_BATTLE=60：风险战给矿多，满血优先；低血/Boss 前由 choose_route 扣分让位
    -- BOSS_BATTLE 结束会给「增援」，所以比普通 BATTLE 更值；SHOP 能买遗物，价值也上调
    route_score = { EVENT = 40, REST = 55, SHOP = 30, BOSS_BATTLE = 66, BATTLE = 50, HELP = 40, RISKY_BATTLE = 60 },
    route_default_score = 40,

    -- ---------- 决策阈值（统一在这里调，别再在逻辑里写裸数字） ----------
    -- 单位：HP 为百分比；depth 是 ProgressText 的分子（不是地图层）
    -- Boss：地图层 5/10/15；进度分子 3/8/13（比地图层少 2）
    boss_interval = 5,
    boss_progress_mod = 3,
    boss_map_offset = 2,
    boss_window_start = 2,       -- 2/3/4 为 Boss 窗口，3 为 Boss 本体
    low_hp = 70,                 -- 低于此血量算「残血」
    heal_floor_hp = 75,          -- 低于此血量时，回复类遗物给保底分
    -- 风险战：满血优先，低血让位给事件/休息
    risky_full_hp = 80,
    risky_full_min_hp = 60,
    risky_mid_hp = 65,
    risky_mid_min_hp = 45,
    risky_full_bonus = 50,
    risky_mid_bonus = 5,
    risky_low_penalty = 80,
    risky_boss_hp = 90,
    risky_boss_penalty = 25,
    risky_revive_bonus = 30,
    risky_synergy_bonus = 25,
    risky_elite_bonus = 20,
    -- 高难/低胜率：第一场 Boss 前避战发育
    risk_early_avoid_area = 100,   -- 区域 >= 此值时算高难
    risk_early_min_runs = 2,       -- 至少打过几局才看胜率
    risk_early_fail_rate = 0.5,    -- 前期失败率 >= 此值算「低胜率」
    risk_early_hp = 90,            -- 前期血量 >= 此值才算「够强」
    risk_early_min_hp = 75,
    risk_early_penalty = 65,       -- 低胜率前期的风险战扣分
    -- 其他路线
    rest_low_hp = 65,
    rest_mid_hp = 80,
    rest_high_hp = 90,
    rest_low_bonus = 45,
    rest_mid_bonus = 25,
    rest_high_penalty = 25,
    rest_boss_hp = 95,
    rest_boss_bonus = 25,
    battle_safe_hp = 70,
    battle_safe_bonus = 15,
    event_low_hp = 45,
    event_low_penalty = 10,
}

-- 离线测试/临时覆盖用：定义全局 MAZE_CFG 即可改上面的开关
if type(MAZE_CFG) == "table" then
    for k, v in pairs(MAZE_CFG) do MAZE[k] = v end
end

VERBOSE = (MAZE.verbose == true)

-- 读写决策开关：maze_cfg("event_on") / maze_cfg("event_on", true)
function maze_cfg(k, v)
    if v == nil then return MAZE[k] end
    MAZE[k] = v
    if k == "verbose" then VERBOSE = (v == true) end
    return v
end

-- 运行时状态（跨界面保存）
local S = {
    spent = 0,          -- 本局迷宫商店总花费（用来控制别把矿花光，留给调装）
    hp = {},            -- 每个角色的 HP%
    ex = {},
    depth = 0,          -- 当前第几格
    max_depth = 0,      -- 这次迷宫总共几格
    relics = {},        -- 自己选过的遗物名
    relic_mids = {},    -- 自己选过的遗物 masterId（名字随版本变，ID 不变）
    last_screen = "",
    relic_picks = {},
    area_runs = {},         -- 每区域总局数（本次会话）
    area_early_fails = {},  -- 每区域「第一场 Boss 前失败」局数
    own_chars = nil,        -- 自己角色快照：masterId -> {name,type,attr,pos,role,rarity,level,power}
    club_chars = nil,       -- 社团支援快照：masterId -> 同上（取最高版本）
    own_ts = 0,
    club_ts = 0,
    club_attempted = false, -- 本次会话是否已真正尝试过社团预取（只取一次）
}
