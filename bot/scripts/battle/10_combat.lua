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
