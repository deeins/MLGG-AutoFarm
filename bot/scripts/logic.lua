-- ============================================================
-- 入口（bundle 最后一块）：run() 主循环 + 迷宫/战斗副本分流
-- 模块清单见 bot/scripts/build_order.txt；dist/logic.lua 由 sync_scripts.ps1 合成
-- ============================================================

-- ---------- 主循环共用：截图 / 跨界面状态 ----------
local cap_last = ""
local cap_count = 0

local function capture_screen(name)
    if not MAZE.capture then return end
    if MAZE.capture_skip[name] then return end
    if cap_count >= MAZE.capture_max then return end
    if not capture then return end
    cap_count = cap_count + 1
    local tag = tostring(name) .. "_" .. cap_count
    local ok, res = pcall(capture, tag)
    if ok then
        log("[maze] capture " .. tostring(res))
    else
        log("[maze] capture 失败: " .. tostring(res))
    end
end

-- 一次性编队脚本：formation_dump() 只读，输出名字/类型/属性/前後适正
local FORMATION_ONESHOT = false
local formation_once_done = false
local function formation_swap_once()
    if not FORMATION_ONESHOT or formation_once_done then return end
    formation_once_done = true
    tr("测试：点确认 OK")
    click_label("OK")
    wait(1.5)
end

local club_prefetch_done = false

local function click_path_part(part)
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        if p:find(part, 1, true) then
            click(p)
            return true
        end
    end
    return false
end

local function wait_path_part(part, seconds)
    local n = math.floor((seconds or 3.0) / 0.5)
    for _ = 1, n do
        if ui_has_path(part) then return true end
        wait(0.5)
    end
    return ui_has_path(part)
end

local function is_in_maze()
    -- 迷宫主页（MazeTop）是安全页：有底部导航，可以直接点「社团 / 关卡」，
    -- 不算“迷宫流程中”。之前只看 GameUi/Maze 就判 true，把主页也算成迷宫内，
    -- 导致社团预取只等 1 秒就误判“在迷宫中打不开社团”。
    if ui_has_path("MazeTop") then return false end
    -- 路线/准备/战斗/选遗物/迷宫商店才算迷宫内。
    if ui_has_path("GameUi/Maze") then return true end
    local s = screen and screen() or ""
    local names = {
        "关卡准备", "路线选择", "战斗中",
        "选遗物", "迷宫内商店", "调装商店", "外援",
    }
    for _, n in ipairs(names) do
        if s == n then return true end
    end
    return false
end

local function club_back_to_maze()
    if is_in_maze() then
        tr("社团返回：已在迷宫，跳过等待")
        return
    end
    tr("社团返回：member=%s club=%s",
        tostring(ui_has_path("GameUi/CircleMemberList")),
        tostring(ui_has_path("GameUi/Circle/Container")))
    -- 从成员列表先回社团首页；成员列表可能没有底部导航，优先顶栏返回。
    for _ = 1, 4 do
        if not ui_has_path("GameUi/CircleMemberList") then break end
        tr("社团返回：成员列表 → 社团首页")
        if click_path_part("HeaderUi/LeftTop/Title/BackButton") then
            wait(1.0)
        elseif click_path_part("FooterFrame/HomeButtonContainer/HomeButton") then
            wait(1.0)
        else
            break
        end
    end

    -- 社团首页回主页（底部首页，兜底右上角首页按钮）
    for _ = 1, 3 do
        if not ui_has_path("GameUi/Circle/Container") then break end
        tr("社团返回：社团首页 → 主页")
        if click_path_part("FooterFrame/HomeButtonContainer/HomeButton") then
            wait(1.0)
        elseif click_path_part("HeaderUi/RightTop/Layout/Menu/HomeButtonConatiner/Scale Button Variant Home") then
            wait(1.0)
        elseif click_path_part("HeaderUi/LeftTop/Title/BackButton") then
            wait(1.0)
        else
            break
        end
    end

    if click_path_part("FooterFrame/QuestButtonContainer/QuestButton") then
        tr("社团返回：主页 → 关卡")
        wait(1.2)
    end
    if click_path_part("QuestTop/Container/Maze/Maze") then
        tr("社团返回：关卡 → 迷宫")
        wait(1.5)
    end
end

-- 开始迷宫前：进社团首页 → 成员列表 → 调社团预评分快照。
-- 没解锁/没加入都只是跳过，不阻塞迷宫。
function club_preflight(force)
    if force then club_prefetch_done = false end
    if club_prefetch_done or not MAZE.club_prefetch then return end
    -- C# 侧的持久化标记：本次“开始”已经取过，跨 Lua 热重载保留，不再重复。
    -- （Lua 的 S 表在重载后会重置，单靠 S.club_attempted 挡不住重载。）
    if club_prefetched and club_prefetched() then
        tr("社团预取：本次运行已取过，跳过")
        return
    end
    if S.club_unavailable then
        if mark_club_prefetched then mark_club_prefetched() end
        return
    end
    if dungeon and dungeon() ~= "maze" then return end
    -- 脚本热重载时可能正在战斗中/路线/关卡准备/商店：不要硬闯社团
    -- （会点左上返回，把当前流程点乱），等回到「迷宫主页」再预取。
    if is_in_maze() and not ui_has_path("MazeTop") then
        tr("社团预取：当前在迷宫流程中，等回迷宫主页再预取")
        return
    end
    club_prefetch_done = true
    -- 本次会话已经真正尝试过：maze_tick 不再因为 S.club_chars 为空而反复重取。
    S.club_attempted = true

    -- 判断「预取会不会离开迷宫主页」：只有真的离开过，区域才可能被重置；
    -- 在迷宫里打不开社团（未解锁）时不要无谓地 area_invalidate()，
    -- 否则每次预取失败都会让区域重新校验一遍（用户实测卡主页很久的主因）。
    local at_maze_top = ui_has_path("MazeTop")
    local left_top = ui_has_path("GameUi/Circle")
    block_rules(true)
    tr("社团预取：开始")
    local ok, err = pcall(function()
        local in_maze = is_in_maze()
        -- 迷宫主页底部有社团入口，按“安全页”处理：多试几次、多等一会；
        -- 旧逻辑把 MazeTop 当“迷宫内”，只等 1 秒就放弃，社团界面加载稍慢就会误报。
        local from_safe = (not in_maze) or at_maze_top
        local in_circle = ui_has_path("GameUi/Circle")
        if not in_circle then
            for attempt = 1, (from_safe and 3 or 1) do
                if ui_has_path("GameUi/Circle") then break end
                -- 安全页直接点底部社团；迷宫内先回 MazeTop 再点。
                local opened = click_path_part("FooterFrame/CircleButton")
                if opened then left_top = true end
                if not opened then
                    if click_path_part("HeaderUi/LeftTop/Title/BackButton") then
                        left_top = true
                        wait(1.2)
                    end
                    opened = click_path_part("FooterFrame/CircleButton")
                    if opened then left_top = true end
                end
                if not opened then
                    if click_path_part("FooterFrame/HomeButtonContainer/HomeButton") then
                        left_top = true
                        wait(1.2)
                    end
                    opened = click_path_part("FooterFrame/CircleButton")
                    if opened then left_top = true end
                end
                wait_path_part("GameUi/Circle", from_safe and 2.0 or 1.0)
            end
        end

        if in_maze and not at_maze_top and not ui_has_path("GameUi/Circle") then
            S.club_unavailable = true
            tr("社团预取：在迷宫中未打开社团，跳过等待")
            return
        end

        -- 从迷宫/准备页进社团时，Circle 可能先出现推荐页/空壳，
        -- 已加入的 CircleContainer 会晚一点加载；这里再给它 2 秒。
        if not ui_has_path("GameUi/Circle/Container/CircleContainer") then
            wait_path_part("GameUi/Circle/Container/CircleContainer", 2.0)
        end
        tr("社团预取：界面 joined=%s notjoined=%s member=%s",
            tostring(ui_has_path("GameUi/Circle/Container/CircleContainer")),
            tostring(ui_has_path("GameUi/Circle/Container/CIrcleTopContainer")),
            tostring(ui_has_path("GameUi/CircleMemberList")))

        if ui_has_path("GameUi/CircleMemberList") then
            ensure_club_chars()
        elseif ui_has_path("GameUi/Circle/Container/CircleContainer") then
            -- 社团首页是异步加载的：先等「成员列表」按钮出现，再延迟一下点击；
            -- 点完最多重试 3 次，每次等 3 秒；失败就明确超时。
            if wait_path_part("Scale Button Variant MemberList", 3.0) then
                local member_ok = false
                for attempt = 1, 3 do
                    if ui_has_path("GameUi/CircleMemberList") then
                        member_ok = true
                        break
                    end
                    wait(1.0)  -- 给 Canvas/按钮入场动画留时间
                    if click_path_part("Scale Button Variant MemberList") then
                        tr("社团预取：点成员列表（第 %d 次）", attempt)
                        if wait_path_part("GameUi/CircleMemberList", 3.0) then
                            member_ok = true
                            break
                        end
                    end
                    wait(0.8)
                end
                if member_ok then
                    ensure_club_chars()
                else
                    tr("社团预取：成员列表超时，3 次未进入")
                end
            else
                tr("社团预取：等不到成员列表按钮")
            end
        elseif ui_has_path("GameUi/Circle/Container/CIrcleTopContainer") then
            S.club_unavailable = true
            tr("社团预取：未加入社团，跳过")
        else
            S.club_unavailable = true
            tr("社团预取：未进入社团界面（可能未解锁），跳过")
        end
    end)
    if not ok then log("社团预取出错：" .. tostring(err)) end
    -- 点过导航且已经离开迷宫主页才需要“返回”；
    -- 还停在主页（社团没打开）就别多打一行、也别绕道 Quest。
    if left_top and not ui_has_path("MazeTop") then club_back_to_maze() end
    -- 只有真的离开过迷宫主页、或本来就在主页（区域校验被让行过），才需要重新校验；
    -- 在迷宫里没打开社团就跳过时不要清掉已校验的区域。
    if (left_top or at_maze_top) and area_invalidate then
        area_invalidate()
        tr("社团预取：返回 MazeTop，重新校验区域")
    else
        tr("社团预取：未离开迷宫主页，保留区域校验")
    end
    wait(1.0)
    block_rules(false)
    if mark_club_prefetched then mark_club_prefetched() end
    tr("社团预取：结束")
end

-- 区域校验前是否要先做社团预取：
-- 预取会离开 MazeTop 再回来，可能重置区域；先预取再切区域能少切一次。
-- 已经拿到快照 / 确认社团不可用 / 本轮已经试过 都返回 false。
function club_prefetch_needed()
    if not MAZE.club_prefetch then return false end
    if club_prefetched and club_prefetched() then return false end
    if S.club_unavailable then return false end
    if S.club_chars and next(S.club_chars) then return false end
    if club_prefetch_done then return false end
    return true
end

function run()
    log(string.format("[maze] run() 启动（maze/battle 分流）skip_on=%s skip_boss=%s",
        tostring(MAZE.skip_on), tostring(MAZE.skip_boss)))
    if block_rules then block_rules(false) end
    if not text_items or not buttons or not capture then
        log("[maze] 引擎缺少 text_items/buttons/capture（插件 DLL 太旧），决策层停用；更新 DLL 并重启游戏后生效")
        return
    end
    club_preflight()
    local errs = 0
    while true do
        local ok, err = pcall(function()
            local s = screen()
            formation_swap_once()

            -- 界面切换：截图 + 重置跨界面状态（两个副本共用）
            if s ~= cap_last then
                cap_last = s
                log("[maze] 界面 -> " .. tostring(s))
                capture_screen(tostring(s))
                if handling and s ~= handling then release(s) end
                if helper_stage == "hold" and not helper_decision_present() and s ~= "外援" then helper_stage = nil end
                if s == "选遗物" then relic_used = {} end

                scout_last_screen = s
                scout_logged = false
                settle_logged = false
                battle_started = false
                battle_ended = false
                battle_skip_done = false
                skip_clicks = 0
                battle_screen_since = (s == "战斗中") and (clock and clock() or 0) or nil
                battle_thresh = 1.0
                battle_turn = 0
                if s == "路线选择" then route_since = nil; route_try = 0; route_obs_sig = "" end
            end

            -- 网络错误弹窗优先：它可能盖在任何界面之上（战斗中/路线选择/商店），
            -- 必须先点「确认」，不能让下面的界面逻辑继续点弹窗底层的按钮。
            if is_network_error() then
                net_last_seen = clock and clock() or 0
                if handling then release(s) end
                recover_network_error()
            else
                -- 弹窗彻底消失 3 秒后才重置重试次数，避免它闪一下就重新从 5 秒开始
                local now_net = clock and clock() or 0
                if now_net - net_last_seen > 3 then net_retry = 0 end

                local d = (dungeon and dungeon()) or "maze"
                if d == "battle" then
                    battle_tick(s)
                else
                    maze_tick(s)
                end
            end
        end)

        if not ok then
            errs = errs + 1
            logf("决策循环出错（第 %d 次）: %s", errs, tostring(err))
            -- 出错时务必把控制权还给 rules.txt，别把跑图卡死
            if handling then handling = nil end
            block_rules(false)
            if errs >= 8 then
                log("[maze] 出错太多次，决策循环退出（rules.txt 继续跑）")
                return
            end
        end

        wait(0.35)
    end
end
