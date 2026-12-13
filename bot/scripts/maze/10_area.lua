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
