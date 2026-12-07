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
