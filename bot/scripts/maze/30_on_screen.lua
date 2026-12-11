-- ============================================================
-- 四、异常分支：迷宫没打完就结算了（打不过/撤退）→ 提醒用户，但照常购买
-- ============================================================

local SETTLE_BAD = { "失败", "敗北", "撤退", "中断", "未达成", "未能", "放弃", "败北" }

function on_screen(name)
    if name ~= "迷宫结算" then return end

    -- 先按深度判断：depth == max 就是正常通关。结算页可能保留预加载的
    -- 「战斗失败/撤退」文字，不能据此判失败。
    local depth, maxd
    for _, it in ipairs(text_items()) do
        local p = it.path or ""
        if p:find("MazeSearchResult", 1, true)
            and p:find("/ProgressInfo/Container/Progress/Container/Text", 1, true) then
            local a, b = tostring(it.text or ""):match("(%d+)%s*/%s*(%d+)")
            if a then depth, maxd = tonumber(a), tonumber(b) end
            break
        end
    end
    if depth and maxd and depth >= maxd then
        log(string.format("到达迷宫结算（已完成 %d/%d）", depth, maxd))
        return
    end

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
        -- 迷宫探索的目标是龙宫矿：撤退/失败不影响已获得的矿，
        -- 不再弹 UI 提醒，静默记录即可。
    else
        log("到达迷宫结算（未见失败关键字）")
    end
end
