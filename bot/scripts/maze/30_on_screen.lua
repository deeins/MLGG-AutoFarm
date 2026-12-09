-- ============================================================
-- 四、异常分支：迷宫没打完就结算了（打不过/撤退）→ 提醒用户，但照常购买
-- ============================================================

local SETTLE_BAD = { "失败", "敗北", "撤退", "中断", "未达成", "未能", "放弃", "败北" }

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
        -- 迷宫探索的目标是龙宫矿：撤退/失败不影响已获得的矿，
        -- 不再弹 UI 提醒，静默记录即可。
    else
        log("到达迷宫结算（未见失败关键字）")
    end
end
