-- ============================================================
-- 调装商店离线回归：用模拟 UI 驱动 shop()，验证「余额没花完离开」的处理。
-- 拼接方式：stub.lua + bot/dist/logic.lua + shop_driver.lua
-- 运行：powershell -NoProfile -ExecutionPolicy Bypass -File research\mazesim\run_shop.ps1
--
-- 覆盖：
--   1) 全部满级、余额不够再买 → 点「完成」→ 弹窗 → 点「结束」→ 离开
--   2) 有读不到等级的商品 → 余额花不掉 → 弹窗同样点「结束」离开（旧版会卡死）
--   3) 其它分类还有可升级商品 → 离开前先花光余额 → 不弹窗直接离开
--   4) 脚本重载后残留确认弹窗 → 先点「取消」回商店继续买
--   5) 没有配置目标但有余额 → 走 finish_shop，同样能确认离开
--   6) 确认键点不动 → 写停止原因，不静默卡死
--   7) 第二次进店（页已缓存）仍能判定目标完成并停止
--   8) 进店时的「每日兑换奖励量已更新」通知（只有 OK）→ 点掉后继续买，不结束
--   9) 不设上限模式：到 loops 上限但目标未完成也继续
--  10) 不设上限模式：目标全部完成才停止
--  11) 英文客户端行名 Artifact Crystal - HP 能匹配中文 canonical 配置
--  12) 固定次数模式：商店有未满/买不到的商品时仍按 loops 上限停止
-- ============================================================

local TV = "Root Lifetime Scope/Layout Manager/Foreground Canvas/SafeArea/GameUi/Maze/TuneUpStore/Container/ViewContainer/"
local MODAL = "Root Lifetime Scope/Layout Manager/Overlay Canvas/SafeArea/GameUi/TextModalWindow/TextModalFrame Variant/Frame/UnderCenter/Buttons/"
local OK_BTN = MODAL .. "Ok Button Variant"
local CANCEL_BTN = MODAL .. "Cancel Button Variant"

local fails, passes = 0, 0
local function check(name, cond, extra)
    if cond then
        passes = passes + 1
        print("[PASS] " .. name)
    else
        fails = fails + 1
        print("[FAIL] " .. name .. (extra ~= nil and ("  <" .. tostring(extra) .. ">") or ""))
    end
end

-- ---------- 模拟状态 ----------
FAKE.area = nil             -- 关掉 stub 的区域弹窗模拟
FAKE.screen = "调装商店"
FAKE.ore = 0
FAKE.cost = 10
FAKE.mult = "×1"
FAKE.modal = false
FAKE.modal_ok_label = "结束"
FAKE.block_ok = false        -- 模拟确认键点不动（验证不会静默卡死）
FAKE.modal_has_cancel = true -- false = 只有 OK 的通知弹窗
FAKE.modal_ok_leaves = true  -- false = 点 OK 只关通知，不离开商店
FAKE.pages = {}
FAKE.cur = "artifact:1"
FAKE.leave_clicks = 0
FAKE.stop = nil
FAKE.items = {}
FAKE.clicks = {}
FAKE.area_tier = 100

local CFG = nil
function cfg_shop() return CFG end

-- 用区域号切换 area_tier，让 shop() 清空 SHOP_CACHE（一个进程里跑多个场景）
function area_current() return FAKE.area_tier end
function area_want() return FAKE.area_tier end

local base_text = text
function text(sub)
    if sub:find("MagnificationText", 1, true) then return FAKE.mult end
    if sub:find("OreAmount", 1, true) then return tostring(FAKE.ore) end
    return base_text(sub)
end
function multiplier() return FAKE.mult end
function switch_multiplier()
    if FAKE.mult == "×1" then FAKE.mult = "×10"
    elseif FAKE.mult == "×10" then FAKE.mult = "MAX"
    else FAKE.mult = "×1" end
end
function param(k)
    if k == "loops_mode" then return FAKE.loops_mode or "目标完成" end
    return ""
end
function stop_all(m) FAKE.stop = m; print("[STOP] " .. tostring(m)) end

-- ---------- 页面 / 商品 ----------
local function buy_path(p, i)
    return TV .. "Container/ScrollView Variant " .. p.variant .. "/Content/" .. (i - 1)
        .. "/Container/UpgradeButtonContainer/Button Variant Purchase"
end

-- 每次调用都重新生成行数据，模拟引擎每帧重新扫界面
function shop_rows(_variant)
    local p = FAKE.pages[FAKE.cur]
    local out = {}
    if not p then return out end
    for i, r in ipairs(p.rows) do
        local maxed = r.level >= r.cap
        local value = maxed and r.cap or r.level
        if r.unreadable then maxed = false; value = -1 end   -- 等级文本读不到
        out[i] = {
            index = i - 1,
            name = r.name,
            detail = "Lv" .. r.level .. "/" .. r.cap,
            level = r.level,
            cap = r.cap,
            maxed = maxed,
            value = value,
            buy = buy_path(p, i),
            can_buy = not maxed,
            held = -1,
            cost = FAKE.cost,
            progress = r.level / r.cap,
        }
    end
    return out
end

local function make_purchase(p, r)
    local remain = r.cap - r.level
    local can = math.floor(FAKE.ore / FAKE.cost)
    local n
    if FAKE.mult == "MAX" then n = math.min(remain, can)
    elseif FAKE.mult == "×10" then n = math.min(10, remain, can)
    else n = math.min(1, remain, can) end
    if n <= 0 then return end
    FAKE.ore = FAKE.ore - n * FAKE.cost
    r.level = r.level + n
end

local function rebuild_items()
    local items = {}
    items[#items + 1] = { label = "圣遗物", path = TV .. "Container/CategoryNavigation/CategoryBar/Tab Variant Artifact", enabled = true }
    items[#items + 1] = { label = "类型装备", path = TV .. "Container/CategoryNavigation/CategoryBar/Tab Variant Equipement", enabled = true }
    items[#items + 1] = { label = "采掘", path = TV .. "Container/CategoryNavigation/CategoryBar/Tab Variant Activity", enabled = true }

    local cur = FAKE.pages[FAKE.cur]
    if cur then
        for j = 1, #(cur.subs or {}) do
            items[#items + 1] = { label = "子类" .. j, path = TV .. "Container/CategoryButton ScrollView/Content/" .. (j - 1), enabled = true }
        end
        for i, r in ipairs(cur.rows) do
            if r.level < r.cap then
                items[#items + 1] = { label = "强化", path = buy_path(cur, i), enabled = true }
            end
        end
    end
    items[#items + 1] = { label = "完成", path = TV .. "ButtonContainer/Button Variant Leave", enabled = true }

    if FAKE.modal then
        items[#items + 1] = { label = FAKE.modal_ok_label, path = OK_BTN, enabled = true }
        if FAKE.modal_has_cancel then
            items[#items + 1] = { label = "取消", path = CANCEL_BTN, enabled = true }
        end
    end
    FAKE.items = items
end

FAKE.on_click = function(path)
    if path == OK_BTN then
        if FAKE.block_ok then return end
        if FAKE.modal_ok_leaves then
            -- 确认离开
            FAKE.modal = false
            FAKE.screen = "路线选择"
        else
            -- 通知弹窗：只关窗，商店还在
            FAKE.modal = false
        end
    elseif path == CANCEL_BTN then
        -- 取消：留在商店
        FAKE.modal = false
    elseif path:find("Tab Variant Artifact", 1, true) then
        FAKE.cur = "artifact:1"
    elseif path:find("Tab Variant Equipement", 1, true) then
        FAKE.cur = "equipment:1"
    elseif path:find("Tab Variant Activity", 1, true) then
        FAKE.cur = "mining:1"
    elseif path:find("CategoryButton ScrollView/Content/", 1, true) then
        local n = tonumber(path:match("/Content/(%d+)$"))
        local cat = FAKE.cur:match("^(%a+):")
        if n and cat then FAKE.cur = cat .. ":" .. (n + 1) end
    elseif path:find("Button Variant Purchase", 1, true) then
        local p = FAKE.pages[FAKE.cur]
        if p then
            for i, r in ipairs(p.rows) do
                if buy_path(p, i) == path then make_purchase(p, r) end
            end
        end
    end
    rebuild_items()
end

function leave_shop()
    FAKE.leave_clicks = (FAKE.leave_clicks or 0) + 1
    if FAKE.ore > 0 then
        -- 有余额：游戏弹「还有货币没花完」确认窗（OK + 取消）
        FAKE.modal = true
        FAKE.modal_has_cancel = true
        FAKE.modal_ok_leaves = true
    else
        FAKE.screen = "路线选择"
    end
    rebuild_items()
    return true
end

-- ---------- 驱动 ----------
local function run_case(label, cfg, setup)
    CFG = cfg
    -- 模拟 C#：离开商店后 shop 协程会被 ShopLeave() 清掉
    if setup.tier then FAKE.area_tier = setup.tier else FAKE.area_tier = FAKE.area_tier + 10 end
    FAKE.screen = "调装商店"
    FAKE.ore = setup.ore or 0
    FAKE.cost = setup.cost or 10
    FAKE.mult = "×1"
    FAKE.modal = setup.modal or false
    FAKE.modal_ok_label = setup.ok_label or "结束"
    FAKE.block_ok = setup.block_ok or false
    FAKE.modal_has_cancel = setup.modal_has_cancel == nil and true or setup.modal_has_cancel
    FAKE.modal_ok_leaves = setup.modal_ok_leaves == nil and true or setup.modal_ok_leaves
    FAKE.pages = setup.pages or {}
    FAKE.cur = setup.cur or "artifact:1"
    FAKE.leave_clicks = 0
    FAKE.stop = nil
    FAKE.clicks = {}
    FAKE.loops_done = setup.loops_done or 0
    FAKE.loops_target = setup.loops_target or 0
    FAKE.loops_mode = setup.loops_mode or "目标完成"
    rebuild_items()

    print("===== " .. label .. " =====")
    local co = coroutine.create(shop)
    for _ = 1, 6000 do
        local ok, err = coroutine.resume(co)
        if not ok then
            check(label .. " 无运行时错误", false, err)
            return
        end
        -- 商店一消失，C# 就会 ShopLeave() 清掉这个协程，不会再 resume：
        -- 无论有没有写停止原因，这里都直接停手，模拟真实时序。
        if FAKE.screen ~= "调装商店" and coroutine.status(co) ~= "dead" then return end
        if coroutine.status(co) == "dead" then return end
    end
    check(label .. " 协程正常结束", false, "6000 次 resume 仍未结束")
end

local function item(name, enabled, max)
    return { name = name, enabled = enabled, max = max and true or false, target = 0, percent = 100 }
end
local function sub(name, enabled, items)
    return { name = name, enabled = enabled, items = items }
end
local function cat(key, subs)
    return { key = key, disabled = false, subs = subs }
end

local function clicks_contain(part)
    for _, c in ipairs(FAKE.clicks) do
        if c:find(part, 1, true) then return true end
    end
    return false
end
local function click_count(part)
    local n = 0
    for _, c in ipairs(FAKE.clicks) do
        if c:find(part, 1, true) then n = n + 1 end
    end
    return n
end

-- ---------- 场景 1：全满 + 余额不够再买 ----------
do
    local pages = {
        ["artifact:1"] = { variant = "Artifact", subs = { true }, rows = {
            { name = "圣遗物【HP】", level = 150, cap = 150 },
            { name = "圣遗物【防御力】", level = 150, cap = 150 },
        } },
    }
    local cfg = {
        cat("artifact", { sub("物理型", true, { item("圣遗物【HP】", true, true) }) }),
        cat("equipment", {}),
        cat("mining", {}),
    }
    run_case("S1 全满+余额46", cfg, { pages = pages, ore = 46, cost = 400 })
    check("S1 已离开商店", FAKE.screen == "路线选择", FAKE.screen)
    check("S1 点过「完成」", (FAKE.leave_clicks or 0) >= 1, FAKE.leave_clicks)
    check("S1 弹窗已点「结束」", FAKE.modal == false)
    check("S1 停止原因含「目标全部完成」", FAKE.stop and FAKE.stop:find("目标全部完成", 1, true) ~= nil, FAKE.stop)
end

-- ---------- 场景 2：等级读不到 → 余额花不掉 → 旧版会卡死 ----------
do
    local pages = {
        ["artifact:1"] = { variant = "Artifact", subs = { true }, rows = {
            { name = "圣遗物【HP】", level = 150, cap = 150 },
            { name = "圣遗物【攻击力】", level = 0, cap = 150, unreadable = true },
        } },
    }
    local cfg = {
        cat("artifact", { sub("物理型", true, { item("圣遗物【攻击力】", true, true) }) }),
        cat("equipment", {}),
        cat("mining", {}),
    }
    run_case("S2 读不到等级+余额46", cfg, { pages = pages, ore = 46, cost = 400, ok_label = "暂时离开" })
    check("S2 旧版卡死路径已离开", FAKE.screen == "路线选择", FAKE.screen)
    check("S2 确认弹窗已处理", FAKE.modal == false)
    check("S2 点过「暂时离开」确认键", clicks_contain("Ok Button Variant"))
end

-- ---------- 场景 3：其它分类还有可升级商品 → 先花光再走 ----------
do
    local pages = {
        ["artifact:1"] = { variant = "Artifact", subs = { true }, rows = {
            { name = "圣遗物【HP】", level = 150, cap = 150 },
        } },
        ["equipment:1"] = { variant = "TypeEquipment", subs = { true }, rows = {
            { name = "物理型装备：喷气发动机", level = 100, cap = 150 },
        } },
    }
    local cfg = {
        cat("artifact", { sub("物理型", true, { item("圣遗物【HP】", true, true) }) }),
        -- 配置里没勾这个商品，但余额充足时也要灌进去
        cat("equipment", { sub("物理型", true, { item("物理型装备：喷气发动机", false, true) }) }),
        cat("mining", {}),
    }
    run_case("S3 别处还能升", cfg, { pages = pages, ore = 50, cost = 10 })
    check("S3 余额花光", FAKE.ore == 0, FAKE.ore)
    -- 50 矿 / 单价 10 = 只能再升 5 级，重点是把余额全花在未满商品上
    check("S3 未满商品吃掉了剩余余额", FAKE.pages["equipment:1"].rows[1].level == 105,
        FAKE.pages["equipment:1"].rows[1].level)
    check("S3 无余额直接离开（不弹窗）", FAKE.screen == "路线选择" and FAKE.modal == false, FAKE.screen)
end

-- ---------- 场景 4：脚本重载后残留确认弹窗 ----------
do
    local pages = {
        ["artifact:1"] = { variant = "Artifact", subs = { true }, rows = {
            { name = "圣遗物【HP】", level = 150, cap = 150 },
        } },
    }
    local cfg = {
        cat("artifact", { sub("物理型", true, { item("圣遗物【HP】", true, true) }) }),
        cat("equipment", {}),
        cat("mining", {}),
    }
    run_case("S4 残留弹窗", cfg, { pages = pages, ore = 46, cost = 400, modal = true })
    check("S4 残留弹窗先点「取消」", click_count("Cancel Button Variant") >= 1,
        table.concat(FAKE.clicks, " | "))
    check("S4 之后正常离开", FAKE.screen == "路线选择", FAKE.screen)
    check("S4 最终弹窗处理完", FAKE.modal == false)
end

-- ---------- 场景 5：没有配置目标但有余额 ----------
do
    local pages = {
        ["artifact:1"] = { variant = "Artifact", subs = { true }, rows = {
            { name = "圣遗物【HP】", level = 150, cap = 150 },
        } },
    }
    local cfg = {
        cat("artifact", { sub("物理型", true, {}) }),
        cat("equipment", {}),
        cat("mining", {}),
    }
    run_case("S5 无目标+余额", cfg, { pages = pages, ore = 46, cost = 400 })
    check("S5 无目标也能确认离开", FAKE.screen == "路线选择", FAKE.screen)
    check("S5 弹窗已点掉", FAKE.modal == false)
end

-- ---------- 场景 6：确认键点不动 → 明确停止而不是静默卡死 ----------
do
    local pages = {
        ["artifact:1"] = { variant = "Artifact", subs = { true }, rows = {
            { name = "圣遗物【HP】", level = 150, cap = 150 },
        } },
    }
    local cfg = {
        cat("artifact", { sub("物理型", true, { item("圣遗物【HP】", true, true) }) }),
        cat("equipment", {}),
        cat("mining", {}),
    }
    run_case("S6 确认键点不动", cfg, { pages = pages, ore = 46, cost = 400, block_ok = true })
    check("S6 没有静默卡死（写了停止/提醒）",
        FAKE.stop ~= nil and FAKE.stop:find("目标全部完成", 1, true) ~= nil, FAKE.stop)
    check("S6 仍停在弹窗上（由用户手动确认）", FAKE.modal == true)
end

-- ---------- 场景 7：第二次进店（页已缓存）仍能判定目标完成并停止 ----------
do
    local pages = {
        ["artifact:1"] = { variant = "Artifact", subs = { true }, rows = {
            { name = "圣遗物【HP】", level = 150, cap = 150 },
        } },
        ["artifact:2"] = { variant = "Artifact", subs = { true }, rows = {
            { name = "圣遗物【防御力】", level = 149, cap = 150 },
        } },
    }
    local cfg = {
        cat("artifact", {
            sub("物理型", true, { item("圣遗物【HP】", true, true) }),
            sub("EN型", true, { item("圣遗物【防御力】", true, true) }),
        }),
        cat("equipment", {}),
        cat("mining", {}),
    }
    -- 第一次：矿 0，只处理第一页 → 第一页被缓存；目标未完成 → 继续下一轮
    run_case("S7 第一次进店（矿0）", cfg, {
        pages = pages, ore = 0, cost = 10, tier = 200, loops_target = 50,
    })
    check("S7 第一次未停止（继续下一轮）", FAKE.stop == nil, FAKE.stop)

    -- 第二次：同一区域层级，第一页命中缓存被跳过；不应因此误判未完成
    run_case("S7 第二次进店（缓存页）", cfg, {
        pages = pages, ore = 10, cost = 10, tier = 200, loops_target = 50,
    })
    check("S7 缓存页仍算达标并停止",
        FAKE.stop ~= nil and FAKE.stop:find("目标全部完成", 1, true) ~= nil, FAKE.stop)
    check("S7 第二页补满", pages["artifact:2"].rows[1].level == 150,
        pages["artifact:2"].rows[1].level)
end

-- ---------- 场景 8：进店通知弹窗（只有 OK）不能当成离开确认 ----------
do
    local pages = {
        ["artifact:1"] = { variant = "Artifact", subs = { true }, rows = {
            { name = "圣遗物【HP】", level = 150, cap = 150 },
        } },
    }
    local cfg = {
        cat("artifact", { sub("物理型", true, { item("圣遗物【HP】", true, true) }) }),
        cat("equipment", {}),
        cat("mining", {}),
    }
    run_case("S8 进店通知弹窗", cfg, {
        pages = pages, ore = 46, cost = 400,
        modal = true, modal_has_cancel = false, modal_ok_leaves = false, ok_label = "OK",
    })
    check("S8 通知弹窗点掉后继续买/离开", FAKE.screen == "路线选择", FAKE.screen)
    check("S8 目标完成仍会停止", FAKE.stop ~= nil and FAKE.stop:find("目标全部完成", 1, true) ~= nil, FAKE.stop)
    check("S8 点了「完成」（没有在进店时直接返回）", (FAKE.leave_clicks or 0) >= 1, FAKE.leave_clicks)
end

-- ---------- 场景 9：不设上限模式：达到 loops 上限但目标未完成也不停 ----------
do
    local pages = {
        ["artifact:1"] = { variant = "Artifact", subs = { true }, rows = {
            { name = "圣遗物【HP】", level = 140, cap = 150 },
        } },
    }
    local cfg = {
        cat("artifact", { sub("物理型", true, { item("圣遗物【HP】", true, true) }) }),
        cat("equipment", {}),
        cat("mining", {}),
    }
    run_case("S9 不设上限+到上限未完成", cfg, {
        pages = pages, ore = 0, cost = 10, tier = 300,
        loops_done = 50, loops_target = 50,
        loops_mode = "目标完成（不设上限）",
    })
    check("S9 到上限也不停止", FAKE.stop == nil, FAKE.stop)
    check("S9 已离开商店继续下一轮", FAKE.screen == "路线选择", FAKE.screen)
end

-- ---------- 场景 10：不设上限模式：目标全部完成仍然停止 ----------
do
    local pages = {
        ["artifact:1"] = { variant = "Artifact", subs = { true }, rows = {
            { name = "圣遗物【HP】", level = 150, cap = 150 },
        } },
    }
    local cfg = {
        cat("artifact", { sub("物理型", true, { item("圣遗物【HP】", true, true) }) }),
        cat("equipment", {}),
        cat("mining", {}),
    }
    run_case("S10 不设上限+目标完成", cfg, {
        pages = pages, ore = 10, cost = 10, tier = 310,
        loops_done = 50, loops_target = 50,
        loops_mode = "目标完成（不设上限）",
    })
    check("S10 目标完成才停止",
        FAKE.stop ~= nil and FAKE.stop:find("目标全部完成", 1, true) ~= nil, FAKE.stop)
end

-- ---------- 场景 11：英文客户端行名 → 中文 canonical 仍能买到 ----------
do
    local pages = {
        ["artifact:1"] = { variant = "Artifact", subs = { true }, rows = {
            { name = "Artifact Crystal - HP", level = 19, cap = 20 },
        } },
    }
    local cfg = {
        cat("artifact", { sub("物理型", true, { item("圣遗物结晶【HP】", true, true) }) }),
        cat("equipment", {}),
        cat("mining", {}),
    }
    run_case("S11 英文名匹配", cfg, { pages = pages, ore = 10, cost = 10, tier = 320 })
    check("S11 英文行名能匹配中文配置",
        pages["artifact:1"].rows[1].level == 20, pages["artifact:1"].rows[1].level)
end

-- ---------- 场景 12：固定次数模式，商店有未满/买不到的商品也必须按轮次停止 ----------
do
    local pages = {
        ["artifact:1"] = { variant = "Artifact", subs = { true }, rows = {
            { name = "圣遗物【HP】", level = 10, cap = 20 },
        } },
    }
    local cfg = {
        -- 配置找的是防御力，商店里只有 HP → 无法买满，SHOP_UNRESOLVED 会一直为 true
        cat("artifact", { sub("物理型", true, { item("圣遗物【防御力】", true, true) }) }),
        cat("equipment", {}),
        cat("mining", {}),
    }
    run_case("S12 固定次数+未到次数", cfg, {
        pages = pages, ore = 10, cost = 10, tier = 330,
        loops_done = 1, loops_target = 2, loops_mode = "固定次数",
    })
    check("S12 未到次数继续", FAKE.stop == nil, FAKE.stop)

    run_case("S12 固定次数+到次数", cfg, {
        pages = pages, ore = 10, cost = 10, tier = 331,
        loops_done = 2, loops_target = 2, loops_mode = "固定次数",
    })
    check("S12 商店未完成也按固定次数停止",
        FAKE.stop ~= nil and FAKE.stop:find("已完成 2/2", 1, true) ~= nil, FAKE.stop)
end

print(string.format("===== 商店回归结果：%d 通过 / %d 失败 =====", passes, fails))
if fails > 0 then error("shop regression failed") end
