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
