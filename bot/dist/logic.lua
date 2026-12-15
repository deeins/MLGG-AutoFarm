-- ============================================================
-- 自动生成：请勿直接编辑这个文件（dist/logic.lua）
-- 源文件：bot/scripts/  合成顺序：build_order.txt
-- 生成时间：2026-12-15 20:31:23
-- ============================================================

-- ===== shared/00_boot.lua =====
-- ============================================================
-- 热更逻辑脚本（保存即生效，不用重启游戏）
--   区域选择 + 调装商店购买
--
-- API：
--   log / screen / click / click_label / text / texts / wait
--   scroll / scrollbar / scrollbar_info
--   area_current / area_want / area_rows / area_ok / block_rules
--   shop_rows(variant) / ore_now() / daily_remain() / multiplier()
--   switch_multiplier() / can_click(path) / cfg_shop()
-- ============================================================

log("logic.lua 已加载")

-- ============================================================
-- 兼容层：插件版本可能比脚本旧，缺 API 时给空实现，避免 nil 调用把协程打断
-- ============================================================

if not item_done then item_done = function() return false end end
if not mark_done then mark_done = function() end end
if not notice then notice = function(msg) log("[notice] " .. tostring(msg)) end end
if not leave_shop then leave_shop = function() return false end end
if not stop_all then stop_all = function(msg) log("[stop] " .. tostring(msg)) end end

local VERBOSE = false

local function logf(fmt, ...)
    local ok, s = pcall(string.format, fmt, ...)
    log("[maze] " .. (ok and s or tostring(fmt)))
end

-- 关键决策：同时写 BepInEx 日志和 dist/maze.log（BepInEx 日志下次启动会被覆盖）
local function tr(fmt, ...)
    local ok, s = pcall(string.format, fmt, ...)
    local msg = "[maze] " .. (ok and s or tostring(fmt))
    log(msg)
    if trace then pcall(trace, msg) end
end

-- 详细日志：只在 MAZE.verbose=true 时写 BepInEx，不写 maze.log，避免刷屏/IO
local function trv(fmt, ...)
    if not VERBOSE then return end
    local ok, s = pcall(string.format, fmt, ...)
    log("[maze] " .. (ok and s or tostring(fmt)))
end


-- 你在 C# 里新加的 UI 读取 API：老插件没有时给空实现，避免 relic/route 逻辑报错
if not buttons     then buttons     = function() return {} end end
if not text_items  then text_items  = function() return {} end end
if not viewport    then viewport    = function() return 0, 0 end end
if not clock       then clock       = function() return 0 end end
if not capture     then capture     = function() return nil end end
if not fill        then fill        = function() return false end end
if not click_at    then click_at    = function() return false end end

-- ===== shared/10_util.lua =====
-- 公共工具：纯函数 / UI 读取封装（shared / maze / battle / entry 共用）

local function norm(s)
    if not s then return "" end
    s = s:gsub("%s", ""):gsub("　", "")
    s = s:gsub("（", "(")
    s = s:gsub("）", ")")
    s = s:gsub("：", ":")
    return s
end
local function strip_tags(s)
    if not s then return "" end
    return (s:gsub("<.->", ""))
end
local function to_num(s)
    if not s then return nil end
    return tonumber(strip_tags(tostring(s)):match("[-%d%.]+"))
end
local function to_pct(s)
    if not s then return nil end
    return tonumber(tostring(s):match("(%d+)%s*%%"))
end
local function items_matching(sub)
    local out = {}
    local list = text_items and text_items() or {}
    for _, it in ipairs(list) do
        if it.path and it.path:find(sub, 1, true) then out[#out + 1] = it end
    end
    return out
end
local function ends_with(s, suf)
    return s and #s >= #suf and s:sub(-#suf) == suf
end
local function ui_has_path(needle)
    for _, b in ipairs(buttons and buttons() or {}) do
        if (b.path or ""):find(needle, 1, true) then return true end
    end
    for _, t in ipairs(text_items and text_items() or {}) do
        if (t.path or ""):find(needle, 1, true) then return true end
    end
    return false
end
local function ui_has_text_exact(s)
    for _, t in ipairs(text_items and text_items() or {}) do
        if strip_tags(t.text) == s then return true end
    end
    return false
end

-- 模拟战斗「今日还剩 N 次」：返回 N；读不到返回 nil。
-- 注意：次数为 0 时按钮的 Button.interactable 仍可能是 true（游戏只弹 toast），
-- 所以不能只靠按钮状态判断，必须读这个计数。
local function sim_remain()
    for _, it in ipairs(text_items and text_items() or {}) do
        local p = it.path or ""
        if p:find("TodaysRemainingContainer", 1, true) then
            local s = strip_tags(it.text or "")
            local n = s:match("今日还剩%s*(%d+)")
            if n then return tonumber(n) end
        end
    end
    return nil
end

-- ===== shared/20_recover.lua =====
-- 公共恢复：网络错误 / 标题 / 掉线回首页
-- 说明：recover_maze_entry 是迷宫专用（战斗副本掉线回首页时不要自动进迷宫）。

-- ---------- 掉线/回标题恢复 ----------
-- 网络波动可能把游戏送回标题或首页。标题由 rules.txt 的 title_start 处理，
-- 但首页→迷宫没有规则能走，需要脚本自己点进去（关卡 → 迷宫 → 探索准备）。
local function is_home_screen()
    -- 注意：迷宫主界面（MazeTop）也有底部导航栏，不能当成首页，否则会打断区域校验
    local has_footer = false
    for _, it in ipairs(text_items()) do
        local p = it.path or ""
        if p:find("GameUi/Maze/", 1, true) then return false end
        if p:find("FooterUi/FooterFrame/QuestButtonContainer/QuestButton", 1, true) then
            has_footer = true
        end
    end
    return has_footer
end

-- 网络错误弹窗（EmergencyModal：网络连接错误 / 返回标题界面）
local function is_network_error()
    for _, it in ipairs(text_items()) do
        local p = it.path or ""
        if p:find("EmergencyModal", 1, true) then return true end
    end
    return false
end

local net_at = -9999
local net_retry = 0
local net_last_seen = -9999
-- 网络错误弹窗：点「确认」回标题。服务器没恢复时不能每 15 秒狂点，
-- 按 5s → 15s → 30s 递增等待（配置器里能看到重试次数）。
-- 返回 true 表示本次点过（调用方要等界面变化，别继续跑界面逻辑）。
local function recover_network_error()
    local now = clock and clock() or 0
    local wait_s = (net_retry < 2) and 5 or ((net_retry < 4) and 15 or 30)
    if now - net_at < wait_s then return false end
    net_at = now
    net_retry = net_retry + 1
    tr("网络错误：点确认回标题（第 %d 次，下次至少等 %d 秒）", net_retry, wait_s)
    click("EmergencyModal/TextModalFrame Variant/Frame/UnderCenter/Buttons/Ok")
    wait(3.0)   -- 给服务器/回标题留时间，避免立刻点到底层按钮
    return true
end

-- 标题界面：StartButton 没有文字，TOUCH TO START 是图片；
-- 必须按 buttons() 的路径判断，且兼容冷启动 Start/Title 与游戏内 GameUi/Title 两套路径。
local function title_path()
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        if p:find("StartButton", 1, true) and p:find("Title", 1, true) then return p end
    end
    return nil
end

local function title_seq_over()
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        if p:find("FooterFrame", 1, true) then return true end
        if p:find("GameUi/", 1, true) and not p:find("Title", 1, true) then return true end
    end
    return false
end

local function is_title_screen()
    if title_path() then return true end
    for _, it in ipairs(text_items and text_items() or {}) do
        local s = strip_tags(it.text or ""):upper()
        if s:find("TOUCH TO START", 1, true) or s:find("TOUCH", 1, true) then return true end
    end
    return false
end

local title_until, title_last, title_clicks = 0, 0, 0
local function recover_title()
    local now = clock and clock() or 0

    -- 点完标题后可能进入 0 按钮/0 文本的过渡屏，规则无法命中，只能继续点屏幕
    if now < title_until then
        if title_seq_over() then
            title_until = 0
            if block_rules then block_rules(false) end
            tr("标题界面已进入正式界面")
            return
        end
        if now - title_last < 1.5 then return end
        title_last = now
        title_clicks = title_clicks + 1
        click_at(0.5, 0.55)
        if title_clicks >= 8 then
            title_until = 0
            if block_rules then block_rules(false) end
            tr("标题连点 8 次仍未进入正式界面，交回 rules")
        end
        wait(1.2)
        return
    end

    if not is_title_screen() then
        if title_until > 0 then
            title_until = 0
            if block_rules then block_rules(false) end
        end
        return
    end

    if now - title_last < 3.0 then return end
    title_last = now
    title_clicks = 1
    title_until = now + 12.0
    if block_rules then block_rules(true) end
    tr("检测到标题界面，开始连点")
    local p = title_path()
    if p then click(p) else click_at(0.5, 0.55) end
    wait(1.2)
end

local recover_at = 0
local function recover_maze_entry()
    local now = clock and clock() or 0
    if now - recover_at < 45 then return end
    recover_at = now
    tr("疑似掉线回到首页，自动进入迷宫")
    click("FooterUi/FooterFrame/QuestButtonContainer/QuestButton")
    wait(1.5)
    click("QuestTop/Container/Maze/Maze")
    wait(1.5)
    -- 停在 MazeTop，让 area()/area_step 先校验区域；rules 的 open_prep 再点准备
end

-- ===== maze/10_area.lua =====
-- ============================================================
-- 一、区域选择
-- ============================================================

local DIALOG = "MazeAreaSelectionWindow"
local MAX_AREA = 200
-- 10_area.lua 在 40_config.lua 之前拼接，拿不到 config 里的 local MAZE；
-- 这里用模块自己的阈值，远距离区域切换走弹窗，避免 1→100 点箭头。
local AREA_STEP_NEAR = 5

local function visible_range()
    local minA, maxA = 9999, -1
    for _, r in ipairs(area_rows()) do
        if r.area < minA then minA = r.area end
        if r.area > maxA then maxA = r.area end
    end
    return minA, maxA
end

local function find_area_row(want)
    for _, r in ipairs(area_rows()) do
        if r.area == want then return r end
    end
    return nil
end

-- 等区域弹窗的行出现在快照里（扫描有延迟，必须等，否则读到 0 行）
local function wait_dialog_rows(timeout)
    local n = math.floor(timeout / 0.25)
    for i = 1, n do
        if #area_rows() > 0 then return true end
        wait(0.25)
    end
    return false
end

-- 区域数字是否可读：0/-1 都表示主页还没渲染完（读不到）
local function area_readable(v)
    return type(v) == "number" and v > 0
end

-- 刚回迷宫主页时区域数字可能还没渲染：先等它出来，别急着开区域弹窗。
-- 旧逻辑读到 0 就直接开弹窗，弹窗行也读不到，白等 7~9 秒，
-- 还可能把原本正确的区域点成 161，再切回来。
local function wait_area_readable(timeout)
    local n = math.floor((timeout or 4.0) / 0.25)
    for i = 1, n do
        local v = area_current()
        if area_readable(v) then return v end
        wait(0.25)
    end
    return area_current()
end

-- 区域弹窗的「选择 / 取消」必须按路径点：
-- 页面上的「区域选择」按钮文字里也含「选择」，click_label("选择") 有概率点到它，
-- 弹窗还在、区域没变，看起来就是「卡在选区域」。
local OK_BTN = DIALOG .. "/ModalFrame Variant AreaSelection/Frame/UnderCenter/Buttons/Ok Button Variant"
local CANCEL_BTN = DIALOG .. "/ModalFrame Variant AreaSelection/Frame/UnderCenter/Buttons/Cancel Button Variant"

local function dialog_open()
    return #area_rows() > 0
end

local function click_ok()
    click(OK_BTN)
    -- 等弹窗关掉（文本/按钮扫描有延迟）
    for i = 1, 20 do
        wait(0.3)
        if not dialog_open() then
            log("区域弹窗已关闭（选择已提交）")
            return true
        end
    end
    log("点了「选择」但弹窗没关，可能点到了别的按钮")
    return false
end

local function click_cancel()
    click(CANCEL_BTN)
    for i = 1, 8 do
        wait(0.3)
        if not dialog_open() then return true end
    end
    return false
end

local function select_by_scrollbar(want)
    if not wait_dialog_rows(2.0) then
        log("等不到区域弹窗的行（弹窗没开或扫描太慢）")
        return false
    end
    -- 滚动条可能比行晚一帧出现
    local ok_sb = false
    for i = 1, 8 do
        if scrollbar(DIALOG, 0) then ok_sb = true; break end
        wait(0.25)
    end
    if not ok_sb then
        log("scrollbar missing: " .. scrollbar_info(DIALOG))
        return false
    end
    wait(0.6)
    local _, max0 = visible_range()

    local top = (max0 > 0) and max0 or MAX_AREA
    -- 目标超过 200（或超过当前可见最大）时，先滚到顶部读真实最大层级，
    -- 再用它当分母。200 只是旧版本的上限假设，不能直接拿来推 200+ 区域。
    if want > MAX_AREA or (max0 > 0 and want > max0) then
        scrollbar(DIALOG, 0)   -- 这个界面的 0 = 顶部（201→1 时 1 = 底部已验证）
        wait(0.5)
        local _, top_now = visible_range()
        if top_now > top then top = top_now end
        if top < want then
            log(string.format("目标 %d 高于区域列表最大 %d，放弃（不漂移）", want, top))
            return false
        end
        log(string.format("检测到区域列表顶部=%d（目标 %d）", top, want))
    end
    local v = (top - want) / math.max(1, top - 1)
    if v < 0 then v = 0 end
    if v > 1 then v = 1 end
    log(string.format("目标 %d → v=%.3f（顶部=%d）", want, v, top))

    -- 微调只走固定小步，不能用 0.02*(want-maxA)：
    -- 行扫描有延迟时 min/max 可能还是旧区间，按差值算会把 v 直接推到 0/1，
    -- 表现就是“先滑到正确区间，又突然掉到最底下”。
    for i = 1, 30 do
        scrollbar(DIALOG, v)
        -- 滚动后行刷新有延迟：轮询几次，命中立刻点，别死等 1 秒
        local r = nil
        for j = 1, 4 do
            wait(0.25)
            r = find_area_row(want)
            if r then break end
        end
        if r then
            log(string.format("找到区域 %d @ v=%.3f", want, v))
            click(r.path)
            wait(0.5)
            click_ok()
            return true
        end
        local minA, maxA = visible_range()
        if maxA < 0 then break end
        if want < minA then
            v = v + 0.02          -- 目标在下面，往下走一小步
        elseif want > maxA then
            v = v - 0.02          -- 目标在上面，往上走一小步
        else
            -- 目标数字已经在可见区间里，但行扫描还没刷新：先等，不急着大跳
            wait(0.4)
            r = find_area_row(want)
            if r then
                log(string.format("找到区域 %d @ v=%.3f（补扫）", want, v))
                click(r.path)
                wait(0.5)
                click_ok()
                return true
            end
            v = v + 0.005
        end
        if v < 0 then v = 0 end
        if v > 1 then v = 1 end
        log(string.format("未命中 可见 %d~%d，微调 v=%.3f", minA, maxA, v))
    end

    -- 兜底：全范围扫描（方向无关，最慢但一定能到）
    log("定位失败，改为全范围扫描")
    for i = 0, 20 do
        local vv = i / 20
        scrollbar(DIALOG, vv)
        wait(0.3)
        local r = find_area_row(want)
        if r then
            log(string.format("扫描命中区域 %d @ v=%.2f", want, vv))
            click(r.path)
            wait(0.5)
            click_ok()
            return true
        end
    end
    return false
end

local function select_area(want)
    -- 弹窗已经开着就别再点一次入口按钮（会把它关掉）
    if not dialog_open() then
        -- 入口按钮也可能还没加载出来：先等它出现，别空点之后白等弹窗行
        local clicked = false
        for i = 1, 10 do
            if ui_has_path("Button Variant AreaSelection") then
                click("Button Variant AreaSelection")
                clicked = true
                break
            end
            wait(0.3)
        end
        if not clicked then
            log("区域选择入口还没出现，等主页刷新后重试")
            return false
        end
        for i = 1, 8 do
            wait(0.25)
            if dialog_open() then break end
        end
    end
    if not dialog_open() then
        log("区域弹窗没有打开，跳过本轮")
        return false
    end
    if select_by_scrollbar(want) then return true end
    log("滚不到区域 " .. want)
    click_cancel()
    return false
end
-- ============================================================
-- 三、区域校验（只在「迷宫探索」界面被调用）
-- ============================================================

function area(limit)
    local want = area_want()
    if want <= 0 then
        area_ok()
        return
    end
    limit = limit or 0

    -- 社团预取要离开迷宫主页再回来，回来时区域可能被重置。
    -- 先放行这一轮区域校验（area_ok），让 run() 的 club_preflight 先做；
    -- 预取结束会 area_invalidate()，下一轮再正式校验，避免“先切区域→预取→区域又重置”。
    if club_prefetch_needed and club_prefetch_needed() then
        log("区域校验：先做社团预取，预取完再校验区域")
        area_ok()
        return
    end

    tr("区域校验开始：当前=%s 目标=%s", tostring(area_current()), tostring(want))

    -- 一直重试，直到区域切对为止（这是迷宫流程的第一道门，没切对就不该往下跑）。
    -- 每 5 轮提示一次，方便你看到卡在哪；手动改好后它会自己继续，不用重开。
    local attempt, warned = 0, 0
    while true do
        attempt = attempt + 1
        if limit > 0 and attempt > limit then
            log(string.format("区域校验放弃（已试 %d 轮，当前 %s，目标 %d）", limit, tostring(area_current()), want))
            return
        end

        -- 刚回迷宫主页时区域数字可能还没渲染：先等它出来，别急着开弹窗
        local cur = area_current()
        if not area_readable(cur) then
            if attempt <= 3 then
                log(string.format("区域文本还没加载（当前=%s），等主页刷新", tostring(cur)))
            end
            cur = wait_area_readable(4.0)
        end
        log(string.format("区域检查（第 %d 轮）：当前=%s 目标=%s", attempt, tostring(cur), tostring(want)))
        if cur == want then
            area_ok()
            tr("区域已匹配：%d", want)
            return
        end

        if not area_readable(cur) then
            -- 读不到区域就别开弹窗（弹窗行也读不到，只会白等还把区域点乱）
            if attempt - warned >= 3 then
                warned = attempt
                notice(string.format("区域文本读不到（目标 %d），稍后重试", want))
            end
            wait(0.6)
        else
            -- 箭头只适合近距离微调；远距离必须先走区域弹窗。
            local step_near = AREA_STEP_NEAR
            local delta = want - cur
            local near_step = area_step and delta ~= 0 and math.abs(delta) <= step_near
            if near_step then
                log(string.format("区域差 %d，近距离只用箭头（不同时开弹窗）", delta))
                for _ = 1, math.abs(delta) do
                    area_step(delta > 0 and 1 or -1)
                    wait(0.35)
                end
            else
                if delta ~= 0 then
                    log(string.format("区域差 %d，优先打开区域选择弹窗", delta))
                end
                select_area(want)
            end

            -- 选择后等文本刷新再读（文本扫描约 1.5 秒一次）
            for i = 1, 16 do
                wait(0.3)
                if area_current() == want then break end
            end
            if area_current() == want then
                area_ok()
                tr("区域切换成功：%d", want)
                return
            end

            log("本轮没切过去，当前=" .. tostring(area_current()))
            if attempt - warned >= 5 then
                warned = attempt
                notice(string.format("区域切换失败（当前 %s，目标 %d），继续重试中", tostring(area_current()), want))
                wait(2.0)
            end
        end
    end
end

-- ===== maze/20_shop.lua =====
-- ============================================================
-- 二、商店购买
-- ============================================================

local TAB = {
    daily = "Tab Variant Daily",
    equipment = "Tab Variant Equipement",   -- 游戏内确实拼错
    artifact = "Tab Variant Artifact",
    mining = "Tab Variant Activity",
}
local VARIANT = {
    daily = "Daily",
    equipment = "TypeEquipment",
    artifact = "Artifact",
    mining = "Activity",
}

-- 调装商店商品名：配置里是官方简体中文，游戏内可能按语言/汉化显示
-- Phys. Type ... / Artifact - ... / 繁體裝備名。这里只做商店行名的别名，
-- 不影响角色/遗物 MasterData。
local SHOP_ALIASES = {
    -- 物理型装备
    ["Phys.TypeJetEngine"] = "物理型装备：喷气发动机",
    ["Phys.TypeBattery"] = "物理型专用电池",
    ["Phys.TypeActuator"] = "物理型装备驱动器",
    ["Phys.TypeSensor"] = "物理型装备传感器",
    -- EN 型装备
    ["ENTypeJetEngine"] = "EN型装备：喷气发动机",
    ["ENTypeBattery"] = "EN型专用电池",
    ["ENTypeActuator"] = "EN型装备驱动器",
    ["ENTypeSensor"] = "EN型装备传感器",
    -- 敏捷型装备
    ["AgileTypeJetEngine"] = "敏捷型装备：喷气发动机",
    ["AgileTypeBattery"] = "敏捷型专用电池",
    ["AgileTypeActuator"] = "敏捷型装备：驱动器",
    ["AgileTypeSensor"] = "敏捷型装备传感器",
    -- 繁體商品名（有些客户端 MasterData 仍显示繁中）
    ["物理型装备:噴氣發動機"] = "物理型装备：喷气发动机",
    ["物理型專用電池"] = "物理型专用电池",
    ["物理型装备:驅動器"] = "物理型装备驱动器",
    ["物理型装备:傳感器"] = "物理型装备传感器",
    ["EN型装备:噴氣發動機"] = "EN型装备：喷气发动机",
    ["EN型專用電池"] = "EN型专用电池",
    ["EN型装备:驅動器"] = "EN型装备驱动器",
    ["EN型装备:傳感器"] = "EN型装备传感器",
    ["敏捷型装备:噴氣發動機"] = "敏捷型装备：喷气发动机",
    ["敏捷型專用電池"] = "敏捷型专用电池",
    ["敏捷型装备:驅動器"] = "敏捷型装备：驱动器",
    ["敏捷型装备:傳感器"] = "敏捷型装备传感器",
    -- 圣遗物
    ["Artifact-HP"] = "圣遗物【HP】",
    ["Artifact-ATK"] = "圣遗物【攻击力】",
    ["Artifact-DEF"] = "圣遗物【防御力】",
    ["Artifact-AS"] = "圣遗物【行动速度】",
    ["Artifact-CRT"] = "圣遗物【暴击率】",
    -- 圣遗物结晶（201 层起追加；日文/英文客户端兜底）
    ["アーティファクト結晶【HP】"] = "圣遗物结晶【HP】",
    ["アーティファクト結晶【攻撃力】"] = "圣遗物结晶【攻击力】",
    ["アーティファクト結晶【防御力】"] = "圣遗物结晶【防御力】",
    ["Artifact Crystal [HP]"] = "圣遗物结晶【HP】",
    ["Artifact Crystal [Attack]"] = "圣遗物结晶【攻击力】",
    ["Artifact Crystal [Defense]"] = "圣遗物结晶【防御力】",
    ["Artifact Crystal-HP"] = "圣遗物结晶【HP】",
    ["Artifact Crystal-ATK"] = "圣遗物结晶【攻击力】",
    ["Artifact Crystal-DEF"] = "圣遗物结晶【防御力】",
    -- 每日技能报告
    ["AggressiveSkillReportI"] = "勇猛技能报告I",
    ["CuteSkillReportI"] = "可爱技能报告I",
    ["SmartSkillReportI"] = "聪慧技能报告Ⅰ",
    ["ShySkillReportI"] = "害羞技能报告I",
    ["ComicalSkillReportI"] = "逗趣技能报告I",
    ["CleverSkillReportI"] = "机敏技能报告Ⅰ",
    ["AggressiveSkillReportII"] = "勇猛技能报告II",
    ["CuteSkillReportII"] = "可爱技能报告II",
    ["SmartSkillReportII"] = "聪慧技能报告Ⅱ",
    ["ShySkillReportII"] = "害羞技能报告II",
    ["ComicalSkillReportII"] = "逗趣技能报告II",
    ["CleverSkillReportII"] = "机敏技能报告Ⅱ",
    ["UpdateDisk"] = "更新盘",
    ["UpdateUnit"] = "更新单元",
    -- 采掘效率（英文/繁中客户端）
    ["MiningEfficiency(Cash)"] = "采掘效率 (资金)",
    ["MiningEfficiency(Funds)"] = "采掘效率 (资金)",
    ["MiningEfficiency(TechReport)"] = "采掘效率 (技术报告)",
    ["MiningEfficiency(TrainingReport)"] = "采掘效率 (训练报告)",
}

-- 别名表统一去冒号后再查：同一件装备在不同语言/版本里
-- 「物理型装备:传感器」和「物理型装备传感器」都出现过，冒号不该影响匹配。
local SHOP_ALIAS_NORM = {}
for k, v in pairs(SHOP_ALIASES) do
    local nk = norm(k):gsub(":", "")
    if not SHOP_ALIAS_NORM[nk] then SHOP_ALIAS_NORM[nk] = v end
end

local function canon_key(s)
    return (norm(s):gsub(":", ""))
end

local function canon_shop_name(name)
    local n = canon_key(name)
    local alias = SHOP_ALIAS_NORM[n]
    if alias then return canon_key(alias) end
    -- 商店 MasterData 偶尔仍是繁體：先做最小的术语转换，再走别名/包含匹配
    n = n:gsub("報告", "报告")
        :gsub("聖遺物", "圣遗物")
        :gsub("結晶", "结晶")
        :gsub("攻擊", "攻击")
        :gsub("防禦", "防御")
        :gsub("行動速度", "行动速度")
        :gsub("暴擊率", "暴击率")
        :gsub("可愛", "可爱")
        :gsub("聰慧", "聪慧")
        :gsub("機敏", "机敏")
        :gsub("專用", "专用")
        :gsub("裝備", "装备")
        :gsub("傳感器", "传感器")
        :gsub("驅動器", "驱动器")
        :gsub("電池", "电池")
        :gsub("噴氣", "喷气")
        :gsub("發動機", "发动机")
        :gsub("單元", "单元")
        :gsub("磁碟", "磁盘")
        :gsub("盤", "盘")
    alias = SHOP_ALIAS_NORM[n]
    if alias then return canon_key(alias) end
    return n
end


-- 读余额：直接定位 OreAmount/AmountText（0 也要能读出来）
local function ore_now()
    local s = tostring(text("OreAmount/AmountText") or "")
    s = s:gsub("[,%s]", "")
    local n = tonumber(s)
    if n then return n end
    return ore()
end
-- 读「今日购买次数:X/Y」里的 X —— 用户确认过：分子是可购买次数
local function daily_available()
    for _, s in ipairs(texts()) do
        local a, b = tostring(s):match("今日购买次数[:：]%s*(%d+)%s*/%s*(%d+)")
        if a then return tonumber(a), tonumber(b) end
    end
    return -1, -1
end
local function row_by_name(rows, name)
    local target = canon_shop_name(name)
    for _, r in ipairs(rows) do
        if canon_shop_name(r.name) == target then return r end
    end
    -- 宽松匹配：包含关系（去掉括号内容再比）
    local bare = target:gsub("%(.-%)", "")
    for _, r in ipairs(rows) do
        local rn = canon_shop_name(r.name)
        if rn ~= "" and (rn:find(bare, 1, true) or bare:find(rn, 1, true)) then return r end
    end
    return nil
end

-- 满级判定：Maxed 字段在列表刷新的瞬间可能还是旧值，
-- 只要等级已经读到上限（value 满级时返回 cap）也算满，避免把满级页误判成未完成。
local function row_is_maxed(r)
    if not r then return false end
    if r.maxed then return true end
    return r.cap ~= nil and r.cap > 0 and r.value ~= nil and r.value >= r.cap
end

-- 倍率就是购买数量：×1 / ×10 / MAX
-- 读倍率：优先按路径读，读不到再全表搜
local function mult_now()
    local s = tostring(text("MagnificationSwitchButtonContainer/Button Variant Switch/Container/MagnificationText") or "")
    if s ~= "" then return s end
    return tostring(multiplier())
end

-- 点完子类后等列表渲染出来
local function wait_rows(variant, timeout)
    local n = math.floor((timeout or 3.0) / 0.25)
    for i = 1, n do
        local rows = shop_rows(variant)
        if #rows > 0 then return rows end
        wait(0.25)
    end
    return shop_rows(variant)
end

-- 整页是否全部满级。刚买完时列表会刷新，读一次可能是旧/空快照，
-- 所以最多读 2 次，任一次确认全满就算满（避免误报「仍有未满商品」）。
local function page_all_maxed(variant)
    for attempt = 1, 2 do
        local rows = shop_rows(variant)
        if #rows > 0 then
            local all = true
            for _, row in ipairs(rows) do
                if not row_is_maxed(row) then all = false; break end
            end
            if all then return true end
        end
        if attempt == 1 then wait(1.2) end
    end
    return false
end
-- 当前倍率缓存：避免每次都读界面、来回切换
local cur_mult = nil

-- 「刷到目标完成」模式的状态：本次商店每个商品的目标/当前等级/是否达标
--   SHOP_TRACK[name]           = { target=…, cur=…, met=true/false }  等级商品
--   SHOP_TRACK["daily:"..子类]  = { met=true/false }                    每日商品
--   SHOP_TRACK[name] = { skip = true }                                商店里没有这个商品（未解锁）
local SHOP_TRACK = {}
-- 跨本次游戏会话的调装缓存：已经满级的商品/整页不再反复翻。
-- 不写文件，重启游戏后重新探测一次；同一会话内进多次商店直接跳过。
local SHOP_CACHE = { maxed = {}, pages = {}, levels = {}, area = nil }
local SHOP_UNRESOLVED = false
local SHOP_PAGES_SEEN = 0
local SHOP_PAGES_EXPECTED = 0
-- 跨轮进度：连续几轮等级都没涨就停，避免永远刷不完
local SHOP_PROGRESS = { last = nil, stall = 0 }

-- 跨轮记录“最后已知等级”。页缓存会跳过整页，如果进度签名只用本轮
-- SHOP_TRACK，缓存页会从总和里消失，看起来像“没进展”（实测误停 3 轮）。
local function record_level(key, cur)
    if not key or not cur or cur <= 0 then return end
    local old = SHOP_CACHE.levels[key]
    if not old or cur > old then SHOP_CACHE.levels[key] = cur end
end

local function ensure_multiplier(mode)
    local function is_want(cur)
        if mode == 1 then return cur == "×1" end
        if mode == 10 then return cur == "×10" end
        return cur:find("MAX") ~= nil
    end

    -- 缓存命中：直接返回，不碰界面
    if cur_mult == mode then return true end

    for i = 1, 5 do
        local cur = mult_now()
        if is_want(cur) then
            cur_mult = mode
            return true
        end

        switch_multiplier()
        -- 文本扫描约 1.5 秒一次：等数值真的变化，别急着再点
        local changed = false
        for j = 1, 10 do
            wait(0.3)
            local now = mult_now()
            if now ~= cur then
                changed = true
                break
            end
        end
        if not changed then
            log("倍率点击后没有变化（仍是 " .. cur .. "），可能按钮没生效")
            cur_mult = nil
            return false
        end
    end

    local fin = mult_now()
    log("倍率切换失败：当前 " .. fin .. "，想要 " .. tostring(mode))
    cur_mult = nil
    return false
end

-- 购买一次并验证：矿必须减少才算成功
local function buy_once(name, variant, mode)
    local rows = shop_rows(variant)
    local r = row_by_name(rows, name)
    if not r or (r.buy or "") == "" then
        log("找不到购买按钮: " .. name)
        return false, -1
    end
    -- ×1 也要确认倍率：之前买过 ×10 / MAX 后，界面倍率不会自动回到 ×1，
    -- 不切就点会把「想买 1 次」变成买满，余额自然对不上。
    -- 读不到倍率（cur_mult=nil，比如界面刚刷新）时不强切，沿用原逻辑。
    if mode ~= 1 or (cur_mult ~= nil and cur_mult ~= mode) then
        if not ensure_multiplier(mode) then
            if mode ~= 1 then
                log("倍率切换失败，改用 ×1")
                mode = 1
            end
            if not ensure_multiplier(1) then
                log("无法确认 ×1 倍率，放弃这次购买")
                return false, -1
            end
        end
    end
    local before = ore_now()
    click(r.buy)
    wait(0.9)
    local after = ore_now()
    local ok = (before >= 0 and after >= 0 and after < before)
    return ok, after
end

-- 每日：买固定次数，连续 2 次没扣钱就停
local function buy_times(name, variant, times)
    local done = 0
    local stall = 0
    for i = 1, times do
        local ok, after = buy_once(name, variant, 1)
        if ok then
            done = done + 1
            stall = 0
        else
            stall = stall + 1
            log(string.format("%s：第 %d 次没买成（连续 %d）", name, i, stall))
            if stall >= 2 then break end
        end
        if after == 0 then
            log("矿已用尽")
            break
        end
    end
    if done > 0 then
        log(string.format("%s 已购买 %d 次", name, done))
    end
    return done
end

-- 等级商品：买到目标等级，或连续 2 次矿没减少
-- 返回值：购买次数、是否达标、最终等级（顺带把状态记进 SHOP_TRACK，供「目标完成」模式判断）
local function buy_until_level(name, variant, target, useMax, track_key)
    local done = 0
    local stall = 0
    local missing = 0
    local max_failed = false   -- MAX / ×1 都买不起：别再切回高倍率反复试
    local cur = -1
    local maxed = false
    for i = 1, 40 do
        local r = row_by_name(shop_rows(variant), name)
        if not r then
            -- 刚买完列表会刷新，行可能瞬间读不到：等一下再读，别直接当成没货
            missing = missing + 1
            if missing >= 3 then
                log("找不到商品行: " .. name)
                break
            end
            wait(0.5)
        elseif (r.buy or "") == "" then
            -- 没有购买按钮通常就是满级（LvMAX 覆盖层）；先按满级处理，读不到再重试
            cur = r.value
            maxed = row_is_maxed(r)
            if maxed then
                log(string.format("%s 已满级 %s/%s", name, tostring(cur), tostring(r.cap)))
                break
            end
            missing = missing + 1
            if missing >= 3 then
                log("找不到购买按钮: " .. name)
                break
            end
            wait(0.5)
        else
            missing = 0
            cur = r.value
            maxed = row_is_maxed(r)
            if maxed or (cur >= 0 and cur >= target) then
                log(string.format("%s 已达标 %d/%d", name, cur, target))
                break
            end
            local need = target - cur
            local mode
            if max_failed then
                mode = 1
            elseif useMax then
                mode = "MAX"
            else
                mode = need >= 10 and 10 or 1
            end
            local ok, after = buy_once(name, variant, mode)
            -- MAX / ×10 买不起整档时退回 ×1：余额常常只够再买一次，
            -- 直接判「没买成」会留下一点矿，然后触发离开确认弹窗。
            if not ok and mode ~= 1 then
                log(string.format("%s 用 %s 没买成，退回 ×1 再试", name, tostring(mode)))
                ok, after = buy_once(name, variant, 1)
                if not ok then max_failed = true end
            end
            done = done + 1
            if ok then
                stall = 0
            else
                stall = stall + 1
                log(string.format("%s 没买成（连续 %d）", name, stall))
                if stall >= 2 then break end
            end
            if after == 0 then
                log("矿已用尽")
                break
            end
        end
    end
    -- 最后一次买完就 break（矿用尽）时 cur 还是买入前的旧值，这里重读一次再判达标
    do
        local rows2 = shop_rows(variant)
        local r2 = row_by_name(rows2, name)
        if r2 then
            cur = r2.value
            maxed = row_is_maxed(r2)
        end
    end
    local met = maxed or (cur >= 0 and cur >= target)
    SHOP_TRACK[track_key or name] = { target = target, cur = cur, met = met }
    if track_key then record_level(track_key, cur) end
    return done, met, cur
end

-- 按权重把 total 个名额分给 items，最大余数法保证刚好用完
local function split_by_weight(items, total)
    local alloc = {}
    if total <= 0 then return alloc end
    local W = 0
    for _, it in ipairs(items) do W = W + (it.weight or 0) end
    if W <= 0 then return alloc end
    local rem = {}
    local used = 0
    for i, it in ipairs(items) do
        local exact = total * (it.weight or 0) / W
        local n = math.floor(exact)
        alloc[it.name] = n
        used = used + n
        rem[#rem + 1] = { name = it.name, frac = exact - n, order = i }
    end
    table.sort(rem, function(a, b)
        if math.abs(a.frac - b.frac) > 1e-9 then return a.frac > b.frac end
        return a.order < b.order
    end)
    local left = total - used
    local k = 1
    while left > 0 and #rem > 0 do
        alloc[rem[k].name] = alloc[rem[k].name] + 1
        left = left - 1
        k = k + 1
        if k > #rem then k = 1 end
    end
    return alloc
end
-- 每日：组内「可购买次数」按权重分配
local function buy_daily(sub, rows, variant)
    local avail = daily_available()
    if avail <= 0 then
        log("该子类可购买次数为 " .. tostring(avail) .. "，跳过")
        -- 次数读不出来（-1）时不计入目标，免得永远判不完成
        if avail < 0 then
            SHOP_TRACK["daily:" .. tostring(sub.name)] = { skip = true }
        else
            SHOP_TRACK["daily:" .. tostring(sub.name)] = { met = true }
        end
        return 0
    end

    local pool = {}
    for _, x in ipairs(sub.items) do
        if x.enabled then
            pool[#pool + 1] = { name = x.name, weight = (x.percent or 0) }
        end
    end
    if #pool == 0 then
        SHOP_TRACK["daily:" .. tostring(sub.name)] = { skip = true }
        return 0
    end

    local alloc = split_by_weight(pool, avail)
    local parts = {}
    for _, x in ipairs(pool) do
        parts[#parts + 1] = string.format("%s×%d", x.name, alloc[x.name] or 0)
    end
    log(string.format("%s 可购买 %d，分配：%s", sub.name, avail, table.concat(parts, " / ")))

    local total = 0
    for _, x in ipairs(pool) do
        local n = alloc[x.name] or 0
        if n > 0 and row_by_name(rows, x.name) then
            total = total + buy_times(x.name, variant, n)
            mark_done(x.name)
        end
        if ore_now() <= 0 then break end
    end
    -- 每日商品：当天可购买次数买完就算完成
    SHOP_TRACK["daily:" .. tostring(sub.name)] = { met = (avail - total) <= 0 }
    return total
end

local function buy_sub(catKey, sub, rows, variant, page_key)
    if catKey == "daily" then
        return buy_daily(sub, rows, variant)
    end

    local total = 0
    page_key = page_key or catKey
    log(string.format("进入 buy_sub %s，商品数=%d", sub.name, #sub.items))
    for _, it in ipairs(sub.items) do
        local track_key = page_key .. ":" .. tostring(it.name)
        log(string.format("  · %s enabled=%s done=%s", tostring(it.name), tostring(it.enabled), tostring(item_done(track_key)))) 
        if it.enabled and item_done(track_key) then
            -- 本次商店已处理过，跳过重复查询
        elseif it.enabled and row_by_name(rows, it.name) then
            local row = row_by_name(rows, it.name)
            local target = it.max and row.cap or it.target
            if not target or target <= 0 then target = row.cap end
            local cur = row.value
            record_level(track_key, row.maxed and row.cap or cur)
            if not target or target <= 0 then
                -- 等级上限读不到（列表刷新/未解锁）：跳过，别用 -1 当目标去买
                log("读不到等级上限，跳过: " .. it.name)
                SHOP_TRACK[track_key] = { skip = true }
            elseif row_is_maxed(row) or (cur >= 0 and cur >= target) then
                log(string.format("已达标 %s（%d/%d）", it.name, cur, target))
                SHOP_TRACK[track_key] = { target = target, cur = cur, met = true }
            else
                log(string.format("%s %d→%d 开始购买", it.name, cur, target))
                total = total + buy_until_level(it.name, variant, target, it.max, track_key)
            end
            mark_done(track_key)
        elseif it.enabled then
            local names = {}
            for _, rr in ipairs(rows) do names[#names + 1] = rr.name end
            log("没找到商品行: " .. it.name .. " | 实际: " .. table.concat(names, ", "))
            -- 商店里没有这个商品（没解锁 / 换期了）：不计入目标，避免永远刷不完
            SHOP_TRACK[track_key] = { skip = true }
        end
        if ore_now() <= 0 then break end
    end
    return total
end

-- 单页处理完配置目标后，把该页剩余未满商品也买掉。
-- 这样不需要第二轮 spend_rest / spend_all_rest 反复翻页。
local function buy_page_rest(rows, variant)
    local total = 0
    if not rows or #rows == 0 then return total end
    for _, row in ipairs(rows) do
        if ore_now() <= 0 then break end
        if row and row.name and row.cap and row.cap > 0 and not row_is_maxed(row) then
            log(string.format("本页余额投入 %s（矿 %d）", row.name, ore_now()))
            total = total + buy_until_level(row.name, variant, row.cap, true)
        end
    end
    return total
end

-- 余额灌入所有商品（包括配置里 disabled/enabled=false 的分类）：
-- 只要商店里还有未满级、可购买的等级商品，就一直买到矿尽或全满。
-- 用户要求：调装没升满所有商品前不要离开，也不要剩矿。
local function spend_all_rest(cfg)
    local total = 0
    for _, cat in ipairs(cfg) do
        if TAB[cat.key] and cat.key ~= "daily" then
            local variant = VARIANT[cat.key]
            for si = 1, #cat.subs do
                click(TAB[cat.key])
                wait(0.5)
                click("CategoryButton ScrollView/Content/" .. (si - 1))
                wait(0.5)
                local rows = wait_rows(variant, 2.0)
                for _, row in ipairs(rows) do
                    if ore_now() <= 0 then return total end
                    if row and row.name and row.cap and row.cap > 0 and not row_is_maxed(row) then
                        log(string.format("全商品余额投入 %s（矿 %d）", row.name, ore_now()))
                        total = total + buy_until_level(row.name, variant, row.cap, true)
                    end
                end
            end
        end
    end
    return total
end

-- 余额灌入有等级商品（不离开商店）
local function spend_rest(cfg)
    local total = 0
    for _, cat in ipairs(cfg) do
        if not cat.disabled and TAB[cat.key] then
            local variant = VARIANT[cat.key]
            if cat.key ~= "daily" then
                for si = 1, #cat.subs do
                    local sub = cat.subs[si]
                    if sub.enabled then
                        click(TAB[cat.key])
                        wait(0.6)
                        click("CategoryButton ScrollView/Content/" .. (si - 1))
                        wait(0.6)
                        local rows = wait_rows(variant, 2.0)
                        for _, it in ipairs(sub.items) do
                            if it.enabled and ore_now() > 0 then
                                local row = row_by_name(rows, it.name)
                                if row and row.cap and row.cap > 0 and not row_is_maxed(row) then
                                    log(string.format("余额投入 %s（矿 %d）", it.name, ore_now()))
                                    total = total + buy_until_level(it.name, variant, row.cap, true)
                                end
                            end
                        end
                        if ore_now() <= 0 then return total end
                    end
                end
            end
        end
    end
    return total
end

-- ============================================================
-- 离开商店时的「还有龙宫矿没花完」确认弹窗
--   点「完成」后游戏会弹 TextModalWindow：
--     Ok Button Variant     = 结束 / 暂时离开（确认离开）
--     Cancel Button Variant = 取消（回到商店）
--   旧逻辑点完「完成」就当已经走了，弹窗一直挂着，
--   shop() 协程又已经结束，C# 侧 ShopTick 也不再动作 → 整个流程卡死。
-- ============================================================
local function is_dialog_path(p)
    p = p or ""
    return p:find("TextModalWindow", 1, true) ~= nil
        or p:find("ModalFrame", 1, true) ~= nil
        or p:find("/Dialog", 1, true) ~= nil
end

local function dialog_buttons()
    local out = {}
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        if is_dialog_path(p) then out[#out + 1] = b end
    end
    return out
end

-- which = "end"：确认离开（Ok / 结束 / 暂时离开）
-- which = "cancel"：留在商店（取消）
local function find_dialog_button(which)
    local order
    if which == "cancel" then
        order = { "取消", "キャンセル", "Cancel", "关闭" }
    else
        order = { "结束", "暂时离开", "确定", "確認", "确认", "確定", "OK", "Ok", "ok", "はい" }
    end
    -- 1) 弹窗内按按钮文字找（Ok 的文字可能是「结束」也可能是「暂时离开」）
    for _, b in ipairs(dialog_buttons()) do
        local lab = strip_tags(b.label or "")
        if lab ~= "" then
            for _, w in ipairs(order) do
                if lab == w then return b.path end
            end
        end
    end
    -- 2) 兜底按通用按钮路径
    for _, b in ipairs(dialog_buttons()) do
        local p = b.path or ""
        if which == "cancel" and p:find("Cancel Button Variant", 1, true) then return p end
        if which ~= "cancel" and p:find("Ok Button Variant", 1, true) then return p end
    end
    return nil
end

local dialog_dumped = false
local function dump_dialog()
    local txt, btn = {}, {}
    for _, t in ipairs(text_items and text_items() or {}) do
        local p = t.path or ""
        if is_dialog_path(p) then
            local s = strip_tags(t.text or "")
            if s ~= "" then txt[#txt + 1] = s end
        end
    end
    for _, b in ipairs(dialog_buttons()) do
        btn[#btn + 1] = string.format("%s<%s>", strip_tags(b.label or "?"), b.path or "")
    end
    tr("确认弹窗内容：%s | 按钮：%s", table.concat(txt, " / "), table.concat(btn, " / "))
end

local function shop_visible()
    return screen() == "调装商店"
end

local function dialog_visible()
    return find_dialog_button("end") ~= nil or find_dialog_button("cancel") ~= nil
end

-- 点弹窗按钮；on_clicked 在同一次 resume 里执行（用于「离开瞬间」写停止原因）。
-- 返回 true = 点完弹窗已经消失。
local function click_dialog_button(p, on_clicked)
    click(p)
    -- 离开商店的瞬间 C# 会清掉 shop 协程，之后的代码不会再执行；
    -- 需要「停止/提醒」时必须在这里、同一次 resume 里做完。
    if on_clicked then on_clicked() end
    wait(1.5)
    if dialog_visible() then
        -- 指针点被 CanvasGroup 拦掉时，直接触发 onClick
        if click_direct then
            log("弹窗按钮普通点击没生效，改用直接 onClick")
            pcall(click_direct, p)
            wait(1.5)
        end
    end
    return not dialog_visible()
end

-- 进店时处理已经挂着的弹窗。
--   · 带「取消」的是「还有货币没花完」离开确认 → 点取消回商店继续买；
--   · 只有 OK 的是「每日兑换奖励量已更新」这类通知 → 点掉后继续买，别当成离开确认。
-- 返回 false = 点掉后已经不在商店（本轮直接结束）。
local function clear_stale_shop_dialog()
    local cancel = find_dialog_button("cancel")
    if cancel then
        if not dialog_dumped then dialog_dumped = true; dump_dialog() end
        tr("发现商店确认弹窗，点「取消」继续购买")
        click_dialog_button(cancel)
        return shop_visible()
    end
    local ok = find_dialog_button("end")
    if ok then
        if not dialog_dumped then dialog_dumped = true; dump_dialog() end
        tr("发现商店通知弹窗，点「确认」后继续购买")
        click_dialog_button(ok)
        return shop_visible()
    end
    return true
end

-- 点「完成」离开商店，并把随之出现的弹窗处理掉。
-- kind="end"  ：确认离开（点「结束 / 暂时离开」）
-- kind="keep" ：点「取消」留在商店（还有东西可买时用）
-- on_left      ：确认离开的同一帧执行（必须在这里 stop_all，见下）
-- expect_dialog：有余额，点「完成」后预期会弹确认窗
-- 返回 true = 已经离开调装商店界面
local function leave_shop_checked(kind, on_left, expect_dialog)
    kind = kind or "end"
    local clicked_leave = false
    local idle = 0
    local back_tries = 0

    local function has_confirm()
        return find_dialog_button("cancel") ~= nil
    end

    local function click_leave_once()
        log("点「完成」离开商店")
        if leave_shop() then
            clicked_leave = true
        elseif shop_visible() and back_tries < 2 then
            -- 「完成」按钮找不到（有些版本没有）才用左上返回兜底
            log("找不到「完成」按钮，点左上返回兜底")
            click("HeaderUi/LeftTop/Title/BackButton")
            back_tries = back_tries + 1
            clicked_leave = true
        end
        -- 没余额（预期不弹窗）时点完「完成」就等于已提交离开。
        -- 必须立刻写停止原因：等下一次 wait 回来时协程可能已经被 C# 清掉。
        if clicked_leave and on_left and not expect_dialog then on_left() end
        wait(1.2)
    end

    for i = 1, 20 do
        if not shop_visible() and not dialog_visible() then return true end

        local p = find_dialog_button(kind)
        if p then
            if not dialog_dumped then dialog_dumped = true; dump_dialog() end
            if kind == "keep" then
                tr("商店确认弹窗：点「取消」留在商店")
                click_dialog_button(find_dialog_button("cancel"))
                return false
            end
            if has_confirm() then
                -- 「还有货币没花完」确认窗：Ok = 结束，Cancel = 取消
                tr("商店确认弹窗：点「结束」离开")
                click_dialog_button(p, on_left)
                if not shop_visible() then return true end
                -- 没点掉/没离开就继续循环重试
            else
                -- 只有 OK 的通知弹窗：点掉后继续尝试离开，绝不能在这里写停止原因
                tr("商店通知弹窗：点「确认」后继续离开")
                click_dialog_button(p)
                if not shop_visible() then
                    -- 少数版本离开确认也只有一个 OK：点了就真的离开了，停止别漏
                    if on_left then on_left() end
                    return true
                end
                -- 原来的「完成」点击很可能被通知弹窗吃掉了，下一轮重新点
                clicked_leave = false
            end
        elseif not clicked_leave then
            click_leave_once()
        else
            idle = idle + 1
            if idle >= 4 and back_tries < 2 then
                log("点「完成」后界面没有变化，点左上返回兜底")
                click("HeaderUi/LeftTop/Title/BackButton")
                back_tries = back_tries + 1
                if on_left and not expect_dialog then on_left() end
                idle = 0
            end
            wait(0.6)
        end
    end

    if kind == "keep" then return false end
    return not shop_visible() and not dialog_visible()
end

-- 离开前尽量把余额花光：扫全部页签（含配置里 disabled / 未勾选的商品）。
-- 用户要求：只要还有能升级的商品，就不要带着余额离开。
-- 本次商店已经确认所有页都满级时直接跳过，避免每次离开都多花几十秒翻页。
local function spend_before_leave(cfg, why)
    local n = 0
    if ore_now() <= 0 then return n end

    local unknown = 0
    for _, cat in ipairs(cfg) do
        if TAB[cat.key] and cat.key ~= "daily" then
            for si = 1, #cat.subs do
                if not SHOP_CACHE.pages[cat.key .. ":" .. si] then unknown = unknown + 1 end
            end
        end
    end
    if unknown == 0 then
        log(string.format("%s：余额 %d，但所有页已确认满级，无可购买", why, ore_now()))
        return n
    end

    -- 若有残留弹窗先取消，否则后面的点击都被挡住
    local cancel = find_dialog_button("cancel")
    if cancel then click_dialog_button(cancel) end
    log(string.format("%s：余额 %d，离开前扫一遍还能升级的商品", why, ore_now()))
    n = n + spend_all_rest(cfg)
    wait(0.5)
    log(string.format("%s：离开前投入完成（购买 %d 次），余额 %d", why, n, ore_now()))
    return n
end

-- ============================================================
-- 「刷到目标完成」模式
--   loops_mode = 目标完成 时，不再按 loops 次数停，而是每轮商店结束后检查
--   所有启用目标（等级商品到目标等级 / 每日次数买完）是否都达成：
--     · 全达成        → 停止
--     · 连续 3 轮没进展 → 停止（防止目标不可达时永远刷）
--     · 达到 loops 上限 → 停止（loops 作为安全上限保留）
--   loops_mode = 目标完成（不设上限） 时：
--     · 全达成        → 停止
--     · 不再看连续无进展，也不看 loops 上限
--     · 只适合「只打得过第一场、靠每轮矿慢慢提升」这种长线刷法，手动停止
-- ============================================================
local function loops_until_done()
    local mode = param and param("loops_mode") or ""
    return mode ~= "" and mode:find("目标", 1, true) ~= nil
end

local function loops_no_limit()
    local mode = param and param("loops_mode") or ""
    return mode:find("不设上限", 1, true) ~= nil or mode:find("无上限", 1, true) ~= nil
end

-- 汇总目标完成情况：all_done, 已达成数, 总数, 未达成明细
local function shop_targets_summary(cfg)
    local doneN, totalN, missing = 0, 0, {}
    for _, cat in ipairs(cfg) do
        if not cat.disabled then
            for si, sub in ipairs(cat.subs) do
                if sub.enabled then
                    if cat.key == "daily" then
                        local st = SHOP_TRACK["daily:" .. tostring(sub.name)]
                        if not (st and st.skip) then
                            totalN = totalN + 1
                            if st and st.met then
                                doneN = doneN + 1
                            else
                                missing[#missing + 1] = sub.name .. "(每日次数)"
                            end
                        end
                    else
                        local page_key = cat.key .. ":" .. si
                        for _, it in ipairs(sub.items) do
                            if it.enabled then
                                local st = SHOP_TRACK[page_key .. ":" .. tostring(it.name)]
                                if not (st and st.skip) then
                                    totalN = totalN + 1
                                    -- 整页缓存为满级时 buy_sub 不会被调用（也就没有 st），
                                    -- 这种页必须算达标，否则第二次进店会把已满目标误判成未完成。
                                    if (st and st.met) or (not st and SHOP_CACHE.pages[page_key]) then
                                        doneN = doneN + 1
                                    else
                                        missing[#missing + 1] = string.format("%s(%s/%s)",
                                            it.name,
                                            st and tostring(st.cur) or "?",
                                            st and tostring(st.target) or "?")
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return totalN > 0 and doneN >= totalN, doneN, totalN, missing
end

-- 进度签名：所有商品“最后已知等级”之和（这一轮有没有变强）。
-- 必须用跨轮缓存而不是本轮 SHOP_TRACK：页缓存跳过后，被跳过的页会从
-- 本轮总和里消失，总和反而变小，连续 3 轮就会误报“没有进展”。
local function shop_progress_sig()
    local sig = 0
    for _, lv in pairs(SHOP_CACHE.levels) do
        if lv and lv > 0 then sig = sig + lv end
    end
    return sig
end

-- 商店收尾：还有轮次就离开商店继续，轮次跑完就停下等待
local function finish_shop(why)
    local done, target = loops_done(), loops_target()
    local cfg = cfg_shop()
    local all_done, doneN, totalN, missing = shop_targets_summary(cfg)

    -- 先决定这次是「停止」还是「继续下一轮」，再离开商店。
    -- 原因：点完「完成/结束」后商店一消失，C# 就会清掉 shop 协程，
    -- 之后再执行的 stop_all 不会再跑到（实测目标 30/30 却没停、没提醒）。
    local stop_msg = nil
    local continue_tr = nil
    local continue_log = nil

    if loops_until_done() then
        if totalN == 0 then
            log("目标完成模式：没有可统计的目标，回退到固定次数逻辑")
        elseif all_done then
            stop_msg = string.format("%s；目标全部完成（%d/%d）", why, doneN, totalN)
        elseif loops_no_limit() then
            -- 不设上限：不看连续无进展，也不看 loops。
            -- 只打得过第一场时，每轮矿可能只够升几级，甚至连续几轮都看不到进度；
            -- 这时候停下来就违背了「靠第一场的矿慢慢提升」的用法。
            local miss = table.concat(missing, "、")
            continue_tr = string.format("目标 %d/%d（不设上限），继续刷取；未完成：%s",
                doneN, totalN, miss)
        else
            local sig = shop_progress_sig()
            local ore_empty = (ore_now() <= 0)
            if ore_empty then
                -- 矿见底直接离开时，剩余页没读，不能把“没数据”算成“没进展”；
                -- 清零 stall，下一轮攒矿再判定，避免重新引入误停。
                SHOP_PROGRESS.last = sig
                SHOP_PROGRESS.stall = 0
            elseif SHOP_PROGRESS.last == nil or sig > SHOP_PROGRESS.last then
                SHOP_PROGRESS.last = sig
                SHOP_PROGRESS.stall = 0
            else
                SHOP_PROGRESS.stall = SHOP_PROGRESS.stall + 1
            end
            local miss = table.concat(missing, "、")
            if SHOP_PROGRESS.stall >= 3 then
                stop_msg = string.format("连续 %d 轮没有进展（目标 %d/%d，本轮：%s），已停止。未完成：%s",
                    SHOP_PROGRESS.stall, doneN, totalN, tostring(why), miss)
            elseif target > 0 and done >= target then
                stop_msg = string.format("达到循环上限 %d 次，目标 %d/%d 未完成：%s", target, doneN, totalN, miss)
            else
                continue_tr = string.format("目标 %d/%d，未完成：%s；继续下一轮", doneN, totalN, miss)
            end
        end
    end

    if not stop_msg and not continue_tr then
        if target > 0 and done < target then
            continue_log = string.format("进度 %d/%d，继续下一轮", done, target)
        else
            stop_msg = string.format("%s；已完成 %d/%d 轮", why, done, target)
        end
    end

    local final_stop = stop_msg and (stop_msg .. "，已点「结束」退出商店") or nil
    -- 关键：只有点「完成」服务器才结算消耗；有余额时游戏会弹确认窗。
    log(why .. "；点「完成」提交消耗")
    local stopped = false
    local function stop_once(text)
        if stopped then return end
        stopped = true
        stop_all(text)
    end
    local left = leave_shop_checked("end",
        final_stop and function() stop_once(final_stop) end or nil,
        ore_now() > 0)

    if final_stop then
        if left then
            stop_once(final_stop)
        else
            stop_once(final_stop .. "（但未能离开商店，请手动处理）")
        end
        return
    end
    if not left then
        -- 离不开就明确停下并写原因，别让协程静默结束、规则又进不了商店分支
        tr("点「完成」后仍停在调装商店（确认弹窗可能没点掉）")
        stop_all(why .. "；点「完成」后仍停在调装商店（确认弹窗没点掉），请手动处理")
        return
    end

    tr("已离开调装商店（消耗已提交）")
    if continue_tr then
        tr("%s", continue_tr)
    else
        log(continue_log or string.format("进度 %d/%d，继续下一轮", done, target))
    end
end
function shop()
    local cfg = cfg_shop()
    SHOP_TRACK = {}

    -- 调装商品等级上限会随区域层级变化：每个层级第一次进店必须重新探测一次。
    local area_now = area_current()
    if not area_now or area_now <= 0 then area_now = area_want() end
    local area_tier = math.floor((tonumber(area_now) or 0) / 10)
    if SHOP_CACHE.area ~= area_tier then
        SHOP_CACHE.area = area_tier
        SHOP_CACHE.maxed = {}
        SHOP_CACHE.pages = {}
        SHOP_CACHE.levels = {}
        SHOP_PROGRESS.last = nil
        SHOP_PROGRESS.stall = 0
        log(string.format("调装缓存：区域层级 %d 首次进入，清空满级/等级缓存", area_tier))
    end

    log("商店开始，类别数 " .. tostring(#cfg))
    log(string.format("诊断：倍率=%s | 矿=%d", tostring(multiplier()), ore_now()))

    -- 进店时可能挂着弹窗：带取消的离开确认点取消继续买；
    -- 只有 OK 的通知（每日兑换奖励量已更新等）点掉后继续买。
    if not clear_stale_shop_dialog() then
        -- 残留确认弹窗被点掉后已经不在商店：这也算本轮结束，
        -- 固定次数模式必须走 finish_shop 检查轮次上限。
        log("弹窗点掉后已不在商店，本轮结束")
        finish_shop("商店弹窗处理后已不在商店")
        return
    end

    ensure_multiplier(1)
    wait(0.6)

    -- 右上角已经没钱：不再翻页找可买商品，直接提交离开。
    if ore_now() <= 0 then
        log("矿=0，直接离开商店")
        finish_shop("矿已用尽")
        return
    end

    local bought = 0
    SHOP_UNRESOLVED = false
    SHOP_PAGES_SEEN = 0
    SHOP_PAGES_EXPECTED = 0
    for _, cat in ipairs(cfg) do
        if not cat.disabled and TAB[cat.key] then
            for _, sub in ipairs(cat.subs) do
                if sub.enabled then SHOP_PAGES_EXPECTED = SHOP_PAGES_EXPECTED + 1 end
            end
        end
    end
    for _, cat in ipairs(cfg) do
        if not cat.disabled and TAB[cat.key] then
            -- 整个大类都缓存为满级时，连页签都不点
            local any_page = false
            for si = 1, #cat.subs do
                if cat.subs[si].enabled and not SHOP_CACHE.pages[cat.key .. ":" .. si] then
                    any_page = true
                end
            end
            if any_page then
                click(TAB[cat.key])
                wait(0.8)
                local variant = VARIANT[cat.key]
                wait_rows(variant, 2.0)
                for si = 1, #cat.subs do
                    local sub = cat.subs[si]
                    local page_key = cat.key .. ":" .. si
                    if not sub.enabled then
                        -- 配置里没勾选的子类不翻
                    elseif SHOP_CACHE.pages[page_key] then
                        SHOP_PAGES_SEEN = SHOP_PAGES_SEEN + 1
                        log(string.format("%s/%s 已满，缓存跳过", cat.key, sub.name))
                    else
                        SHOP_PAGES_SEEN = SHOP_PAGES_SEEN + 1
                        click("CategoryButton ScrollView/Content/" .. (si - 1))
                        wait(0.6)
                        local rows = wait_rows(variant, 3.0)
                        log(string.format("%s/%s 行数=%d", cat.key, sub.name, #rows))
                        if #rows > 0 then
                            local page_bought = buy_sub(cat.key, sub, rows, variant, page_key)
                            bought = bought + page_bought
                            -- 矿已经见底：不再解析本页/切后续页签，直接提交离开。
                            -- 右上角显示没钱时继续翻页/找可买商品只会拖慢。
                            if ore_now() <= 0 then
                                finish_shop("矿已用尽")
                                return
                            end
                            -- 这一页买过东西时先让升级动画播完，再读页状态/切下一个页签。
                            -- 之前去掉固定 wait(0.5) 后，解析和下一次点击会卡在动画中间，
                            -- 表现就是升级动画“卡一下”。
                            if page_bought > 0 then wait(0.6) end
                            -- 重新读一遍，确认是不是真的全满；旧 rows 不能代表购买后的状态
                            if page_all_maxed(variant) then
                                SHOP_CACHE.pages[page_key] = true
                            elseif ore_now() > 0 then
                                SHOP_UNRESOLVED = true
                                log(string.format("%s/%s 仍有未满商品", cat.key, sub.name))
                            end
                        else
                            SHOP_UNRESOLVED = true
                            log(string.format("%s/%s 没读到商品行，不能判定完成", cat.key, sub.name))
                        end
                    end
                end
            else
                SHOP_PAGES_SEEN = SHOP_PAGES_SEEN + #cat.subs
                log(string.format("%s 整类已满，缓存跳过", cat.key))
            end
        end
    end

    local left = ore_now()
    if left > 0 then
        log(string.format("所有页面已处理，余额 %d", left))
    end

    -- 完成标准是“配置目标全部完成”，不是“所有页面都满级”。
    local cfg_now = cfg_shop()
    local all_done, doneN, totalN, missing = shop_targets_summary(cfg_now)
    if totalN > 0 and all_done then
        -- 目标刚好升满时常常还会剩一点矿：离开前把其余分类里
        -- 还能买的等级商品也扫一遍，避免“目标完成但余额未花”。
        if ore_now() > 0 then
            log(string.format("配置目标已完成，仍有余额 %d，扫描其余可买商品", ore_now()))
            bought = bought + spend_before_leave(cfg_now, "配置目标已完成")
        end
        local msg = string.format("调装商店配置目标全部完成（%d/%d），余额 %d", doneN, totalN, ore_now())
        log(msg)
        -- 点「完成」提交消耗；有余额时会弹确认窗，这里会点「结束」确认。
        -- 目标完成要停止：停止原因必须在「点完结束」的同一帧写入，
        -- 因为商店一消失 C# 就会清掉这个协程。
        local stopped = false
        local function stop_once(text)
            if stopped then return end
            stopped = true
            stop_all(text)
        end
        local left_shop = leave_shop_checked("end",
            function() stop_once(msg .. "，已点「结束」退出商店") end,
            ore_now() > 0)
        if left_shop then
            stop_once(msg .. "，已点「结束」退出商店")
        else
            stop_once(msg .. "，但未能离开调装商店（请手动确认）")
        end
        return
    end
    if totalN > 0 and #missing > 0 then
        log("配置目标未完成：" .. table.concat(missing, "、"))
    end

    if SHOP_UNRESOLVED and ore_now() > 0 then
        -- 还有页面没读完或还有未满商品：离开前先把余额尽量花掉，
        -- 再点「完成」；游戏弹「还有货币没花完」确认窗时自动点「结束」。
        -- 注意：这里也必须走 finish_shop，否则固定次数模式的轮次上限会被绕过
        -- （商店有未满但买不起的商品时 SHOP_UNRESOLVED 会一直为 true）。
        log("商店本轮未完成：仍有可买/未读取页面，先把余额花光再离开")
        bought = bought + spend_before_leave(cfg_now, "商店本轮未完成")
        finish_shop(string.format("商店本轮未完成（购买 %d 次，余额 %d）", bought, ore_now()))
        return
    end

    log(string.format("商店处理完成：共购买 %d 次，矿剩余 %d", bought, ore_now()))
    -- 还有余额时同样先扫一遍，真的没东西可买才离开（弹窗会自动点结束）。
    if ore_now() > 0 then
        bought = bought + spend_before_leave(cfg_now, "商店处理完成但仍有余额")
    end
    finish_shop(string.format("商店处理完成（共 %d 次，余额 %d）", bought, ore_now()))
end

-- ===== maze/30_on_screen.lua =====
-- ============================================================
-- 四、异常分支：迷宫没打完就结算了（打不过/撤退）→ 提醒用户，但照常购买
-- ============================================================

local SETTLE_BAD = { "失败", "敗北", "撤退", "中断", "未达成", "未能", "放弃", "败北" }

function on_screen(name)
    if name ~= "迷宫结算" then return end

    -- 先按深度判断：depth == max 就是正常通关。结算页可能保留预加载的
    -- 「战斗失败/撤退」文字，不能据此判失败。
    local depth, maxd
    for _, it in ipairs(text_items()) do
        local p = it.path or ""
        if p:find("MazeSearchResult", 1, true)
            and p:find("/ProgressInfo/Container/Progress/Container/Text", 1, true) then
            local a, b = tostring(it.text or ""):match("(%d+)%s*/%s*(%d+)")
            if a then depth, maxd = tonumber(a), tonumber(b) end
            break
        end
    end
    if depth and maxd and depth >= maxd then
        log(string.format("到达迷宫结算（已完成 %d/%d）", depth, maxd))
        return
    end

    local hits = {}
    for _, s in ipairs(texts()) do
        local str = tostring(s)
        for _, k in ipairs(SETTLE_BAD) do
            if str:find(k, 1, true) then
                hits[#hits + 1] = str
                break
            end
        end
    end

    if #hits > 0 then
        local msg = "迷宫未能通关：" .. table.concat(hits, " / ")
        log(msg)
        -- 迷宫探索的目标是龙宫矿：撤退/失败不影响已获得的矿，
        -- 不再弹 UI 提醒，静默记录即可。
    else
        log("到达迷宫结算（未见失败关键字）")
    end
end

-- ===== maze/40_config.lua =====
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

-- ===== maze/45_helper_meta.lua =====
-- ============================================================
-- AUTO-GENERATED by bot/tools/scoring/char_apply.py
-- source: bot/data/scoring/characters.xlsx；生成时间 2026-12-12 02:49:24
-- 不要手改；改 xlsx 后双击 bot/tools/导入角色评分.cmd。
-- ============================================================

HELPER_META_COUNT = 97

HELPER_META = {
    {
        mid = 100201, pattern = "冒失又纯真的未来王牌", title = "冒失又纯真的未来王牌", name = "桃园梅露", role = "dps",
        roles = { dps = 1.00 },
        tier = "—", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 100301, pattern = "星空乙女的王牌", title = "星空乙女的王牌", name = "桃园梅露", role = "support",
        roles = { support = 1.00 },
        tier = "B", rating = 15, special = 0,
        aliases = {  },
        notes = "辅助（梅露基础）",
    },
    {
        mid = 100302, pattern = "翱翔苍穹的平尾旋", title = "翱翔苍穹的平尾旋", name = "桃园梅露", role = "dps",
        roles = { dps = 1.00 },
        tier = "B", rating = 15, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 100303, pattern = "并肩同行的心意", title = "并肩同行的心意", name = "桃园梅露", role = "support",
        roles = { dps = 0.40, support = 1.00 },
        tier = "EX", rating = 50, special = 10,
        aliases = {  },
        notes = "辅助·护盾/增伤（EN单体）",
    },
    {
        mid = 101201, pattern = "样样通样样松的大小姐队长", title = "样样通样样松的大小姐队长", name = "鸣泷七彩", role = "support",
        roles = { support = 1.00 },
        tier = "—", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 101301, pattern = "全能型统率者", title = "全能型统率者", name = "鸣泷七彩", role = "support",
        roles = { support = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "辅助（七彩）",
    },
    {
        mid = 101302, pattern = "统领苍穹的彩虹号令", title = "统领苍穹的彩虹号令", name = "鸣泷七彩", role = "tank",
        roles = { tank = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = {  },
        notes = "坦克（七彩）",
    },
    {
        mid = 102201, pattern = "疯狂边缘的迷宫宅", title = "疯狂边缘的迷宫宅", name = "月之濑千佑留", role = "tank",
        roles = { tank = 1.00 },
        tier = "—", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 102301, pattern = "博学的迷宫探求者", title = "博学的迷宫探求者", name = "月之濑千佑留", role = "control",
        roles = { control = 1.00 },
        tier = "A", rating = 30, special = 0,
        aliases = {  },
        notes = "控制",
    },
    {
        mid = 102302, pattern = "新春的迷宫研究者", title = "新春的迷宫研究者", name = "月之濑千佑留", role = "tank",
        roles = { tank = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "坦克（千佑留新春）",
    },
    {
        mid = 102303, pattern = "闪耀苍穹的求知学识", title = "闪耀苍穹的求知学识", name = "月之濑千佑留", role = "control",
        roles = { control = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "控制（千佑留）",
    },
    {
        mid = 103201, pattern = "嗜财如命的狂妄少女", title = "嗜财如命的狂妄少女", name = "朽叶拉米", role = "tank",
        roles = { tank = 1.00 },
        tier = "—", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 103301, pattern = "不服输的坚韧少女", title = "不服输的坚韧少女", name = "朽叶拉米", role = "tank",
        roles = { tank = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 103302, pattern = "大吉新年快乐", title = "大吉新年快乐", name = "朽叶拉米", role = "control",
        roles = { control = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "控制（拉米）",
    },
    {
        mid = 103303, pattern = "翱翔苍穹的不屈之翼", title = "翱翔苍穹的不屈之翼", name = "朽叶拉米", role = "support",
        roles = { support = 1.00 },
        tier = "A", rating = 30, special = 0,
        aliases = {  },
        notes = "辅助（拉米）",
    },
    {
        mid = 104201, pattern = "神秘少女", title = "神秘少女", name = "一条白奈", role = "dps",
        roles = { dps = 1.00 },
        tier = "—", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 104301, pattern = "纯白幸运少女", title = "纯白幸运少女", name = "一条白奈", role = "tank",
        roles = { tank = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = {  },
        notes = "坦克（白奈）",
    },
    {
        mid = 104302, pattern = "不负期待的闪耀苍穹", title = "不负期待的闪耀苍穹", name = "一条白奈", role = "support",
        roles = { support = 1.00 },
        tier = "A", rating = 30, special = 0,
        aliases = {  },
        notes = "辅助（白奈）",
    },
    {
        mid = 105301, pattern = "严格的纪律守护者", title = "严格的纪律守护者", name = "生驹葵", role = "tank",
        roles = { control = 0.50, support = 0.40, tank = 1.00 },
        tier = "B", rating = 15, special = 0,
        aliases = {  },
        notes = "坦克·自回/护盾/眩晕",
    },
    {
        mid = 105302, pattern = "优雅的纪律之花", title = "优雅的纪律之花", name = "生驹葵", role = "control",
        roles = { control = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "控制（击晕/减益）",
    },
    {
        mid = 106301, pattern = "胆小却渴望被夸奖的少女", title = "胆小却渴望被夸奖的少女", name = "波濑润", role = "dps",
        roles = { dps = 1.00 },
        tier = "B", rating = 15, special = 0,
        aliases = {  },
        notes = "输出·EN（波濑润）",
    },
    {
        mid = 106302, pattern = "夏色害羞少女", title = "夏色害羞少女", name = "波濑润", role = "control",
        roles = { control = 1.00 },
        tier = "A", rating = 30, special = 0,
        aliases = {  },
        notes = "控制（波濑润夏日）",
    },
    {
        mid = 107301, pattern = "自称腹黑的深谋策士", title = "自称腹黑的深谋策士", name = "姬川泉花", role = "control",
        roles = { control = 1.00 },
        tier = "B", rating = 15, special = 0,
        aliases = {  },
        notes = "控制（泉花）",
    },
    {
        mid = 107302, pattern = "圣诞穿搭的参谋", title = "圣诞穿搭的参谋", name = "姬川泉花", role = "tank",
        roles = { tank = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "坦克（泉花）",
    },
    {
        mid = 108301, pattern = "堂堂正正的傲娇大小姐", title = "堂堂正正的傲娇大小姐", name = "绮罗克拉拉", role = "control",
        roles = { control = 1.00 },
        tier = "B", rating = 15, special = 0,
        aliases = {  },
        notes = "控制（克拉拉）",
    },
    {
        mid = 108302, pattern = "圣夜的圣诞歌手", title = "圣夜的圣诞歌手", name = "绮罗克拉拉", role = "dps",
        roles = { dps = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = {  },
        notes = "输出·EN（克拉拉）",
    },
    {
        mid = 109301, pattern = "温厚务实的厌麻烦主义", title = "温厚务实的厌麻烦主义", name = "夕凪舞亚", role = "support",
        roles = { support = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = {  },
        notes = "辅助（舞亚）",
    },
    {
        mid = 109302, pattern = "沉睡的社交界淑女", title = "沉睡的社交界淑女", name = "夕凪舞亚", role = "tank",
        roles = { tank = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 110301, pattern = "及时行乐的万能王牌", title = "及时行乐的万能王牌", name = "尤莉亚·巴恩斯", role = "dps",
        roles = { dps = 1.00 },
        tier = "A", rating = 30, special = 0,
        aliases = {  },
        notes = "输出·单体（防御贯通）",
    },
    {
        mid = 110302, pattern = "半敞的顽皮浴衣", title = "半敞的顽皮浴衣", name = "尤莉亚·巴恩斯", role = "tank",
        roles = { tank = 1.00 },
        tier = "B", rating = 15, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 110303, pattern = "自由闪耀的鬼牌", title = "自由闪耀的鬼牌", name = "尤莉亚·巴恩斯", role = "dps",
        roles = { dps = 1.00 },
        tier = "A", rating = 30, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 111301, pattern = "混沌的核心人物", title = "混沌的核心人物", name = "刘翠兰", role = "support",
        roles = { support = 1.00 },
        tier = "S+", rating = 45, special = 0,
        aliases = {  },
        notes = "辅助（刘翠兰）",
    },
    {
        mid = 111302, pattern = "害羞的赌场兔女郎", title = "害羞的赌场兔女郎", name = "刘翠兰", role = "tank",
        roles = { tank = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = {  },
        notes = "坦克（刘翠兰兔女郎）",
    },
    {
        mid = 112301, pattern = "暗藏渴望的淑女", title = "暗藏渴望的淑女", name = "紫云沙耶", role = "dps",
        roles = { dps = 1.00 },
        tier = "A", rating = 30, special = 0,
        aliases = {  },
        notes = "输出·AoE/自回（EN全体+吸血）",
    },
    {
        mid = 112302, pattern = "发情兔女郎", title = "发情兔女郎", name = "紫云沙耶", role = "dps",
        roles = { dps = 1.00 },
        tier = "A", rating = 30, special = 0,
        aliases = {  },
        notes = "输出·物理（沙耶兔女郎）",
    },
    {
        mid = 113301, pattern = "空心演员", title = "空心演员", name = "菲·德雷泽", role = "dps",
        roles = { dps = 1.00 },
        tier = "S", rating = 40, special = 0,
        aliases = {  },
        notes = "输出·EN（菲）",
    },
    {
        mid = 113302, pattern = "摇曳迷惘的氤氲蒸汽", title = "摇曳迷惘的氤氲蒸汽", name = "菲·德雷泽", role = "control",
        roles = { control = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 113303, pattern = "雀跃的执行委员", title = "雀跃的执行委员", name = "菲·德雷泽", role = "dps",
        roles = { dps = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 114301, pattern = "渴求爱的麻烦制造者", title = "渴求爱的麻烦制造者", name = "阿妮丝·贝内特", role = "control",
        roles = { control = 1.00 },
        tier = "A", rating = 30, special = 0,
        aliases = {  },
        notes = "控制/回避（削AP+全队1hit回避）",
    },
    {
        mid = 114302, pattern = "水畔的甜蜜小恶魔", title = "水畔的甜蜜小恶魔", name = "阿妮丝·贝内特", role = "support",
        roles = { support = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 115301, pattern = "绯色孤狼", title = "绯色孤狼", name = "榊野希罗", role = "dps",
        roles = { dps = 1.00 },
        tier = "B", rating = 15, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 115302, pattern = "疾驰的自由孤狼", title = "疾驰的自由孤狼", name = "榊野希罗", role = "dps",
        roles = { dps = 1.00 },
        tier = "B", rating = 15, special = 0,
        aliases = {  },
        notes = "输出·物理（希罗）",
    },
    {
        mid = 116301, pattern = "辣妹网红", title = "辣妹网红", name = "芙露特·梅尔维尔", role = "support",
        roles = { support = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = {  },
        notes = "辅助（芙露特）",
    },
    {
        mid = 116302, pattern = "#超可爱吸血鬼主播♪", title = "#超可爱吸血鬼主播♪", name = "芙露特·梅尔维尔", role = "control",
        roles = { control = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 117301, pattern = "极简主义的天才黑客", title = "极简主义的天才黑客", name = "埃维·莱纳哈特", role = "tank",
        roles = { tank = 1.00 },
        tier = "A", rating = 30, special = 0,
        aliases = {  },
        notes = "坦克·援护（基础艾维）",
    },
    {
        mid = 117302, pattern = "僵尸黑客", title = "僵尸黑客", name = "埃维·莱纳哈特", role = "dps",
        roles = { dps = 1.00 },
        tier = "A", rating = 30, special = 35,
        aliases = {  },
        notes = "输出·AoE（EN全体5hit+减伤）",
    },
    {
        mid = 117303, pattern = "追求理想的执行委员", title = "追求理想的执行委员", name = "埃维·莱纳哈特", role = "control",
        roles = { control = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 118301, pattern = "走下舞台的前歌姬", title = "走下舞台的前歌姬", name = "西耶娜·克拉克", role = "dps",
        roles = { dps = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 118302, pattern = "编织旋律的静谧歌姬", title = "编织旋律的静谧歌姬", name = "西耶娜·克拉克", role = "control",
        roles = { control = 1.00 },
        tier = "B", rating = 15, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 119301, pattern = "战斗的创业者", title = "战斗的创业者", name = "蕾拉·詹金斯", role = "control",
        roles = { control = 1.00 },
        tier = "A", rating = 30, special = 0,
        aliases = {  },
        notes = "控制（蕾拉基础）",
    },
    {
        mid = 119302, pattern = "生财有道的天使护士", title = "生财有道的天使护士", name = "蕾拉·詹金斯", role = "control",
        roles = { control = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = {  },
        notes = "控制（生财有道的天使护士=蕾拉，不是占位）",
    },
    {
        mid = 120301, pattern = "空想造型艺术家", title = "空想造型艺术家", name = "罗茜·修斯", role = "dps",
        roles = { dps = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 120302, pattern = "魅惑的宣传女郎", title = "魅惑的宣传女郎", name = "罗茜·修斯", role = "support",
        roles = { support = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "辅助（罗茜）",
    },
    {
        mid = 121301, pattern = "高贵优雅", title = "高贵优雅", name = "多萝西娅·柯克兰", role = "dps",
        roles = { dps = 1.00 },
        tier = "S", rating = 40, special = 0,
        aliases = {  },
        notes = "输出·物理（高贵优雅=多萝西娅）",
    },
    {
        mid = 121302, pattern = "新时代的引导者", title = "新时代的引导者", name = "多萝西娅·柯克兰", role = "dps",
        roles = { dps = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 122201, pattern = "淘气女仆", title = "淘气女仆", name = "米莉亚姆·海沃德", role = "tank",
        roles = { tank = 1.00 },
        tier = "—", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 122301, pattern = "活力满满的大魔导师", title = "活力满满的大魔导师", name = "米莉亚姆·海沃德", role = "control",
        roles = { control = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 123201, pattern = "毒舌女仆", title = "毒舌女仆", name = "哈丽特·米尔斯", role = "control",
        roles = { control = 1.00 },
        tier = "—", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 123301, pattern = "嘴毒的大贤者", title = "嘴毒的大贤者", name = "哈丽特·米尔斯", role = "support",
        roles = { support = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "辅助（哈丽特）",
    },
    {
        mid = 124201, pattern = "胆小女仆", title = "胆小女仆", name = "凯特·福尼尔", role = "control",
        roles = { control = 1.00 },
        tier = "—", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 124301, pattern = "怕生的圣骑士", title = "怕生的圣骑士", name = "凯特·福尼尔", role = "dps",
        roles = { dps = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 125101, pattern = "暴走的元气少女", title = "暴走的元气少女", name = "朱莉·史黛西", role = "dps",
        roles = { dps = 1.00 },
        tier = "—", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 125301, pattern = "雪山毛茸茸少女", title = "雪山毛茸茸少女", name = "朱莉·史黛西", role = "dps",
        roles = { dps = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 126101, pattern = "预备A班的大姐姐", title = "预备A班的大姐姐", name = "黑森萝拉", role = "support",
        roles = { support = 1.00 },
        tier = "—", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 126301, pattern = "守护大家的山系少女", title = "守护大家的山系少女", name = "黑森萝拉", role = "control",
        roles = { control = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 127101, pattern = "克己的努力者", title = "克己的努力者", name = "樋向心香", role = "control",
        roles = { control = 1.00 },
        tier = "—", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 127301, pattern = "运动会的后勤", title = "运动会的后勤", name = "樋向心香", role = "dps",
        roles = { dps = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 128101, pattern = "失控的破坏者", title = "失控的破坏者", name = "诺埃尔·阿鲁埃", role = "dps",
        roles = { dps = 1.00 },
        tier = "—", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 128301, pattern = "运动会的捣蛋鬼", title = "运动会的捣蛋鬼", name = "诺埃尔·阿鲁埃", role = "dps",
        roles = { dps = 1.00 },
        tier = "B", rating = 15, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 129301, pattern = "忠犬女仆", title = "忠犬女仆", name = "露西·摩尔克罗夫特", role = "tank",
        roles = { tank = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = {  },
        notes = "坦克（露西）",
    },
    {
        mid = 129302, pattern = "携手同行的挚友", title = "携手同行的挚友", name = "露西·摩尔克罗夫特", role = "support",
        roles = { support = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "辅助（露西）",
    },
    {
        mid = 130301, pattern = "正义的英雄", title = "正义的英雄", name = "莉莉·拉瓦", role = "dps",
        roles = { dps = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 130302, pattern = "震撼心灵的英雄歌手", title = "震撼心灵的英雄歌手", name = "莉莉·拉瓦", role = "support",
        roles = { support = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 131301, pattern = "风纪委员会的谋略家", title = "风纪委员会的谋略家", name = "姜小花", role = "control",
        roles = { control = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = {  },
        notes = "控制（姜小花风纪委员）",
    },
    {
        mid = 131302, pattern = "沙滩的谋略家", title = "沙滩的谋略家", name = "姜小花", role = "tank",
        roles = { tank = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = {  },
        notes = "坦克·防暴毙（替队友承伤）",
    },
    {
        mid = 132301, pattern = "独一无二的青梅竹马", title = "独一无二的青梅竹马", name = "鉴纯夏", role = "dps",
        roles = { dps = 1.00, support = 0.40, tank = 0.60 },
        tier = "EX", rating = 50, special = 0,
        aliases = { "鉴纯夏" },
        notes = "输出·单体/半坦（自身增伤+护盾）",
    },
    {
        mid = 133301, pattern = "承接天命的剑术少女", title = "承接天命的剑术少女", name = "御剑冥夜", role = "dps",
        roles = { dps = 1.00 },
        tier = "A", rating = 30, special = 0,
        aliases = { "御剑冥夜" },
        notes = "输出·物理（冥夜）",
    },
    {
        mid = 134301, pattern = "稀世狙击手", title = "稀世狙击手", name = "珠濑壬姬", role = "control",
        roles = { control = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = { "珠濑壬姬" },
        notes = "",
    },
    {
        mid = 138301, pattern = "高傲的T台模特", title = "高傲的T台模特", name = "蕾薇尔·布莱特里夫", role = "control",
        roles = { control = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = { "蕾薇尔·布莱特里夫" },
        notes = "",
    },
    {
        mid = 139301, pattern = "博学吃货少女", title = "博学吃货少女", name = "露娜·梅洛", role = "tank",
        roles = { tank = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = { "露娜·梅洛" },
        notes = "",
    },
    {
        mid = 140301, pattern = "纯真无邪的天才", title = "纯真无邪的天才", name = "莉迪亚·埃尔德里奇", role = "control",
        roles = { control = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = {  },
        notes = "控制（莉迪亚）",
    },
    {
        mid = 140302, pattern = "夏日助人散步", title = "夏日助人散步", name = "莉迪亚·埃尔德里奇", role = "dps",
        roles = { dps = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "输出·物理（莉迪亚夏日）",
    },
    {
        mid = 141301, pattern = "慵懒辣妹副委员长", title = "慵懒辣妹副委员长", name = "卡里娜·詹蒂莱", role = "support",
        roles = { support = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = { "卡里娜·詹蒂莱" },
        notes = "",
    },
    {
        mid = 142301, pattern = "笨拙委员长", title = "笨拙委员长", name = "大贺真樱", role = "dps",
        roles = { dps = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 142302, pattern = "盛夏的风纪委员长", title = "盛夏的风纪委员长", name = "大贺真樱", role = "dps",
        roles = { dps = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 143301, pattern = "身经百战的严母", title = "身经百战的严母", name = "奥尔加·沃尔科娃", role = "dps",
        roles = { dps = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "输出·EN（奥尔加）",
    },
    {
        mid = 143302, pattern = "温泉袅袅的慈母", title = "温泉袅袅的慈母", name = "奥尔加·沃尔科娃", role = "dps",
        roles = { dps = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "输出·物理（奥尔加温泉）",
    },
    {
        mid = 144301, pattern = "闪耀的新时代少女", title = "闪耀的新时代少女", name = "娜佳·沃尔科娃", role = "control",
        roles = { control = 1.00 },
        tier = "A", rating = 30, special = 0,
        aliases = { "娜佳·沃尔科娃" },
        notes = "控制（娜佳）",
    },
    {
        mid = 145301, pattern = "凝视心色的氛围担当", title = "凝视心色的氛围担当", name = "艾莲娜·帕斯捷尔科娃", role = "support",
        roles = { support = 1.00 },
        tier = "S", rating = 40, special = 0,
        aliases = {  },
        notes = "辅助（艾莲娜）",
    },
    {
        mid = 145302, pattern = "神清气爽的努力家", title = "神清气爽的努力家", name = "艾莲娜·帕斯捷尔科娃", role = "tank",
        roles = { tank = 1.00 },
        tier = "D", rating = 0, special = 0,
        aliases = {  },
        notes = "坦克（艾莲娜）",
    },
    {
        mid = 146301, pattern = "理解透彻的老练智者", title = "理解透彻的老练智者", name = "塔奇雅娜·德罗兹多娃", role = "dps",
        roles = { dps = 1.00 },
        tier = "C", rating = 5, special = 0,
        aliases = { "塔奇雅娜·德罗兹多娃" },
        notes = "",
    },
    {
        mid = 147301, pattern = "双翼的领跑者", title = "双翼的领跑者", name = "妮娜 / 吉娜·米欣娜", role = "dps",
        roles = { dps = 1.00 },
        tier = "B", rating = 15, special = 0,
        aliases = { "妮娜 / 吉娜·米欣娜" },
        notes = "输出·物理（妮娜/吉娜）",
    },
    {
        mid = 154301, pattern = "世界的反叛者", title = "世界的反叛者", name = "言叶", role = "dps",
        roles = { dps = 1.00 },
        tier = "A", rating = 30, special = 0,
        aliases = {  },
        notes = "",
    },
    {
        mid = 154302, pattern = "前行之路上的全新日常", title = "前行之路上的全新日常", name = "言叶", role = "control",
        roles = { control = 1.00 },
        tier = "B", rating = 15, special = 0,
        aliases = {  },
        notes = "控制（言叶）",
    },
    {
        mid = 162301, pattern = "圣导神国的圣女", title = "圣导神国的圣女", name = "莉莉娅·奥利恩斯", role = "support",
        roles = { support = 1.00 },
        tier = "B", rating = 15, special = 0,
        aliases = { "莉莉娅·奥利恩斯" },
        notes = "辅助（莉莉娅）",
    },
    {
        mid = 163301, pattern = "边境军国的武人", title = "边境军国的武人", name = "阿雅·莫诺维", role = "dps",
        roles = { dps = 1.00 },
        tier = "B", rating = 15, special = 0,
        aliases = { "阿雅·莫诺维" },
        notes = "",
    },
    {
        mid = 500301, pattern = "紧密相连的母娘羁绊", title = "紧密相连的母娘羁绊", name = "奥尔加＆娜佳", role = "control",
        roles = { control = 1.00 },
        tier = "S", rating = 40, special = 0,
        aliases = { "奥尔加＆娜佳" },
        notes = "控制（母女）",
    },
}

-- 评分规则（characters.xlsx 的「评分规则」页）
HELPER_SCORE_CFG = {
    role = { dps = 50, tank = 30, support = 20, control = 25, unknown = 20 },   -- 主定位
    rarity = { R = 5, ["R+"] = 8, SR = 12, ["SR+"] = 15, SSR = 30, ["SSR+"] = 35, UR = 40, ["UR+"] = 45, LR = 50, unknown = 20 },   -- 稀有度
    tier = { EX = 50, SS = 50, ["S+"] = 45, S = 40, A = 30, B = 15, C = 5, D = 0, ["—"] = 0 },   -- 评级
    attr = { Cute = 0, Smart = 0, Shy = 0, Aggressive = 0, Comical = 0, Clever = 0 },   -- 属性
}

-- ===== maze/46_relic_mid.lua =====
-- >>> RELIC_SCORE_BY_MID
-- 由 bot/tools/scoring/relic_apply.py 从 relics.xlsx 的 ID 列生成，别手改。
-- 遗物名会随版本/汉化变化，评分和标签都按 MazeRelicMaster.Id 走。
RELIC_SCORE_BY_MID = {
    [1001] = 25,
    [1002] = 5,
    [1003] = 25,
    [1004] = 25,
    [1005] = 50,
    [1006] = 80,
    [1007] = 25,
    [1008] = 50,
    [1009] = 10,
    [1010] = 50,
    [1011] = 10,
    [1012] = 5,
    [1013] = 50,
    [1014] = 50,
    [1015] = 50,
    [1016] = 50,
    [1017] = 120,
    [1018] = 80,
    [1019] = 50,
    [1020] = 10,
    [1021] = 10,
    [1022] = 25,
    [1023] = 25,
    [1024] = 80,
    [1025] = 50,
    [1026] = 50,
    [1027] = 10,
    [1028] = 120,
    [1029] = 50,
    [1030] = 80,
    [1031] = 50,
    [1032] = 80,
    [1033] = 50,
    [1034] = 25,
    [1035] = 25,
    [1036] = 5,
    [1037] = 5,
    [1038] = 5,
    [1039] = 5,
    [1040] = 25,
    [1041] = 5,
    [1042] = 25,
    [1043] = 10,
    [1044] = 25,
    [1045] = 25,
    [1046] = 25,
    [1047] = 10,
    [1048] = 10,
    [1049] = 25,
    [1050] = 25,
    [1051] = 5,
    [1052] = 25,
    [1053] = 50,
    [1055] = 25,
    [1056] = 10,
    [1057] = 10,
    [1058] = 10,
    [1059] = 10,
    [1060] = 10,
    [1061] = 10,
    [1062] = 50,
    [1063] = 50,
    [1065] = 25,
    [1067] = 10,
    [1068] = 5,
    [1069] = 50,
    [2001] = 50,
    [2002] = 25,
    [2003] = 120,
    [2004] = 5,
    [2005] = 5,
    [2006] = 5,
    [2007] = 50,
    [2008] = 10,
    [2009] = 120,
    [2010] = 120,
    [2011] = 5,
    [2012] = 25,
    [2013] = 80,
    [2014] = 80,
    [2015] = 5,
    [2016] = 80,
    [2017] = 80,
    [2018] = 80,
    [2019] = 80,
    [2020] = 80,
    [2021] = 80,
    [2022] = 80,
    [2023] = 80,
    [2024] = 80,
    [2025] = 80,
    [2026] = 50,
    [2027] = 80,
    [2028] = 50,
    [2029] = 50,
    [2030] = 10,
    [2031] = 10,
    [2032] = 80,
    [2033] = 50,
    [2034] = 25,
    [2035] = 80,
    [2036] = 50,
    [2037] = 25,
    [2038] = 25,
    [2039] = 10,
    [2040] = 5,
    [2041] = 25,
    [2042] = 50,
    [2043] = 25,
    [2044] = 25,
    [2045] = 50,
    [3001] = 25,
    [3002] = 50,
    [3003] = 25,
    [3004] = 50,
    [3005] = 50,
    [3006] = 5,
    [3007] = 80,
    [3008] = 50,
    [3009] = 25,
    [3010] = 10,
    [3011] = 80,
    [3012] = 90,
    [3013] = 95,
    [3014] = 25,
    [3015] = 50,
    [3016] = 50,
    [3017] = 80,
    [3018] = 25,
    [3019] = 25,
    [3020] = 80,
    [3021] = 50,
    [3022] = 50,
    [3023] = 5,
    [3024] = 25,
    [3025] = 50,
    [3026] = 80,
    [3027] = 50,
    [3028] = 25,
    [3029] = 5,
    [3030] = 120,
    [3031] = 50,
    [3032] = 5,
    [3033] = 25,
    [3034] = 5,
    [3035] = 10,
    [3036] = 25,
    [3037] = 25,
    [3038] = 10,
    [3039] = 80,
    [3040] = 120,
    [3041] = 5,
    [3042] = 50,
    [4001] = 50,
    [4002] = 25,
    [4003] = 5,
    [4004] = 80,
    [4005] = 50,
    [5001] = 25,
    [5002] = 25,
    [5003] = 25,
    [5004] = 25,
    [5005] = 25,
    [5006] = 50,
    [7010] = 5,
    [7023] = 5,
    [7024] = 5,
    [7025] = 5,
    [7026] = 5,
    [7027] = 5,
    [8000] = 25,
    [8001] = 25,
    [8002] = 25,
    [8003] = 25,
    [8004] = 25,
    [8005] = 25,
    [8006] = 25,
    [8007] = 25,
    [8008] = 25,
    [8009] = 5,
    [8010] = 5,
    [8011] = 5,
    [8012] = 10,
    [8013] = 10,
    [8015] = 25,
    [9000] = 5,
    [9001] = 50,
    [9002] = 10,
    [9003] = 5,
    [9006] = 50,
    [9007] = 10,
    [9008] = 5,
    [9009] = 50,
    [9010] = 25,
    [9012] = 50,
    [9015] = 25,
    [9017] = 5,
    [9018] = 80,
    [9019] = 80,
    [9022] = 10,
}

RELIC_TAGS_BY_MID = {
    [1001] = { heal = true },
    [1002] = { heal = true },
    [1003] = { attack = true },
    [1004] = { attack = true },
    [1005] = { attack = true },
    [1006] = { attack = true },
    [1007] = { heal = true },
    [1009] = { heal = true },
    [1010] = { speed = true, attack = true },
    [1011] = { heal = true },
    [1013] = { economy = true },
    [1014] = { defense = true, speed = true },
    [1015] = { defense = true, attack = true },
    [1016] = { speed = true },
    [1017] = { heal = true },
    [1018] = { attack = true },
    [1019] = { attack = true },
    [1020] = { heal = true },
    [1022] = { attack = true },
    [1023] = { defense = true, speed = true, attack = true },
    [1025] = { heal = true },
    [1026] = { attack = true },
    [1027] = { heal = true, defense = true },
    [1028] = { economy = true },
    [1029] = { attack = true },
    [1031] = { defense = true },
    [1032] = { heal = true },
    [1033] = { defense = true, attack = true },
    [1034] = { heal = true },
    [1036] = { defense = true },
    [1037] = { defense = true, attack = true },
    [1038] = { defense = true },
    [1039] = { defense = true, speed = true },
    [1040] = { defense = true, speed = true, attack = true },
    [1041] = { heal = true, defense = true, attack = true },
    [1042] = { defense = true, attack = true },
    [1043] = { defense = true, attack = true },
    [1044] = { defense = true, speed = true, attack = true },
    [1045] = { heal = true, speed = true },
    [1046] = { speed = true, attack = true },
    [1047] = { defense = true, speed = true },
    [1048] = { speed = true },
    [1049] = { speed = true, attack = true },
    [1050] = { speed = true, attack = true },
    [1051] = { heal = true, speed = true },
    [1052] = { defense = true },
    [1053] = { heal = true, defense = true, speed = true },
    [1055] = { defense = true, attack = true },
    [1056] = { defense = true },
    [1057] = { defense = true },
    [1058] = { defense = true },
    [1059] = { defense = true },
    [1060] = { defense = true },
    [1061] = { defense = true },
    [1062] = { attack = true },
    [1063] = { defense = true, speed = true },
    [1067] = { defense = true, attack = true },
    [2001] = { defense = true },
    [2002] = { defense = true, attack = true },
    [2003] = { attack = true },
    [2004] = { attack = true },
    [2005] = { defense = true },
    [2006] = { defense = true },
    [2007] = { defense = true, attack = true },
    [2008] = { defense = true, attack = true },
    [2009] = { defense = true, attack = true },
    [2011] = { attack = true },
    [2012] = { heal = true },
    [2015] = { economy = true },
    [2016] = { attack = true },
    [2017] = { attack = true },
    [2018] = { attack = true },
    [2019] = { attack = true },
    [2020] = { attack = true },
    [2021] = { attack = true },
    [2022] = { attack = true },
    [2023] = { attack = true },
    [2024] = { attack = true },
    [2025] = { attack = true },
    [2029] = { heal = true },
    [2030] = { speed = true },
    [2031] = { heal = true },
    [2032] = { heal = true, defense = true },
    [2033] = { defense = true, attack = true },
    [2034] = { defense = true, attack = true },
    [2035] = { defense = true, growth = true, economy = true },
    [2036] = { defense = true, speed = true },
    [2037] = { heal = true, defense = true, growth = true },
    [2039] = { speed = true },
    [2040] = { defense = true, growth = true, economy = true },
    [2041] = { speed = true },
    [2042] = { heal = true, speed = true, attack = true },
    [2044] = { defense = true, speed = true },
    [3002] = { heal = true, defense = true, attack = true },
    [3003] = { speed = true, attack = true },
    [3004] = { attack = true },
    [3006] = { heal = true },
    [3007] = { economy = true },
    [3008] = { speed = true },
    [3009] = { defense = true, attack = true },
    [3010] = { defense = true },
    [3011] = { attack = true },
    [3012] = { defense = true, speed = true, attack = true },
    [3014] = { defense = true, attack = true },
    [3017] = { heal = true, defense = true },
    [3019] = { heal = true, speed = true },
    [3021] = { speed = true, attack = true },
    [3022] = { attack = true },
    [3023] = { speed = true },
    [3024] = { speed = true },
    [3026] = { defense = true, attack = true },
    [3027] = { heal = true, defense = true },
    [3028] = { heal = true, speed = true },
    [3029] = { heal = true, attack = true },
    [3030] = { economy = true },
    [3031] = { defense = true },
    [3033] = { attack = true },
    [3034] = { speed = true },
    [3035] = { heal = true, defense = true },
    [3036] = { heal = true, defense = true },
    [3037] = { speed = true },
    [3038] = { defense = true },
    [3039] = { economy = true },
    [3040] = { economy = true },
    [3041] = { defense = true, speed = true },
    [3042] = { defense = true },
    [4002] = { heal = true },
    [4004] = { defense = true, attack = true },
    [5001] = { attack = true },
    [5002] = { attack = true },
    [5003] = { speed = true },
    [5004] = { speed = true },
    [5005] = { speed = true },
    [8000] = { attack = true },
    [8001] = { attack = true },
    [8002] = { attack = true },
    [8003] = { attack = true },
    [8004] = { attack = true },
    [8005] = { attack = true },
    [8006] = { attack = true },
    [8007] = { attack = true },
    [8008] = { attack = true },
    [8009] = { defense = true, attack = true },
    [8010] = { heal = true },
    [8011] = { speed = true, attack = true },
    [8012] = { attack = true },
    [8013] = { defense = true, speed = true },
    [8015] = { defense = true, speed = true },
    [9000] = { speed = true },
    [9001] = { defense = true },
    [9002] = { heal = true },
    [9003] = { speed = true, attack = true },
    [9006] = { defense = true, speed = true, attack = true },
    [9007] = { defense = true },
    [9008] = { heal = true, defense = true },
    [9009] = { defense = true },
    [9010] = { defense = true },
    [9012] = { attack = true },
    [9015] = { defense = true, attack = true },
    [9017] = { speed = true },
    [9019] = { defense = true, attack = true },
    [9022] = { defense = true, attack = true },
}
-- <<< RELIC_SCORE_BY_MID

-- ===== maze/50_decision.lua =====
local function read_team()
    local hp, ex = {}, {}
    for _, it in ipairs(items_matching("CharacterIconContainer")) do
        local p = it.path
        -- 跳过带 (1) 后缀的重复节点，只要主数值节点
        if not p:find("/Hp/Text (TMP) (1)", 1, true) and p:find("/Hp/Text (TMP)", 1, true) then
            local v = to_pct(it.text)
            if v then hp[#hp + 1] = v end
        elseif not p:find("/Ex/Text (TMP) (1)", 1, true) and p:find("/Ex/Text (TMP)", 1, true) then
            local v = to_pct(it.text)
            if v then ex[#ex + 1] = v end
        end
    end
    return hp, ex
end

local function read_depth()
    for _, it in ipairs(items_matching("ProgressPercent/ProgressText")) do
        local a, b = strip_tags(it.text):match("(%d+)%s*/%s*(%d+)")
        if a then
            S.depth = tonumber(a)
            S.max_depth = tonumber(b)
            return true
        end
    end
    return false
end

local function avg_hp()
    if #S.hp == 0 then return -1 end
    local sum = 0
    for _, v in ipairs(S.hp) do sum = sum + v end
    return sum / #S.hp
end

local function min_hp()
    if #S.hp == 0 then return -1 end
    local m = 999
    for _, v in ipairs(S.hp) do if v < m then m = v end end
    return m
end

-- ---------- 遗物评分 ----------
-- >>> RELIC_TABLE  （由 bot/tools/scoring/relic_apply.py 从 data/scoring/relics.xlsx 生成，别手改；评级后带 * 的是手调分数）
local RELIC_TABLE = {
    ["复苏"] = { score = 120, note = "防暴毙效果一流" },   -- S
    ["擦除者"] = { score = 120, note = "有成长，前期拿到效果还不错" },   -- S
    ["欧米伽矿物"] = { score = 120, note = "自动评级（按你的风格推断，待复核）" },   -- S
    ["破损的黄金像"] = { score = 120, note = "自动评级（按你的风格推断，待复核）" },   -- S
    ["神奇金块"] = { score = 120, note = "自动评级（按你的风格推断，待复核）" },   -- S
    ["精英增幅"] = { score = 120, note = "前期看到必选的成长遗物，拿到后，有机会就需要打风险战斗" },   -- S
    ["重力子"] = { score = 120, note = "自动评级（按你的风格推断，待复核）" },   -- S
    ["最终"] = { score = 95, note = "自动评级（按你的风格推断，待复核）" },   -- B*
    ["怠惰"] = { score = 90, note = "自动评级（按你的风格推断，待复核）" },   -- B*
    ["倒计时口哨"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["共鸣"] = { score = 80, note = "虽然消耗资源，但增伤效果还不错" },   -- A
    ["力量（物理）"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["原力（EN）"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["原力（敏捷）"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["四重选择器（未使用）"] = { score = 80, note = "未解锁。遗物选项+1，稳定的强度提升" },   -- A
    ["增幅齿轮（可爱）"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["增幅（勇猛）"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["增幅（机敏）"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["增幅（聪慧）"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["增幅（逗趣）"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["失落赌注"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["强化封印（害羞）"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["强欲契约书"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["战斗同步"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["收藏家"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["暗影长袍"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["派对拼盘"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["混沌之球"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["灵魂契约书"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["爆裂"] = { score = 80, note = "能有效降低队伍损伤的遗物，优先度较高" },   -- A
    ["珍稀化石"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["绝对切断"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["肉搏连击"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["能量链接"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["脉冲齿轮"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["贪婪"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["黄金像"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["龙宫收藏"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["(名字暂时没获取到）"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["傲气"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["免疫减益"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["共鸣核心"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["军团之魂"] = { score = 50, note = "回复数值还行" },   -- B
    ["半鱼人之鳞片"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["南瓜灯"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["双重连击"] = { score = 50, note = "也就boss战可能用的出来，收益不是那么高" },   -- B
    ["增幅齿轮"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["影院套餐"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["快速代码"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["愤怒的契约书"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["护甲外壳"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["新星终结"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["无声设备"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["暴食"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["暴食契约书"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["极限风暴"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["欧米伽之门"] = { score = 50, note = "降低血线，比较有用" },   -- B
    ["欧米伽插头"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["死灵之书"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["沉没的宝箱"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["沉默的布谷鸟钟"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["狂暴"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["猫耳帽"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["相位转移"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["石英炼金术"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["神秘液体"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["神秘贝壳"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["精力充沛能量饮料"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["绝对领域"] = { score = 50, note = "没啥选的可以考虑" },   -- B
    ["美丽泡泡"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["落泪的女神像"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["虚空护甲"] = { score = 50, note = "伤害较高可以选" },   -- B
    ["蜂巢护盾"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["谜团圆球"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["负向位移"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["超载突袭"] = { score = 50, note = "开局可以削减一些血量，有效减轻战损" },   -- B
    ["镜面反射"] = { score = 50, note = "补点伤害" },   -- B
    ["闪耀的半鱼人之鳞片"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["零号护盾"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["风险插槽"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["驱动圣药"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["驱魔"] = { score = 50, note = "虽然消耗资源，但有效防暴毙了，数值不错" },   -- B
    ["龙宫矿核心"] = { score = 50, note = "经济类，还算有用" },   -- B
    ["下压力"] = { score = 25, note = "防暴毙用" },   -- C
    ["傲慢契约书"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["动力流"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["可疑的金锤"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["吸收"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["哈尔护盾"] = { score = 25, note = "boss战有点用，可以降低一些伤害" },   -- C
    ["嫉妒"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["完美打击"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["巨大毒翼"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["强化封印"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["微型能量（EN）"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["微型能量（敏捷）"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["微型能量（物理）"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["微量增幅（勇猛）"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["微量增幅（可爱）"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["微量增幅（害羞）"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["微量增幅（机敏）"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["微量增幅（聪慧）"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["微量增幅（逗趣）"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["怠惰的契约书"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["情绪增幅"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["护盾破碎"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["推进极限"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["新星再生"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["暗黑护盾"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["暴怒"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["核心力量"] = { score = 25, note = "数值比较低" },   -- C
    ["梦魇娃娃"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["死亡之环"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["死亡代码"] = { score = 25, note = "两个遗物换一次属性翻倍，到后期倒是可以选" },   -- C
    ["死灵烙印"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["水生植物"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["沉重铁锚"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["治疗限制"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["活力核心"] = { score = 25, note = "持续恢复，有一定作用，没什么续航可以选" },   -- C
    ["烈焰地狱"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["烤肉"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["煌光之翼"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["生命之力"] = { score = 25, note = "防暴毙用" },   -- C
    ["生命核心"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["祈愿石像"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["神秘液体X"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["精炼纯水"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["脉冲"] = { score = 25, note = "不知道怪给的debuff降低的数值，缺伤害的时候可以选" },   -- C
    ["脉冲力场"] = { score = 25, note = "发动有条件，触发频率低" },   -- C
    ["色欲契约书"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["苍草盆栽"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["蠕虫粉碎"] = { score = 25, note = "防暴毙用" },   -- C
    ["诅咒之环"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["超光子驱动"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["速度封印"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["钓鱼竿"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["零度闪光"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["霜冻肉"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["鲜血法球"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["三位一体AP"] = { score = 10, note = "3回合很难进到，只有boss战有用" },   -- D
    ["不设防指虎"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["伤害减免"] = { score = 10, note = "没什么使用空间，就算用到了，自己可能也是残血了" },   -- D
    ["冰糖葫芦"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["双重元素"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["嫉妒契约书"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["小型蠕虫粉碎"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["微型相位转移"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["护甲纹章"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["护甲限制"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["斯卡拉糖葫芦"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["新星恢复"] = { score = 10, note = "用处不大" },   -- D
    ["旧羊皮纸"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["欧米伽石（勇猛）"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["欧米伽石（可爱）"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["欧米伽石（害羞）"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["欧米伽石（机敏）"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["欧米伽石（聪慧）"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["欧米伽石（逗趣）"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["生命之壳"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["生命爆发"] = { score = 10, note = "数值给的比较低，HP在迷宫没什么用，最多前期选项太烂，防暴毙" },   -- D
    ["生锈黑斧"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["神秘物件"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["系统修复"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["速度限制"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["银长刀"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["骨鱼"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["七彩的录音笔"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["丰收"] = { score = 5, note = "基本不会考虑的遗物，因为休息比较少，而且也不会一直休息，要两次休息才能有收益，收益还是随机的" },   -- E
    ["共鸣核心+"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["千佑留的录音笔"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["反转黄金像"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["可疑铁砧"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["商店促销（未使用）"] = { score = 5, note = "脚本商店策略还不完整，暂时不考虑买" },   -- E
    ["增幅诅咒"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["学员会长的咖喱"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["微型增幅齿轮"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["护甲诅咒"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["拉米的录音机"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["擦除者＋"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["某处的钥匙"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["梅露的录音笔"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["欧米伽矿"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["死灵炼金"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["水晶"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["清澈泉水"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["生命提升"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["生命烙印"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["生命诅咒"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["白奈的录音笔"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["突然死亡口哨"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["粉色马卡龙"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["精英增幅+"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["缤纷马卡龙"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["能量电池"] = { score = 5, note = "没什么用，一般不会休息" },   -- E
    ["苍草种子"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["装甲齿轮"] = { score = 5, note = "一般不休息，没啥用" },   -- E
    ["装甲齿轮+"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["褪色的球体"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["褪色的羽翼"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["褪色的鳞片"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["速度诅咒"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["遭遇战"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["野兽肉"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["金长刀"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["黏糊的泥块"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
}
-- <<< RELIC_TABLE

-- kw 命中即加分；phase 表示只在某阶段有效：
--   early = 只在前期值钱（成长类），late = 后期更值钱（爆发类）
local RELIC_RULES = {
    { kw = { "复活", "苏生", "复生", "再生", "再起", "不屈" }, w = 90, tag = "revive" },
    { kw = { "成长", "每场战斗", "每次战斗", "战斗后", "累积", "层数" }, w = 55, tag = "growth" },
    { kw = { "最大HP", "护盾", "减伤", "受到伤害", "防御", "恢复", "回复", "治疗" }, w = 45, tag = "defense" },
    { kw = { "攻击力", "暴击", "伤害", "增幅", "技能", "AP" }, w = 40, tag = "offense" },
    { kw = { "龙宫矿", "报酬", "掉落", "金币" }, w = 25, tag = "economy" },
}

-- 迷宫阶段：按进度比例划分；不在逻辑里写 0.35/0.7
local PHASE = { early_max = 0.35, late_min = 0.7 }

local function phase_of()
    if S.max_depth <= 0 then return "mid" end
    local r = S.depth / S.max_depth
    if r <= PHASE.early_max then return "early" end
    if r >= PHASE.late_min then return "late" end
    return "mid"
end

-- 遗物类别：按名字+描述识别，用于「阶段性优先级」加权
-- 用户的策略：前期优先回复 + 防暴毙，顺带找攻击/速度；后期才堆输出
local RELIC_TAGS = {
    { tag = "revive",  kw = { "复活", "苏生", "复生", "不屈", "免死", "再起", "復活", "蘇生" } },
    { tag = "heal",    kw = { "恢复", "回复", "治疗", "治愈", "完全恢复", "最大HP", "回復", "治癒" } },
    { tag = "defense", kw = { "护盾", "减伤", "受到伤害", "防御", "装甲", "降低", "シールド", "軽減", "被ダメージ" } },
    { tag = "speed",   kw = { "速度", "行动", "行動" } },
    { tag = "attack",  kw = { "攻击力", "暴击", "技能威力", "威力", "增幅", "伤害", "攻撃力", "会心", "ダメージ" } },
    { tag = "growth",  kw = { "成长", "每场战斗", "每次战斗", "战斗后", "累积", "层数", "成長", "戦闘後", "蓄積", "スタック" } },
    { tag = "economy", kw = { "龙宫矿", "报酬", "掉落", "龍宮鉱", "報酬", "ドロップ" } },
}

local function relic_tags(card)
    -- 有 masterId 时直接用生成表（官方中文描述算出的标签），不受当前版本名字/描述翻译影响
    if card.mid and RELIC_TAGS_BY_MID and RELIC_TAGS_BY_MID[card.mid] then
        return RELIC_TAGS_BY_MID[card.mid]
    end
    local text = tostring(card.name or "") .. " " .. tostring(card.detail or "")
    local out = {}
    for _, r in ipairs(RELIC_TAGS) do
        for _, k in ipairs(r.kw) do
            if text:find(k, 1, true) then
                out[r.tag] = true
                break
            end
        end
    end
    return out
end

-- 本次运行是否已经拿过某一类遗物（用名字关键词粗判）
local function owns_any(kws)
    for _, name in ipairs(S.relics) do
        local t = tostring(name)
        for _, k in ipairs(kws) do
            if t:find(k, 1, true) then return true end
        end
    end
    return false
end

local function owns_count(kws)
    local n = 0
    for _, name in ipairs(S.relics) do
        local t = tostring(name)
        for _, k in ipairs(kws) do
            if t:find(k, 1, true) then n = n + 1; break end
        end
    end
    return n
end

-- 按 masterId 判断是否已经拿过某类遗物（名字随版本/汉化变，ID 不变）
local function owns_mid(mid)
    if not mid or mid <= 0 then return false end
    for _, m in ipairs(S.relic_mids or {}) do
        if m == mid then return true end
    end
    return false
end

local function relic_has_tag(mid, tag)
    local t = RELIC_TAGS_BY_MID and RELIC_TAGS_BY_MID[mid]
    return t ~= nil and t[tag] == true
end

local function owns_revive()
    for _, mid in ipairs(S.relic_mids or {}) do
        if relic_has_tag(mid, "revive") then return true end
    end
    -- 旧 DLL / ID 拿不到时退回名字关键词（官方中文仍然有效）
    return owns_any({ "复活", "苏生", "复生", "复苏", "不屈", "復活", "蘇生", "再起" })
end

local function owns_revive_count()
    local n = 0
    for _, mid in ipairs(S.relic_mids or {}) do
        if relic_has_tag(mid, "revive") then n = n + 1 end
    end
    if n > 0 then return n end
    return owns_count({ "复活", "苏生", "复生", "复苏", "不屈", "復活", "蘇生", "再起" })
end

-- 地图层的 Boss 是 5/10/15；但 ProgressText 的分子是 3/8/13（比地图层少 2）
-- 所以按进度分子取模：3/8/13 是 Boss 本体，2/7/12 是 Boss 前一层
local function boss_soon()
    local d = S.depth
    if d <= 0 then return false end
    return d % MAZE.boss_interval >= MAZE.boss_window_start
end

-- 遗物评分的固定权重：基础分 / 阶段倍率 / 保底分
local RELIC_BASE = { revive = 90, heal = 55, defense = 45, attack = 45, speed = 35, growth = 55, economy = 25 }
local RELIC_MULT = {
    early_survival = 1.3,
    early_growth = 1.25,
    early_growth_hard = 1.5,
    early_attack = 0.95,
    late_growth = 0.3,
    late_attack_speed = 1.15,
    hard_attack = 1.35,
    hard_speed = 1.2,
    hard_economy = 0.5,
    low_hp_heal = 1.3,
    low_hp_economy = 0.6,
    missing_revive = 1.4,
    revive_hard = 1.2,
    boss_revive = 1.5,
    boss_heal = 1.2,
}
local RELIC_FLOOR = { heal_low_hp = 60, revive_normal = 80, revive_hard = 110 }

local function score_relic(card, context)
    context = context or "relic"
    local tags = relic_tags(card)
    local is_life_core = (tonumber(card.mid) == 4002)
        or tostring(card.name or ""):find("生命核心", 1, true) ~= nil
    -- 生命核心的“完全恢复”只在局内商店商品上生效；
    -- 遗物三选一里的同名遗物没有回满能力，满血/残血都没有这个价值，直接按最低档。
    if is_life_core and context ~= "shop" then
        tags = {}
    end
    local phase = phase_of()
    local ahp = avg_hp()
    local hard_area = MAZE.help_hard_area or 100
    local hits = {}

    -- 基础分：优先用人工评级表；日文/汉化版名字会变，所以有 masterId 时按 ID 查
    local base
    local rated = card.name and RELIC_TABLE[card.name]
    if not rated and card.mid and RELIC_SCORE_BY_MID then
        local s = RELIC_SCORE_BY_MID[card.mid]
        if s then
            rated = { score = s }
            hits[#hits + 1] = "按ID"
        end
    end
    if rated then
        base = rated.score or 0
    else
        base = 0
        for _, tag in ipairs({ "revive", "heal", "defense", "attack", "speed", "growth", "economy" }) do
            if tags[tag] then base = base + (RELIC_BASE[tag] or 0) end
        end
    end
    if is_life_core and context ~= "shop" then
        base = 0
        hits[#hits + 1] = "遗物选择无回满"
    end

    -- 阶段性加权（用户实测策略：动态，不是固定优先级）
    local mult = 1.0
    if phase == "early" then
        if tags.heal or tags.revive or tags.defense then
            mult = mult * RELIC_MULT.early_survival
            hits[#hits + 1] = "前期生存"
        end
        if tags.growth then
            mult = mult * ((area_want() >= hard_area) and RELIC_MULT.early_growth_hard or RELIC_MULT.early_growth)
        end
        if tags.attack then mult = mult * RELIC_MULT.early_attack end
    elseif phase == "late" then
        if tags.growth then mult = mult * RELIC_MULT.late_growth end
        if tags.attack or tags.speed then mult = mult * RELIC_MULT.late_attack_speed end
    end

    -- 高难区域：伤害不够会在回合上限翻车，攻击/速度额外加权
    if area_want() >= hard_area then
        if tags.attack then mult = mult * RELIC_MULT.hard_attack; hits[#hits + 1] = "高难输出" end
        if tags.speed then mult = mult * RELIC_MULT.hard_speed end
        if tags.economy then mult = mult * RELIC_MULT.hard_economy end
    end

    -- 队伍状态加权
    if ahp >= 0 and ahp < MAZE.low_hp then
        if tags.heal or tags.defense then
            mult = mult * RELIC_MULT.low_hp_heal
            hits[#hits + 1] = "残血"
        end
        if tags.economy then mult = mult * RELIC_MULT.low_hp_economy end
    end

    -- 还没有复活/防暴毙，且过了前期：补一张保险
    if tags.revive and phase ~= "early" and not owns_revive() then
        mult = mult * RELIC_MULT.missing_revive
        hits[#hits + 1] = "缺保险"
    end

    -- 残血时，回复类保底分（评级表里被低估也要能买到）
    if tags.heal and ahp >= 0 and ahp < MAZE.heal_floor_hp and base < RELIC_FLOOR.heal_low_hp then
        base = RELIC_FLOOR.heal_low_hp
        hits[#hits + 1] = "保底回复"
    end
    local revive_floor = (area_want() >= hard_area) and RELIC_FLOOR.revive_hard or RELIC_FLOOR.revive_normal
    if tags.revive and base < revive_floor then
        base = revive_floor
        hits[#hits + 1] = "保底防暴毙"
    end
    if tags.revive and area_want() >= hard_area then
        mult = mult * RELIC_MULT.revive_hard
    end

    -- Boss 窗口：复活和回满更值钱
    if boss_soon() then
        if tags.revive and owns_revive_count() < 1 then
            mult = mult * RELIC_MULT.boss_revive
            hits[#hits + 1] = "Boss前缺复活"
        elseif tags.heal then
            mult = mult * RELIC_MULT.boss_heal
        end
    end

    local sc = base * mult
    -- 全队健康时，纯回复类（生命核心/完全恢复等）的“回满”价值为 0；
    -- 只保留最大HP等副价值，避免满血时还压过输出/遗物。
    local mhp = min_hp()
    if tags.heal and mhp >= 0 and mhp >= (MAZE.heal_healthy_hp or 90) then
        sc = sc * (MAZE.heal_healthy_mult or 0.5)
        hits[#hits + 1] = "满血降权"
    end
    if rated and rated.note and rated.note ~= "" then
        hits[#hits + 1] = "表:" .. rated.note
    end
    return sc, hits
end

local function split_tabs(line)
    -- 不用 (.-)\t：遗物描述很长时 MoonSharp 会抛 "pattern too complex"。
    -- plain find 分割，O(n)，也不会回溯。
    local f = {}
    local start = 1
    while true do
        local pos = line:find("\t", start, true)
        if not pos then
            f[#f + 1] = line:sub(start)
            break
        end
        f[#f + 1] = line:sub(start, pos - 1)
        start = pos + 1
    end
    return f
end

local function read_relic_cards()
    local cards = {}
    local function slot_of(path)
        local t = path:match("RelicCard ?%(?(%d?)%)?/Container/")
        if not t then return nil end
        if t == "" then return 1 end      -- RelicCard
        return tonumber(t) + 1            -- RelicCard (1) → 2
    end

    for _, it in ipairs(items_matching("MazeRelicSelection")) do
        local p = it.path
        local slot = nil
        if p:find("/Container/HeadText", 1, true) then
            slot = slot_of(p)
            if slot then
                cards[slot] = cards[slot] or { slot = slot }
                cards[slot].name = strip_tags(it.text)
                cards[slot].btn = p:gsub("/Container/HeadText$", "/Container")
            end
        elseif p:find("/Container/Detail/DetailText", 1, true) then
            slot = slot_of(p)
            if slot then
                cards[slot] = cards[slot] or { slot = slot }
                cards[slot].detail = strip_tags(it.text)
            end
        end
    end

    -- 新版 DLL：直接从 RelicCardComponent 读 masterId（名字随版本/汉化变，ID 不变）。
    -- 没有这个 API 时完全退回上面的文本扫描。
    if relic_cards_dump then
        local ok, txt = pcall(relic_cards_dump)
        if ok and type(txt) == "string" then
            local sawMid = false
            local okParse, errParse = pcall(function()
                local dumped = {}
                for line in txt:gmatch("[^\r\n]+") do
                    local f = split_tabs(line)
                    if #f >= 3 then
                        local path = f[6] or ""
                        local opt = tonumber(f[1])
                        local mid = tonumber(f[2]) or 0
                        -- 兜底：AssetId 里常带遗物数字 ID（relic_1001 / 1001_R…）。
                        -- 只有能查到评分/标签表时才采用，避免误用资源序号。
                        if mid == 0 then
                            local asset = tostring(f[3] or "")
                            local n = tonumber(asset:match("(%d+)"))
                            if n and ((RELIC_SCORE_BY_MID and RELIC_SCORE_BY_MID[n])
                                or (RELIC_TAGS_BY_MID and RELIC_TAGS_BY_MID[n])) then
                                mid = n
                            end
                        end
                        if mid > 0 then sawMid = true end
                        local slot = (path ~= "" and slot_of(path)) or (opt and opt + 1) or nil
                        if slot then
                            dumped[slot] = {
                                slot = slot,
                                mid = mid,
                                name = strip_tags(f[4] or ""),
                                detail = strip_tags(f[5] or ""),
                                btn = path ~= "" and path or nil,
                            }
                        end
                    end
                end
                for slot, d in pairs(dumped) do
                    local c = cards[slot] or { slot = slot }
                    if (c.name or "") == "" then c.name = d.name end
                    if (c.detail or "") == "" then c.detail = d.detail end
                    c.mid = d.mid
                    c.btn = c.btn or d.btn
                    cards[slot] = c
                end
            end)
            if not okParse then
                logf("relic_cards_dump 解析失败，退回文本扫描: %s", tostring(errParse))
            elseif not sawMid then
                logf("relic_cards_dump 没有拿到 mid: %s", txt)
            end
        end
    end

    local list = {}
    for i = 1, 3 do if cards[i] and cards[i].name and cards[i].name ~= "" then list[#list + 1] = cards[i] end end
    return list
end

local function choose_relic(cards, used)
    local best, best_score = nil, -1
    local report = {}
    for _, c in ipairs(cards) do
        if not used[c.slot] then
            local sc, hits = score_relic(c, "relic")
            report[#report + 1] = string.format("%d:%s(mid=%s)=%.0f[%s]",
                c.slot, c.name, tostring(c.mid or 0), sc, table.concat(hits, "/"))
            if sc > best_score then best, best_score = c, sc end
        end
    end
    trv("遗物评分 %s | 深度 %d/%d 均血 %.0f%%",
        table.concat(report, "  "), S.depth, S.max_depth, avg_hp())
    if best and best_score > 0 then return best, best_score end

    -- 全都没命中关键词：按保底张数
    local fb = cards[MAZE.relic_fallback] or cards[#cards]
    if fb and not used[fb.slot] then return fb, 0 end
    for _, c in ipairs(cards) do if not used[c.slot] then return c, 0 end end
    return nil, 0
end

-- ---------- 路线评分 ----------
-- 结构（2026-12-03 实测）：
--   MapScrollView Variant/Content/<列>
--     └ Container/Layout/{Top|Center|Bottom}RputeMapCard [Variant]/BackImage  ← 可点的分支卡
--          └ TextBack/Text (TMP)                                            ← "BATTLE"/"REST"/"EVENT"/"HELP"…
--   注意：Top 卡片的节点名没有 " Variant"（TopRputeMapCard/BackImage），
--   以前按 "RputeMapCard Variant/BackImage" 匹配，导致顶部那一行永远读不到，
--   于是「只剩底部 HELP 可选」，被当成唯一选项选了外援。
--   只有「当前节点」的那一列卡片是 interactable，其它列点不动
--   RouteCard/Container/HeadText = 当前已选类型；点分支卡会刷新它
-- 分支类型取「完整标签」，否则 BOSS_BATTLE 会被截成 BOSS，和 HeadText 对不上
-- 顺序有讲究：长标签必须排在短标签前面
local ROUTE_KINDS = { "RISKY_BATTLE", "BOSS_BATTLE", "ELITE_BATTLE", "BATTLE", "BOSS", "REST", "SHOP", "EVENT", "HELP" }

local function read_route_cards()
    local cards = {}
    for _, it in ipairs(items_matching("RputeMapCard")) do
        local p = it.path
        if p:find("/BackImage/TextBack/Text (TMP)", 1, true) then
            local col = tonumber(p:match("MapScrollView Variant/Content/(%d+)"))
            local row = p:match("/Layout/(%a+)RputeMapCard")
            local label = strip_tags(it.text):upper()
            local kind = nil
            for _, k in ipairs(ROUTE_KINDS) do
                if label:find(k, 1, true) then kind = k break end
            end
            if col and row and kind then
                local cardPath = p:gsub("/TextBack/Text %(TMP%)$", "")
                cards[#cards + 1] = {
                    col = col, row = row, kind = kind, path = cardPath,
                    x = it.x, y = it.y, label_x = it.x, label_y = it.y,
                }
            end
        end
    end
    return cards
end

-- 标记哪些分支卡当前可点（interactable）
local function mark_clickable(cards)
    local byPath = {}
    for _, b in ipairs(buttons and buttons() or {}) do
        if b.path then byPath[b.path] = b end
    end
    for _, c in ipairs(cards) do
        local b = byPath[c.path]
        c.enabled = b and b.enabled or false
        if b then
            c.button_x, c.button_y = b.x, b.y
            -- x/y 保持文字标签位置；卡片 BackImage 的 Button 中心可能是整列中心，
            -- 用它做坐标点击会落到当前 Center 卡，切不到 Top/Bottom 分支。
        end
    end
    return cards
end

local function choose_route(cards)
    local ahp, mhp = avg_hp(), min_hp()
    local best, best_score = nil, -1e9
    local report = {}
    local function skipped(c)
        if c.kind == "EVENT" and not MAZE.event_on then return true end
        if c.kind == "HELP" and not MAZE.help_on then
            -- 高难区域（用户：高难一定要用支援）才把它当候选
            if not (MAZE.help_hard_only and area_want() >= (MAZE.help_hard_area or 100)) then
                return true
            end
        end
        if c.kind == "SHOP" and not MAZE.shop_on then return true end
        return false
    end

    for _, c in ipairs(cards) do
        local skip = skipped(c)
        if c.enabled and not skip then
            local sc = MAZE.route_score[c.kind] or MAZE.route_default_score
            if c.kind == "RISKY_BATTLE" then
                -- 用户策略：风险战优先（龙宫矿多），但血量不足时让位给休息/事件
                if ahp >= MAZE.risky_full_hp and mhp >= MAZE.risky_full_min_hp then
                    sc = sc + MAZE.risky_full_bonus
                elseif ahp >= MAZE.risky_mid_hp and mhp >= MAZE.risky_mid_min_hp then
                    sc = sc + MAZE.risky_mid_bonus
                else
                    sc = sc - MAZE.risky_low_penalty
                end
                -- Boss 前血量不满：不要把队伍打残进 Boss
                if boss_soon() and ahp < MAZE.risky_boss_hp then
                    sc = sc - MAZE.risky_boss_penalty
                end
                -- 高难/低胜率：第一场 Boss 前避战发育
                local area = S.last_area or area_want()
                local runs = S.area_runs[area] or 0
                local fails = S.area_early_fails[area] or 0
                local history_bad = runs >= MAZE.risk_early_min_runs
                    and fails / runs >= MAZE.risk_early_fail_rate
                local early = S.depth < MAZE.boss_progress_mod
                local hard = area >= MAZE.risk_early_avoid_area or history_bad
                local strong = ahp >= MAZE.risk_early_hp and mhp >= MAZE.risk_early_min_hp
                    and (owns_revive() or owns_mid(2001) or owns_mid(2003) or owns_mid(2004))
                if early and hard and not strong then
                    sc = sc - MAZE.risk_early_penalty
                end
                -- 有复活类遗物时，风险战的安全边际更高
                if owns_revive() then
                    sc = sc + MAZE.risky_revive_bonus
                end
                -- 风险战协同遗物：欧米伽之门（敌方 HP -25%）、黄金像（出撃给矿）
                if owns_mid(2001) or owns_mid(3011) or owns_mid(3023) or owns_mid(3030) then
                    sc = sc + MAZE.risky_synergy_bonus
                end
                -- 精英增幅：选择风险战斗可获得额外遗物，滚雪球
                if owns_mid(2003) or owns_mid(2004) then
                    sc = sc + MAZE.risky_elite_bonus
                end
            elseif c.kind == "REST" then
                if ahp < MAZE.rest_low_hp then sc = sc + MAZE.rest_low_bonus end
                -- 高难：中低血量（rest_low_hp~rest_mid_hp）也值得停下来回血
                if area_want() >= (MAZE.help_hard_area or 100)
                    and ahp >= MAZE.rest_low_hp and ahp < MAZE.rest_mid_hp then
                    sc = sc + MAZE.rest_mid_bonus
                end
                if ahp >= MAZE.rest_high_hp then sc = sc - MAZE.rest_high_penalty end
                -- Boss 前把血补满更值钱
                if boss_soon() and ahp >= 0 and ahp < MAZE.rest_boss_hp then
                    sc = sc + MAZE.rest_boss_bonus
                end
            elseif c.kind == "HELP" then
                -- 外援：借高练度角色，高难优先
                if MAZE.help_hard_only and area_want() >= (MAZE.help_hard_area or 100) then
                    sc = sc + (MAZE.help_bonus or 45)
                end
            elseif c.kind == "BATTLE" or c.kind == "BOSS" then
                if ahp >= MAZE.battle_safe_hp then sc = sc + MAZE.battle_safe_bonus end
            elseif c.kind == "EVENT" then
                if ahp < MAZE.event_low_hp then sc = sc - MAZE.event_low_penalty end
            end
            report[#report + 1] = string.format("%s=%.0f", c.kind, sc)
            if sc > best_score then best, best_score = c, sc end
        end
    end

    -- 只剩没有策略的类型（EVENT/HELP/SHOP）时不主动点，
    -- 交回 rules.txt 点右下「路线选择」走游戏默认项：
    -- 硬点这类节点等于替游戏做了个我们不会评估的决定（外援就是这样被选进去的）。
    if not best then
        local all = {}
        for _, c in ipairs(cards) do
            if c.enabled then all[#all + 1] = c.kind end
        end
        if #all > 0 then
            tr("路线只剩无策略类型（%s），交回规则点默认", table.concat(all, "/"))
            return nil, -1e9
        end
    end

    if #report == 0 then return nil, -1e9 end
    trv("路线评分 %s | 深度 %d/%d 均血 %.0f%%",
        table.concat(report, " "), S.depth, S.max_depth, ahp)
    return best, best_score
end
local function current_route_head()
    for _, it in ipairs(items_matching("MazeRouteSelection/Container/RouteCard/Container/HeadText")) do
        return strip_tags(it.text):upper()
    end
    return ""
end

-- 轮询等 HeadText 变成目标类型（文本扫描约 1.5 秒一次，不能点完立刻读）
local function wait_route_head(kind, timeout)
    local n = math.floor((timeout or 3.0) / 0.3)
    for _ = 1, n do
        if current_route_head() == kind then return true end
        wait(0.3)
    end
    return current_route_head() == kind
end

-- ---------- 各界面处理 ----------
local handling = nil          -- 当前脚本正在接管的界面
local handle_since = 0
local relic_used = {}
local relic_try = 0
local relic_since = nil

local function release(s)
    if handling then
        handling = nil
        relic_since = nil
        block_rules(false)
        tr("交回 rules.txt（离开 %s）", tostring(s))
    end
end

local function handle_relic()
    local ok, err = pcall(function()
        -- 超时/次数保护：脚本卡在遗物界面时把控制权还给 rules.txt，别把跑图卡死
        if relic_since == nil then relic_since = clock and clock() or 0; relic_try = 0 end
        if clock and (clock() - relic_since) > 8.0 then
            logf("遗物界面处理超时，交回 rules.txt")
            relic_used = {}; relic_since = nil; release("选遗物")
            return
        end
        if relic_try >= 4 then
            logf("遗物已尝试 %d 次仍未离开，交回 rules.txt", relic_try)
            relic_used = {}; relic_try = 0; relic_since = nil; release("选遗物")
            return
        end

        block_rules(true)
        handling = "选遗物"
        local hp, ex = read_team()
        if #hp > 0 then S.hp = hp end
        if #ex > 0 then S.ex = ex end
        read_depth()

        local cards = read_relic_cards()
        if #cards == 0 then
            -- 界面还没渲染完整，下一轮再看
            return
        end
        local pick, score = choose_relic(cards, relic_used)
        if not pick then
            relic_used = {}
            pick, score = choose_relic(cards, relic_used)
        end
        if not pick then return end

        relic_try = relic_try + 1
        relic_used[pick.slot] = true
        tr("选遗物 #%d「%s」（分 %.0f）", pick.slot, tostring(pick.name), score)
        -- 多语言下名字不可靠：优先走组件路径，失败再按名字兜底
        if pick.btn then
            click(pick.btn)
        else
            click_label(pick.name)
        end
        wait(1.0)
        if screen() == "选遗物" then
            if pick.btn then
                click_label(pick.name)
            else
                click(pick.btn)
            end
            wait(0.8)
        end
        if screen() ~= "选遗物" then
            S.relics[#S.relics + 1] = pick.name
            S.relic_mids = S.relic_mids or {}
            S.relic_mids[#S.relic_mids + 1] = tonumber(pick.mid) or 0
            relic_used = {}
            relic_try = 0
            relic_since = nil
            release("选遗物")
        end
    end)
    if not ok then logf("handle_relic 出错: %s", tostring(err)) end
end

local route_try = 0
local route_since = nil
local route_obs_sig = ""

local function handle_route()
    local ok, err = pcall(function()
        -- 路线界面也在读队伍状态，顺手更新一次
        local hp = read_team()
        if #hp > 0 then S.hp = hp end
        read_depth()

        local cards = mark_clickable(read_route_cards())
        local pick, score = choose_route(cards)

        if not pick then
            -- 认不出可点的分支：不接管，让 rules.txt 走默认
            if handling then release("路线选择") end
            return
        end

        if not MAZE.route_on then
            local sig = pick.kind .. "@" .. tostring(pick.col)
            if sig ~= route_obs_sig then
                route_obs_sig = sig
                logf("路线（只观察）：可点 %s，分 %.0f", pick.kind, score)
            end
            return
        end

        if route_since == nil then route_since = clock and clock() or 0; route_try = 0 end
        if clock and (clock() - route_since) > 12.0 then
            logf("路线处理超时，交回 rules.txt")
            route_since = nil; route_try = 0; release("路线选择")
            return
        end
        if route_try >= 4 then
            logf("路线已尝试 %d 次仍未离开，交回 rules.txt", route_try)
            route_since = nil; route_try = 0; release("路线选择")
            return
        end

        block_rules(true)
        handling = "路线选择"

        -- 点路线卡，然后循环等 HeadText 真的变成目标类型再确认。
        -- HeadText 快照约 1.5 秒刷新一次，最多等约 3.6 秒；
        -- 中途每隔 1.2 秒补点一次，避免第一次点击被吞。
        local head = current_route_head()
        route_try = route_try + 1
        tr("选路线 %s（分 %.0f，当前 %s）→ 点卡片 %s", pick.kind, score, head, tostring(pick.path))
        -- 路线卡的选中处理可能在 EventTrigger/父节点上，Button.onClick 不一定负责选中。
        -- 统一使用真实鼠标点击卡片 Button 中心；老 DLL 没有 click_real_at 时退回路径点击。
        local vp = viewport and viewport() or { w = 1920, h = 1080 }
        local function click_route_card()
            if click_real_at and pick.button_x and pick.button_y then
                tr("路线点击：真实鼠标 button=%.0f,%.0f kind=%s", pick.button_x, pick.button_y, tostring(pick.kind))
                click_real_at(pick.button_x / vp.w, pick.button_y / vp.h)
            else
                tr("路线点击：路径 kind=%s path=%s", tostring(pick.kind), tostring(pick.path))
                click(pick.path)
            end
        end
        click_route_card()
        local matched = false
        for attempt = 1, 8 do
            if current_route_head() == pick.kind then
                matched = true
                break
            end
            wait(0.3)
            if attempt == 4 then click_route_card() end
        end
        if matched then
            tr("路线已选中 %s", pick.kind)
        else
            tr("等待路线 %s 超时，当前 %s，按现状确认", pick.kind, current_route_head())
        end

        if screen() == "路线选择" then
            click("RouteSelectButton")
            wait(1.2)
        end
        if screen() ~= "路线选择" then
            route_since = nil; route_try = 0
            release("路线选择")
        end
    end)
    if not ok then logf("handle_route 出错: %s", tostring(err)) end
end

-- ---------- 迷宫事件（MazeEvent：休息「片刻安宁」/ 选项事件）----------
-- screen() 对这类界面只认得「未知」，所以按路径判断。
-- 结构（实测）：
--   选项页：MazeEvent/Container/DecisionContainer/DecisionLayout/Selections/SelectionContainerN/SelectionN
--   结果页：MazeEvent/Container/OutcomeContainer/ButtonContainer/Button Variant Next
--   坑：结果页里仍然留着选项文字（例如「进行休息」），所以必须先判结果页。
local EVENT_ROOT = "GameUi/Maze/MazeEvent/"

local function is_event_screen()
    for _, it in ipairs(items_matching(EVENT_ROOT)) do
        if it.path and it.path:find("/Container/", 1, true) then return true end
    end
    return false
end

local function event_outcome_button()
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        if p:find(EVENT_ROOT, 1, true) and p:find("OutcomeContainer/ButtonContainer/Button Variant Next", 1, true) then
            return b
        end
    end
    return nil
end

local function event_options()
    local labels = {}
    for _, it in ipairs(items_matching(EVENT_ROOT)) do
        local p = it.path or ""
        local base = p:match("^(.-/Selections/SelectionContainer%d+/Selection%d+)/Text")
        if base then labels[base] = strip_tags(it.text) end
    end

    local out = {}
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        if p:find(EVENT_ROOT, 1, true) then
            local base = p:match("^(.-/Selections/SelectionContainer(%d+)/Selection(%d+))$")
            if base then
                out[#out + 1] = {
                    path = p,
                    label = labels[base] or strip_tags(b.label or ""),
                    group = tonumber(b.path:match("SelectionContainer(%d+)") or "0"),
                }
            end
        end
    end
    return out
end

local EVENT_PREFER = { "遗物", "宝物", "宝箱", "龙宫矿", "强化", "获得", "报酬", "攻击力", "技能",
                       "遺物", "レリック", "寶物", "龍宮鉱", "強化", "獲得", "報酬", "攻撃力", "スキル" }
local EVENT_AVOID = { "休息", "休整", "睡眠", "离开", "放弃", "撤退",
                      "休憩", "離脱", "諦め", "撤退" }

local function score_event_option(opt)
    local label = opt.label or ""
    local sc = 0
    for _, k in ipairs(EVENT_PREFER) do
        if label:find(k, 1, true) then sc = sc + 30 end
    end
    for _, k in ipairs(EVENT_AVOID) do
        if label:find(k, 1, true) then
            sc = sc - 25
            -- 残血时休息才有意义
            if avg_hp() >= 0 and avg_hp() < 55 then sc = sc + 40 end
        end
    end
    return sc
end

local event_try = 0
local event_since = nil
local event_option_done = false

-- 事件界面的按钮优先直接触发 onClick。
-- 原因：结果页的父 CanvasGroup 可能 interactable=false，指针点击只会触发
-- SoundEffectOnClick（能听到音效），但 Button.OnPointerClick 会拒绝调用 onClick。
-- 直接 onClick 可以绕过这层拦截；旧 DLL 没有 click_direct 时回退到普通 click。
local function click_event(sub)
    if click_direct then
        local ok = click_direct(sub)
        if ok then return true end
    end
    -- 旧 DLL 没有 click_direct 时，用按钮中心做一次 UI 射线点击。
    -- 这能命中按钮的实际子节点/命中区域，避免只触发表现层音效。
    if click_at and buttons and viewport then
        local vp = viewport()
        if vp and vp.w and vp.h and vp.w > 0 and vp.h > 0 then
            for _, b in ipairs(buttons()) do
                if (b.path or ""):find(sub, 1, true) then
                    click_at(b.x / vp.w, b.y / vp.h)
                    return true
                end
            end
        end
    end
    click(sub)
    return true
end

local function leave_event()
    event_since = nil
    event_try = 0
    event_option_done = false
    release("事件")
end

local function handle_event()
    local ok, err = pcall(function()
        if event_since == nil then
            event_since = clock and clock() or 0
            event_try = 0
            event_option_done = false
        end
        if clock and (clock() - event_since) > 12.0 then
            tr("事件界面处理超时，交回 rules.txt")
            leave_event()
            return
        end
        if event_try >= 4 then
            tr("事件已尝试 %d 次仍未离开，交回 rules.txt", event_try)
            leave_event()
            return
        end

        block_rules(true)
        handling = "事件"

        local hp = read_team()
        if #hp > 0 then S.hp = hp end
        read_depth()

        local opts = event_options()
        local nx = event_outcome_button()

        -- 先点可见的选项卡：OutcomeContainer 可能是隐藏的预加载层
        -- （CanvasGroup alpha=0 / blocksRaycasts=false），此时 Next 只会响音效，
        -- 真正的动作在可见的 SelectionN 上。
        if #opts > 0 and not event_option_done then
            local best, best_score, report = nil, -1e9, {}
            for _, o in ipairs(opts) do
                local sc = score_event_option(o)
                report[#report + 1] = string.format("%s=%.0f", o.label, sc)
                if sc > best_score then best, best_score = o, sc end
            end
            if best then
                event_try = event_try + 1
                tr("事件选项：%s → 选「%s」(%.0f)", table.concat(report, " / "), best.label, best_score)
                click_event(best.path)
                event_option_done = true
                wait(1.5)
                if not is_event_screen() then leave_event(); return end
                -- 选完选项后结果层才会显示/可交互，再点「下一步」
                nx = event_outcome_button()
                if nx then
                    event_try = event_try + 1
                    tr("事件结果页 → 下一步（均血 %.0f%%）", avg_hp())
                    click_event("OutcomeContainer/ButtonContainer/Button Variant Next")
                    wait(1.3)
                end
                if not is_event_screen() then leave_event() end
                return
            end
        end

        -- 结果页 / 没有选项的界面：点下一步
        if nx then
            event_try = event_try + 1
            tr("事件结果页 → 下一步（均血 %.0f%%）", avg_hp())
            click_event("OutcomeContainer/ButtonContainer/Button Variant Next")
            wait(1.3)
            if not is_event_screen() then leave_event() end
            return
        end
    end)
    if not ok then logf("handle_event 出错: %s", tostring(err)) end
end

-- ===== maze/60_scout.lua =====
-- ---------- 战力侦察（关卡准备界面）----------
-- 出击前游戏会显示双方「总战力」和每个角色的战斗力，这是最可靠的胜率依据。
-- 采集下来用于「RISKY vs BATTLE 到底难多少」的建模。

local function parse_power(s)
    if not s then return nil end
    s = strip_tags(tostring(s)):gsub("[,%s]", "")
    local num, unit = s:match("^(%d+%.?%d*)([KMB]?)$")
    if not num then return nil end
    local v = tonumber(num)
    if not v then return nil end
    if unit == "K" then v = v * 1000
    elseif unit == "M" then v = v * 1000000
    elseif unit == "B" then v = v * 1000000000 end
    return math.floor(v + 0.5)
end

local scout_last_screen = nil
local scout_logged = false

local function scout_battle()
    local player, enemy, title = nil, nil, ""
    local pslots, eslots = {}, {}
    for _, it in ipairs(text_items()) do
        local p = it.path or ""
        if p:find("QuestPreparation", 1, true) then
            if ends_with(p, "/VsBack/Player/PlayerPower") then
                player = parse_power(it.text)
            elseif ends_with(p, "/VsBack/PveBack/Enemy/EnemyPower") then
                enemy = parse_power(it.text)
            elseif ends_with(p, "/QuestInfoPanel/InfoLayout/TitleBack/Mask/Body") then
                title = strip_tags(it.text)
            elseif p:find("PartyOrganization/Slots/", 1, true)
                and ends_with(p, "Container/Parts/BottomRight/Text") then
                local slot = tonumber(p:match("Slots/(%d+)"))
                local v = parse_power(it.text)
                if slot and v then
                    if p:find("PlayerPartyOrganization", 1, true) then
                        pslots[slot] = v
                    elseif p:find("EnemyPartyOrganization", 1, true) then
                        eslots[slot] = v
                    end
                end
            end
        end
    end
    -- 迷宫里的出击准备只显示我方战力（敌方隐藏），所以敌方缺失也要记录
    if not player then return end
    if scout_logged then return end
    scout_logged = true
    local function slots_str(t)
        local out = {}
        for i = 0, 5 do
            if t[i] then out[#out + 1] = tostring(t[i]) end
        end
        return table.concat(out, "/")
    end
    if enemy and enemy > 0 then
        trv("战力侦察 关卡=%s 我方=%d 敌方=%d 比=%.2f 我方位=%s 敌方位=%s",
            title ~= "" and title or "?", player, enemy, player / enemy,
            slots_str(pslots), slots_str(eslots))
    else
        trv("战力侦察 关卡=%s 我方=%d 敌方=隐藏 我方位=%s",
            title ~= "" and title or "?", player, slots_str(pslots))
    end
end

-- ---------- 结算侦察 ----------
local settle_logged = false

local function scout_settle()
    if settle_logged then return end
    local depth, maxd, kills, ore, area = nil, nil, nil, nil, nil
    for _, it in ipairs(text_items()) do
        local p = it.path or ""
        if p:find("MazeSearchResult", 1, true) then
            local t = strip_tags(it.text)
            if p:find("/ProgressInfo/Container/Progress/Container/Text", 1, true) then
                local a, b = t:match("(%d+)%s*/%s*(%d+)")
                if a then depth, maxd = tonumber(a), tonumber(b) end
                area = tonumber(t:match("第(%d+)"))
            elseif p:find("DefeatedCount", 1, true) then
                kills = tonumber(t:match("(%d+)"))
            elseif p:find("TotalVolume/TotalVolumeText", 1, true) then
                ore = tonumber(t:match("(%d+)"))
            end
        end
    end
    if not depth then return end
    settle_logged = true
    -- 以深度为准：depth == max 就是正常通关。结算页可能保留预加载的
    -- 「战斗失败/撤退」等文字，不能据此判失败（会误报并弹 DEFEAT）。
    local failed = (maxd and depth and depth < maxd) or false
    tr("结算：区域=%s 深度=%d/%d 击杀=%s 最终矿=%s 商店花费=%d 末血=%d%% failed=%s buys=%d",
        tostring(area), depth, maxd, tostring(kills), tostring(ore), S.spent or 0, avg_hp(),
        tostring(failed), S.buys or 0)
    S.spent = 0
    S.buys = 0
    S.runs = (S.runs or 0) + 1
    -- 记录本区域「前期是否失败」：用于高难时避战发育
    local a = area or area_want()
    if a then
        S.last_area = a
        S.area_runs[a] = (S.area_runs[a] or 0) + 1
        if failed and depth <= MAZE.boss_progress_mod then
            S.area_early_fails[a] = (S.area_early_fails[a] or 0) + 1
        end
    end
    -- 首战失败连败：depth<=1 且失败才算；通过第一场就清零
    if failed and depth <= 1 then
        S.first_fail_streak = (S.first_fail_streak or 0) + 1
        tr("首战失败连败=%d", S.first_fail_streak)
        if S.first_fail_streak >= (MAZE.first_fail_stop or 10) then
            S.stop_reason = "首战连续失败达到上限，数值不足，需要养成"
            tr("停止：%s", S.stop_reason)
            if block_rules then block_rules(true) end
            if auto_pause then pcall(auto_pause, S.stop_reason) end
            handling = S.stop_reason
        end
    elseif depth and depth > 1 then
        S.first_fail_streak = 0
    end
end

-- ===== maze/70_shop_floor.lua =====
-- ---------- 迷宫内商店：用龙宫矿买遗物 ----------
-- 结构（实测）：
--   MazeShop/Container/RelicContainer/ScrollView Variant/Content/<n>/
--     Head/NameText            遗物名
--     DetailText               描述
--     Container/Layout/PriceText        价格（CanceledPriceText 是划掉的原价）
--     Container/Button Variant RelicCommodity   购买按钮
--   MazeShop/Container/OreAmount/AmountText   当前矿
--   离开：MazeShop/Container/ButtonContainer/LeaveButtonContainer/Button Variant Leave
local MAZE_SHOP = "GameUi/Maze/MazeShop/"

local function read_shop_relics()
    local items, ore = {}, nil
    for _, it in ipairs(text_items()) do
        local p = it.path or ""
        if p:find(MAZE_SHOP, 1, true) then
            local slot = tonumber(p:match("/RelicContainer/ScrollView Variant/Content/(%d+)"))
            if slot then
                local e = items[slot] or { slot = slot }
                items[slot] = e
                local txt = strip_tags(it.text)
                if ends_with(p, "/Head/NameText") then
                    e.name = txt
                elseif ends_with(p, "/DetailText") then
                    e.detail = txt
                elseif ends_with(p, "/Container/Layout/PriceText") then
                    e.price = tonumber(txt:match("(%d+)"))
                end
            elseif p:find("/OreAmount/AmountText", 1, true) then
                ore = tonumber((strip_tags(it.text):gsub("[,%s]", "")))
            end
        end
    end
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        local slot = tonumber(p:match("/Content/(%d+)/Container/Button Variant RelicCommodity"))
        if slot and items[slot] then
            items[slot].btn = p
            items[slot].can = b.enabled
        end
    end

    -- 多语言下商品名不可靠：按图标 AssetId 反查 mid，评分/标签优先用 ID
    if shop_relics_dump then
        local ok, txt = pcall(shop_relics_dump)
        if ok and type(txt) == "string" then
            for line in txt:gmatch("[^\r\n]+") do
                local slotS, midS = line:match("^(%d+)\t(%d+)")
                local slot, mid = tonumber(slotS), tonumber(midS)
                if slot and mid and mid > 0 and items[slot] then
                    items[slot].mid = mid
                end
            end
        end
    end

    local list = {}
    for _, e in pairs(items) do
        if e.name and e.btn then list[#list + 1] = e end
    end

    table.sort(list, function(a, b) return a.slot < b.slot end)
    return list, ore
end

local shop_entry_logged = nil
local shop_try = 0
local shop_since = nil
local shop_ore_est = nil      -- 本地估算余额：买完立刻扣，避免界面文本延迟导致重复买/超支

local function handle_maze_shop()
    local ok, err = pcall(function()
        if shop_since == nil then shop_since = clock and clock() or 0; shop_try = 0 end
        if (S.spent or 0) == 0 then shop_entry_logged = nil end
        if clock and (clock() - shop_since) > 40.0 then
            tr("迷宫商店处理超时，交回 rules.txt")
            shop_since = nil; shop_try = 0; shop_ore_est = nil; release("迷宫内商店")
            return
        end
        if shop_try >= 6 then
            shop_since = nil; shop_try = 0; shop_ore_est = nil; release("迷宫内商店")
            return
        end

        block_rules(true)
        handling = "迷宫内商店"

        local list, ore = read_shop_relics()
        local hp = read_team()
        if #hp > 0 then S.hp = hp end
        read_depth()

        if (shop_entry_logged or 0) ~= (S.depth + 1) * 1000 + (S.max_depth or 0) then
            shop_entry_logged = (S.depth + 1) * 1000 + (S.max_depth or 0)
            tr("进店：深度=%d/%d 矿=%s 在售=%d 本局已花=%d",
                S.depth or 0, S.max_depth or 0, tostring(ore), list and #list or 0, S.spent or 0)
        end

        if not list or #list == 0 or not ore then
            logf("迷宫商店读取失败：件数=%s 矿=%s", tostring(list and #list or -1), tostring(ore))
            return
        end

        -- 界面上的矿文本刷新有延迟：取「界面值」和「本地估算」的较小者
        if shop_ore_est == nil then shop_ore_est = ore end
        local oreNow = math.min(ore, shop_ore_est)
        local budget = math.floor(oreNow * (MAZE.shop_spend_ratio or 0.6))
        local best, bestScore = nil, -1
        for _, e in ipairs(list) do
            if e.price and e.price <= ore and e.price <= budget then
                local sc = score_relic({ name = e.name, detail = e.detail, mid = e.mid }, "shop")
                -- 残血时治疗类加权
                if avg_hp() >= 0 and avg_hp() < 55 then
                    local t = tostring(e.name or "") .. " " .. tostring(e.detail or "")
                    if t:find("恢复", 1, true) or t:find("回复", 1, true) or t:find("治疗", 1, true) then
                        sc = sc + 40
                    end
                end
                if sc >= (MAZE.shop_min_score or 55) and sc > bestScore then
                    best, bestScore = e, sc
                end
            end
        end

        -- 只有「必要」才买：缺回复/减伤（残血）或缺防暴毙，或者分数特别高
        local function shop_need_hp()
            local need_hp = MAZE.shop_need_hp or 80
            if area_want() >= 100 then need_hp = MAZE.shop_need_hp_hard or 90 end
            -- Boss 前（深度 2~4 / 7~9 / 12~14）：不满血就补
            if boss_soon() then need_hp = math.max(need_hp, 100) end
            return need_hp
        end
        local function is_heal_relic(e)
            local t = relic_tags(e)
            if t.heal then return true end
            local text = tostring(e.name or "") .. " " .. tostring(e.detail or "")
            return text:find("恢复", 1, true) or text:find("回复", 1, true)
                or text:find("治疗", 1, true) or text:find("生命核心", 1, true)
                or text:find("完全恢复", 1, true) or text:find("活力核心", 1, true)
        end
        local function necessary(e)
            local t = relic_tags(e)
            local need = false
            local need_hp = shop_need_hp()
            local low_hp = min_hp()
            if (t.heal or t.defense) and low_hp >= 0 and low_hp < need_hp then
                need = true
            end
            if t.revive and owns_count({ "复活", "苏生", "复生", "复苏", "不屈" }) < 2 then
                need = true
            end
            return need
        end

        -- 持有「龙宫矿核心」时购物会让它失效，所以只买必要件
        local keep_ore_relic = owns_any({ "龙宫矿核心" })
        -- 本局总预算：按当前深度动态增长（depth 0→60，4→240，9→465，12→600）
        local run_cap = math.min(MAZE.run_spend_cap or 600, 60 + 45 * (S.depth or 0))
        if (S.spent or 0) >= run_cap then
            tr("迷宫商店：本局已花 %d（上限 %d），剩下的留给调装", S.spent, run_cap)
            click("MazeShop/Container/ButtonContainer/LeaveButtonContainer/Button Variant Leave")
            wait(1.2)
            shop_since = nil; shop_try = 0; shop_ore_est = nil
            release("迷宫内商店")
            return
        end

        local pick, pickScore = nil, -1
        for _, e in ipairs(list) do
            if e.price and e.price <= oreNow and e.can ~= false then
                local sc = select(1, score_relic({ name = e.name, detail = e.detail }, "shop"))
                local must = necessary(e)
                local hp_now = min_hp()
                local healthy = hp_now >= 0 and hp_now >= shop_need_hp()
                -- 队伍健康时，纯回复类（生命核心/完全恢复等）即使评分高也不买：
                -- 它们的效果是回满血，健康时没有收益。
                local skip_heal = (not must) and healthy and is_heal_relic(e)
                -- 保命的（残血时的回复/减伤、缺防暴毙）可以突破预算；其它受预算限制
                local affordable = must or e.price <= budget
                local okBuy = false
                if skip_heal then
                    okBuy = false
                elseif must then
                    okBuy = true
                elseif (not keep_ore_relic) and affordable and sc >= (MAZE.shop_min_score or 70) + 30 then
                    okBuy = true  -- 极品（持有矿加成遗物时不买）
                end
                if okBuy and sc > pickScore then pick, pickScore = e, sc end
            end
        end
        best, bestScore = pick, pickScore

        if best and (S.buys or 0) >= (MAZE.shop_max_buys or 2) then
            tr("迷宫商店：本局已买 %d 件，剩下的留给调装", S.buys or 0)
            best = nil
        end

        if not best then
            tr("迷宫商店：没有值得买的（矿 %d，预算 %d，%d 件在售）", ore, budget, #list)
            click("MazeShop/Container/ButtonContainer/LeaveButtonContainer/Button Variant Leave")
            wait(1.2)
            if screen() ~= "迷宫内商店" then
                shop_since = nil; shop_try = 0; shop_ore_est = nil; release("迷宫内商店")
            end
            return
        end

        shop_try = shop_try + 1
        S.spent = (S.spent or 0) + (best.price or 0)
        S.buys = (S.buys or 0) + 1
        trv("迷宫商店：买「%s」(%d 矿 / 余额 %d / 分 %.0f / 本局已花 %d)",
            best.name, best.price, oreNow, bestScore, S.spent)
        click(best.btn)
        -- 买完立刻扣本地估算，再轮询界面余额是否真的下降
        local before = oreNow
        local after = math.max(0, before - (best.price or 0))
        for i = 1, 10 do
            wait(0.3)
            local _, o2 = read_shop_relics()
            if o2 and o2 < before then
                after = o2
                break
            end
        end
        shop_ore_est = after
        if after <= 0 then
            tr("迷宫商店：矿已花光，离开")
            click("MazeShop/Container/ButtonContainer/LeaveButtonContainer/Button Variant Leave")
            wait(1.2)
            shop_since = nil; shop_try = 0; shop_ore_est = nil
            release("迷宫内商店")
            return
        end
    end)
    if not ok then logf("handle_maze_shop 出错: %s", tostring(err)) end
end

-- ===== maze/80_helper.lua =====
-- ---------- 外援/支援（借角色） ----------
-- 真实流程（从 IL2CPP 类型表确认，2026-12-05）：
--   1) HelpOption    -> MazeHelperSelection：选「属性/类型」（HelpSelectionOption.CanSelect）
--   2) HelpDecision  -> MazeHelperDecision ：最多 6 张角色卡（HelpCharacterOption：名字/战力/借出者/稀有度）
--   3) PartyFormation-> 编队（GameUi/Organization）：把助っ人编入空位
--
-- 旧实现只处理第 1 步，而且 rules.txt 的 leave_helper 会在候选异步加载前点「离开」，
-- 所以实际上一次支援都没选过。现在整段由 Lua 接管，并先进入探针模式抓卡片结构。
local EMPTY_MARKS = { "无可选", "居ません", "No selectable", "no selectable", "選択できる" }
local helper_probe_done = false
local helper_search_tried = false
local helper_stage = nil
local helper_pick_name = ""
local HELPER_PROBE = false  -- 自动化选人


local function helper_decision_present()
    return ui_has_path("MazeHelperDecision")
end

local function helper_formation_present()
    return ui_has_path("GameUi/Organization") or ui_has_path("MemoryOrganization")
end

local function helper_formation_title()
    for _, t in ipairs(text_items and text_items() or {}) do
        local s = strip_tags(t.text or "")
        if s:find("选择外援", 1, true) then return true end
    end
    return false
end

local function helper_is_empty_label(t)
    t = tostring(t or "")
    for _, k in ipairs(EMPTY_MARKS) do
        if t:find(k, 1, true) then return true end
    end
    return false
end

local function helper_type_slots()
    local slots = {}
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        if p:find("MazeHelperSelection", 1, true)
            and (p:find("CharacterTypeContainer", 1, true) or p:find("AttributeContainer", 1, true))
            and p:find("SelectionButton", 1, true) then
            slots[#slots + 1] = b
        end
    end
    return slots
end

local function helper_leave_any()
    -- 先关掉「探索状况」浮窗，否则它会挡住下面的「离开」
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        if p:find("MazeSearchStatusWindow", 1, true)
            and (p:find("Close", 1, true) or p:find("Scale Button", 1, true)) then
            click(p)
            wait(0.8)
            break
        end
    end
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        local l = tostring(b.label or "")
        if (p:find("MazeHelperSelection", 1, true) or p:find("MazeHelperDecision", 1, true))
            and (p:find("Leave", 1, true) or l:find("离开", 1, true) or l:find("戻", 1, true)) then
            click(p)
            wait(1.2)
            return true
        end
    end
    return false
end

local function helper_card_root(p)
    p = tostring(p or "")
    local i = p:find("/Button", 1, true)
    if i then return p:sub(1, i - 1) end
    return p
end

local function helper_cards()
    local list = {}
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        if b.enabled and p:find("MazeHelperDecision", 1, true)
            and not p:find("Leave", 1, true)
            and not p:find("SearchStatus", 1, true)
            and not p:find("Close", 1, true) then
            list[#list + 1] = b
        end
    end
    return list
end

local function helper_card_info(b)
    local root = helper_card_root(b.path)
    local info = { name = "", power = 0, level = 0, rarity = "", user = "", buttonText = "", btn = b }
    local nums = {}
    for _, t in ipairs(text_items and text_items() or {}) do
        local p = t.path or ""
        if p:find(root, 1, true) then
            local s = strip_tags(t.text)
            if p:find("nameText", 1, true) then info.name = s end
            if p:find("powerText", 1, true) then info.power = to_num(s) or 0 end
            if p:find("userName", 1, true) then info.user = s end
            if p:find("buttonText", 1, true) then info.buttonText = s end
            local r = s:match("LR%+?%d*") or s:match("UR%+?") or s:match("SSR%+?") or s:match("SR%+?")
            if r and #r > #info.rarity then info.rarity = r end
            local n = to_num(s)
            if n then nums[#nums + 1] = n end
        end
    end
    if info.name == "" and b.label and not helper_is_empty_label(b.label) then
        info.name = strip_tags(b.label)
    end
    if info.power == 0 then
        for _, n in ipairs(nums) do if n > info.power then info.power = n end end
    end
    if info.level == 0 then
        for _, t in ipairs(text_items and text_items() or {}) do
            local p = t.path or ""
            if p:find(root, 1, true) and p:find("Level", 1, true) then
                info.level = to_num(strip_tags(t.text)) or 0
            end
        end
    end
    return info
end

-- 支援评分：职责 + 稀有度 + 战力(练度) + 角色评级 + 队伍状态
-- 下面四张换算表优先用 maze/45_helper_meta.lua 里的 HELPER_SCORE_CFG
-- （由 bot/data/scoring/characters.xlsx 的「评分规则」页生成）；
-- 生成表缺失时回退到这里的默认值。要改规则请改 Excel，别改这里。
local SCORE_CFG = (type(HELPER_SCORE_CFG) == "table") and HELPER_SCORE_CFG or {}
-- 职责：输出 50 / 坦克 30 / 辅助 20（控制 25；有些辅助兼输出，用 special 补）
local ROLE_SCORE = SCORE_CFG.role
    or { dps = 50, tank = 30, support = 20, control = 25, unknown = 20 }
-- 稀有度：LR 以上只有数值差别，LR+1~5 与 LR 同档；SSR/UR 有 + 档
local RARITY_SCORE = SCORE_CFG.rarity or {
    R = 5, ["R+"] = 8,
    SR = 12, ["SR+"] = 15,
    SSR = 30, ["SSR+"] = 35,
    UR = 40, ["UR+"] = 45,
    LR = 50,
    unknown = 20,
}
-- 角色评级（GameKee LR 榜：EX/S/A/B/C/D；未评级按 0——版本里未评级一律当弱）
local TIER_SCORE = SCORE_CFG.tier
    or { EX = 50, SS = 50, ["S+"] = 45, S = 40, A = 30, B = 15, C = 5, D = 0, ["—"] = 0 }
-- HELPER_META 由 bot/tools/scoring/char_apply.py 从 bot/data/scoring/characters.xlsx 生成，
-- 见 maze/45_helper_meta.lua（bundle 中排在 80_helper.lua 前面）。
-- 不要再在这里手写映射表；改 Excel 后双击 bot/tools/导入角色评分.cmd。

local function helper_meta(name, mid)
    -- HELPER_META 由生成表提供（maze/45_helper_meta.lua）：
    -- 优先 masterId，其次完整称号/别名，最后才做短称号子串兜底。
    local nm = tostring(name or "")
    if HELPER_META then
        if mid then
            for _, m in ipairs(HELPER_META) do
                if m.mid == mid then return m end
            end
        end
        for _, m in ipairs(HELPER_META) do
            if m.title == nm then return m end
        end
        for _, m in ipairs(HELPER_META) do
            for _, a in ipairs(m.aliases or {}) do
                if a == nm then return m end
            end
        end
        for _, m in ipairs(HELPER_META) do
            if m.pattern and nm:find(m.pattern, 1, true) then return m end
        end
    end
    return { role = "unknown", tier = "—", special = 0 }
end

local function helper_score(info)
    local meta = helper_meta(info.name, info.mid)
    local rar_raw = tostring(info.rarity or "")
    -- dump 里是枚举名（Ssr / SsrPlus），文本卡里是 "SSR+2"；先归一成大写再取档
    local rar_up = rar_raw:upper():gsub("[^A-Z+]", "")
    if rar_up:find("PLUS", 1, true) then rar_up = rar_up:gsub("PLUS", "+") end
    local rar_base = rar_up:match("^(%u+)") or "unknown"
    -- LR+1~5 与 LR 同档；其余保留 + 档
    local rar_key = rar_base
    if rar_base ~= "LR" and rar_up:find("+", 1, true) then rar_key = rar_base .. "+" end
    if not RARITY_SCORE[rar_key] and RARITY_SCORE[rar_base] then rar_key = rar_base end
    local rating = meta.rating or TIER_SCORE[meta.tier] or TIER_SCORE["—"]
    local s = (ROLE_SCORE[meta.role] or ROLE_SCORE.unknown)
        + (RARITY_SCORE[rar_key] or RARITY_SCORE.unknown)
        + rating
        + (tonumber(info.power) or 0) / 1000
        + (meta.special or 0)

    -- 队伍状态：减员/有人 <20% -> 生存优先；健康 -> 输出优先
    local members = #S.hp
    local mhp = min_hp()
    local urgent = members < 5 or (mhp and mhp < 20)
    if urgent then
        if meta.role == "tank" or meta.role == "support" then s = s + 15 end
        if meta.role == "dps" then s = s + 5 end
    else
        if meta.role == "dps" then s = s + 15 end
        if meta.role == "tank" then s = s - 10 end
    end
    -- 中期（第一场 Boss 后）最多一个坦克：候选坦克再扣
    if meta.role == "tank" and S.depth >= MAZE.boss_progress_mod then s = s - 15 end
    return s
end

local function helper_dump_score(c)
    local role = "unknown"
    local r = tostring(c.role or ""):lower()
    if r:find("tank", 1, true) then role = "tank"
    elseif r:find("support", 1, true) then role = "support"
    elseif r:find("control", 1, true) then role = "control"
    elseif r:find("attacker", 1, true) then role = "dps" end
    local meta = helper_meta(c.name, c.mid)
    if meta.role ~= "unknown" then role = meta.role end
    local rar_raw = tostring(c.rarity or "")
    local rar_up = rar_raw:upper():gsub("[^A-Z+]", "")
    if rar_up:find("PLUS", 1, true) then rar_up = rar_up:gsub("PLUS", "+") end
    local rar_base = rar_up:match("^(%u+)") or "unknown"
    local rar_key = rar_base
    if rar_base ~= "LR" and rar_up:find("+", 1, true) then rar_key = rar_base .. "+" end
    if not RARITY_SCORE[rar_key] and RARITY_SCORE[rar_base] then rar_key = rar_base end
    local rating = meta.rating or TIER_SCORE[meta.tier] or TIER_SCORE["—"]
    return (ROLE_SCORE[role] or ROLE_SCORE.unknown)
        + (RARITY_SCORE[rar_key] or RARITY_SCORE.unknown)
        + rating
        + (tonumber(c.power) or 0) / 1000
        + (math.min(tonumber(c.level) or 0, 100) / 10)
        + (meta.special or 0)
end

local function candidate_allowed(c)
    local min_lv = MAZE.helper_min_level or 0
    local lv = tonumber(c.level) or 0
    if min_lv > 0 and lv > 0 and lv < min_lv then return false end
    return true
end

-- 与候选同一口径的“队伍成员价值”（不把稀有度当主判据；候选/成员稀有度可能一边读不到）。
local function candidate_core(c)
    local role = "unknown"
    local r = tostring(c.role or ""):lower()
    if r:find("tank", 1, true) then role = "tank"
    elseif r:find("support", 1, true) then role = "support"
    elseif r:find("control", 1, true) then role = "control"
    elseif r:find("attacker", 1, true) then role = "dps" end
    local meta = helper_meta(c.name, c.mid)
    if meta.role ~= "unknown" then role = meta.role end
    local rating = meta.rating or TIER_SCORE[meta.tier] or TIER_SCORE["—"]
    return (ROLE_SCORE[role] or ROLE_SCORE.unknown)
        + rating
        + (tonumber(c.power) or 0) / 1000
        + (meta.special or 0)
end

local function member_core(s)
    local meta = helper_meta(nil, s.mid)
    local role = meta.role or "unknown"
    local rating = meta.rating or TIER_SCORE[meta.tier] or TIER_SCORE["—"]
    return (ROLE_SCORE[role] or ROLE_SCORE.unknown)
        + rating
        + (tonumber(s.power) or 0) / 1000
        + (meta.special or 0)
end

-- ---------- 支援预评分（自己的角色 + 社团可借角色） ----------
-- 数据源：
--   own_dump()      自己全部角色（关卡准备/主界面即可，无需点编队）
--   club_all_dump() 社团成员列表 Controller.ArgsList 全量（21 人 × 3 位）
-- 目的：选类型/属性池时，选“想要的角色质量最高”的池子；支援选择时按 MasterId 评分。
local POOL_TYPE_ORDER = { "Physical", "EN", "Agility" }
local POOL_ATTR_ORDER = { "Cute", "Smart", "Shy", "Aggressive", "Comical", "Clever" }
local ATTR_BONUS = SCORE_CFG.attr
    or { Cute = 0, Smart = 0, Shy = 0, Aggressive = 0, Comical = 0, Clever = 0 }

local function char_dump_score(c)
    local meta = helper_meta(c.name, c.mid)
    local rar_raw = tostring(c.rarity or "")
    local rar_up = rar_raw:upper():gsub("[^A-Z+]", "")
    if rar_up:find("PLUS", 1, true) then rar_up = rar_up:gsub("PLUS", "+") end
    local rar_base = rar_up:match("^(%u+)") or "unknown"
    local rar_key = rar_base
    if rar_base ~= "LR" and rar_up:find("+", 1, true) then rar_key = rar_base .. "+" end
    if not RARITY_SCORE[rar_key] and RARITY_SCORE[rar_base] then rar_key = rar_base end
    local rating = meta.rating or TIER_SCORE[meta.tier] or TIER_SCORE["—"]
    return (ROLE_SCORE[meta.role] or ROLE_SCORE.unknown)
        + (RARITY_SCORE[rar_key] or RARITY_SCORE.unknown)
        + rating
        + (tonumber(c.power) or 0) / 1000
        + (meta.special or 0)
end

local function parse_own_dump(txt)
    local out = {}
    for line in tostring(txt or ""):gmatch("[^\r\n]+") do
        local f = {}
        for seg in (line .. "\t"):gmatch("(.-)\t") do f[#f + 1] = seg end
        local mid = tonumber(f[1])
        if mid and mid > 0 and #f >= 9 then
            local c = {
                mid = mid, name = f[2] or "", ctype = f[3] or "", attr = f[4] or "",
                pos = f[5] or "", role = f[6] or "", rarity = f[7] or "",
                level = tonumber(f[8]) or 0, power = tonumber(f[9]) or 0,
                count = 1,
            }
            local old = out[mid]
            if old then
                old.count = (old.count or 1) + 1
                if char_dump_score(c) > char_dump_score(old) then
                    c.count = old.count
                    out[mid] = c
                end
            else
                out[mid] = c
            end
        end
    end
    return out
end

local function parse_club_all_dump(txt)
    local out = {}
    for line in tostring(txt or ""):gmatch("[^\r\n]+") do
        local f = {}
        for seg in (line .. "\t"):gmatch("(.-)\t") do f[#f + 1] = seg end
        local mid = tonumber(f[3])
        if mid and mid > 0 and #f >= 11 then
            local c = {
                mid = mid, name = f[4] or "", ctype = f[5] or "", attr = f[6] or "",
                pos = f[7] or "", role = f[8] or "", rarity = f[9] or "",
                level = tonumber(f[10]) or 0, power = tonumber(f[11]) or 0,
                count = 1,
            }
            local old = out[mid]
            if old then
                old.count = (old.count or 1) + 1
                if char_dump_score(c) > char_dump_score(old) then
                    c.count = old.count
                    out[mid] = c
                end
            else
                out[mid] = c
            end
        end
    end
    return out
end

local function ensure_own_chars()
    if S.own_chars then return end
    if not own_dump then return end
    local ok, txt = pcall(own_dump)
    if not ok or type(txt) ~= "string" then return end
    local tbl = parse_own_dump(txt)
    local unique, total = 0, 0
    for _, c in pairs(tbl) do unique = unique + 1; total = total + (c.count or 1) end
    if unique > 0 then
        S.own_chars = tbl
        S.own_ts = clock and clock() or 0
        tr("预评分：自己角色快照 唯一=%d 总次数=%d", unique, total)
    end
end

local function ensure_club_chars()
    if not ui_has_path("CircleMemberList") then return end
    local now = clock and clock() or 0
    if S.club_chars and now - (S.club_ts or 0) < 3600 then
        if not S.club_cache_logged then
            S.club_cache_logged = true
            local unique, total = 0, 0
            for _, c in pairs(S.club_chars) do unique = unique + 1; total = total + (c.count or 1) end
            tr("预评分：社团快照命中缓存 唯一=%d 总次数=%d", unique, total)
        end
        return
    end
    if not club_all_dump then return end
    local ok, txt = pcall(club_all_dump)
    if not ok or type(txt) ~= "string" then return end
    local tbl = parse_club_all_dump(txt)
    local unique, total = 0, 0
    for _, c in pairs(tbl) do unique = unique + 1; total = total + (c.count or 1) end
    if unique > 0 then
        S.club_chars = tbl
        S.club_ts = now
        S.club_cache_logged = true
        tr("预评分：社团支援快照 唯一=%d 总次数=%d", unique, total)
        -- 临时诊断：把社团角色的预评分明细打出来，方便核对池选择。
        local arr = {}
        for _, c in pairs(tbl) do arr[#arr + 1] = c end
        table.sort(arr, function(a, b) return (a.count or 1) > (b.count or 1) end)
        for i = 1, math.min(8, #arr) do
            local c = arr[i]
            tr("社团预评分 #%d mid=%s name=%s count=%d type=%s attr=%s pos=%s role=%s",
                i, tostring(c.mid), tostring(c.name), tonumber(c.count) or 1,
                tostring(c.ctype), tostring(c.attr), tostring(c.pos), tostring(c.role))
        end
    end
end

local function all_snapshot_chars()
    local merged = {}
    local function add(c)
        local mid = c.mid
        if not mid then return end
        local old = merged[mid]
        if old then
            old.count = (old.count or 1) + (c.count or 1)
            if char_dump_score(c) > char_dump_score(old) then
                local count = old.count
                merged[mid] = {
                    mid = c.mid, name = c.name, ctype = c.ctype, attr = c.attr,
                    pos = c.pos, role = c.role, rarity = c.rarity,
                    level = c.level, power = c.power, count = count,
                }
            end
        else
            merged[mid] = {
                mid = c.mid, name = c.name, ctype = c.ctype, attr = c.attr,
                pos = c.pos, role = c.role, rarity = c.rarity,
                level = c.level, power = c.power, count = c.count or 1,
            }
        end
    end
    for _, c in pairs(S.own_chars or {}) do add(c) end
    for _, c in pairs(S.club_chars or {}) do add(c) end
    local out = {}
    for _, c in pairs(merged) do out[#out + 1] = c end
    return out
end

local function pool_score(kind, value)
    -- 仓库角色：按战力/评分取前 N；
    -- 社团角色：无法预知实际战力，只按出现数量加权。
    local own_vals = {}
    local party = S.party_mids or {}
    local own_skipped = 0
    for _, c in pairs(S.own_chars or {}) do
        local v = kind == "attr" and c.attr or c.ctype
        if v == value then
            if party[c.mid] then
                own_skipped = own_skipped + 1
            else
                local sc = char_dump_score(c)
                for _ = 1, (c.count or 1) do own_vals[#own_vals + 1] = sc end
            end
        end
    end
    table.sort(own_vals, function(a, b) return a > b end)
    local top = tonumber(MAZE.helper_pool_top_n) or 4
    local sum = 0
    for i = 1, math.min(top, #own_vals) do sum = sum + own_vals[i] end

    local club_count = 0
    for _, c in pairs(S.club_chars or {}) do
        local v = kind == "attr" and c.attr or c.ctype
        if v == value then club_count = club_count + (c.count or 1) end
    end
    local weight = tonumber(MAZE.helper_club_pool_weight) or 10
    return sum + club_count * weight, club_count
end

local function slot_text(b)
    local parts = {}
    for _, t in ipairs(text_items and text_items() or {}) do
        local p = t.path or ""
        if p:find(b.path or "", 1, true) then
            local s = strip_tags(t.text or "")
            if s ~= "" and not helper_is_empty_label(s) then parts[#parts + 1] = s end
        end
    end
    return table.concat(parts, " ")
end

local function choose_pool(slots)
    if #slots == 0 then return nil end
    local is_attr = (slots[1].path or ""):find("AttributeContainer", 1, true) ~= nil
    local order = is_attr and POOL_ATTR_ORDER or POOL_TYPE_ORDER
    local best, best_sc, best_label
    for i, b in ipairs(slots) do
        local label = slot_text(b)
        local val = nil
        local guessed_pos = false
        if is_attr then
            for _, a in ipairs(order) do
                if label:lower():find(a:lower(), 1, true) then val = a; break end
            end
            if not val then val = order[i]; guessed_pos = true end
        else
            for _, t in ipairs(order) do
                local k = t == "Physical" and "物理" or (t == "EN" and "EN" or "敏捷")
                if label:lower():find(t:lower(), 1, true) or label:find(k, 1, true) then val = t; break end
            end
            if not val then val = order[i]; guessed_pos = true end
        end
        local sc, cnt = pool_score(is_attr and "attr" or "type", val)
        if is_attr then sc = sc + (ATTR_BONUS[val] or 0) end
        -- 按钮上的「选择できるキャラが 居ません / 無可選 角色」是占位文字，
        -- 不代表池是空的（必须点进去才会异步加载候选），不能据此跳过。
        -- 按钮文字读不到属性时只能按位置猜，日志要标明，避免把猜测当成事实。
        tr("外援：池候选 %s %s 分=%.1f 数量=%d%s",
            is_attr and "属性" or "类型", tostring(val), sc, cnt,
            guessed_pos and "（按钮文字不可用，按位置猜测）" or "")
        if not best_sc or sc > best_sc then best, best_sc, best_label = b, sc, val end
    end
    return best, best_label, best_sc, is_attr
end

-- ---------- 外援判据（最小版，2026-12-06） ----------
-- 输入：helper_dump()（候选）+ formation_dump()（队伍槽位）
-- 规则：有空位必补；满员 + 近满血 + 候选明显弱 -> 跳过；否则换血最少的成员
-- 当前只算/只记日志，不点卡（HELPER_DRY_RUN）
local HELPER_DRY_RUN = false

-- helper_dump 行格式：card \t masterId \t name \t type \t attr \t pos \t role \t rarity \t level \t power \t ...
local function helper_dump_cands()
    if not helper_dump then return {} end
    local ok, txt = pcall(helper_dump)
    if not ok or type(txt) ~= "string" then return {} end
    local out = {}
    for line in txt:gmatch("[^\r\n]+") do
        local f = {}
        for seg in (line .. "\t"):gmatch("(.-)\t") do f[#f + 1] = seg end
        if #f >= 10 and tonumber(f[1]) and tonumber(f[2]) then
            out[#out + 1] = {
                card   = tonumber(f[1]),
                mid    = tonumber(f[2]),
                name   = f[3] or "",
                ctype  = f[4] or "",
                attr   = f[5] or "",
                pos    = f[6] or "",
                role   = f[7] or "",
                rarity = f[8] or "",
                level  = tonumber(f[9]) or 0,
                power  = tonumber(f[10]) or 0,
                char_id = 0,   -- IconCharacterArgs 不暴露实例 ID；进入 Organization 后再补
            }
        end
    end
    return out
end

-- formation_dump 行格式：slot[0] pos=1 master=123 exists=true opt=- 名前 type=Physical attr=Cute pos=Front
local function slot_truthy(v)
    return tostring(v or ""):lower() == "true"
end

-- 真正的仓库 Character.Id 是较小的服务端 ID（如 6405318 / 41857933）；
-- 2^31 以上的大数是运行时句柄/指针，不能传给 SelectCharacter。
local function valid_char_id(cid)
    cid = tonumber(cid) or 0
    return cid >= 100000 and cid < 1000000000
end

-- 同一次编入里 available_dump 会被查 3~5 次；读一次传下去，
-- 避免重复做全表扫描（C# 侧虽然已改成 O(n)，仍能省掉多次场景扫描）。
local function read_available_dump()
    if not available_dump then return nil end
    local ok, txt = pcall(available_dump)
    if not ok or type(txt) ~= "string" then return nil end
    return txt
end

-- 当前 Organization 角色面板里是否真的有这个实例。
-- 有些外援实例不在 CharacterScrollView（只存在于 MazeHelperDecision），
-- 这时按 mid 去点卡会点到同 master 的仓库角色，把原角色解编。
local function cid_in_available_panel(cid, txt)
    if not valid_char_id(cid) then return true end
    if txt == nil then txt = read_available_dump() end
    if not txt then return true end
    for line in txt:gmatch("[^\r\n]+") do
        local first = line:match("^(%d+)")
        if tonumber(first) == cid then return true end
    end
    return false
end

local function available_has_mid(mid, txt)
    if txt == nil then txt = read_available_dump() end
    if not txt then return false end
    for line in txt:gmatch("[^\r\n]+") do
        local f = {}
        for seg in (line .. "\t"):gmatch("(.-)\t") do f[#f + 1] = seg end
        if tonumber(f[2]) == mid then return true end
    end
    return false
end

-- 支援界面里“未编队”的自有角色，按 available_dump 行顺序映射面板卡索引。
-- 支援卡本身不在这里；它走 supporter=True / 支援卡索引。
local function own_bench_candidates(slots, avail_txt)
    local txt = avail_txt or read_available_dump()
    if not txt then return {} end
    local in_party = {}
    for _, s in ipairs(slots or {}) do
        if s.exists and valid_char_id(s.char_id) then in_party[s.char_id] = true end
    end
    local out, i = {}, 0
    for line in txt:gmatch("[^\r\n]+") do
        local f = {}
        for seg in (line .. "\t"):gmatch("(.-)\t") do f[#f + 1] = seg end
        local mid = tonumber(f[2])
        local own = tonumber(f[10]) or 0
        if mid and mid > 0 then
            i = i + 1
            if not slot_truthy(f[8]) and valid_char_id(own) and not in_party[own] then
                out[#out + 1] = {
                    mid = mid, char_id = own, card = i - 1,
                    name = f[9] or "", level = tonumber(f[3]) or 0,
                    power = tonumber(f[4]) or 0, rarity = f[5] or "",
                    role = f[6] or "", pos = f[7] or "",
                    source = "own_bench",
                }
            end
        end
    end
    return out
end

local function helper_party_slots()
    if not formation_dump then return {} end
    local ok, txt = pcall(formation_dump)
    if not ok or type(txt) ~= "string" then return {} end
    local out = {}
    for line in txt:gmatch("[^\r\n]+") do
        -- 空位行没有 type/attr/pos：slot[4] ... exists=False opt=nochar ?
        -- 所以不能强制要求后面三个字段，否则空位会被整行丢掉。
        local i, pos, mid, exists, rest =
            line:match("^slot%[(%d+)%] pos=(%d+) master=(%d+) exists=(%a+) opt=%S+ ?(.*)$")
        if i then
            local name, ctype, attr, cpos = "", "", "", ""
            local nm, t, a, p = (rest or ""):match("^(.-) type=(%S+) attr=(%S+) pos=(%S+)")
            if nm then name, ctype, attr, cpos = nm, t, a, p end
            out[#out + 1] = {
                index  = tonumber(i),
                pos    = tonumber(pos),
                mid    = tonumber(mid),
                exists = slot_truthy(exists),
                name   = name or "",
                ctype  = ctype or "",
                attr   = attr or "",
                cpos   = cpos or "",
            }
        end
    end
    return out
end

-- party_dump 行：index pos master exists supporter power level rarity hp
local function party_dump_slots()
    if not party_dump then return {} end
    local ok, txt = pcall(party_dump)
    if not ok or type(txt) ~= "string" then return {} end
    local out = {}
    for line in txt:gmatch("[^\r\n]+") do
        local f = {}
        for seg in (line .. "\t"):gmatch("(.-)\t") do f[#f + 1] = seg end
        if tonumber(f[1]) and #f >= 9 then
            out[#out + 1] = {
                index = tonumber(f[1]), pos = tonumber(f[2]) or 0, mid = tonumber(f[3]) or 0,
                exists = slot_truthy(f[4]), supporter = slot_truthy(f[5]),
                power = tonumber(f[6]) or 0, level = tonumber(f[7]) or 0,
                rarity = f[8] or "", hp = tonumber(f[9]),
                party_char_id = tonumber(f[10]) or 0,
                -- C# 用 IMemoryDB.PartyCharacters[].Character.Id 映射出的仓库实例 ID。
                char_id = (tonumber(f[11]) or 0) > 0 and tonumber(f[11]) or (tonumber(f[10]) or 0),
                -- 新版 DLL 直接带出 Master 信息，省掉 formation_dump 全量扫描。
                name = f[12] or "", ctype = f[13] or "", attr = f[14] or "", cpos = f[15] or "",
            }
        end
    end
    return out
end

-- 统一槽位：party_dump 提供 exists/supporter/power/hp，formation_dump 补名字/type/attr/pos。
-- 两者用 pos 合并；party_dump 为主，避免两边 exists 解析不一致。
local function remember_party_mids(slots)
    if not slots or #slots == 0 then return end
    local mids = {}
    for _, s in ipairs(slots) do
        if s.exists and (s.mid or 0) > 0 then mids[s.mid] = true end
    end
    if next(mids) then S.party_mids = mids end
end

local function read_party_slots()
    local pd = party_dump_slots()
    -- 新版 DLL 的 party_dump 直接带 name/type/attr/pos，不需要再跑一次
    -- formation_dump（那个会遍历全部角色并拼大字符串，是编入阶段卡顿的来源）。
    local need_fs = (#pd == 0)
    if not need_fs then
        for _, s in ipairs(pd) do
            if s.exists and s.mid and s.mid > 0 and (s.name or "") == "" then
                need_fs = true
                break
            end
        end
    end
    if not need_fs then
        remember_party_mids(pd)
        return pd
    end
    local fs = helper_party_slots()
    if #pd == 0 then
        remember_party_mids(fs)
        return fs
    end
    if #fs > 0 then
        local by_pos = {}
        for _, s in ipairs(fs) do by_pos[s.pos] = s end
        for _, s in ipairs(pd) do
            local f = by_pos[s.pos]
            if f then
                if (s.name or "") == "" then s.name = f.name end
                s.ctype, s.attr, s.cpos = f.ctype, f.attr, f.cpos
            end
        end
    end
    remember_party_mids(pd)
    return pd
end

local function party_members(slots, include_support)
    local out = {}
    for _, s in ipairs(slots or {}) do
        if s.exists and (include_support or not s.supporter) then out[#out + 1] = s end
    end
    return out
end

local function party_total(slots)
    local n = 0
    for _, s in ipairs(slots or {}) do
        if s.exists then n = n + 1 end
    end
    return n
end

local function slot_hp(s)
    if s.hp and s.hp > 0 then return s.hp end
    -- party_dump 的 HpPercent 常常是 0/空；按 pos 回退到战斗界面读到的 S.hp。
    local idx = (s.pos or s.index or 0) + 1
    local v = S.hp and S.hp[idx]
    if v and v >= 0 then return v end
    return 100
end

local function first_empty_party_slot(slots)
    for _, s in ipairs(slots or {}) do
        if not s.exists and not s.supporter then return s end
    end
end

-- 替换目标：不是永远 slot0，而是按“血量 + 战力 + 主 DPS 保护”选最该换的。
local function choose_replacement(slots)
    local members = party_members(slots)
    if #members == 0 then return nil end

    local main_dps_mid, main_dps_power = nil, -1
    for _, s in ipairs(members) do
        local meta = helper_meta(nil, s.mid)
        if meta and meta.role == "dps" and (s.power or 0) > main_dps_power then
            main_dps_mid, main_dps_power = s.mid, s.power or 0
        end
    end

    local best, best_cost = nil, nil
    for _, s in ipairs(members) do
        local hp = slot_hp(s)
        local power = s.power or 0
        -- cost 越低越该换：血少、战力低优先；主 DPS 加保护分。
        local cost = hp * 1.0 + power / 1000.0 * 2.0
        local meta = helper_meta(nil, s.mid)
        local role = meta and meta.role or "unknown"
        if role == "support" or role == "control" then cost = cost - 5.0 end
        if main_dps_mid and s.mid == main_dps_mid then cost = cost + 1000.0 end
        if not best_cost or cost < best_cost then best, best_cost = s, cost end
    end
    return best
end

local function helper_healthy()
    local slots = read_party_slots()
    local members = party_members(slots)
    local total = party_total(slots)
    if total > 0 then
        local mhp = 101
        for _, s in ipairs(slots) do
            if s.exists then
                local hp = slot_hp(s)
                if hp < mhp then mhp = hp end
            end
        end
        return total >= (MAZE.party_max or 5) and mhp >= (MAZE.helper_healthy_hp or 80)
    end
    -- 没有槽位数据时退回旧的 S.hp 逻辑
    local count = #S.hp
    local mhp = min_hp()
    return count >= 5 and mhp >= 0 and mhp >= (MAZE.helper_healthy_hp or 80)
end

local team_plan

local function helper_decide(cands, slots)
    if #cands == 0 then return { action = "skip", reason = "no_candidates" } end
    slots = slots or read_party_slots()

    -- 选人界面只有 MasterId，没有实例 CharacterId；这里不能用 mid 判重，
    -- 否则同 master 的不同实例会被误杀。重复检查推迟到编队阶段（有实例 ID 时）。
    local party_char_ids = {}
    for _, s in ipairs(slots) do
        if s.exists and (s.char_id or 0) > 0 then party_char_ids[s.char_id] = true end
    end
    -- 候选选择交给统一 plan；这里只做 select，不猜目标槽。
    local picked = team_plan and team_plan(cands, slots, { mode = "select" })
    if not picked or picked.action ~= "select" then
        return { action = "skip", reason = (picked and picked.reason) or "no_candidate" }
    end
    local best, best_sc = picked.candidate, picked.value

    -- 决策阶段拿不到队伍数据：先点候选卡，进编队后再按实际槽位补位/换人。
    if #slots == 0 then
        return { action = "place", cand = best, score = best_sc, healthy = false, reason = "no_slot_data" }
    end

    -- ① 只有总人数 <5 才补空位；支援槽也算人数。
    local party_max = MAZE.party_max or 5
    local total = party_total(slots)
    if total < party_max then
        local empty = first_empty_party_slot(slots)
        if empty then
            return { action = "fill", slot = empty, cand = best, score = best_sc, reason = "empty_slot" }
        end
    end

    -- ② 满员：按“血量 + 战力 + 主 DPS 保护”选最该换的，而不是固定 slot0
    local weakest = choose_replacement(slots)
    local worst_hp = weakest and slot_hp(weakest) or nil

    -- ③ 满员 + 近满血：候选必须比被换成员更强才换，否则宁可不换。
    -- 空位已经在上面直接 fill，不受这里影响。
    local healthy = helper_healthy()
    local skip_score = MAZE.helper_skip_score or 150
    if healthy and weakest then
        local best_core = candidate_core(best)
        local weak_core = member_core(weakest)
        local margin = MAZE.helper_replace_margin or 0
        if best_core <= weak_core + margin then
            return {
                action = "skip", cand = best, score = best_sc,
                weakest = weakest, weakest_hp = worst_hp, healthy = true,
                best_core = best_core, weakest_core = weak_core,
                reason = "weaker_than_team",
            }
        end
    elseif healthy and best_sc < skip_score then
        return {
            action = "skip", cand = best, score = best_sc,
            weakest = weakest, weakest_hp = worst_hp, healthy = true,
            reason = "full_healthy_weak",
        }
    end

    if not weakest then
        return { action = "place", cand = best, score = best_sc, healthy = healthy, reason = "no_replace_target" }
    end

    -- ④ 否则换评估出的最弱成员
    return {
        action = "swap", slot = weakest, cand = best, score = best_sc,
        weakest_hp = worst_hp, healthy = healthy, reason = "replace_evaluated",
    }
end

local function pick_support_card_index(mid, supporters_only)
    if not card_dump then return nil end
    local ok, txt = pcall(card_dump)
    if not ok or type(txt) ~= "string" then return nil end
    local best_idx, best_rar, best_lv = nil, "", -1
    for line in txt:gmatch("[^\r\n]+") do
        local idx, m, lv, rar = line:match("^%[(%d+)%] master=(%d+) lv=(%d+) rarity=(%S+)")
        if idx and tonumber(m) == mid and (not supporters_only or line:find("supporter=True", 1, true)) then
            if best_idx == nil or #rar > #best_rar or (rar == best_rar and tonumber(lv) > best_lv) then
                best_idx, best_rar, best_lv = tonumber(idx), rar, tonumber(lv)
            end
        end
    end
    return best_idx
end

-- CardDump 不含 supporter 字段；支援卡用 available_dump 的行顺序映射到面板卡索引。
local function available_support_card_index(mid, avail_txt)
    local txt = avail_txt or read_available_dump()
    if not txt then return nil end
    local i = 0
    for line in txt:gmatch("[^\r\n]+") do
        local f = {}
        for seg in (line .. "\t"):gmatch("(.-)\t") do f[#f + 1] = seg end
        local m = tonumber(f[2])
        if m and m > 0 then
            i = i + 1
            if m == mid and slot_truthy(f[8]) then return i - 1 end
        end
    end
    return nil
end

-- 支援卡明细（index / mid / rarity / level / power）：同一 master 可能有多张
-- 不同稀有度/等级的卡，用 mid 无法唯一定位；明细可以把候选精确映射到卡索引。
local function read_support_cards_detail()
    if not formation_support_cards_detail then return {} end
    local ok, txt = pcall(formation_support_cards_detail)
    if not ok or type(txt) ~= "string" then return {} end
    local out = {}
    for line in txt:gmatch("[^\r\n]+") do
        local f = {}
        for seg in (line .. "\t"):gmatch("(.-)\t") do f[#f + 1] = seg end
        local idx, m = tonumber(f[1]), tonumber(f[2])
        if idx and m and m > 0 then
            out[#out + 1] = {
                index = idx, mid = m, rarity = tostring(f[3] or ""),
                level = tonumber(f[4]) or 0, power = tonumber(f[5]) or 0,
            }
        end
    end
    return out
end

local function find_support_card_index(detail, mid, rarity, level)
    local by_mid = {}
    for _, d in ipairs(detail or {}) do
        if d.mid == mid then by_mid[#by_mid + 1] = d end
    end
    if #by_mid == 0 then return nil end
    if #by_mid == 1 then return by_mid[1].index end
    local exact = {}
    for _, d in ipairs(by_mid) do
        local ok_r = (not rarity or rarity == "" or tostring(d.rarity) == tostring(rarity))
        local ok_l = (not level or level <= 0 or (tonumber(d.level) or 0) == (tonumber(level) or 0))
        if ok_r and ok_l then exact[#exact + 1] = d end
    end
    if #exact == 1 then return exact[1].index end
    return nil
end

local function place_support(mid, target_pos, char_id)
    if not formation_place and not formation_click then
        return false, "no formation_place/formation_click"
    end
    if not valid_char_id(char_id) then char_id = 0 end
    -- 调用方已等到编队界面；这里最多再等 2 秒防抖（旧版固定 wait(1.5)+最多5秒）。
    for _ = 1, 8 do
        if #party_dump_slots() > 0 then break end
        wait(0.25)
    end
    local slots = read_party_slots()
    if #slots == 0 then slots = helper_party_slots() end
    local same_mid_slots = {}
    for _, s in ipairs(slots) do
        if s.exists and (s.mid or 0) == mid then same_mid_slots[#same_mid_slots + 1] = s end
    end
    -- 同一次编入里 available_dump 只读一次，后面所有查询共用。
    local avail_txt = read_available_dump()
    -- 支援卡明细：用于区分同 master 的多张卡（稀有度/等级不同）。
    local support_detail = read_support_cards_detail()
    local cand_rarity = (S.current_helper and S.current_helper.rarity) or ""
    local cand_level = (S.current_helper and S.current_helper.level) or 0
    local detail_idx = find_support_card_index(support_detail, mid, cand_rarity, cand_level)
    S.party_support_uid = S.party_support_uid or {}
    for _, s in ipairs(slots) do
        if s.exists and s.supporter and not S.party_support_uid[s.pos] then
            local uid
            if valid_char_id(s.char_id) then
                uid = "own_support:" .. tostring(s.char_id)
            else
                uid = string.format("support:slot:%s:%s", tostring(s.pos), tostring(s.mid))
            end
            S.party_support_uid[s.pos] = uid
            tr("外援：已有支援槽 %s -> %s", tostring(s.pos), uid)
        end
    end

    -- 同一角色可以有多个副本；用“已编入队伍的支援卡索引”来区分：
    -- S.party_support_uid[slot] 记录了编入时点的卡片 index（support:card:<idx>:<mid>）。
    -- 面板里同一 master 有多张卡时，排除已编入的那张，剩下的就是新副本。
    local used_support_cards = {}
    for _, s in ipairs(slots) do
        if s.exists and s.supporter and (s.mid or 0) > 0 then
            local uid = S.party_support_uid and S.party_support_uid[s.pos]
            local idx = uid and tonumber(tostring(uid):match("^support:card:(%d+):"))
            if idx then
                used_support_cards[s.mid] = used_support_cards[s.mid] or {}
                used_support_cards[s.mid][idx] = true
            end
        end
    end

    -- 支援卡在 Organization 里是 supporter=True 的独立卡片。
    -- 同 master 的仓库角色不是同一个可借用实例，必须优先点支援卡。
    local support_idx = available_support_card_index(mid, avail_txt)
    local support_idx_real = false
    local support_card_matches = 0
    local found_list = {}
    if formation_support_cards then
        local okc, ctxt = pcall(formation_support_cards)
        if okc then
            for idx, mm in tostring(ctxt):gmatch("(%d+):(%d+)") do
                if tonumber(mm) == mid then found_list[#found_list + 1] = tonumber(idx) end
            end
            support_card_matches = #found_list
            if support_card_matches == 1 then
                support_idx = found_list[1]
                support_idx_real = true
                tr("外援：界面支援卡 master=%s -> index=%s", tostring(mid), tostring(found_list[1]))
            end
        end
    end

    local used_cards = used_support_cards[mid] or {}
    if support_card_matches > 1 then
        local idx_list = {}
        for _, idx in ipairs(found_list) do idx_list[#idx_list + 1] = tostring(idx) end
        local used_list = {}
        for idx in pairs(used_cards) do used_list[#used_list + 1] = tostring(idx) end
        tr("外援：同 master 支援卡 %d 张 index=%s，已编入 index=%s",
            #found_list, table.concat(idx_list, ","), table.concat(used_list, ","))
        local remain = {}
        for _, idx in ipairs(found_list) do
            if not used_cards[idx] then remain[#remain + 1] = idx end
        end
        if #remain == 1 then
            support_idx = remain[1]
            support_idx_real = true
            support_card_matches = 0
            tr("外援：排除已编入的卡后，使用 index=%s", tostring(remain[1]))
        elseif #remain > 1 then
            -- 剩余多张：用明细按稀有度/等级再筛一次
            local detail_remain = {}
            for _, d in ipairs(support_detail) do
                if d.mid == mid and not used_cards[d.index]
                    and (cand_rarity == "" or tostring(d.rarity) == tostring(cand_rarity))
                    and (cand_level <= 0 or (tonumber(d.level) or 0) == tonumber(cand_level)) then
                    detail_remain[#detail_remain + 1] = d.index
                end
            end
            if #detail_remain == 1 then
                support_idx = detail_remain[1]
                support_idx_real = true
                support_card_matches = 0
                tr("外援：同 master 支援卡明细匹配 -> index=%s", tostring(detail_remain[1]))
            else
                tr("外援：同 master 支援卡 %d 张（已编入 %d 张），仍无法唯一定位，放弃本次支援",
                    #found_list, #found_list - #remain)
                return false, "ambiguous support card"
            end
        else
            tr("外援：同 master 支援卡全部已编入（%d 张），放弃本次支援", #found_list)
            S.helper_skipped = true
            return false, "all support cards already in party"
        end
    elseif support_card_matches == 1 and used_cards[support_idx] then
        tr("外援：该支援卡已编入队伍（index=%s），放弃重复编入", tostring(support_idx))
        S.helper_skipped = true
        return false, "support card already in party"
    end

    if detail_idx and not used_cards[detail_idx] then
        support_idx = detail_idx
        support_idx_real = true
        support_card_matches = 0
        tr("外援：支援卡映射 mid=%s rarity=%s lv=%s -> index=%s",
            tostring(mid), tostring(cand_rarity), tostring(cand_level), tostring(detail_idx))
    end

    -- 同名角色映射：依次选中编队里同 master 的槽，读 formation_selection 的 card=，
    -- 建立 slot → 仓库/面板卡 index 的映射。这样能判断“候选卡是不是已经在某个槽里”，
    -- 而不是只按 mid 硬判重（同名不同实例应该允许）。
    local slot_card_map = {}
    if #same_mid_slots > 0 and formation_select_slot and formation_selection then
        for _, s in ipairs(same_mid_slots) do
            local rs = formation_select_slot(s.pos)
            wait(0.2)
            local ok, txt = pcall(formation_selection)
            if ok then
                local c = tonumber(tostring(txt):match("card=(%-?%d+)"))
                local sl = tonumber(tostring(txt):match("slot=(%-?%d+)"))
                if c and c >= 0 and (not sl or sl == s.pos) then
                    slot_card_map[s.pos] = c
                    tr("外援：同名映射 slot=%s(mid=%s) -> card=%s",
                        tostring(s.pos), tostring(s.mid), tostring(c))
                else
                    tr("外援：同名映射 slot=%s 读不到选中卡（%s）", tostring(s.pos), tostring(rs))
                end
            end
        end
    end
    if support_idx and next(slot_card_map) then
        for pos, card in pairs(slot_card_map) do
            if card == support_idx then
                tr("外援：候选卡 index=%s 已编入槽 %s（同名映射），放弃重复实例",
                    tostring(support_idx), tostring(pos))
                S.helper_skipped = true
                return false, "same card instance already in party"
            end
        end
    end
    -- formation_selection 会遍历卡片；这次编入只读一次，后面复用。
    local sel_txt = nil
    if formation_selection then
        local oks, stxt = pcall(formation_selection)
        if oks then sel_txt = tostring(stxt) end
    end
    if not support_idx_real and sel_txt then
        local list = sel_txt:match("support_cards=([%d,]*)")
        if list and list:find(",", 1, true) then
            tr("外援：面板有多张支援卡（%s）但没有可靠 master 映射，放弃本次支援", tostring(list))
            return false, "ambiguous support cards"
        end
    end
    -- 优先用界面真实的支援卡索引（support_cards），available_dump 的行序
    -- 和 CharacterScrollView 的卡片索引并不总是一一对应。
    if not support_idx_real and sel_txt then
        local list = sel_txt:match("support_cards=([%d,]*)")
        if list and list ~= "" and not list:find(",", 1, true) then
            local real_idx = tonumber(list)
            if real_idx then
                support_idx = real_idx
                tr("外援：使用界面支援卡索引 %s（available 索引 %s）",
                    tostring(real_idx), tostring(available_support_card_index(mid, avail_txt) or "-"))
            end
        end
    end
    local external = support_idx ~= nil
    if external then
        -- 支援卡是独立实例；清掉 canonical ID，避免 team_plan 把同 master 的
        -- 仓库角色当成重复候选过滤掉。
        char_id = 0
        tr("外援：检测到支援卡 index=%s（同 master 仓库角色不算重复）", tostring(support_idx))
    end

    local desc = {}
    for _, s in ipairs(slots) do
        desc[#desc + 1] = string.format("%s:%s(char=%s)/%s%s",
            tostring(s.pos), tostring(s.mid), tostring(s.char_id or 0),
            s.exists and "有" or "空", s.supporter and "(援)" or "")
    end
    if #desc > 0 then tr("外援：编入前槽位 %s", table.concat(desc, " ")) end

    -- 只有拿到候选实例 CharacterId 才判重；没有实例 ID 时不要用 mid
    -- 误杀“同 master、不同实例”的支援。
    if (char_id or 0) > 0 and not external then
        for _, s in ipairs(slots) do
            if s.exists and valid_char_id(s.char_id) and s.char_id == char_id then
                tr("外援：候选 mid=%s char=%s 已在槽=%s，放弃重复编入",
                    tostring(mid), tostring(char_id), tostring(s.pos))
                return false, "candidate already in party pos=" .. tostring(s.pos)
            end
        end
    elseif not external then
        -- 实例 ID 拿不到时，支援卡点击只能按 master 选卡；同 master 已有角色时
        -- 游戏会把原角色解编，而不是把新实例放进去。这里保守按 master 判重。
        for _, s in ipairs(slots) do
            if s.exists and s.mid == mid then
                tr("外援：候选 mid=%s 与槽=%s 同 master（实例未知），放弃以防解编",
                    tostring(mid), tostring(s.pos))
                return false, "candidate same master pos=" .. tostring(s.pos)
            end
        end
        tr("外援：候选 char_id 未知，普通槽无同 master，先尝试编入")
    end

    if not external and not cid_in_available_panel(char_id, avail_txt) then
        local mid_in_party = false
        for _, s in ipairs(slots) do
            if s.exists and s.mid == mid then mid_in_party = true; break end
        end
        if char_id > 0 and available_has_mid(mid, avail_txt) and not mid_in_party then
            -- 自己的角色被当作支援卡选进来时，面板里可能不标 supporter，
            -- 也不在 available_dump 里暴露 canonical ID；此时按 mid 点卡。
            tr("外援：mid=%s 是面板里的支援卡（未标 supporter），按 mid 点卡", tostring(mid))
            char_id = 0
        else
            tr("外援：候选实例 char=%s 不在当前角色面板（同 master 卡会误点原角色），放弃",
                tostring(char_id))
            return false, "candidate char not in available panel"
        end
    end

    -- 执行阶段不再自己选目标，交给统一的 team_plan（fill/replace/skip）。
    local decided_pos = target_pos
    local cand = S.current_helper or {
        mid = mid, char_id = char_id or 0, pos = "", power = 0,
    }
    cand.char_id = char_id or cand.char_id or 0
    local plan = team_plan and team_plan({ cand }, slots, {
        mode = "place",
        support_mode = false,
        allow_same_master = external,
        allow_fill = true,
        allow_replace = true,
        margin = MAZE.helper_replace_margin or 0,
    })
    if plan and (plan.action == "fill" or plan.action == "replace") then
        target_pos = plan.slot.pos
        tr("外援：team_plan action=%s slot=%s reason=%s value=%s target=%s gain=%s",
            tostring(plan.action), tostring(target_pos), tostring(plan.reason),
            tostring(plan.value or "-"), tostring(plan.target_value or "-"),
            tostring(plan.gain or "-"))
    elseif plan then
        -- 支援卡不可用/同实例被过滤时，从当前“未编队”的自有角色里补一个。
        -- 卡索引可能因同名支援卡错位，默认关闭；需要时在配置里打开
        -- helper_own_fallback。
        if MAZE.helper_own_fallback and external then
            local bench = own_bench_candidates(slots, avail_txt)
            local best_b, best_s = nil, -1e9
            for _, b in ipairs(bench) do
                local sc = char_dump_score(b)
                if sc > best_s then best_b, best_s = b, sc end
            end
            if best_b then
                local plan2 = team_plan and team_plan({ best_b }, slots, {
                    mode = "place", allow_fill = true, allow_replace = true,
                    margin = MAZE.helper_replace_margin or 0,
                })
                if plan2 and (plan2.action == "fill" or plan2.action == "replace") then
                    plan = plan2
                    target_pos = plan2.slot.pos
                    support_idx = best_b.card
                    char_id = best_b.char_id
                    external = false
                    tr("外援：支援卡未编入，改用未编队角色 %s(mid=%s) slot=%s card=%s",
                        tostring(best_b.name), tostring(best_b.mid),
                        tostring(target_pos), tostring(support_idx))
                end
            end
        end
        if not (plan and (plan.action == "fill" or plan.action == "replace")) then
            S.helper_skipped = true
            return false, "team_plan skipped: " .. tostring(plan and plan.reason)
        end
    else
        -- 旧 DLL/模块未初始化时的兜底
        local pick = first_empty_party_slot(slots) or choose_replacement(slots)
        if pick then target_pos = pick.pos end
        if not target_pos then return false, "no party slots/target (refuse blind slot)" end
    end
    if decided_pos and target_pos and decided_pos ~= target_pos then
        tr("外援：决策槽=%s，实际改到槽=%s", tostring(decided_pos), tostring(target_pos))
    end

    -- 先选槽（走 OrganizationController.SelectCharacterSlot），等 UI 更新后再点卡。
    -- 旧实现把“选槽 + 点卡”放在同一个 C# 调用里，卡点击常常还落在 slot0。
    local r = nil
    local used = ""
    if formation_select_slot and formation_click_card then
        local rs = formation_select_slot(target_pos)
        tr("外援：选槽 pos=%s -> %s", tostring(target_pos), tostring(rs))
        if tostring(rs):find("selected", 1, true) then
            wait(0.5)
            local idx = support_idx or pick_support_card_index(mid)
            -- 选槽可能让右侧面板过滤/重排，选槽前的支援卡索引不一定还指向同一张卡。
            -- 重新按 mid 找一次；同 master 多张时放弃，避免点到已选中的仓库卡。
            if external then
                -- 优先用支援卡明细按 mid+稀有度/等级重映射（可区分同 master 的多张卡）。
                local detail2 = read_support_cards_detail()
                local didx = find_support_card_index(detail2, mid, cand_rarity, cand_level)
                if didx then
                    if idx and didx ~= idx then
                        tr("外援：选槽后支援卡索引 %s -> %s（按稀有度/等级重映射）",
                            tostring(idx), tostring(didx))
                    end
                    idx = didx
                elseif formation_support_cards then
                    local okc, ctxt = pcall(formation_support_cards)
                    if okc then
                        local flist = {}
                        for ci, mm in tostring(ctxt):gmatch("(%d+):(%d+)") do
                            if tonumber(mm) == mid then flist[#flist + 1] = tonumber(ci) end
                        end
                        local count = #flist
                        if count == 1 then
                            if idx and flist[1] ~= idx then
                                tr("外援：选槽后支援卡索引 %s -> %s（面板重排）", tostring(idx), tostring(flist[1]))
                            end
                            idx = flist[1]
                        elseif count > 1 then
                            local rem = {}
                            for _, ci in ipairs(flist) do
                                if not used_cards[ci] then rem[#rem + 1] = ci end
                            end
                            if #rem == 1 then
                                tr("外援：选槽后同 master 支援卡 %d 张，排除已编入的，使用 index=%s",
                                    count, tostring(rem[1]))
                                idx = rem[1]
                            elseif support_idx_real and idx then
                                tr("外援：选槽后同 master 支援卡 %d 张仍无法唯一定位，沿用选槽前 index=%s",
                                    count, tostring(idx))
                            else
                                return false, "ambiguous support card after slot select"
                            end
                        end
                    end
                end
            end
            if idx then
                local rc = formation_click_card(idx)
                r = string.format("select=%s card=%s", tostring(rs), tostring(rc))
                used = "select+card=" .. tostring(idx)
                tr("外援：选槽后点卡 pos=%s card=%s -> %s", tostring(target_pos), tostring(idx), tostring(rc))
                if formation_selection then
                    local oks, stxt = pcall(formation_selection)
                    if oks then
                        local s = tostring(stxt)
                        local sc = tonumber(s:match("card=(%-?%d+)"))
                        local ss = tonumber(s:match("slot=(%-?%d+)"))
                        local supp_list = s:match("support_cards=([%d,]*)")
                        local actual_card = sc
                        if supp_list then
                            local first = tonumber(supp_list:match("^(%d+)"))
                            local only_one = first ~= nil and not supp_list:find(",")
                            if sc and sc >= 0 then
                                local in_list = ("," .. supp_list .. ","):find("," .. tostring(sc) .. ",", 1, true) ~= nil
                                if not in_list and only_one then actual_card = first end
                            elseif only_one then
                                actual_card = first
                            end
                        end
                        tr("外援：即时选中 %s", s)
                        local uid = S.current_helper and S.current_helper.uid
                        if uid and actual_card and actual_card >= 0 then
                            local new_uid = string.format("support:card:%s:%s", tostring(actual_card), tostring(S.current_helper.mid))
                            if new_uid ~= uid then
                                S.current_helper.uid = new_uid
                                uid = new_uid
                            end
                            S.support_uids = S.support_uids or {}
                            S.support_uids[uid] = S.support_uids[uid] or {}
                            S.support_uids[uid].card = actual_card
                            S.support_uids[uid].slot = ss
                            if ss and ss >= 0 then
                                S.party_support_uid = S.party_support_uid or {}
                                S.party_support_uid[ss] = uid
                            end
                        end
                    end
                end
            else
                r = "select=" .. tostring(rs) .. " no card index"
            end
        end
    end

    -- 分步接口不可用/没点中时，再退回直接编入，最后才退回旧的两连点。
    if not r or not tostring(r):find("clicked card", 1, true) then
        if formation_place and (char_id or 0) > 0 then
            r = formation_place(target_pos, char_id)
            used = "direct"
            tr("外援：直接编入 pos=%s char=%s mid=%s -> %s", tostring(target_pos), tostring(char_id), tostring(mid), tostring(r))
        end
    end
    if (not r or not tostring(r):find("^ok")) and formation_click and not tostring(r or ""):find("clicked card", 1, true) then
        local idx = pick_support_card_index(mid)
        if idx then
            r = formation_click(target_pos, idx)
            used = "click card=" .. tostring(idx)
            tr("外援：点卡编入 pos=%s card=%s -> %s", tostring(target_pos), tostring(idx), tostring(r))
        elseif not r then
            r = "no formation_select/place/click"
        end
    end
    -- 点卡后轮询槽位（旧版固定等 1.2s 再读）：通常 0.3~0.8s 就能确认。
    -- 注意：同名角色的 canonical char_id 可能相同，不能全表看到第一个匹配就当成功；
    -- 先确认「目标槽」的 mid 是否变成候选，再谈 actual_pos。
    local function slot_at(list, pos)
        for _, s in ipairs(list) do if s.pos == pos then return s end end
        return nil
    end
    local function target_hit(list)
        local s = slot_at(list, target_pos)
        if not s or not s.exists then return false end
        if s.mid ~= mid then return false end
        if (char_id or 0) > 0 and valid_char_id(s.char_id) and s.char_id ~= char_id then
            return false
        end
        return true
    end
    local after = {}
    for _ = 1, 10 do
        after = read_party_slots()
        if target_hit(after) then break end
        wait(0.25)
    end
    local ad = {}
    for _, s in ipairs(after) do
        ad[#ad + 1] = string.format("%s:%s(char=%s)/%s",
            tostring(s.pos), tostring(s.mid), tostring(s.char_id or 0),
            s.exists and "有" or "空")
    end
    if #ad > 0 then tr("外援：编入后槽位 %s", table.concat(ad, " ")) end

    local actual_pos = nil
    if target_hit(after) then
        actual_pos = target_pos
    else
        -- 目标槽没中：全表找一下，仅用于日志诊断
        for _, s in ipairs(after) do
            if s.exists and s.mid == mid then actual_pos = s.pos end
        end
    end
    if actual_pos == target_pos then
        -- 全量 formation_dump 只在排查时打（会遍历全部角色，平时没必要）。
        if MAZE.verbose and formation_dump then
            local okd, dtxt = pcall(formation_dump)
            if okd then tr("外援：编队后\n%s", tostring(dtxt)) end
        end
        -- 编队完成必须点「确定」，否则会停在 Organization 界面
        click("Root Lifetime Scope/Layout Manager/Foreground Canvas/SafeArea/GameUi/Organization/RightDown/OKButton")
        wait(0.8)
        if S.current_helper and S.current_helper.uid then
            S.party_support_uid = S.party_support_uid or {}
            S.party_support_uid[target_pos] = S.current_helper.uid
            tr("外援：编入映射 slot=%s -> %s", tostring(target_pos), tostring(S.current_helper.uid))
        end
        return true, string.format("slot=%s %s %s", tostring(target_pos), tostring(used), tostring(r))
    end
    return false, string.format("verify failed target=%s actual=%s %s %s",
        tostring(target_pos), tostring(actual_pos), tostring(used), tostring(r))
end

local function handle_helper_decision(pool_is_attr, pool_val)
    if helper_stage == "hold" then return end
    block_rules(true)
    handling = "外援选择"
    wait(1.0)
    if capture then pcall(capture, "外援_决定") end

    local cards = helper_cards()
    trv("外援：决策界面候选卡 %d 张", #cards)
    local best, best_score = nil, -1
    for i, b in ipairs(cards) do
        local info = helper_card_info(b)
        local sc = helper_score(info)
        trv("外援：候选%d 名=%s 稀有度=%s 战力=%d 借出者=%s 按钮=%s 分数=%.1f 路径=%s",
            i, info.name, info.rarity, info.power, info.user, info.buttonText, sc, tostring(b.path))
        if sc > best_score then best, best_score = b, sc; helper_pick_name = info.name end
    end
    if capture then pcall(capture, "外援_决定_停留") end

    -- 外援判据：按 helper_dump 的 MasterId/分数决策，再真实点卡/编入
    local dump_cands = helper_dump_cands()
    -- 如果点击的属性/类型池与候选属性不一致（例如选了「無可選」的空池，
    -- 游戏仍打开完整列表），优先过滤到池对应的属性/类型，避免选到池外角色。
    if pool_val and pool_val ~= "" and #dump_cands > 0 then
        local matched, attrs = {}, {}
        for _, cc in ipairs(dump_cands) do
            local v = pool_is_attr and cc.attr or cc.ctype
            attrs[#attrs + 1] = tostring((v ~= nil and v ~= "") and v or "?")
            if v == nil or v == "" or v == pool_val then matched[#matched + 1] = cc end
        end
        local uniq = {}
        for _, v in ipairs(attrs) do uniq[v] = true end
        local uniq_list = {}
        for v in pairs(uniq) do uniq_list[#uniq_list + 1] = v end
        tr("外援：候选属性/类型=%s（选择时猜测池=%s）",
            table.concat(uniq_list, ","), tostring(pool_val))
        if #matched == 0 then
            tr("外援：池=%s 没有属性/类型匹配的候选（候选=%s），按完整列表选择",
                tostring(pool_val), table.concat(attrs, ","))
        elseif #matched < #dump_cands then
            tr("外援：池=%s 过滤候选 %d -> %d（候选=%s）",
                tostring(pool_val), #dump_cands, #matched, table.concat(attrs, ","))
            dump_cands = matched
        end
    end
    -- 决策界面没有 Organization，读不到队伍槽位（旧代码在这里白跑
    -- party_dump + formation_dump 两次全量扫描）。真正槽位在编队界面由 place_support 读。
    local party_slots = {}
    for ci, cc in ipairs(dump_cands) do
        tr("外援候选 #%d mid=%s name=%s attr=%s lv=%s power=%s rarity=%s role=%s pos=%s card=%s score=%.1f",
            ci, tostring(cc.mid), tostring(cc.name), tostring(cc.attr), tostring(cc.level), tostring(cc.power),
            tostring(cc.rarity), tostring(cc.role), tostring(cc.pos), tostring(cc.card),
            helper_score(cc))
    end
    -- 决策界面还没有 Organization，支援卡索引表这时读不到，没必要每次调用。
    if MAZE.verbose and formation_support_cards then
        local okc, ctxt = pcall(formation_support_cards)
        if okc then tr("外援：支援卡索引表 %s", tostring(ctxt)) end
    end
    local dec = nil
    if #dump_cands > 0 then
        dec = helper_decide(dump_cands, party_slots)
        tr("外援决策：action=%s reason=%s slot=%s cand=%s(mid=%s) score=%.1f weakest_hp=%s healthy=%s core=%s/%s",
            dec.action, dec.reason,
            tostring(dec.slot and dec.slot.pos or "-"),
            tostring(dec.cand and dec.cand.name or "-"),
            tostring(dec.cand and dec.cand.mid or "-"),
            dec.score or -1,
            tostring(dec.weakest_hp or "-"),
            tostring(dec.healthy or false),
            tostring(dec.best_core or "-"),
            tostring(dec.weakest_core or "-"))
    else
        tr("外援决策：helper_dump 无候选（界面未就绪/旧 DLL）")
    end

    if not dec or not dec.cand or dec.action == "skip" then
        tr("外援：不选（%s），离开", dec and dec.reason or "no_candidates")
        wait(1.0)
        helper_leave_any()
        wait(1.0)
        helper_stage = nil
        release("外援")
        return
    end

    tr("外援：选「%s」mid=%s 分数=%.1f 目标槽=%s", tostring(dec.cand.name),
        tostring(dec.cand.mid), dec.score or -1, tostring(dec.slot and dec.slot.pos or "-"))
    local cr = "no helper_click"
    if helper_click then cr = tostring(helper_click(dec.cand.card)) end
    tr("外援：点卡 -> %s", cr)
    -- 等编队界面出槽位（通常 0.5~1.5s；旧版固定等 2s）
    for _ = 1, 12 do
        if #party_dump_slots() > 0 then break end
        wait(0.25)
    end

    -- helper_dump 的卡只有 masterId；进入 Organization 后用 mid+level+power
    -- 找当前候选的实例 CharacterId，后续判重/直接编入都用它。
    local char_id = 0
    if helper_char_id then
        local cs = helper_char_id(dec.cand.mid, dec.cand.level or 0, dec.cand.power or 0)
        tr("外援：实例查找 -> %s", tostring(cs))
        char_id = tonumber(tostring(cs):match("char=(%d+)")) or 0
        if not valid_char_id(char_id) then char_id = 0 end
    end
    if char_id > 0 then
        tr("外援：候选实例 char=%s mid=%s", tostring(char_id), tostring(dec.cand.mid))
    else
        tr("外援：没找到候选实例 ID，暂用 mid=%s", tostring(dec.cand.mid))
    end

    if capture then pcall(capture, "外援_已选") end
    helper_stage = "formation"
    S.current_helper = {
        mid = dec.cand.mid, char_id = char_id or 0,
        uid = string.format("support:card:%s:%s", tostring(dec.cand.card), tostring(dec.cand.mid)),
        name = dec.cand.name, pos = dec.cand.pos,
        power = dec.cand.power, level = dec.cand.level,
        rarity = dec.cand.rarity, role = dec.cand.role,
        ctype = dec.cand.ctype, attr = dec.cand.attr,
    }
    local ok, msg = place_support(dec.cand.mid, dec.slot and dec.slot.pos or nil, char_id)
    tr("外援：编入 %s -> %s", tostring(ok), tostring(msg))
    if ok then
        S.helper_placed = true
        helper_stage = nil
    else
        -- 外援决策已经处理过（重复/无可用目标/编入失败），
        -- 不要再让 formation_eval_fix 用 available_dump 做一次重复编队评估。
        S.helper_skipped = true
        helper_stage = "hold"
    end
    wait(1.0)
    release("外援")
end

local function available_chars()
    if not available_dump then return {} end
    local ok, txt = pcall(available_dump)
    if not ok or type(txt) ~= "string" then return {} end
    local out = {}
    for line in txt:gmatch("[^\r\n]+") do
        local f = {}
        for seg in (line .. "\t"):gmatch("(.-)\t") do f[#f + 1] = seg end
        local cid, mid = tonumber(f[1]), tonumber(f[2])
        if cid and mid and mid > 0 and #f >= 9 and valid_char_id(cid) then
            out[#out + 1] = {
                char_id = cid, mid = mid,
                level = tonumber(f[3]) or 0, power = tonumber(f[4]) or 0,
                rarity = f[5] or "", role = f[6] or "",
                pos = f[7] or "", supporter = slot_truthy(f[8]),
                name = f[9] or "", own_id = tonumber(f[10]) or 0,
            }
        end
    end
    return out
end

local function slot_side(pos)
    -- 用户确认：0~2 前排，3~5 后排。
    return (tonumber(pos) or 0) <= 2 and "Front" or "Back"
end

local function pos_fit(cpos, side)
    local c = tostring(cpos or "")
    if c == "" or c == "?" then return true end
    if side == "Front" then return c ~= "Back" end
    return c ~= "Front"
end

local function pos_bonus(cpos, side)
    local c = tostring(cpos or "")
    if c == "" or c == "?" then return 0 end
    if c == side then return 10 end
    if c == "FrontBack" then return 5 end
    return -1000
end

local function available_priority(c, side)
    if not pos_fit(c.pos, side) then return -1e9 end
    return helper_dump_score(c) + pos_bonus(c.pos, side)
end

local function member_priority(s, side)
    if not pos_fit(s.cpos, side) then return member_core(s) - 1000 end
    return member_core(s) + pos_bonus(s.cpos, side)
end

local function team_candidate_dup(c, slots)
    -- 只有拿到有效实例 CharacterId 才判重。
    -- 3/UINT_MAX 这类占位 ID 会和随机槽位误匹配，不能用来判重。
    if not valid_char_id(c.char_id) then return nil end
    for _, s in ipairs(slots or {}) do
        if s.exists and valid_char_id(s.char_id) and s.char_id == c.char_id then
            return s
        end
    end
end

-- 同 master 已在队里时给候选一个软惩罚：不是禁止同名，而是要求它明显更强，
-- 避免无脑往队里堆三只一样的；同名但确实强得多的仍然安排。
local function same_mid_penalty(c, slots)
    local n = 0
    for _, s in ipairs(slots or {}) do
        if s.exists and c.mid and s.mid == c.mid then n = n + 1 end
    end
    return n * (tonumber(MAZE.helper_same_mid_penalty) or 15)
end

-- 统一的编队/支援计划：select / fill / replace / skip。
-- 差异由 opts 补：allow_fill / allow_replace / margin。
team_plan = function(cands, slots, opts)
    opts = opts or {}
    local mode = opts.mode or "formation"
    local maxp = MAZE.party_max or 5
    local margin = opts.margin or MAZE.formation_replace_margin or 0
    local total = party_total(slots)
    local members = party_members(slots, true)

    local best_c, best_v
    for _, c in ipairs(cands or {}) do
        if candidate_allowed(c) and not team_candidate_dup(c, slots) then
            local v = helper_dump_score(c) - same_mid_penalty(c, slots)
            if not best_v or v > best_v then best_c, best_v = c, v end
        end
    end
    if not best_c then return { action = "skip", reason = "no_candidate" } end

    if mode == "select" then
        return { action = "select", candidate = best_c, value = best_v, reason = "best_candidate" }
    end

    -- 外援是“支援位”角色：已有支援槽时只换支援槽，绝不去正常槽挤人。
    if opts.support_mode then
        local sup = nil
        for _, s in ipairs(slots) do
            if s.exists and s.supporter then sup = s; break end
        end
        if sup then
            local sup_side = slot_side(sup.pos)
            if not pos_fit(best_c.pos, sup_side) then
                -- 支援卡点击在游戏里会优先操作现有支援槽，不会去点普通槽。
                -- 因此位置不兼容时不能退回普通槽，否则会把原支援槽解编。
                tr("外援：候选 pos=%s 不适合现有支援槽 %s(%s)，放弃本次支援",
                    tostring(best_c.pos), tostring(sup.pos), tostring(sup_side))
                return { action = "skip", reason = "support_position_mismatch" }
            else
                if (not valid_char_id(best_c.char_id)) and sup.mid == best_c.mid then
                    return { action = "skip", reason = "candidate_already_support" }
                end
                return {
                    action = "replace", slot = sup, candidate = best_c,
                    value = best_v, target_value = nil, gain = nil,
                    reason = "replace_support_slot",
                }
            end
        end
        -- 没有既有支援：和普通角色一样，空位补位 / 满员替换，
        -- 不再因为“队伍已满”直接拒绝外援。
    end

    -- 空位：总人数 <5 才补；同一个空位/候选只选一次。
    if opts.allow_fill ~= false and total < maxp then
        local best_slot, best_c2, best_p
        for _, s in ipairs(slots) do
            if not s.exists and not s.supporter then
                local side = slot_side(s.pos)
                for _, c in ipairs(cands) do
                    if candidate_allowed(c) and not team_candidate_dup(c, slots) then
                        local p = available_priority(c, side) - same_mid_penalty(c, slots)
                        if not best_p or p > best_p then
                            best_slot, best_c2, best_p = s, c, p
                        end
                    end
                end
            end
        end
        if best_slot and best_c2 then
            return { action = "fill", slot = best_slot, candidate = best_c2, value = best_p, reason = "empty_slot" }
        end
    end

    -- 满员：同位置兼容的“候选 - 目标”净收益，取最大。
    if opts.allow_replace ~= false and #members > 0 then
        local best_slot, best_c2, best_gain, best_tv
        for _, s in ipairs(members) do
            local side = slot_side(s.pos)
            local tv = member_priority(s, side)
            for _, c in ipairs(cands) do
                if candidate_allowed(c) and not team_candidate_dup(c, slots) then
                    -- 没有实例 ID 时，不能拿同 master 的槽做替换目标：
                    -- 否则“原本就在这个槽的同一角色”会被误判成编入成功。
                    local same_master = (not opts.allow_same_master)
                        and ((c.char_id or 0) == 0 and s.mid == c.mid)
                    if not same_master then
                        local cp = available_priority(c, side)
                        local gain = cp - tv
                        if gain > margin and (not best_gain or gain > best_gain) then
                            best_slot, best_c2, best_gain, best_tv = s, c, gain, tv
                        end
                    end
                end
            end
        end
        if best_slot and best_c2 then
            return {
                action = "replace", slot = best_slot, candidate = best_c2,
                value = best_tv + best_gain, target_value = best_tv,
                gain = best_gain, reason = "better_position_value",
            }
        end
    end

    return { action = "skip", reason = "no_improvement" }
end

local function team_apply(plan)
    if not plan or not plan.slot or not plan.candidate then
        return false, "no plan"
    end
    if not formation_place then return false, "no formation_place" end
    local cid = plan.candidate.char_id or 0
    if not valid_char_id(cid) then return false, "invalid character id=" .. tostring(cid) end
    local before = read_party_slots()
    local before_by_pos = {}
    local before_desc = {}
    for _, s in ipairs(before) do
        before_by_pos[s.pos] = s
        before_desc[#before_desc + 1] = string.format("%s:%s/%s", tostring(s.pos), tostring(s.mid), s.exists and "有" or "空")
    end
    local cand_name = plan.candidate and (plan.candidate.name or plan.candidate.mid) or "?"
    tr("编队：准备 slot=%s reason=%s cand=%s(%s) before=%s",
        tostring(plan.slot.pos), tostring(plan.reason), tostring(cand_name), tostring(cid),
        table.concat(before_desc, " "))
    local r = formation_place(plan.slot.pos, cid)
    wait(0.8)
    local after = read_party_slots()
    local after_by_pos, after_desc, lost = {}, {}, {}
    for _, s in ipairs(after) do
        after_by_pos[s.pos] = s
        after_desc[#after_desc + 1] = string.format("%s:%s/%s", tostring(s.pos), tostring(s.mid), s.exists and "有" or "空")
    end
    for pos, s in pairs(before_by_pos) do
        local a = after_by_pos[pos]
        if s.exists and pos ~= plan.slot.pos and (not a or not a.exists) then
            lost[#lost + 1] = tostring(pos) .. ":" .. tostring(s.mid)
        end
    end
    tr("编队：结果 target=%s after=%s lost=%s",
        tostring(plan.slot.pos), table.concat(after_desc, " "),
        #lost > 0 and table.concat(lost, ",") or "-")
    if #lost > 0 then
        tr("编队异常：非目标槽被清空 %s", table.concat(lost, ","))
    end
    for _, s in ipairs(after) do
        if (s.char_id or 0) == cid then
            return true, string.format("slot=%s %s", tostring(plan.slot.pos), tostring(r))
        end
    end
    return false, string.format("verify failed target=%s %s", tostring(plan.slot.pos), tostring(r))
end
local function formation_eval_fix()
    if not formation_place or not available_dump then
        tr("外援：编队评估跳过（旧 DLL 或没有 available_dump）")
        return
    end
    local slots = read_party_slots()
    if #slots == 0 then
        tr("外援：编队评估跳过（读不到槽位）")
        return
    end

    local members = party_members(slots)
    local total = party_total(slots)
    local role_count, front, back = {}, 0, 0
    for _, s in ipairs(members) do
        local meta = helper_meta(nil, s.mid)
        local r = meta.role or "unknown"
        role_count[r] = (role_count[r] or 0) + 1
        if s.pos <= 2 then front = front + 1 else back = back + 1 end
    end
    local parts = {}
    for k, v in pairs(role_count) do parts[#parts + 1] = k .. "=" .. tostring(v) end
    table.sort(parts)
    local avail = available_chars()
    tr("外援：编队评估 非支援=%d 总人数=%d 前排=%d 后排=%d avail=%d roles=%s",
        #members, total, front, back, #avail, table.concat(parts, ","))

    local plan = team_plan(avail, slots, {
        mode = "formation",
        allow_fill = true,
        allow_replace = true,
        margin = MAZE.formation_replace_margin or 0,
    })
    tr("外援：team_plan action=%s reason=%s cand=%s slot=%s gain=%s",
        tostring(plan.action), tostring(plan.reason),
        tostring(plan.candidate and plan.candidate.char_id or "-"),
        tostring(plan.slot and plan.slot.pos or "-"),
        tostring(plan.gain or "-"))
    if plan.action ~= "fill" and plan.action ~= "replace" then return end

    tr("编队评估：action=%s slot=%s reason=%s cand=%s(%s) gain=%s",
        tostring(plan.action), tostring(plan.slot and plan.slot.pos), tostring(plan.reason),
        tostring(plan.candidate and plan.candidate.name), tostring(plan.candidate and plan.candidate.mid),
        tostring(plan.gain or "-"))
    local ok, msg = team_apply(plan)
    tr("外援：team_apply %s -> %s", tostring(ok), tostring(msg))
end
local function handle_helper_formation()
    block_rules(true)
    handling = "外援编队"
    if helper_stage ~= "formation" then helper_stage = "formation" end
    if S.helper_placed or S.helper_skipped then
        tr("外援：支援已处理（placed=%s skipped=%s），跳过二次编队评估，直接确定",
            tostring(S.helper_placed or false), tostring(S.helper_skipped or false))
        S.helper_placed = false
        S.helper_skipped = false
        helper_stage = nil
        click("Root Lifetime Scope/Layout Manager/Foreground Canvas/SafeArea/GameUi/Organization/RightDown/OKButton")
        wait(1.0)
        release("外援")
        return
    end
    formation_eval_fix()
    tr("外援：编队界面残留（选择外援），点确定返回")
    click("Root Lifetime Scope/Layout Manager/Foreground Canvas/SafeArea/GameUi/Organization/RightDown/OKButton")
    for i = 1, 12 do
        wait(0.5)
        if not helper_formation_present() then break end
    end
    if helper_formation_present() then
        tr("外援：点了确定仍在编队界面")
        helper_stage = "hold"
    else
        helper_stage = nil
    end
    release("外援")
end

local function handle_helper()
    if helper_stage == "hold" then return end
    S.helper_placed = false
    S.helper_skipped = false
    block_rules(true)
    handling = "外援"
    helper_stage = "option"

    -- 上次误开的「探索状况」浮窗会挡住按钮：先关掉
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        if p:find("MazeSearchStatusWindow", 1, true)
            and (p:find("Close", 1, true) or p:find("Scale Button", 1, true)) then
            click(p)
            wait(0.8)
            break
        end
    end

    -- 候选/类型槽是异步加载的：轮询到槽出现就立即继续，
    -- 不再固定死等 3 秒（之前面板会明显卡一下）。
    local waited = 0
    while waited < 3.0 do
        if helper_decision_present() or #helper_type_slots() > 0 then break end
        wait(0.3)
        waited = waited + 0.3
    end
    if capture then pcall(capture, "外援_进入") end

    if helper_decision_present() then
        tr("外援：进入时已经是角色选择界面")
        handle_helper_decision()
        return
    end

    local slots = helper_type_slots()
    table.sort(slots, function(a, b) return (a.x or 0) < (b.x or 0) end)
    local labels = {}
    for _, b in ipairs(slots) do labels[#labels + 1] = tostring(b.label) end
    trv("外援：属性/类型槽 %d 个（%s）", #slots, table.concat(labels, "/"))

    -- 池决策：先用 own/club 预评分选“想要的角色质量最高”的类型/属性池；
    -- 没有快照时退回原来的优先级。
    ensure_own_chars()
    ensure_club_chars()
    -- 若能读到当前编队，刷新一次 party_mids，池评分时排除已编队角色。
    local party_now = read_party_slots()
    if #party_now > 0 then remember_party_mids(party_now) end
    local TYPE_ORDER = { "Physical", "EN", "Agility" }
    local by_type = {}
    for i, b in ipairs(slots) do
        local t = TYPE_ORDER[i]
        if t then by_type[t] = { b = b, i = i } end
    end
    local priority = MAZE.helper_type_priority or TYPE_ORDER
    local order, seen = {}, {}
    local chosen, chosen_val, chosen_sc, chosen_is_attr = choose_pool(slots)
    if chosen then
        order[#order + 1] = { b = chosen, label = tostring(chosen_val), score = chosen_sc }
        seen[chosen.path] = true
        tr("外援：预评分池首选 %s（分=%.1f）", tostring(chosen_val), chosen_sc or -1)
    end
    for _, t in ipairs(priority) do
        local ent = by_type[t]
        if ent and not seen[ent.b.path] then
            order[#order + 1] = { b = ent.b, label = t }
            seen[ent.b.path] = true
        end
    end
    for _, b in ipairs(slots) do
        if not seen[b.path] then
            order[#order + 1] = { b = b, label = "?" }
            seen[b.path] = true
        end
    end
    for _, ent in ipairs(order) do
        tr("外援：池决策 -> %s（%s）", tostring(ent.label), tostring(ent.b.label))
        click(ent.b.path)
        local hit = false
        for k = 1, 20 do
            wait(0.5)
            if helper_decision_present() then hit = true; break end
        end
        if hit then
            tr("外援：进入角色选择")
            if capture then pcall(capture, "外援_角色选择_进入") end
            local pool_is_attr, pool_val = nil, nil
            if chosen and ent.b.path == chosen.path then
                pool_is_attr, pool_val = chosen_is_attr, chosen_val
            end
            handle_helper_decision(pool_is_attr, pool_val)
            return
        end
        tr("外援：%s 槽没有进入角色选择", tostring(ent.label))
        if not MAZE.helper_try_all_types then break end
    end

    -- boss 支援的列表可能更慢：再等 3 秒抓一次
    wait(3.0)
    if capture then pcall(capture, "外援_空_等待后") end
    if helper_decision_present() then
        handle_helper_decision()
        return
    end

    tr("外援：没有可借角色，停留（helper_auto_leave=%s）", tostring(MAZE.helper_auto_leave))
    if MAZE.helper_auto_leave then
        helper_leave_any()
        wait(1.0)
    else
        helper_stage = "hold"
    end
    release("外援")
end

-- ===== battle/10_combat.lua =====
-- ---------- 战斗诊断：回合数 + 我方血条 ------------ ---------- 战斗诊断：回合数 + 我方血条 ----------
-- 用来区分「被磨死」和「回合上限打不完」：失败局若是 turn=10 且血条还有，就是 DPS 不足。
local skip_at = -999
local skip_clicks = 0
local battle_skip_done = false
local battle_screen_since = nil
local function maybe_skip_battle()
    if not MAZE.skip_on then return end
    local now = clock and clock() or 0
    -- 默认 skip_boss=true：BOSS 也跳过，不需要等 Boss 血条，初始等待可以短一些。
    -- 只有 skip_boss=false 时才保留 2.5 秒，等 Boss/关卡信息出现。
    local initial_delay = tonumber(MAZE.skip_initial_delay)
    if not initial_delay then initial_delay = MAZE.skip_boss and 1.0 or 2.5 end
    if battle_screen_since and now - battle_screen_since < initial_delay then return end
    if now - skip_at < 2.0 then return end
    -- 点过之后如果 Skip 还在，说明点击可能被网络吞了：允许补点，最多 4 次
    if battle_skip_done and skip_clicks >= 4 then return end

    -- ProgressText 的 3/8/13 = 地图层 5/10/15（少 2）。
    -- 默认 skip_boss=true：BOSS 层也跳过（支援是 BOSS 战结束后才出现）。
    -- 只有把 skip_boss 改回 false 时，这三层才不跳。
    if not MAZE.skip_boss then
        local d = tonumber(S.depth) or 0
        if d % MAZE.boss_interval == MAZE.boss_progress_mod then
            skip_at = now
            battle_skip_done = true
            tr("BOSS层：不跳过（进度 %d，地图层 %d）", d, d + MAZE.boss_map_offset)
            return
        end
    end

    -- 默认 BOSS 战也跳过：实测支援出现在 BOSS 战结束之后，等它没有收益。
    -- 只有把 skip_boss 改回 false 时才在这里拦下 BOSS 战。
    if not MAZE.skip_boss then
        for _, b in ipairs(buttons and buttons() or {}) do
            if (b.path or ""):find("Boss Health Gauge", 1, true) then
                skip_at = now
                battle_skip_done = true
                tr("BOSS战：不跳过（等支援）")
                return
            end
        end
    end
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        if p:find("Navigation Hud/Skip Button", 1, true) and b.enabled
            and not p:find("Lock", 1, true) then
            skip_at = now
            skip_clicks = skip_clicks + 1
            battle_skip_done = true
            tr("跳过战斗（已通关关卡，第 %d 次）", skip_clicks)
            click(p)
            return
        end
    end
end

local battle_started = false
local battle_ended = false
local battle_thresh = 1.0
local battle_turn = 0

local function read_battle_turn()
    for _, it in ipairs(text_items()) do
        local p = it.path or ""
        if p:find("/Turn Data/Value", 1, true) then
            local a, b = strip_tags(it.text):match("(%d+)%s*/%s*(%d+)")
            if a then return tonumber(a), tonumber(b) end
        end
    end
    return nil, nil
end

local function battle_is_boss()
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        if p:find("Boss Health Gauge", 1, true) then return true end
    end
    return false
end

local function read_battle_hp()
    local sums, minv, n = 0, 9, 0
    for _, idx in ipairs({ 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 }) do
        local v = fill("World Canvas/" .. idx .. "/Gauges/HP Gauge/Background")
        if v and v >= 0 then
            sums = sums + v
            n = n + 1
            if v < minv then minv = v end
        end
    end
    if n == 0 then return nil, nil end
    return sums / n, minv
end

-- 只记录「关键节点」：战斗开始、回合进入后段、血量跌破 50/25/10%
-- 目的：区分「回合上限打不完（血还很多）」和「被打死（血见底）」
local function scout_battle_live()
    -- 详细战斗日志（回合/血量）默认关闭：每次要读 10 条 HP fill，战斗里很费
    if not VERBOSE then return end
    local turn, turnMax = read_battle_turn()
    local avg, minv = read_battle_hp()
    if not battle_started then
        battle_started = true
        battle_thresh = 1.0
        battle_turn = 0
        tr("战斗开始：回合=%s 均血=%s%s", turn and string.format("%d/%d", turn, turnMax) or "?",
            avg and string.format("%.2f", avg) or "?",
            battle_is_boss() and " BOSS战" or "")
    end
    if turn and turn > battle_turn then
        battle_turn = turn
        if turn >= 9 then
            tr("战斗后段：回合=%d/%d 均血=%s", turn, turnMax or 0, avg and string.format("%.2f", avg) or "?")
        end
    end
    -- 结算覆盖层出现 = 这场打完了，记一次最终血量（判断输赢时的血线）
    local ended = false
    for _, b in ipairs(buttons and buttons() or {}) do
        local bp = b.path or ""
        if bp:find("Result Navigation/Next Button", 1, true) then ended = true break end
    end
    if ended and not battle_ended then
        battle_ended = true
        tr("战斗结束：均血=%s 最低=%s 回合=%s",
            avg and string.format("%.2f", avg) or "?",
            minv and string.format("%.2f", minv) or "?",
            turn and tostring(turn) or "?")
        if capture then
            pcall(capture, "战斗结果_" .. tostring(S.depth) .. "_" .. tostring(S.relics and #S.relics or 0))
        end
    end

    if minv then
        for _, th in ipairs({ 0.5, 0.25, 0.1 }) do
            if minv < th and battle_thresh > th then
                battle_thresh = th
                tr("战斗中掉血：最低=%.2f 均血=%s 回合=%s",
                    minv, avg and string.format("%.2f", avg) or "?",
                    turn and tostring(turn) or "?")
                break
            end
        end
    end
end

-- ===== maze/90_tick.lua =====
-- ---------- 迷宫主循环（maze_tick）----------
-- 只处理「迷宫探索」副本的界面。战斗副本走 battle/20_tick.lua。
-- 网络/标题/首页恢复由入口 run() 和 shared/20_recover.lua 负责。

local function team_alive_count()
    local hp = read_team and read_team() or {}
    if #hp == 0 and S and S.hp then hp = S.hp end
    if #hp == 0 then return nil end
    local n = 0
    for _, v in ipairs(hp) do
        if (tonumber(v) or 0) > 0 then n = n + 1 end
    end
    return n
end

local function retreat_run(alive, s)
    if S.retreating then return end
    S.retreating = true
    -- 撤退时必须先锁住 rules.txt 的 C# 执行循环，否则路线规则会同时点下一个节点。
    block_rules(true)
    handling = "撤退"
    tr("撤退：队伍仅剩 %d 人（<= %d），准备撤退", alive, MAZE.retreat_at or 3)

    -- 「中断探索」在路线选择界面，不点暂停、不点顶栏返回。
    tr("撤退：在路线选择点击「中断探索」")

    local INTERRUPT_BTN = "Root Lifetime Scope/Layout Manager/Foreground Canvas/SafeArea/GameUi/Maze/Header/CancelButtonContainer/Button Variant Cancel"
    -- 点 Suspend/中断 后，确认框的「结束探索 / End Dive」按钮路径。
    -- 不按文字找：英文是 End Dive，繁中/日文也可能不同。
    local INTERRUPT_OK = "Root Lifetime Scope/Layout Manager/Overlay Canvas/SafeArea/GameUi/TextModalWindow/TextModalFrame Variant/Frame/UnderCenter/Buttons/Ok Button Variant"

    local function click_interrupt_text()
        -- 路线选择的「中断探索」按钮（从 capture_路线选择 确认的精确路径）
        if ui_has_path(INTERRUPT_BTN) then
            tr("撤退：点击中断探索")
            click(INTERRUPT_BTN)
            return true
        end
        -- 兜底：按钮 Label 经常是空的（只有 Text 子节点），按文字找父级 Button。
        for _, t in ipairs(text_items and text_items() or {}) do
            local lab = strip_tags(t.text or "")
            if lab:find("中断探索", 1, true) then
                local p = t.path or ""
                local bp = p:match("^(.*)/[^/]+$") or ""
                if bp ~= "" then
                    tr("撤退：点击中断探索（文字）")
                    click(bp)
                    return true
                end
            end
        end
        for _, b in ipairs(buttons and buttons() or {}) do
            local lab = strip_tags(b.label or "")
            local p = b.path or ""
            if lab:find("中断探索", 1, true) then
                tr("撤退：点击中断探索（按钮）")
                click(p)
                return true
            end
        end
        return false
    end

    local function click_confirm_text()
        -- 最稳：确认框的 Ok Button 路径，端上文字随语言变也不影响
        if ui_has_path(INTERRUPT_OK) then
            tr("撤退：点击确认（Ok Button 路径）")
            click(INTERRUPT_OK)
            return true
        end
        for _, t in ipairs(text_items and text_items() or {}) do
            local lab = strip_tags(t.text or "")
            if lab == "确定" or lab == "はい" or lab == "OK"
                or lab:find("结束探索", 1, true)
                or lab:find("End Dive", 1, true) then
                local p = t.path or ""
                local bp = p:match("^(.*)/[^/]+$") or ""
                if bp ~= "" then
                    tr("撤退：点击确认")
                    click(bp)
                    return true
                end
            end
        end
        return false
    end

    local interrupt_clicked = false
    for i = 1, 16 do
        if is_home_screen() or ui_has_path("MazeSearchResult") then
            tr("撤退：已离开迷宫，继续下一局")
            S.retreating = false
            release("撤退")
            return
        end

        if not interrupt_clicked and click_interrupt_text() then
            interrupt_clicked = true
            wait(1.2)
        end

        local clicked = false
        if interrupt_clicked and click_confirm_text() then
            clicked = true
            wait(1.0)
        end
        for _, b in ipairs(buttons and buttons() or {}) do
            if clicked then break end
            local lab = strip_tags(b.label or "")
            local p = b.path or ""
            local is_retreat = (not interrupt_clicked) and (
                lab:find("中断", 1, true) or lab:find("撤退", 1, true)
                or lab:find("放弃", 1, true) or lab:find("リタイア", 1, true)
                or lab:find("退出", 1, true)
                or p:find("Retire", 1, true) or p:find("GiveUp", 1, true)
                or p:find("Surrender", 1, true))
            -- 已经被点开的确认框：点确定
            local is_confirm = lab:find("确定", 1, true) or lab:find("OK", 1, true)
                or lab:find("はい", 1, true) or lab:find("结束探索", 1, true)
                or p:find("Confirm", 1, true) or p:find("Decision", 1, true)
            if is_retreat or is_confirm then
                tr("撤退：点击 %s", lab ~= "" and lab or "确认")
                click(p)
                clicked = true
                wait(1.0)
                break
            end
        end
        if not clicked and i == 1 then
            tr("撤退：未找到中断探索/确认按钮，继续等待")
        end
        wait(0.5)
    end

    S.retreating = false
    S.retreat_disabled_run = S.runs or 0
    release("撤退")
    tr("撤退：中断探索未成功，本轮先继续；失败/撤退不影响已获得的矿")
end

function maze_tick(s)
    -- 脚本中途停止/重载会丢失 Lua 里的社团快照；回到迷宫主页时补一次。
    -- 只补一次：S.club_attempted 由 club_preflight 在真正开始时置位。
    -- 以前这里用 club_preflight(true) + 30 秒冷却强制重取，导致每轮都回社团。
    if MAZE.club_prefetch and not S.club_unavailable and not S.club_attempted
        and not (club_prefetched and club_prefetched())
        and not (S.club_chars and next(S.club_chars))
        and ui_has_path("MazeTop") then
        if club_preflight then
            club_preflight()
            return
        end
    end

    -- 关卡准备：记录双方战力（给 RISKY/BATTLE 建模用）
    scout_battle()

    -- 减员到阈值：在路线/准备/MazeTop 直接撤退，不再继续打。
    if MAZE.retreat_on then
        local alive = team_alive_count()
        if alive and alive > 0 and alive <= (MAZE.retreat_at or 3)
            and S.retreat_disabled_run ~= (S.runs or 0)
            and (s == "路线选择" or ui_has_path("MazeRouteSelection")) then
            retreat_run(alive, s)
            return
        end
    end

    if s == "战斗中" then
        -- 支援界面可能盖在战斗画面上：优先处理，否则会一直当战斗跳过
        if ui_has_path("MazeHelperSelection") then
            if MAZE.help_on then handle_helper() else maybe_skip_battle() end
        elseif helper_decision_present() then
            if MAZE.help_on then handle_helper_decision() else maybe_skip_battle() end
        else
            maybe_skip_battle()
            scout_battle_live()
        end
    end
    if s == "迷宫结算" then scout_settle() end

    if s == "选遗物" then
        if MAZE.relic_on then handle_relic() else if handling then release(s) end end
    elseif s == "路线选择" then
        handle_route()
        if not MAZE.route_on and handling then release(s) end
    elseif s == "关卡准备" then
        local want = area_want()
        local every = MAZE.area_check_every or 0
        local once = MAZE.area_check_once and not area_check_done
        local cur_area = area_current()
        -- 当前已经是目标区域就不用再回 MazeTop：之前只按“每局一次”判断，
        -- 所以 area() 刚切好 120，到准备界面仍会再回主页看一遍。
        local due = (want > 0) and (cur_area ~= want)
            and ((every > 0 and (S.runs or 0) > 0 and (S.runs % every) == 0
                and area_checked_run ~= S.runs) or once)
        if due then
            area_check_done = true
            area_checked_run = S.runs
            tr("回主界面校验区域（目标 %d）", want)
            -- 注意：不要在这里直接调用 area()：runner 自己也会调 area()，
            -- 嵌套调用会让 Lua 协程卡死（实测卡在迷宫主页）。只回主页，交给 runner。
            click("HeaderUi/LeftTop/Title/BackButton")
            wait(1.8)
        else
            if handling then release(s) end
        end
    elseif s == "外援" then
        if MAZE.help_on then handle_helper() else if handling then release(s) end end
    elseif helper_decision_present() then
        -- screen() 认不出 MazeHelperDecision（路径里没有 MazeHelperSelection），
        -- 但它是支援的第二步：从最多 6 张角色卡里选一个。
        if MAZE.help_on then handle_helper_decision() else if handling then release(s) end end
    elseif helper_formation_present() and helper_formation_title() then
        -- 外援卡点完后的编队界面：脚本失败/重启后可能残留在这里，不处理就永远不会动。
        if MAZE.help_on then handle_helper_formation() else if handling then release(s) end end
    elseif s == "迷宫内商店" then
        if MAZE.shop_on then handle_maze_shop() else if handling then release(s) end end
    elseif is_event_screen() then
        -- 迷宫事件（休息「片刻安宁」/ 选项事件）：screen() 认不出来，按路径判
        handle_event()
    else
        if handling then release(s) end
        if is_title_screen() then
            recover_title()
        elseif is_home_screen() then
            recover_maze_entry()
        end
    end
end

-- ===== battle/20_tick.lua =====
-- ---------- 战斗副本主循环（battle_tick）----------
-- 战斗副本的固定流程（开始关卡/出击准备/出击/下一步/失败暂停）全部在 rules.txt；
-- Lua 只负责「跳过战斗」和掉线恢复。没有迷宫的区域/商店/路线/遗物/外援逻辑。
local sim_empty_at = nil
local last_story_skip_state = nil
local last_story_skip_probe = -999

function battle_tick(s)
    -- 剧情 SkipButton 点击后不消失，只换图标；把 sprite 状态写入日志，
    -- 后续用它判断 skip 是 on 还是 off，避免重复点击。
    -- 选项出现/选完后重新允许一次 skip：菜单可能被关掉，
    -- 原来的 skip 状态不会变化，必须清掉缓存才会补点一次。
    if ui_has_path("Choce/Container/ChoiceElement") then
        last_story_skip_state = nil
    end

    if story_skip_state and ui_has_path("Scenario/UI/RightTop/Menu/MenuButtons/Container/SkipButton") then
        local now = clock and clock() or 0
        if now - last_story_skip_probe >= 1.0 then
            last_story_skip_probe = now
            local st = tostring(story_skip_state())
            if st ~= last_story_skip_state then
                last_story_skip_state = st
                log("[maze] story_skip_state\n" .. st)
                -- SkipButton 是开关：蓝色(off) 才点；粉色(on) 不再点。
                -- 选项界面出现时也不点，交给 story_close_menu_for_choice。
                if st:find("auto=True", 1, true)
                    and not ui_has_path("Choce/Container/ChoiceElement") then
                    local r = tonumber(st:match("SkipButton/Image.-color=RGBA%(([%d%.]+)"))
                    if r and r < 0.5 then
                        log("[maze] story_skip_state 蓝色 off -> 点击 SkipButton")
                        click("Root Lifetime Scope/Layout Manager/Foreground Canvas/SafeArea/GameUi/Scenario/UI/RightTop/Menu/MenuButtons/Container/SkipButton")
                        wait(0.4)
                    end
                end
            end
        end
    else
        last_story_skip_state = nil
    end

    -- 模拟战斗：今日次数用完时按钮仍显示可点，但游戏只会弹 toast。
    -- 先读「今日还剩 N 次」并检查按钮 enabled；0 或按钮不可点就暂停，
    -- 避免反复点「出击准备」白等。
    if s == "模拟战斗准备" then
        local remain = sim_remain()
        local prep = nil
        for _, b in ipairs(buttons and buttons() or {}) do
            if (b.path or ""):find("Preparation Scale Button", 1, true) then
                prep = b
                break
            end
        end
        local no_attempt = (remain == 0) or (prep ~= nil and prep.enabled == false)
        if no_attempt then
            local now = clock and clock() or 0
            local why = (remain == 0) and "今日还剩 0 次" or "出击准备按钮不可点"
            -- 关键：每次都要确保 pause.txt 存在。用户手动「继续」后如果还是 0 次，
            -- 必须立刻再暂停；sim_empty_at 只用来限制日志/提醒的频率，不能限制暂停动作。
            if not sim_empty_at or now - sim_empty_at > 60 then
                sim_empty_at = now
                tr("模拟战斗无法出击（%s），自动暂停", why)
                if notice then
                    notice("模拟战斗无法出击（" .. why
                        .. "），已自动暂停；请手动切换副本或等待次日刷新")
                end
            end
            if auto_pause then
                auto_pause("sim no attempts: " .. why)
            elseif stop_all then
                stop_all("模拟战斗无法出击：" .. why)
            end
            return
        end
    end

    if s == "战斗中" then
        -- 支援界面可能盖在战斗画面上（部分活动关会出），优先处理
        if ui_has_path("MazeHelperSelection") then
            if MAZE.help_on then handle_helper() else maybe_skip_battle() end
        elseif helper_decision_present() then
            if MAZE.help_on then handle_helper_decision() else maybe_skip_battle() end
        else
            maybe_skip_battle()
            scout_battle_live()
        end
        return
    end

    if is_title_screen() then
        recover_title()
        return
    end
    -- 战斗副本允许玩家自由切换页面；不再检测/提示“回到首页”。
    -- 只有真正进入战斗副本相关界面时，规则才自动操作。
    -- 战斗结算 / 关卡准备 / 剧情：交给 rules.txt；
    -- 模拟战斗准备在还有次数时也交给 rules（上面的分支只拦「0 次/按钮不可点」）
end

-- ===== logic.lua =====
-- ============================================================
-- 入口（bundle 最后一块）：run() 主循环 + 迷宫/战斗副本分流
-- 模块清单见 bot/scripts/build_order.txt；dist/logic.lua 由 sync_scripts.ps1 合成
-- ============================================================

-- ---------- 主循环共用：截图 / 跨界面状态 ----------
local cap_last = ""
local cap_count = 0

local function capture_screen(name)
    if not MAZE.capture then return end
    if MAZE.capture_skip[name] then return end
    if cap_count >= MAZE.capture_max then return end
    if not capture then return end
    cap_count = cap_count + 1
    local tag = tostring(name) .. "_" .. cap_count
    local ok, res = pcall(capture, tag)
    if ok then
        log("[maze] capture " .. tostring(res))
    else
        log("[maze] capture 失败: " .. tostring(res))
    end
end

-- 一次性编队脚本：formation_dump() 只读，输出名字/类型/属性/前後适正
local FORMATION_ONESHOT = false
local formation_once_done = false
local function formation_swap_once()
    if not FORMATION_ONESHOT or formation_once_done then return end
    formation_once_done = true
    tr("测试：点确认 OK")
    click_label("OK")
    wait(1.5)
end

local club_prefetch_done = false

local function click_path_part(part)
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        if p:find(part, 1, true) then
            click(p)
            return true
        end
    end
    return false
end

local function wait_path_part(part, seconds)
    local n = math.floor((seconds or 3.0) / 0.5)
    for _ = 1, n do
        if ui_has_path(part) then return true end
        wait(0.5)
    end
    return ui_has_path(part)
end

local function is_in_maze()
    -- 迷宫主页（MazeTop）是安全页：有底部导航，可以直接点「社团 / 关卡」，
    -- 不算“迷宫流程中”。之前只看 GameUi/Maze 就判 true，把主页也算成迷宫内，
    -- 导致社团预取只等 1 秒就误判“在迷宫中打不开社团”。
    if ui_has_path("MazeTop") then return false end
    -- 路线/准备/战斗/选遗物/迷宫商店才算迷宫内。
    if ui_has_path("GameUi/Maze") then return true end
    local s = screen and screen() or ""
    local names = {
        "关卡准备", "路线选择", "战斗中",
        "选遗物", "迷宫内商店", "调装商店", "外援",
    }
    for _, n in ipairs(names) do
        if s == n then return true end
    end
    return false
end

local function club_back_to_maze()
    if is_in_maze() then
        tr("社团返回：已在迷宫，跳过等待")
        return
    end
    tr("社团返回：member=%s club=%s",
        tostring(ui_has_path("GameUi/CircleMemberList")),
        tostring(ui_has_path("GameUi/Circle/Container")))
    -- 从成员列表先回社团首页；成员列表可能没有底部导航，优先顶栏返回。
    for _ = 1, 4 do
        if not ui_has_path("GameUi/CircleMemberList") then break end
        tr("社团返回：成员列表 → 社团首页")
        if click_path_part("HeaderUi/LeftTop/Title/BackButton") then
            wait(1.0)
        elseif click_path_part("FooterFrame/HomeButtonContainer/HomeButton") then
            wait(1.0)
        else
            break
        end
    end

    -- 社团首页回主页（底部首页，兜底右上角首页按钮）
    for _ = 1, 3 do
        if not ui_has_path("GameUi/Circle/Container") then break end
        tr("社团返回：社团首页 → 主页")
        if click_path_part("FooterFrame/HomeButtonContainer/HomeButton") then
            wait(1.0)
        elseif click_path_part("HeaderUi/RightTop/Layout/Menu/HomeButtonConatiner/Scale Button Variant Home") then
            wait(1.0)
        elseif click_path_part("HeaderUi/LeftTop/Title/BackButton") then
            wait(1.0)
        else
            break
        end
    end

    if click_path_part("FooterFrame/QuestButtonContainer/QuestButton") then
        tr("社团返回：主页 → 关卡")
        wait(1.2)
    end
    if click_path_part("QuestTop/Container/Maze/Maze") then
        tr("社团返回：关卡 → 迷宫")
        wait(1.5)
    end
end

-- 开始迷宫前：进社团首页 → 成员列表 → 调社团预评分快照。
-- 没解锁/没加入都只是跳过，不阻塞迷宫。
function club_preflight(force)
    if force then club_prefetch_done = false end
    if club_prefetch_done or not MAZE.club_prefetch then return end
    -- C# 侧的持久化标记：本次“开始”已经取过，跨 Lua 热重载保留，不再重复。
    -- （Lua 的 S 表在重载后会重置，单靠 S.club_attempted 挡不住重载。）
    if club_prefetched and club_prefetched() then
        tr("社团预取：本次运行已取过，跳过")
        return
    end
    if S.club_unavailable then
        if mark_club_prefetched then mark_club_prefetched() end
        return
    end
    if dungeon and dungeon() ~= "maze" then return end
    -- 脚本热重载时可能正在战斗中/路线/关卡准备/商店：不要硬闯社团
    -- （会点左上返回，把当前流程点乱），等回到「迷宫主页」再预取。
    if is_in_maze() and not ui_has_path("MazeTop") then
        tr("社团预取：当前在迷宫流程中，等回迷宫主页再预取")
        return
    end
    club_prefetch_done = true
    -- 本次会话已经真正尝试过：maze_tick 不再因为 S.club_chars 为空而反复重取。
    S.club_attempted = true

    -- 判断「预取会不会离开迷宫主页」：只有真的离开过，区域才可能被重置；
    -- 在迷宫里打不开社团（未解锁）时不要无谓地 area_invalidate()，
    -- 否则每次预取失败都会让区域重新校验一遍（用户实测卡主页很久的主因）。
    local at_maze_top = ui_has_path("MazeTop")
    local left_top = ui_has_path("GameUi/Circle")
    block_rules(true)
    tr("社团预取：开始")
    local ok, err = pcall(function()
        local in_maze = is_in_maze()
        -- 迷宫主页底部有社团入口，按“安全页”处理：多试几次、多等一会；
        -- 旧逻辑把 MazeTop 当“迷宫内”，只等 1 秒就放弃，社团界面加载稍慢就会误报。
        local from_safe = (not in_maze) or at_maze_top
        local in_circle = ui_has_path("GameUi/Circle")
        if not in_circle then
            for attempt = 1, (from_safe and 3 or 1) do
                if ui_has_path("GameUi/Circle") then break end
                -- 安全页直接点底部社团；迷宫内先回 MazeTop 再点。
                local opened = click_path_part("FooterFrame/CircleButton")
                if opened then left_top = true end
                if not opened then
                    if click_path_part("HeaderUi/LeftTop/Title/BackButton") then
                        left_top = true
                        wait(1.2)
                    end
                    opened = click_path_part("FooterFrame/CircleButton")
                    if opened then left_top = true end
                end
                if not opened then
                    if click_path_part("FooterFrame/HomeButtonContainer/HomeButton") then
                        left_top = true
                        wait(1.2)
                    end
                    opened = click_path_part("FooterFrame/CircleButton")
                    if opened then left_top = true end
                end
                wait_path_part("GameUi/Circle", from_safe and 2.0 or 1.0)
            end
        end

        if in_maze and not at_maze_top and not ui_has_path("GameUi/Circle") then
            S.club_unavailable = true
            tr("社团预取：在迷宫中未打开社团，跳过等待")
            return
        end

        -- 从迷宫/准备页进社团时，Circle 可能先出现推荐页/空壳，
        -- 已加入的 CircleContainer 会晚一点加载；这里再给它 2 秒。
        if not ui_has_path("GameUi/Circle/Container/CircleContainer") then
            wait_path_part("GameUi/Circle/Container/CircleContainer", 2.0)
        end
        tr("社团预取：界面 joined=%s notjoined=%s member=%s",
            tostring(ui_has_path("GameUi/Circle/Container/CircleContainer")),
            tostring(ui_has_path("GameUi/Circle/Container/CIrcleTopContainer")),
            tostring(ui_has_path("GameUi/CircleMemberList")))

        if ui_has_path("GameUi/CircleMemberList") then
            ensure_club_chars()
        elseif ui_has_path("GameUi/Circle/Container/CircleContainer") then
            -- 社团首页是异步加载的：先等「成员列表」按钮出现，再延迟一下点击；
            -- 点完最多重试 3 次，每次等 3 秒；失败就明确超时。
            if wait_path_part("Scale Button Variant MemberList", 3.0) then
                local member_ok = false
                for attempt = 1, 3 do
                    if ui_has_path("GameUi/CircleMemberList") then
                        member_ok = true
                        break
                    end
                    wait(1.0)  -- 给 Canvas/按钮入场动画留时间
                    if click_path_part("Scale Button Variant MemberList") then
                        tr("社团预取：点成员列表（第 %d 次）", attempt)
                        if wait_path_part("GameUi/CircleMemberList", 3.0) then
                            member_ok = true
                            break
                        end
                    end
                    wait(0.8)
                end
                if member_ok then
                    ensure_club_chars()
                else
                    tr("社团预取：成员列表超时，3 次未进入")
                end
            else
                tr("社团预取：等不到成员列表按钮")
            end
        elseif ui_has_path("GameUi/Circle/Container/CIrcleTopContainer") then
            S.club_unavailable = true
            tr("社团预取：未加入社团，跳过")
        else
            S.club_unavailable = true
            tr("社团预取：未进入社团界面（可能未解锁），跳过")
        end
    end)
    if not ok then log("社团预取出错：" .. tostring(err)) end
    -- 点过导航且已经离开迷宫主页才需要“返回”；
    -- 还停在主页（社团没打开）就别多打一行、也别绕道 Quest。
    if left_top and not ui_has_path("MazeTop") then club_back_to_maze() end
    -- 只有真的离开过迷宫主页、或本来就在主页（区域校验被让行过），才需要重新校验；
    -- 在迷宫里没打开社团就跳过时不要清掉已校验的区域。
    if (left_top or at_maze_top) and area_invalidate then
        area_invalidate()
        tr("社团预取：返回 MazeTop，重新校验区域")
    else
        tr("社团预取：未离开迷宫主页，保留区域校验")
    end
    wait(1.0)
    block_rules(false)
    if mark_club_prefetched then mark_club_prefetched() end
    tr("社团预取：结束")
end

-- 区域校验前是否要先做社团预取：
-- 预取会离开 MazeTop 再回来，可能重置区域；先预取再切区域能少切一次。
-- 已经拿到快照 / 确认社团不可用 / 本轮已经试过 都返回 false。
function club_prefetch_needed()
    if not MAZE.club_prefetch then return false end
    if club_prefetched and club_prefetched() then return false end
    if S.club_unavailable then return false end
    if S.club_chars and next(S.club_chars) then return false end
    if club_prefetch_done then return false end
    return true
end

function run()
    log(string.format("[maze] run() 启动（maze/battle 分流）skip_on=%s skip_boss=%s",
        tostring(MAZE.skip_on), tostring(MAZE.skip_boss)))
    if block_rules then block_rules(false) end
    if not text_items or not buttons or not capture then
        log("[maze] 引擎缺少 text_items/buttons/capture（插件 DLL 太旧），决策层停用；更新 DLL 并重启游戏后生效")
        return
    end
    club_preflight()
    local errs = 0
    while true do
        local ok, err = pcall(function()
            local s = screen()
            formation_swap_once()

            -- 界面切换：截图 + 重置跨界面状态（两个副本共用）
            if s ~= cap_last then
                cap_last = s
                log("[maze] 界面 -> " .. tostring(s))
                capture_screen(tostring(s))
                if handling and s ~= handling then release(s) end
                if helper_stage == "hold" and not helper_decision_present() and s ~= "外援" then helper_stage = nil end
                if s == "选遗物" then relic_used = {} end

                scout_last_screen = s
                scout_logged = false
                settle_logged = false
                battle_started = false
                battle_ended = false
                battle_skip_done = false
                skip_clicks = 0
                battle_screen_since = (s == "战斗中") and (clock and clock() or 0) or nil
                battle_thresh = 1.0
                battle_turn = 0
                if s == "路线选择" then route_since = nil; route_try = 0; route_obs_sig = "" end
            end

            -- 网络错误弹窗优先：它可能盖在任何界面之上（战斗中/路线选择/商店），
            -- 必须先点「确认」，不能让下面的界面逻辑继续点弹窗底层的按钮。
            if is_network_error() then
                net_last_seen = clock and clock() or 0
                if handling then release(s) end
                recover_network_error()
            else
                -- 弹窗彻底消失 3 秒后才重置重试次数，避免它闪一下就重新从 5 秒开始
                local now_net = clock and clock() or 0
                if now_net - net_last_seen > 3 then net_retry = 0 end

                local d = (dungeon and dungeon()) or "maze"
                if d == "battle" then
                    battle_tick(s)
                else
                    maze_tick(s)
                end
            end
        end)

        if not ok then
            errs = errs + 1
            logf("决策循环出错（第 %d 次）: %s", errs, tostring(err))
            -- 出错时务必把控制权还给 rules.txt，别把跑图卡死
            if handling then handling = nil end
            block_rules(false)
            if errs >= 8 then
                log("[maze] 出错太多次，决策循环退出（rules.txt 继续跑）")
                return
            end
        end

        wait(0.35)
    end
end
