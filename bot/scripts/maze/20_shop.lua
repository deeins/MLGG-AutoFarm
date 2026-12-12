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
        if ore_now() == 0 then break end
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
        if ore_now() == 0 then break end
    end
    return total
end

-- 矿已用尽时只读扫描还没处理过的页：记录等级/目标，避免目标汇总显示 (?/?)，
-- 也让“连续无进展”判断基于真实状态（例如采掘页已满，只是这轮没轮到它）。
local function scan_remaining_pages(cfg)
    local scanned = 0
    for _, cat in ipairs(cfg) do
        if TAB[cat.key] and cat.key ~= "daily" then
            local variant = VARIANT[cat.key]
            for si, sub in ipairs(cat.subs) do
                local page_key = cat.key .. ":" .. si
                if sub.enabled and not SHOP_CACHE.pages[page_key] then
                    local known = false
                    for _, it in ipairs(sub.items) do
                        if it.enabled and SHOP_TRACK[page_key .. ":" .. tostring(it.name)] then
                            known = true
                            break
                        end
                    end
                    if not known then
                        click(TAB[cat.key])
                        wait(0.4)
                        click("CategoryButton ScrollView/Content/" .. (si - 1))
                        wait(0.4)
                        local rows = wait_rows(variant, 2.0)
                        if #rows > 0 then
                            scanned = scanned + 1
                            local all_maxed = true
                            for _, row in ipairs(rows) do
                                if not row_is_maxed(row) then all_maxed = false; break end
                            end
                            for _, it in ipairs(sub.items) do
                                if it.enabled then
                                    local key = page_key .. ":" .. tostring(it.name)
                                    local row = row_by_name(rows, it.name)
                                    if row then
                                        local target = it.max and row.cap or it.target
                                        if not target or target <= 0 then target = row.cap end
                                        local cur = row.value
                                        record_level(key, row.maxed and row.cap or cur)
                                        if target and target > 0 then
                                            SHOP_TRACK[key] = {
                                                target = target, cur = cur,
                                                met = row_is_maxed(row) or (cur >= 0 and cur >= target),
                                            }
                                        else
                                            SHOP_TRACK[key] = { skip = true }
                                        end
                                    else
                                        SHOP_TRACK[key] = { skip = true }
                                    end
                                end
                            end
                            if all_maxed then SHOP_CACHE.pages[page_key] = true end
                        end
                    end
                end
            end
        end
    end
    if scanned > 0 then log(string.format("矿已用尽：只读扫描 %d 页，已记录目标状态", scanned)) end
end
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
                        if ore_now() == 0 then return total end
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
-- ============================================================
local function loops_until_done()
    local mode = param and param("loops_mode") or ""
    return mode ~= "" and mode:find("目标", 1, true) ~= nil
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
        else
            local sig = shop_progress_sig()
            if SHOP_PROGRESS.last == nil or sig > SHOP_PROGRESS.last then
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
        ore_now() ~= 0)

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
        log("弹窗点掉后已不在商店，本轮结束")
        return
    end

    ensure_multiplier(1)
    wait(0.6)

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
                        if ore_now() == 0 then
                            -- 别直接走：剩余页还没读，目标汇总会出现 (?/?)。
                            scan_remaining_pages(cfg)
                            finish_shop("矿已用尽")
                            return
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
            ore_now() ~= 0)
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
        log("商店本轮未完成：仍有可买/未读取页面，先把余额花光再离开")
        bought = bought + spend_before_leave(cfg_now, "商店本轮未完成")
        if leave_shop_checked("end") then
            tr("商店本轮未完成，已提交并离开（购买 %d 次，余额 %d），下一轮继续", bought, ore_now())
        else
            tr("商店本轮未完成，且未能离开调装商店（确认弹窗没点掉）")
            stop_all("商店本轮未完成，且点「完成」后仍停在调装商店（确认弹窗没点掉），请手动处理")
        end
        return
    end

    log(string.format("商店处理完成：共购买 %d 次，矿剩余 %d", bought, ore_now()))
    -- 还有余额时同样先扫一遍，真的没东西可买才离开（弹窗会自动点结束）。
    if ore_now() > 0 then
        bought = bought + spend_before_leave(cfg_now, "商店处理完成但仍有余额")
    end
    finish_shop(string.format("商店处理完成（共 %d 次，余额 %d）", bought, ore_now()))
end
