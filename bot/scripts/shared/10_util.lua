-- 公共工具：纯函数 / UI 读取封装（shared / maze / battle / entry 共用）

local function norm(s)
    if not s then return "" end
    s = s:gsub("%s", ""):gsub("　", "")
    s = s:gsub("（", "(")
    s = s:gsub("）", ")")
    s = s:gsub("：", ":")
    return s
end
local function strip_tags(s)
    if not s then return "" end
    return (s:gsub("<.->", ""))
end
local function to_num(s)
    if not s then return nil end
    return tonumber(strip_tags(tostring(s)):match("[-%d%.]+"))
end
local function to_pct(s)
    if not s then return nil end
    return tonumber(tostring(s):match("(%d+)%s*%%"))
end
local function items_matching(sub)
    local out = {}
    local list = text_items and text_items() or {}
    for _, it in ipairs(list) do
        if it.path and it.path:find(sub, 1, true) then out[#out + 1] = it end
    end
    return out
end
local function ends_with(s, suf)
    return s and #s >= #suf and s:sub(-#suf) == suf
end
local function ui_has_path(needle)
    for _, b in ipairs(buttons and buttons() or {}) do
        if (b.path or ""):find(needle, 1, true) then return true end
    end
    for _, t in ipairs(text_items and text_items() or {}) do
        if (t.path or ""):find(needle, 1, true) then return true end
    end
    return false
end
local function ui_has_text_exact(s)
    for _, t in ipairs(text_items and text_items() or {}) do
        if strip_tags(t.text) == s then return true end
    end
    return false
end

-- 模拟战斗「今日还剩 N 次」：返回 N；读不到返回 nil。
-- 注意：次数为 0 时按钮的 Button.interactable 仍可能是 true（游戏只弹 toast），
-- 所以不能只靠按钮状态判断，必须读这个计数。
local function sim_remain()
    for _, it in ipairs(text_items and text_items() or {}) do
        local p = it.path or ""
        if p:find("TodaysRemainingContainer", 1, true) then
            local s = strip_tags(it.text or "")
            local n = s:match("今日还剩%s*(%d+)")
            if n then return tonumber(n) end
        end
    end
    return nil
end
