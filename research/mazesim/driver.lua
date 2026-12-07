-- ============================================================
-- 决策逻辑离线回归：用抓下来的真实路径形状造界面，驱动 run()
-- ============================================================

MAZE_CFG = { capture = false, relic_on = true, route_on = true }

-- 离线回归不测社团预取：避免它在迷宫流程测试里点底部导航/改区域校验。
-- 区域「为预取让行」的行为单独在场景 14 用临时覆盖验证。
club_preflight = function() end
club_prefetch_needed = function() return false end

local BASE_ROUTE = "Root Lifetime Scope/Layout Manager/Foreground Canvas/SafeArea/GameUi/Maze/MazeRouteSelection/Container/"
local BASE_RELIC = "Root Lifetime Scope/Layout Manager/Foreground Canvas/SafeArea/GameUi/Maze/MazeRelicSelection/Container/"
local BASE_EVENT = "Root Lifetime Scope/Layout Manager/Foreground Canvas/SafeArea/GameUi/Maze/MazeEvent/Container/"
local STAT = BASE_RELIC .. "StatusLayout/Layout/"

local fails, passes = 0, 0
local function check(name, cond, extra)
    if cond then
        passes = passes + 1
        print("[PASS] " .. name)
    else
        fails = fails + 1
        print("[FAIL] " .. name .. (extra and ("  <" .. tostring(extra) .. ">") or ""))
    end
end

-- ---------- 数据构造 ----------
local function hp_texts(vals)
    local out = {}
    for i, v in ipairs(vals) do
        local key = (i == 1) and "CharacterIconContainer" or ("CharacterIconContainer (" .. (i - 1) .. ")")
        out[#out + 1] = { text = tostring(v) .. "%", path = STAT .. key .. "/Hp/Text (TMP)" }
        out[#out + 1] = { text = "HP", path = STAT .. key .. "/Hp/Text (TMP) (1)" }
    end
    return out
end

local function depth_text(cur, max, base)
    return { text = "<size=50>" .. cur .. "</size>/" .. max, path = base .. "ProgressPercent/ProgressText" }
end

local function add_all(dst, src)
    for _, v in ipairs(src) do dst[#dst + 1] = v end
end

-- 路线分支卡；返回 text 项和 button 项
local function route_card(texts, items, col, row, kind, enabled)
    -- 真实结构：Top 卡没有 " Variant"，Center/Bottom 有（以前模拟里全都带，掩盖了 bug）
    local suffix = (row == "Top") and "/BackImage" or " Variant/BackImage"
    local path = BASE_ROUTE .. "MapScrollView Variant/Content/" .. col ..
                 "/Container/Layout/" .. row .. "RputeMapCard" .. suffix
    texts[#texts + 1] = { text = "<color=#0096ff>" .. kind .. "</color>", path = path .. "/TextBack/Text (TMP)" }
    items[#items + 1] = { label = kind, path = path, enabled = enabled, x = 260 + col * 340, y = 500 }
end

-- 遗物卡；三张卡的名字/描述
local function relic_card(texts, items, slot, name, detail)
    local suffix = (slot == 1) and "" or (" (" .. (slot - 1) .. ")")
    local base = BASE_RELIC .. "Relics/Container/RelicCard" .. suffix .. "/Container"
    texts[#texts + 1] = { text = name, path = base .. "/HeadText" }
    texts[#texts + 1] = { text = detail, path = base .. "/Detail/DetailText" }
    items[#items + 1] = { label = name, path = base, enabled = true, x = 500 + slot * 200, y = 400 }
end

-- ---------- 驱动 ----------
local co = coroutine.create(run)

local function resume(n)
    for _ = 1, (n or 1) do
        local ok, err = coroutine.resume(co)
        if not ok then
            print("!! 运行时错误: " .. tostring(err))
            fails = fails + 1
            return false
        end
    end
    return true
end

local function has_click(sub)
    for _, c in ipairs(FAKE.clicks) do
        if c:find(sub, 1, true) then return true end
    end
    return false
end

local function reset()
    FAKE.clicks = {}
    FAKE.blocked = false
end

-- ============ 场景 1：路线选择（满血 + 有 EVENT）============
do
    reset()
    maze_cfg("event_on", true)
    local texts, items = {}, {}
    add_all(texts, hp_texts({ 100, 98, 100, 97, 90 }))
    texts[#texts + 1] = depth_text(3, 15, BASE_ROUTE)
    route_card(texts, items, 1, "Top", "BATTLE", true)
    route_card(texts, items, 1, "Center", "REST", true)
    route_card(texts, items, 1, "Bottom", "EVENT", true)
    -- 别的节点：不可点
    route_card(texts, items, 2, "Center", "RISKY_BATTLE", false)
    texts[#texts + 1] = { text = "BATTLE", path = BASE_ROUTE .. "RouteCard/Container/HeadText" }
    items[#items + 1] = { label = "路线选择", path = BASE_ROUTE .. "RouteSelectButton", enabled = true, x = 1477, y = 73 }

    FAKE.screen, FAKE.texts, FAKE.items = "路线选择", texts, items
    resume(6)
    check("满血时选 EVENT", has_click("BottomRputeMapCard"), table.concat(FAKE.clicks, " | "))
    check("确认后点了路线选择", has_click("RouteSelectButton"))
    check("离开后解除规则阻断", FAKE.blocked == false)
    check("界面已切换", FAKE.screen == "战斗中", FAKE.screen)
end

-- ============ 场景 1b：事件处理没开时，不应主动进 EVENT ============
do
    reset()
    maze_cfg("event_on", false)
    local texts, items = {}, {}
    add_all(texts, hp_texts({ 100, 100, 100, 100, 100 }))
    texts[#texts + 1] = depth_text(4, 15, BASE_ROUTE)
    route_card(texts, items, 2, "Top", "EVENT", true)
    route_card(texts, items, 2, "Center", "BATTLE", true)
    route_card(texts, items, 2, "Bottom", "REST", true)
    texts[#texts + 1] = { text = "EVENT", path = BASE_ROUTE .. "RouteCard/Container/HeadText" }
    items[#items + 1] = { label = "路线选择", path = BASE_ROUTE .. "RouteSelectButton", enabled = true, x = 1477, y = 73 }

    FAKE.screen, FAKE.texts, FAKE.items = "路线选择", texts, items
    resume(6)
    check("event_on=false 时避开 EVENT", has_click("CenterRputeMapCard") and not has_click("TopRputeMapCard"),
        table.concat(FAKE.clicks, " | "))
    maze_cfg("event_on", true)
end

-- ============ 场景 2：路线选择（残血，RISKY 应被避开）============
do
    reset()
    local texts, items = {}, {}
    add_all(texts, hp_texts({ 40, 35, 50, 45, 30 }))
    texts[#texts + 1] = depth_text(9, 15, BASE_ROUTE)
    route_card(texts, items, 3, "Top", "RISKY_BATTLE", true)
    route_card(texts, items, 3, "Center", "BATTLE", true)
    route_card(texts, items, 3, "Bottom", "REST", true)
    texts[#texts + 1] = { text = "RISKY_BATTLE", path = BASE_ROUTE .. "RouteCard/Container/HeadText" }
    items[#items + 1] = { label = "路线选择", path = BASE_ROUTE .. "RouteSelectButton", enabled = true, x = 1477, y = 73 }

    FAKE.screen, FAKE.texts, FAKE.items = "路线选择", texts, items
    resume(6)
    check("残血时选 REST", has_click("BottomRputeMapCard") and not has_click("TopRputeMapCard"),
        table.concat(FAKE.clicks, " | "))
end

-- ============ 场景 3：遗物三选一（前期，回复类 > 增幅类）============
do
    reset()
    local texts, items = {}, {}
    add_all(texts, hp_texts({ 100, 100, 96, 99, 100 }))
    texts[#texts + 1] = depth_text(4, 15, BASE_RELIC)
    relic_card(texts, items, 1, "恢复装置", "首领战开始时，恢复50%HP。")
    relic_card(texts, items, 2, "增幅装置", "获得遗物后，若选择风险战斗，则可获得2个「精英增幅+」。")
    relic_card(texts, items, 3, "未知之物", "没有任何关键词的描述。")
    FAKE.screen, FAKE.texts, FAKE.items = "选遗物", texts, items
    resume(6)
    check("未满血倾向选回复类", has_click("RelicCard/Container"), table.concat(FAKE.clicks, " | "))
    check("遗物后解除阻断", FAKE.blocked == false)
    check("遗物后界面切换", FAKE.screen == "路线选择", FAKE.screen)
end

-- ============ 场景 4：遗物（末期，成长类应贬值）============
do
    reset()
    local texts, items = {}, {}
    add_all(texts, hp_texts({ 100, 100, 100, 100, 100 }))
    texts[#texts + 1] = depth_text(14, 15, BASE_RELIC)
    relic_card(texts, items, 1, "成长之种", "每场战斗后，生命上限成长。")
    relic_card(texts, items, 2, "暴击增幅", "暴击率提升，造成的伤害增加。")
    relic_card(texts, items, 3, "龙宫矿核", "获得龙宫矿报酬增加。")
    FAKE.screen, FAKE.texts, FAKE.items = "选遗物", texts, items
    resume(6)
    check("末期不选成长类", has_click("RelicCard (1)/Container"), table.concat(FAKE.clicks, " | "))
end

-- ============ 场景 5：遗物无关键词 → 保底第 3 张 ============
do
    reset()
    local texts, items = {}, {}
    add_all(texts, hp_texts({ 100, 100, 100, 100, 100 }))
    texts[#texts + 1] = depth_text(7, 15, BASE_RELIC)
    relic_card(texts, items, 1, "甲", "描述甲。")
    relic_card(texts, items, 2, "乙", "描述乙。")
    relic_card(texts, items, 3, "丙", "描述丙。")
    FAKE.screen, FAKE.texts, FAKE.items = "选遗物", texts, items
    resume(6)
    check("无关键词走保底", has_click("RelicCard (2)/Container"), table.concat(FAKE.clicks, " | "))
end

-- ============ 场景 6：迷宫事件（休息结果页）============
-- 复现 03:49:56 的问题：结果页仍留着「进行休息」文字，必须点 OutcomeContainer 的「下一步」
do
    reset()
    local texts, items = {}, {}
    add_all(texts, hp_texts({ 100, 100, 96, 99, 100 }))
    texts[#texts + 1] = depth_text(8, 15, BASE_RELIC)
    texts[#texts + 1] = { text = "进行休息", path = BASE_EVENT .. "DecisionContainer/DecisionLayout/Selections/SelectionContainer1/Selection1/Text" }
    texts[#texts + 1] = { text = "附近似乎没有迷宫变异体的踪迹……先休息几个小时吧。", path = BASE_EVENT .. "DecisionContainer/DecisionLayout/Text (TMP)" }
    texts[#texts + 1] = { text = "探索成员们似乎睡了个好觉，HP<color=#27D327>恢复了30%</color>。", path = BASE_EVENT .. "OutcomeContainer/DecisionLayout/Text (TMP) (1)" }
    items[#items + 1] = { label = "进行休息", path = BASE_EVENT .. "DecisionContainer/DecisionLayout/Selections/SelectionContainer1/Selection1", enabled = true, x = 1195, y = 320 }
    items[#items + 1] = { label = "下一步", path = BASE_EVENT .. "OutcomeContainer/ButtonContainer/Button Variant Next", enabled = true, x = 1459, y = 59 }

    FAKE.screen, FAKE.texts, FAKE.items = "未知", texts, items
    resume(4)
    check("事件结果页点下一步而不是重复点进行休息",
        has_click("OutcomeContainer/ButtonContainer/Button Variant Next") and not has_click("Selection1"),
        table.concat(FAKE.clicks, " | "))
end

-- ============ 场景 7：迷宫事件（单选项休息页）============
do
    reset()
    local texts, items = {}, {}
    add_all(texts, hp_texts({ 100, 100, 100, 100, 100 }))
    texts[#texts + 1] = { text = "进行休息", path = BASE_EVENT .. "DecisionContainer/DecisionLayout/Selections/SelectionContainer1/Selection1/Text" }
    items[#items + 1] = { label = "进行休息", path = BASE_EVENT .. "DecisionContainer/DecisionLayout/Selections/SelectionContainer1/Selection1", enabled = true, x = 1195, y = 320 }

    FAKE.screen, FAKE.texts, FAKE.items = "未知", texts, items
    resume(3)
    check("事件选项页会点唯一选项", has_click("SelectionContainer1/Selection1"), table.concat(FAKE.clicks, " | "))
end

-- ============ 场景 8：路线只剩 EVENT 可点（没得选）============
do
    reset()
    maze_cfg("event_on", false)
    local texts, items = {}, {}
    add_all(texts, hp_texts({ 100, 100, 100, 100, 100 }))
    texts[#texts + 1] = depth_text(9, 15, BASE_ROUTE)
    route_card(texts, items, 6, "Center", "EVENT", true)
    texts[#texts + 1] = { text = "EVENT", path = BASE_ROUTE .. "RouteCard/Container/HeadText" }
    items[#items + 1] = { label = "路线选择", path = BASE_ROUTE .. "RouteSelectButton", enabled = true, x = 1477, y = 73 }

    FAKE.screen, FAKE.texts, FAKE.items = "路线选择", texts, items
    resume(5)
    check("只剩 EVENT 时不替游戏做决定（不点卡片、交回默认）",
        not has_click("CenterRputeMapCard"),
        table.concat(FAKE.clicks, " | "))
end

-- ============ 场景 3b：人工评级优先于关键词 ============
do
    reset()
    local texts, items = {}, {}
    add_all(texts, hp_texts({ 100, 100, 100, 100, 100 }))
    texts[#texts + 1] = depth_text(5, 15, BASE_RELIC)
    relic_card(texts, items, 1, "复苏", "防暴毙。")
    relic_card(texts, items, 2, "普通东西", "没有任何关键词。")
    relic_card(texts, items, 3, "另一个东西", "也没有关键词。")
    FAKE.screen, FAKE.texts, FAKE.items = "选遗物", texts, items
    resume(6)
    check("评级表里的遗物优先", has_click("RelicCard/Container"), table.concat(FAKE.clicks, " | "))
end

-- ============ 场景 9：HeadText 是上一条路线的残留（03:54 真实踩坑）============
-- 界面上 HeadText 已经写着 BATTLE，但实际默认选中是 REST；必须先点卡片再确认
do
    reset()
    maze_cfg("event_on", false)
    local texts, items = {}, {}
    add_all(texts, hp_texts({ 100, 100, 100, 100, 100 }))
    texts[#texts + 1] = depth_text(10, 15, BASE_ROUTE)
    route_card(texts, items, 10, "Top", "BATTLE", true)
    route_card(texts, items, 10, "Bottom", "REST", true)
    texts[#texts + 1] = { text = "BATTLE", path = BASE_ROUTE .. "RouteCard/Container/HeadText" }
    items[#items + 1] = { label = "路线选择", path = BASE_ROUTE .. "RouteSelectButton", enabled = true, x = 1477, y = 73 }

    FAKE.screen, FAKE.texts, FAKE.items = "路线选择", texts, items
    resume(8)
    check("HeadText 残留时仍然点卡片（不能直接确认）", has_click("TopRputeMapCard"), table.concat(FAKE.clicks, " | "))
    check("点完卡片再确认", has_click("RouteSelectButton"))
end

-- ============ 商店「刷到目标完成」模式 ============
local function shop_fixture(target, cur, ore)
    FAKE.params = { loops_mode = "目标完成" }
    FAKE.screen = "调装商店"
    FAKE.ore = ore
    FAKE.loops_done, FAKE.loops_target = 1, 50
    local row = { index = 0, name = "甲", value = cur, cap = 90, maxed = false, buy = "buy_jia" }
    FAKE.rows = { TypeEquipment = { row } }
    FAKE.on_click = function(path)
        if path:find("buy_jia", 1, true) then
            row.value = row.value + 1
            FAKE.ore = FAKE.ore - 10
        end
    end
    local cfg = {
        {
            key = "equipment", disabled = false,
            subs = {
                { name = "物理型", enabled = true,
                  items = { { name = "甲", enabled = true, percent = 100, target = target, max = false } } },
            },
        },
    }
    _G_cfg_shop = cfg
    return row
end

-- driver 里把 cfg_shop 换成固定数据
cfg_shop = function() return _G_cfg_shop or {} end

local function run_shop(maxn)
    local co2 = coroutine.create(shop)
    for i = 1, (maxn or 80) do
        if coroutine.status(co2) == "dead" then
            print(string.format("   [shop] 结束于第 %d 次 resume", i - 1))
            return
        end
        local ok, err = coroutine.resume(co2)
        if not ok then
            print("!! shop 运行时错误: " .. tostring(err) .. " type=" .. type(err))
            if type(err) == "table" then
                for k, v in pairs(err) do print("     ", tostring(k), tostring(v)) end
            end
            fails = fails + 1
            return
        end
    end
    print("   [shop] 达到 resume 上限，协程仍在运行 status=" .. coroutine.status(co2))
end

-- 9a：目标达成 → 停止
do
    reset()
    FAKE.stop, FAKE.left_shop = nil, false
    local row = shop_fixture(10, 5, 50)
    run_shop(200)
    check("目标完成模式：买到达标后停止", FAKE.stop ~= nil and tostring(FAKE.stop):find("目标全部完成", 1, true) ~= nil,
        tostring(FAKE.stop))
    check("目标完成模式：等级真的买到 10", row.value == 10, tostring(row.value))
    check("目标完成模式：离开商店（提交消耗）", FAKE.left_shop == true)
end

-- 9b：矿不够，目标没达成 → 不应停止，继续下一轮
do
    reset()
    FAKE.stop, FAKE.left_shop = nil, false
    local row = shop_fixture(10, 5, 20)   -- 只够买 2 次
    run_shop(200)
    check("目标未达成时不停止", FAKE.stop == nil, tostring(FAKE.stop))
    check("目标未达成：等级停在 7", row.value == 7, tostring(row.value))
end

-- 9c：固定次数模式保持原行为
do
    reset()
    FAKE.stop, FAKE.left_shop = nil, false
    local row = shop_fixture(10, 5, 50)
    FAKE.params = { loops_mode = "固定次数" }
    FAKE.loops_done, FAKE.loops_target = 1, 50
    run_shop(200)
    check("固定次数模式：没到次数不停止", FAKE.stop == nil, tostring(FAKE.stop))

    reset()
    FAKE.stop, FAKE.left_shop = nil, false
    FAKE.loops_done, FAKE.loops_target = 50, 50
    run_shop(200)
    check("固定次数模式：到次数后停止", FAKE.stop ~= nil, tostring(FAKE.stop))
end

-- ============ 场景 10：区域选择（弹窗按钮按路径点，避免误点「区域选择」）============
do
    reset()
    local D = "MazeAreaSelectionWindow"
    FAKE.area = {
        current = 110, want = 100, dialog = false, selected = nil, ok = false,
        rows = { { area = 100, slot = 101, path = D .. "/Body/ScrollView Variant/Content/101/Button" } },
    }
    FAKE.texts = {
        { text = "区域选择", path = "Root/Foreground/Button Variant AreaSelection/Text (TMP)" },
        { text = "选择", path = D .. "/ModalFrame Variant AreaSelection/Frame/UnderCenter/Buttons/Ok Button Variant/Text (TMP)" },
    }
    FAKE.items = {
        { label = "区域选择", path = "Root/Foreground/Button Variant AreaSelection", enabled = true },
        { label = "", path = D .. "/Body/ScrollView Variant/Content/101/Button", enabled = true },
        { label = "选择", path = D .. "/ModalFrame Variant AreaSelection/Frame/UnderCenter/Buttons/Ok Button Variant", enabled = true },
        { label = "取消", path = D .. "/ModalFrame Variant AreaSelection/Frame/UnderCenter/Buttons/Cancel Button Variant", enabled = true },
    }
    FAKE.screen = "迷宫探索"

    local co_area = coroutine.create(area)
    for i = 1, 120 do
        if coroutine.status(co_area) == "dead" then break end
        local ok, err = coroutine.resume(co_area)
        if not ok then
            print("!! area 运行时错误: " .. tostring(err))
            fails = fails + 1
            break
        end
    end
    check("区域：切换成功并 area_ok", FAKE.area.current == 100 and FAKE.area.ok == true,
        tostring(FAKE.area.current) .. " ok=" .. tostring(FAKE.area.ok))
    check("区域：确认按钮是点 Ok Button", has_click("Ok Button Variant"), table.concat(FAKE.clicks, " | "))
    check("区域：点过目标行", has_click("/Content/101/Button"))
end

-- ============ 场景 11：顶部卡片必须被读到（HELP 误选回归）============
-- 真实界面：Content/10 同时有 Top RISKY_BATTLE 和 Bottom HELP
-- 旧解析按 "RputeMapCard Variant/BackImage" 匹配，Top 卡读不到 → 只剩 HELP 被选
do
    reset()
    maze_cfg("event_on", false)
    maze_cfg("help_on", false)
    FAKE.area = { current = 90, want = 90, dialog = false, selected = nil, ok = false, rows = {} }
    local texts, items = {}, {}
    add_all(texts, hp_texts({ 100, 100, 99, 100, 100 }))
    texts[#texts + 1] = depth_text(10, 15, BASE_ROUTE)
    route_card(texts, items, 10, "Top", "RISKY_BATTLE", true)
    route_card(texts, items, 10, "Bottom", "HELP", true)
    texts[#texts + 1] = { text = "RISKY_BATTLE", path = BASE_ROUTE .. "RouteCard/Container/HeadText" }
    items[#items + 1] = { label = "路线选择", path = BASE_ROUTE .. "RouteSelectButton", enabled = true, x = 1477, y = 73 }

    FAKE.screen, FAKE.texts, FAKE.items = "路线选择", texts, items
    resume(8)
    check("顶部 RISKY 能被读到并选中（不会误选 HELP）",
        has_click("TopRputeMapCard") and not has_click("BottomRputeMapCard"),
        table.concat(FAKE.clicks, " | "))
end

-- ============ 场景 12：HELP 只在「高难区域」才参与 ============
do
    reset()
    maze_cfg("event_on", false)
    maze_cfg("help_on", false)
    FAKE.area = { current = 90, want = 90, dialog = false, selected = nil, ok = false, rows = {} }
    local texts, items = {}, {}
    add_all(texts, hp_texts({ 100, 100, 100, 100, 100 }))
    texts[#texts + 1] = depth_text(12, 15, BASE_ROUTE)
    route_card(texts, items, 4, "Bottom", "HELP", true)
    route_card(texts, items, 4, "Center", "EVENT", true)
    texts[#texts + 1] = { text = "HELP", path = BASE_ROUTE .. "RouteCard/Container/HeadText" }
    items[#items + 1] = { label = "路线选择", path = BASE_ROUTE .. "RouteSelectButton", enabled = true, x = 1477, y = 73 }

    FAKE.screen, FAKE.texts, FAKE.items = "路线选择", texts, items
    resume(6)
    check("非高难区域：只有 HELP/EVENT 时不点卡片",
        not has_click("BottomRputeMapCard"), table.concat(FAKE.clicks, " | "))

    reset()
    FAKE.area.want = 110
    resume(10)
    check("高难区域：HELP 会作为候选被选中",
        has_click("BottomRputeMapCard"), table.concat(FAKE.clicks, " | "))
end

-- ============ 场景 13：迷宫内商店只买「必要的」遗物 ============
do
    reset()
    local S = "GameUi/Maze/MazeShop/Container/"
    FAKE.texts = {}
    add_all(FAKE.texts, hp_texts({ 50, 45, 60, 55, 40 }))
    FAKE.texts[#FAKE.texts + 1] = { text = "120", path = S .. "OreAmount/AmountText" }
    FAKE.texts[#FAKE.texts + 1] = { text = "生命核心", path = S .. "RelicContainer/ScrollView Variant/Content/1/Head/NameText" }
    FAKE.texts[#FAKE.texts + 1] = { text = "命脉辉光充盈，获得时最大HP提升14%并完全恢复HP。", path = S .. "RelicContainer/ScrollView Variant/Content/1/DetailText" }
    FAKE.texts[#FAKE.texts + 1] = { text = "100", path = S .. "RelicContainer/ScrollView Variant/Content/1/Container/Layout/PriceText" }
    FAKE.texts[#FAKE.texts + 1] = { text = "爆裂", path = S .. "RelicContainer/ScrollView Variant/Content/0/Head/NameText" }
    FAKE.texts[#FAKE.texts + 1] = { text = "开放粒子狂乱迸发。战斗中首次攻击技能威力提升20%。", path = S .. "RelicContainer/ScrollView Variant/Content/0/DetailText" }
    FAKE.texts[#FAKE.texts + 1] = { text = "80", path = S .. "RelicContainer/ScrollView Variant/Content/0/Container/Layout/PriceText" }

    FAKE.items = {
        { label = "购买", path = S .. "RelicContainer/ScrollView Variant/Content/1/Container/Button Variant RelicCommodity", enabled = true },
        { label = "购买", path = S .. "RelicContainer/ScrollView Variant/Content/0/Container/Button Variant RelicCommodity", enabled = true },
        { label = "离开", path = S .. "ButtonContainer/LeaveButtonContainer/Button Variant Leave", enabled = true },
    }
    FAKE.screen = "迷宫内商店"
    resume(8)
    check("商店残血时买回复类", has_click("Content/1/Container/Button Variant RelicCommodity"), table.concat(FAKE.clicks, " | "))
end

-- ============ 场景 14：社团预取优先于区域校验 ============
do
    reset()
    FAKE.area = { current = 110, want = 100, dialog = false, selected = nil, ok = false, rows = {} }
    FAKE.texts, FAKE.items = {}, {}
    local saved_needed = club_prefetch_needed
    club_prefetch_needed = function() return true end
    local co2 = coroutine.create(area)
    for i = 1, 40 do
        if coroutine.status(co2) == "dead" then break end
        local ok, err = coroutine.resume(co2)
        if not ok then
            print("!! area 运行时错误: " .. tostring(err))
            fails = fails + 1
            break
        end
    end
    club_prefetch_needed = saved_needed
    check("区域校验为社团预取让行（直接 area_ok）", FAKE.area.ok == true)
    check("让行时不打开区域弹窗/不切区域", not has_click("Button Variant AreaSelection"),
        table.concat(FAKE.clicks, " | "))
end

print(string.format("===== 结果：%d 通过 / %d 失败 =====", passes, fails))
