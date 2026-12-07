-- ---------- 战斗副本主循环（battle_tick）----------
-- 战斗副本的固定流程（开始关卡/出击准备/出击/下一步/失败暂停）全部在 rules.txt；
-- Lua 只负责「跳过战斗」和掉线恢复。没有迷宫的区域/商店/路线/遗物/外援逻辑。
local sim_empty_at = nil
local last_story_skip_state = nil
local last_story_skip_probe = -999

function battle_tick(s)
    -- 剧情 SkipButton 点击后不消失，只换图标；把 sprite 状态写入日志，
    -- 后续用它判断 skip 是 on 还是 off，避免重复点击。
    -- 选项出现/选完后重新允许一次 skip：菜单可能被关掉，
    -- 原来的 skip 状态不会变化，必须清掉缓存才会补点一次。
    if ui_has_path("Choce/Container/ChoiceElement") then
        last_story_skip_state = nil
    end

    if story_skip_state and ui_has_path("Scenario/UI/RightTop/Menu/MenuButtons/Container/SkipButton") then
        local now = clock and clock() or 0
        if now - last_story_skip_probe >= 1.0 then
            last_story_skip_probe = now
            local st = tostring(story_skip_state())
            if st ~= last_story_skip_state then
                last_story_skip_state = st
                log("[maze] story_skip_state\n" .. st)
                -- SkipButton 是开关：蓝色(off) 才点；粉色(on) 不再点。
                -- 选项界面出现时也不点，交给 story_close_menu_for_choice。
                if st:find("auto=True", 1, true)
                    and not ui_has_path("Choce/Container/ChoiceElement") then
                    local r = tonumber(st:match("SkipButton/Image.-color=RGBA%(([%d%.]+)"))
                    if r and r < 0.5 then
                        log("[maze] story_skip_state 蓝色 off -> 点击 SkipButton")
                        click("Root Lifetime Scope/Layout Manager/Foreground Canvas/SafeArea/GameUi/Scenario/UI/RightTop/Menu/MenuButtons/Container/SkipButton")
                        wait(0.4)
                    end
                end
            end
        end
    else
        last_story_skip_state = nil
    end

    -- 模拟战斗：今日次数用完时按钮仍显示可点，但游戏只会弹 toast。
    -- 先读「今日还剩 N 次」并检查按钮 enabled；0 或按钮不可点就暂停，
    -- 避免反复点「出击准备」白等。
    if s == "模拟战斗准备" then
        local remain = sim_remain()
        local prep = nil
        for _, b in ipairs(buttons and buttons() or {}) do
            if (b.path or ""):find("Preparation Scale Button", 1, true) then
                prep = b
                break
            end
        end
        local no_attempt = (remain == 0) or (prep ~= nil and prep.enabled == false)
        if no_attempt then
            local now = clock and clock() or 0
            local why = (remain == 0) and "今日还剩 0 次" or "出击准备按钮不可点"
            -- 关键：每次都要确保 pause.txt 存在。用户手动「继续」后如果还是 0 次，
            -- 必须立刻再暂停；sim_empty_at 只用来限制日志/提醒的频率，不能限制暂停动作。
            if not sim_empty_at or now - sim_empty_at > 60 then
                sim_empty_at = now
                tr("模拟战斗无法出击（%s），自动暂停", why)
                if notice then
                    notice("模拟战斗无法出击（" .. why
                        .. "），已自动暂停；请手动切换副本或等待次日刷新")
                end
            end
            if auto_pause then
                auto_pause("sim no attempts: " .. why)
            elseif stop_all then
                stop_all("模拟战斗无法出击：" .. why)
            end
            return
        end
    end

    if s == "战斗中" then
        -- 支援界面可能盖在战斗画面上（部分活动关会出），优先处理
        if ui_has_path("MazeHelperSelection") then
            if MAZE.help_on then handle_helper() else maybe_skip_battle() end
        elseif helper_decision_present() then
            if MAZE.help_on then handle_helper_decision() else maybe_skip_battle() end
        else
            maybe_skip_battle()
            scout_battle_live()
        end
        return
    end

    if is_title_screen() then
        recover_title()
        return
    end
    -- 战斗副本允许玩家自由切换页面；不再检测/提示“回到首页”。
    -- 只有真正进入战斗副本相关界面时，规则才自动操作。
    -- 战斗结算 / 关卡准备 / 剧情：交给 rules.txt；
    -- 模拟战斗准备在还有次数时也交给 rules（上面的分支只拦「0 次/按钮不可点」）
end
