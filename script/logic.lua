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
-- 一、区域选择
-- ============================================================

local DIALOG = "MazeAreaSelectionWindow"
local MAX_AREA = 200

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

local function select_by_scrollbar(want)
    if not wait_dialog_rows(4.0) then
        log("等不到区域弹窗的行（弹窗没开或扫描太慢）")
        return false
    end
    if not scrollbar(DIALOG, 0) then
        log("scrollbar missing: " .. scrollbar_info(DIALOG))
        return false
    end
    wait(0.8)
    local _, max0 = visible_range()

    local top = (max0 > 0) and max0 or MAX_AREA
    local v = (top - want) / (top - 1)
    if v < 0 then v = 0 end
    if v > 1 then v = 1 end
    log(string.format("目标 %d → v=%.3f（顶部=%d）", want, v, top))

    for i = 1, 4 do
        scrollbar(DIALOG, v)
        wait(1.0)
        local r = find_area_row(want)
        if r then
            log(string.format("找到区域 %d @ v=%.3f", want, v))
            click(r.path)
            wait(0.4)
            click_label("选择")
            wait(1.2)
            return true
        end
        local minA, maxA = visible_range()
        if maxA < 0 then break end
        if want > maxA then v = v - 0.02 * (want - maxA)
        elseif want < minA then v = v + 0.02 * (minA - want)
        else v = v + 0.004 end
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
            wait(0.4)
            click_label("选择")
            wait(1.2)
            return true
        end
    end
    return false
end

local function select_area(want)
    click("Button Variant AreaSelection")
    wait(0.8)
    if select_by_scrollbar(want) then return true end
    log("滚不到区域 " .. want)
    click_label("取消")
    wait(0.8)
    return false
end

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

local function norm(s)
    if not s then return "" end
    s = s:gsub("%s", ""):gsub("　", "")
    s = s:gsub("（", "(")
    s = s:gsub("）", ")")
    s = s:gsub("：", ":")
    return s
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
    local target = norm(name)
    for _, r in ipairs(rows) do
        if norm(r.name) == target then return r end
    end
    -- 宽松匹配：包含关系（去掉括号内容再比）
    local bare = target:gsub("%(.-%)", "")
    for _, r in ipairs(rows) do
        local rn = norm(r.name)
        if rn ~= "" and (rn:find(bare, 1, true) or bare:find(rn, 1, true)) then return r end
    end
    return nil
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
-- 当前倍率缓存：避免每次都读界面、来回切换
local cur_mult = nil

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
    if mode ~= 1 then
        if not ensure_multiplier(mode) then
            log("倍率切换失败，改用 ×1")
            mode = 1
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
local function buy_until_level(name, variant, target, useMax)
    local done = 0
    local stall = 0
    for i = 1, 40 do
        local rows = shop_rows(variant)
        local r = row_by_name(rows, name)
        if not r or (r.buy or "") == "" then
            log("找不到购买按钮: " .. name)
            break
        end
        local cur = r.value
        if r.maxed or (cur >= 0 and cur >= target) then
            log(string.format("%s 已达标 %d/%d", name, cur, target))
            break
        end
        local need = target - cur
        local mode
        if useMax then
            mode = "MAX"
        else
            mode = need >= 10 and 10 or 1
        end
        local ok, after = buy_once(name, variant, mode)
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
    return done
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
        return 0
    end

    local pool = {}
    for _, x in ipairs(sub.items) do
        if x.enabled then
            pool[#pool + 1] = { name = x.name, weight = (x.percent or 0) }
        end
    end
    if #pool == 0 then return 0 end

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
        end
        if ore_now() == 0 then break end
    end
    return total
end

local function buy_sub(catKey, sub, rows, variant)
    if catKey == "daily" then
        return buy_daily(sub, rows, variant)
    end

    local total = 0
    for _, it in ipairs(sub.items) do
        if it.enabled and row_by_name(rows, it.name) then
            local row = row_by_name(rows, it.name)
            local target = it.max and row.cap or it.target
            if target <= 0 then target = row.cap end
            local cur = row.value
            if row.maxed or (cur >= 0 and cur >= target) then
                log(string.format("已达标 %s（%d/%d）", it.name, cur, target))
            else
                log(string.format("%s %d→%d 开始购买", it.name, cur, target))
                total = total + buy_until_level(it.name, variant, target, it.max)
            end
        elseif it.enabled then
            local names = {}
            for _, rr in ipairs(rows) do names[#names + 1] = rr.name end
            log("没找到商品行: " .. it.name .. " | 实际: " .. table.concat(names, ", "))
        end
        if ore_now() == 0 then break end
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
                                if row and row.cap and row.cap > 0 and not row.maxed then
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

function shop()
    local cfg = cfg_shop()
    log("商店开始，类别数 " .. tostring(#cfg))
    log(string.format("诊断：倍率=%s | 矿=%d", tostring(multiplier()), ore_now()))

    ensure_multiplier(1)
    wait(0.6)

    local bought = 0
    for _, cat in ipairs(cfg) do
        if not cat.disabled and TAB[cat.key] then
            click(TAB[cat.key])
            wait(0.8)
            local variant = VARIANT[cat.key]
            wait_rows(variant, 2.0)
            for si = 1, #cat.subs do
                local sub = cat.subs[si]
                if sub.enabled then
                    click("CategoryButton ScrollView/Content/" .. (si - 1))
                    wait(0.6)
                    local rows = wait_rows(variant, 3.0)
                    log(string.format("%s/%s 行数=%d", cat.key, sub.name, #rows))
                    if #rows > 0 then
                        bought = bought + buy_sub(cat.key, sub, rows, variant)
                    end
                    if ore_now() == 0 then
                        log("矿已用尽，停止购买（不离开商店）")
                        stop_all(string.format("本次购买完成（矿已用尽，%d/%d 轮）", loops_done(), loops_target()))
                        return
                    end
                end
            end
        end
    end

    local left = ore_now()
    if left > 0 then
        log(string.format("余额 %d，尝试投入有等级商品", left))
        bought = bought + spend_rest(cfg)
    end

    log(string.format("商店处理完成：共购买 %d 次，矿剩余 %d（停在商店，不自动离开）", bought, ore_now()))
    stop_all(string.format("商店处理完成（共 %d 次，余额 %d，%d/%d 轮）", bought, ore_now(), loops_done(), loops_target()))
end

-- ============================================================
-- 三、区域校验（只在「迷宫探索」界面被调用）
-- ============================================================

function area()
    local want = area_want()
    if want <= 0 then
        area_ok()
        return
    end

    for attempt = 1, 3 do
        local cur = area_current()
        log("区域检查：当前=" .. tostring(cur) .. " 目标=" .. tostring(want))
        if cur == want then
            area_ok()
            log("区域已匹配")
            return
        end
        select_area(want)
    end

    if area_current() == want then
        area_ok()
        log("区域切换成功")
    else
        log("区域切换失败")
    end
end


















-- ============================================================
-- 四、异常分支：迷宫没打完就结算了（打不过/撤退）→ 提醒用户，但照常购买
-- ============================================================

local SETTLE_BAD = { "失败", "撤退", "中断", "未达成", "未能", "放弃", "败北" }

function on_screen(name)
    if name ~= "迷宫结算" then return end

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
        notice(msg .. "（仍会照常结算购买）")
    else
        log("到达迷宫结算（未见失败关键字）")
    end
end

