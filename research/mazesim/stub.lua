-- ============================================================
-- 迷宫决策逻辑离线测试：引擎 API 模拟 + 假界面数据
-- build.ps1 会把 stub + logic.lua + driver 拼成一个文件跑 MoonSharp
-- ============================================================

FAKE = {
    screen = "-",
    texts = {},      -- {text=..., path=...}
    items = {},      -- {label=..., path=..., enabled=..., x=..., y=...}
    clicks = {},
    blocked = false,
    clock = 0,
}

-- 必须在 logic.lua 之前定义，它会在加载时覆盖 MAZE 的开关
MAZE_CFG = { capture = false, relic_on = true, route_on = true }

-- ---- 基础 ----
function log(m) print("[LOG] " .. tostring(m)) end
function notice(m) print("[NOTICE] " .. tostring(m)) end
function stop_all(m) print("[STOP] " .. tostring(m)) end
function wait(s) coroutine.yield(s or 0) end
function screen() return FAKE.screen end

-- ---- 文本 ----
function texts()
    local t = {}
    for _, x in ipairs(FAKE.texts) do t[#t + 1] = x.text end
    return t
end
function text(sub)
    if sub:find("OreAmount", 1, true) then return tostring(FAKE.ore or 0) end
    for _, x in ipairs(FAKE.texts) do
        if x.path:find(sub, 1, true) then return x.text end
    end
    return ""
end
function text_items() return FAKE.texts end

-- ---- 按钮 ----
function buttons() return FAKE.items end
local function hit(path_sub, by_label)
    for _, b in ipairs(FAKE.items) do
        local key = by_label and (b.label or "") or (b.path or "")
        if key:find(path_sub, 1, true) then return b end
    end
    return nil
end
function click(sub)
    local b = hit(sub, false)
    if not b then
        FAKE.clicks[#FAKE.clicks + 1] = "MISS:" .. sub
        if FAKE.on_click then FAKE.on_click(sub) end
        return
    end
    FAKE.clicks[#FAKE.clicks + 1] = b.path
    if FAKE.on_click then FAKE.on_click(b.path) end
    -- 区域弹窗模拟：开窗 / 选行 / 选择生效
    local A = FAKE.area
    if A then
        if b.path:find("Button Variant AreaSelection", 1, true) then
            A.dialog = true
        elseif b.path:find("Ok Button Variant", 1, true) then
            if A.selected then A.current = A.selected end
            A.dialog = false
        elseif b.path:find("Cancel Button Variant", 1, true) then
            A.dialog = false
        elseif b.path:find("MazeAreaSelectionWindow", 1, true) and b.path:find("/Button", 1, true) then
            for _, r in ipairs(A.rows) do
                if b.path:find(r.path, 1, true) then A.selected = r.area end
            end
        end
    end
    -- 点分支卡 → RouteCard 的 HeadText 跟着变
    if b.path:find("RputeMapCard", 1, true) then
        local label = (b.label or ""):gsub("<.->", "")
        for _, x in ipairs(FAKE.texts) do
            if x.path:find("RouteCard/Container/HeadText", 1, true) then x.text = label end
        end
    end
    -- 模拟界面跳转：确认/选卡后离开当前界面
    if b.path:find("RouteSelectButton", 1, true) then FAKE.screen = "战斗中" end
end
function click_label(label)
    local b = hit(label, true)
    if not b then
        FAKE.clicks[#FAKE.clicks + 1] = "MISS_LABEL:" .. label
        return
    end
    FAKE.clicks[#FAKE.clicks + 1] = b.path
    if b.path:find("Relics/Container", 1, true) then FAKE.screen = "路线选择" end
end
function click_at(nx, ny)
    FAKE.clicks[#FAKE.clicks + 1] = string.format("at(%.3f,%.3f)", nx, ny)
end

-- ---- 其它原语 ----
function fill(sub) return 1.0 end
function capture(tag) return "capture_" .. tag end
function viewport() return { w = 1920, h = 1080 } end
function clock() return FAKE.clock end
function block_rules(v) FAKE.blocked = v and true or false end
function can_click(p) return true end
function trace(m) FAKE.trace = FAKE.trace or {}; FAKE.trace[#FAKE.trace + 1] = m end
function dungeon() return "maze" end
function param(k) return (FAKE.params and FAKE.params[k]) or "" end

-- 商店模拟：行数据 + 余额
FAKE.rows = {}
FAKE.ore = 1000
function shop_rows(v) return FAKE.rows[v] or {} end

-- ---- 商店/区域 ----
function cfg_shop() return {} end
function ore() return FAKE.ore or 0 end
function daily_remain() return 0 end
function daily_raw() return "" end
function multiplier() return "×1" end
function switch_multiplier() end
function leave_shop() FAKE.left_shop = true; FAKE.screen = "路线选择"; return true end
function loops_done() return FAKE.loops_done or 0 end
function loops_target() return FAKE.loops_target or 0 end
function item_done() return false end
function mark_done() end
function stop_all(m) FAKE.stop = m; print("[STOP] " .. tostring(m)) end

-- 区域弹窗模拟
FAKE.area = {
    current = 110, want = 100,
    dialog = false, selected = nil, ok = false,
    rows = { { area = 100, slot = 101, path = "MazeAreaSelectionWindow/Body/ScrollView Variant/Content/101/Button" } },
}
function area_current() return FAKE.area.current end
function area_want() return FAKE.area.want end
function area_invalidate()
    if FAKE.area then
        FAKE.area.invalidated = true
        FAKE.area.ok = false
    end
end
function area_rows()
    if FAKE.area.dialog then return FAKE.area.rows end
    return {}
end
function area_ok() FAKE.area.ok = true end
function scroll() return true end
function scroll_info() return "" end
function scrollbar() return true end
function scrollbar_info() return "" end
