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
    local failed = false
    for _, it in ipairs(text_items()) do
        local t = strip_tags(it.text or "")
        for _, k in ipairs(SETTLE_BAD) do
            if t:find(k, 1, true) then failed = true; break end
        end
        if failed then break end
    end
    if maxd and depth < maxd then failed = true end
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
