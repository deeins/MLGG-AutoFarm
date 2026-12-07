import io, re, sys, os

# 合并后的运行脚本（与本脚本同仓库：bot\scripts\..\dist\logic.lua）
here = os.path.dirname(os.path.abspath(__file__))
path = os.path.normpath(os.path.join(here, '..', 'dist', 'logic.lua'))
src = io.open(path, encoding='utf-8').read()

start_marker = 'local function buy_repeat'
end_marker = '-- ============================================================\n-- 三、区域校验'

i = src.index(start_marker)
j = src.index(end_marker)

new_block = r'''-- 购买一次并验证：矿必须减少才算成功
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
local function buy_until_level(name, variant, target)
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
        local mode = need >= 10 and 10 or 1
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
                total = total + buy_until_level(it.name, variant, target)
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
                                    total = total + buy_until_level(it.name, variant, row.cap)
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

'''

out = src[:i] + new_block + src[j:]
io.open(path, 'w', encoding='utf-8', newline='\n').write(out)
print('rewritten', len(src), '->', len(out))
