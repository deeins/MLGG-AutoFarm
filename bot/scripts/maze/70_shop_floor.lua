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
