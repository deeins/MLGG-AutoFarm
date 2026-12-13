-- ---------- 外援/支援（借角色） ----------
-- 真实流程（从 IL2CPP 类型表确认，2026-12-05）：
--   1) HelpOption    -> MazeHelperSelection：选「属性/类型」（HelpSelectionOption.CanSelect）
--   2) HelpDecision  -> MazeHelperDecision ：最多 6 张角色卡（HelpCharacterOption：名字/战力/借出者/稀有度）
--   3) PartyFormation-> 编队（GameUi/Organization）：把助っ人编入空位
--
-- 旧实现只处理第 1 步，而且 rules.txt 的 leave_helper 会在候选异步加载前点「离开」，
-- 所以实际上一次支援都没选过。现在整段由 Lua 接管，并先进入探针模式抓卡片结构。
local EMPTY_MARKS = { "无可选", "居ません", "No selectable", "no selectable", "選択できる" }
local helper_probe_done = false
local helper_search_tried = false
local helper_stage = nil
local helper_pick_name = ""
local HELPER_PROBE = false  -- 自动化选人


local function helper_decision_present()
    return ui_has_path("MazeHelperDecision")
end

local function helper_formation_present()
    return ui_has_path("GameUi/Organization") or ui_has_path("MemoryOrganization")
end

local function helper_formation_title()
    for _, t in ipairs(text_items and text_items() or {}) do
        local s = strip_tags(t.text or "")
        if s:find("选择外援", 1, true) then return true end
    end
    return false
end

local function helper_is_empty_label(t)
    t = tostring(t or "")
    for _, k in ipairs(EMPTY_MARKS) do
        if t:find(k, 1, true) then return true end
    end
    return false
end

local function helper_type_slots()
    local slots = {}
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        if p:find("MazeHelperSelection", 1, true)
            and (p:find("CharacterTypeContainer", 1, true) or p:find("AttributeContainer", 1, true))
            and p:find("SelectionButton", 1, true) then
            slots[#slots + 1] = b
        end
    end
    return slots
end

local function helper_leave_any()
    -- 先关掉「探索状况」浮窗，否则它会挡住下面的「离开」
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        if p:find("MazeSearchStatusWindow", 1, true)
            and (p:find("Close", 1, true) or p:find("Scale Button", 1, true)) then
            click(p)
            wait(0.8)
            break
        end
    end
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        local l = tostring(b.label or "")
        if (p:find("MazeHelperSelection", 1, true) or p:find("MazeHelperDecision", 1, true))
            and (p:find("Leave", 1, true) or l:find("离开", 1, true) or l:find("戻", 1, true)) then
            click(p)
            wait(1.2)
            return true
        end
    end
    return false
end

local function helper_card_root(p)
    p = tostring(p or "")
    local i = p:find("/Button", 1, true)
    if i then return p:sub(1, i - 1) end
    return p
end

local function helper_cards()
    local list = {}
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        if b.enabled and p:find("MazeHelperDecision", 1, true)
            and not p:find("Leave", 1, true)
            and not p:find("SearchStatus", 1, true)
            and not p:find("Close", 1, true) then
            list[#list + 1] = b
        end
    end
    return list
end

local function helper_card_info(b)
    local root = helper_card_root(b.path)
    local info = { name = "", power = 0, level = 0, rarity = "", user = "", buttonText = "", btn = b }
    local nums = {}
    for _, t in ipairs(text_items and text_items() or {}) do
        local p = t.path or ""
        if p:find(root, 1, true) then
            local s = strip_tags(t.text)
            if p:find("nameText", 1, true) then info.name = s end
            if p:find("powerText", 1, true) then info.power = to_num(s) or 0 end
            if p:find("userName", 1, true) then info.user = s end
            if p:find("buttonText", 1, true) then info.buttonText = s end
            local r = s:match("LR%+?%d*") or s:match("UR%+?") or s:match("SSR%+?") or s:match("SR%+?")
            if r and #r > #info.rarity then info.rarity = r end
            local n = to_num(s)
            if n then nums[#nums + 1] = n end
        end
    end
    if info.name == "" and b.label and not helper_is_empty_label(b.label) then
        info.name = strip_tags(b.label)
    end
    if info.power == 0 then
        for _, n in ipairs(nums) do if n > info.power then info.power = n end end
    end
    if info.level == 0 then
        for _, t in ipairs(text_items and text_items() or {}) do
            local p = t.path or ""
            if p:find(root, 1, true) and p:find("Level", 1, true) then
                info.level = to_num(strip_tags(t.text)) or 0
            end
        end
    end
    return info
end

-- 支援评分：职责 + 稀有度 + 战力(练度) + 角色评级 + 队伍状态
-- 下面四张换算表优先用 maze/45_helper_meta.lua 里的 HELPER_SCORE_CFG
-- （由 bot/data/scoring/characters.xlsx 的「评分规则」页生成）；
-- 生成表缺失时回退到这里的默认值。要改规则请改 Excel，别改这里。
local SCORE_CFG = (type(HELPER_SCORE_CFG) == "table") and HELPER_SCORE_CFG or {}
-- 职责：输出 50 / 坦克 30 / 辅助 20（控制 25；有些辅助兼输出，用 special 补）
local ROLE_SCORE = SCORE_CFG.role
    or { dps = 50, tank = 30, support = 20, control = 25, unknown = 20 }
-- 稀有度：LR 以上只有数值差别，LR+1~5 与 LR 同档；SSR/UR 有 + 档
local RARITY_SCORE = SCORE_CFG.rarity or {
    R = 5, ["R+"] = 8,
    SR = 12, ["SR+"] = 15,
    SSR = 30, ["SSR+"] = 35,
    UR = 40, ["UR+"] = 45,
    LR = 50,
    unknown = 20,
}
-- 角色评级（GameKee LR 榜：EX/S/A/B/C/D；未评级按 0——版本里未评级一律当弱）
local TIER_SCORE = SCORE_CFG.tier
    or { EX = 50, SS = 50, ["S+"] = 45, S = 40, A = 30, B = 15, C = 5, D = 0, ["—"] = 0 }
-- HELPER_META 由 bot/tools/scoring/char_apply.py 从 bot/data/scoring/characters.xlsx 生成，
-- 见 maze/45_helper_meta.lua（bundle 中排在 80_helper.lua 前面）。
-- 不要再在这里手写映射表；改 Excel 后双击 bot/tools/导入角色评分.cmd。

local function helper_meta(name, mid)
    -- HELPER_META 由生成表提供（maze/45_helper_meta.lua）：
    -- 优先 masterId，其次完整称号/别名，最后才做短称号子串兜底。
    local nm = tostring(name or "")
    if HELPER_META then
        if mid then
            for _, m in ipairs(HELPER_META) do
                if m.mid == mid then return m end
            end
        end
        for _, m in ipairs(HELPER_META) do
            if m.title == nm then return m end
        end
        for _, m in ipairs(HELPER_META) do
            for _, a in ipairs(m.aliases or {}) do
                if a == nm then return m end
            end
        end
        for _, m in ipairs(HELPER_META) do
            if m.pattern and nm:find(m.pattern, 1, true) then return m end
        end
    end
    return { role = "unknown", tier = "—", special = 0 }
end

local function helper_score(info)
    local meta = helper_meta(info.name, info.mid)
    local rar_raw = tostring(info.rarity or "")
    -- dump 里是枚举名（Ssr / SsrPlus），文本卡里是 "SSR+2"；先归一成大写再取档
    local rar_up = rar_raw:upper():gsub("[^A-Z+]", "")
    if rar_up:find("PLUS", 1, true) then rar_up = rar_up:gsub("PLUS", "+") end
    local rar_base = rar_up:match("^(%u+)") or "unknown"
    -- LR+1~5 与 LR 同档；其余保留 + 档
    local rar_key = rar_base
    if rar_base ~= "LR" and rar_up:find("+", 1, true) then rar_key = rar_base .. "+" end
    if not RARITY_SCORE[rar_key] and RARITY_SCORE[rar_base] then rar_key = rar_base end
    local rating = meta.rating or TIER_SCORE[meta.tier] or TIER_SCORE["—"]
    local s = (ROLE_SCORE[meta.role] or ROLE_SCORE.unknown)
        + (RARITY_SCORE[rar_key] or RARITY_SCORE.unknown)
        + rating
        + (tonumber(info.power) or 0) / 1000
        + (meta.special or 0)

    -- 队伍状态：减员/有人 <20% -> 生存优先；健康 -> 输出优先
    local members = #S.hp
    local mhp = min_hp()
    local urgent = members < 5 or (mhp and mhp < 20)
    if urgent then
        if meta.role == "tank" or meta.role == "support" then s = s + 15 end
        if meta.role == "dps" then s = s + 5 end
    else
        if meta.role == "dps" then s = s + 15 end
        if meta.role == "tank" then s = s - 10 end
    end
    -- 中期（第一场 Boss 后）最多一个坦克：候选坦克再扣
    if meta.role == "tank" and S.depth >= MAZE.boss_progress_mod then s = s - 15 end
    return s
end

local function helper_dump_score(c)
    local role = "unknown"
    local r = tostring(c.role or ""):lower()
    if r:find("tank", 1, true) then role = "tank"
    elseif r:find("support", 1, true) then role = "support"
    elseif r:find("control", 1, true) then role = "control"
    elseif r:find("attacker", 1, true) then role = "dps" end
    local meta = helper_meta(c.name, c.mid)
    if meta.role ~= "unknown" then role = meta.role end
    local rar_raw = tostring(c.rarity or "")
    local rar_up = rar_raw:upper():gsub("[^A-Z+]", "")
    if rar_up:find("PLUS", 1, true) then rar_up = rar_up:gsub("PLUS", "+") end
    local rar_base = rar_up:match("^(%u+)") or "unknown"
    local rar_key = rar_base
    if rar_base ~= "LR" and rar_up:find("+", 1, true) then rar_key = rar_base .. "+" end
    if not RARITY_SCORE[rar_key] and RARITY_SCORE[rar_base] then rar_key = rar_base end
    local rating = meta.rating or TIER_SCORE[meta.tier] or TIER_SCORE["—"]
    return (ROLE_SCORE[role] or ROLE_SCORE.unknown)
        + (RARITY_SCORE[rar_key] or RARITY_SCORE.unknown)
        + rating
        + (tonumber(c.power) or 0) / 1000
        + (math.min(tonumber(c.level) or 0, 100) / 10)
        + (meta.special or 0)
end

local function candidate_allowed(c)
    local min_lv = MAZE.helper_min_level or 0
    local lv = tonumber(c.level) or 0
    if min_lv > 0 and lv > 0 and lv < min_lv then return false end
    return true
end

-- 与候选同一口径的“队伍成员价值”（不把稀有度当主判据；候选/成员稀有度可能一边读不到）。
local function candidate_core(c)
    local role = "unknown"
    local r = tostring(c.role or ""):lower()
    if r:find("tank", 1, true) then role = "tank"
    elseif r:find("support", 1, true) then role = "support"
    elseif r:find("control", 1, true) then role = "control"
    elseif r:find("attacker", 1, true) then role = "dps" end
    local meta = helper_meta(c.name, c.mid)
    if meta.role ~= "unknown" then role = meta.role end
    local rating = meta.rating or TIER_SCORE[meta.tier] or TIER_SCORE["—"]
    return (ROLE_SCORE[role] or ROLE_SCORE.unknown)
        + rating
        + (tonumber(c.power) or 0) / 1000
        + (meta.special or 0)
end

local function member_core(s)
    local meta = helper_meta(nil, s.mid)
    local role = meta.role or "unknown"
    local rating = meta.rating or TIER_SCORE[meta.tier] or TIER_SCORE["—"]
    return (ROLE_SCORE[role] or ROLE_SCORE.unknown)
        + rating
        + (tonumber(s.power) or 0) / 1000
        + (meta.special or 0)
end

-- ---------- 支援预评分（自己的角色 + 社团可借角色） ----------
-- 数据源：
--   own_dump()      自己全部角色（关卡准备/主界面即可，无需点编队）
--   club_all_dump() 社团成员列表 Controller.ArgsList 全量（21 人 × 3 位）
-- 目的：选类型/属性池时，选“想要的角色质量最高”的池子；支援选择时按 MasterId 评分。
local POOL_TYPE_ORDER = { "Physical", "EN", "Agility" }
local POOL_ATTR_ORDER = { "Cute", "Smart", "Shy", "Aggressive", "Comical", "Clever" }
local ATTR_BONUS = SCORE_CFG.attr
    or { Cute = 0, Smart = 0, Shy = 0, Aggressive = 0, Comical = 0, Clever = 0 }

local function char_dump_score(c)
    local meta = helper_meta(c.name, c.mid)
    local rar_raw = tostring(c.rarity or "")
    local rar_up = rar_raw:upper():gsub("[^A-Z+]", "")
    if rar_up:find("PLUS", 1, true) then rar_up = rar_up:gsub("PLUS", "+") end
    local rar_base = rar_up:match("^(%u+)") or "unknown"
    local rar_key = rar_base
    if rar_base ~= "LR" and rar_up:find("+", 1, true) then rar_key = rar_base .. "+" end
    if not RARITY_SCORE[rar_key] and RARITY_SCORE[rar_base] then rar_key = rar_base end
    local rating = meta.rating or TIER_SCORE[meta.tier] or TIER_SCORE["—"]
    return (ROLE_SCORE[meta.role] or ROLE_SCORE.unknown)
        + (RARITY_SCORE[rar_key] or RARITY_SCORE.unknown)
        + rating
        + (tonumber(c.power) or 0) / 1000
        + (meta.special or 0)
end

local function parse_own_dump(txt)
    local out = {}
    for line in tostring(txt or ""):gmatch("[^\r\n]+") do
        local f = {}
        for seg in (line .. "\t"):gmatch("(.-)\t") do f[#f + 1] = seg end
        local mid = tonumber(f[1])
        if mid and mid > 0 and #f >= 9 then
            local c = {
                mid = mid, name = f[2] or "", ctype = f[3] or "", attr = f[4] or "",
                pos = f[5] or "", role = f[6] or "", rarity = f[7] or "",
                level = tonumber(f[8]) or 0, power = tonumber(f[9]) or 0,
                count = 1,
            }
            local old = out[mid]
            if old then
                old.count = (old.count or 1) + 1
                if char_dump_score(c) > char_dump_score(old) then
                    c.count = old.count
                    out[mid] = c
                end
            else
                out[mid] = c
            end
        end
    end
    return out
end

local function parse_club_all_dump(txt)
    local out = {}
    for line in tostring(txt or ""):gmatch("[^\r\n]+") do
        local f = {}
        for seg in (line .. "\t"):gmatch("(.-)\t") do f[#f + 1] = seg end
        local mid = tonumber(f[3])
        if mid and mid > 0 and #f >= 11 then
            local c = {
                mid = mid, name = f[4] or "", ctype = f[5] or "", attr = f[6] or "",
                pos = f[7] or "", role = f[8] or "", rarity = f[9] or "",
                level = tonumber(f[10]) or 0, power = tonumber(f[11]) or 0,
                count = 1,
            }
            local old = out[mid]
            if old then
                old.count = (old.count or 1) + 1
                if char_dump_score(c) > char_dump_score(old) then
                    c.count = old.count
                    out[mid] = c
                end
            else
                out[mid] = c
            end
        end
    end
    return out
end

local function ensure_own_chars()
    if S.own_chars then return end
    if not own_dump then return end
    local ok, txt = pcall(own_dump)
    if not ok or type(txt) ~= "string" then return end
    local tbl = parse_own_dump(txt)
    local unique, total = 0, 0
    for _, c in pairs(tbl) do unique = unique + 1; total = total + (c.count or 1) end
    if unique > 0 then
        S.own_chars = tbl
        S.own_ts = clock and clock() or 0
        tr("预评分：自己角色快照 唯一=%d 总次数=%d", unique, total)
    end
end

local function ensure_club_chars()
    if not ui_has_path("CircleMemberList") then return end
    local now = clock and clock() or 0
    if S.club_chars and now - (S.club_ts or 0) < 3600 then
        if not S.club_cache_logged then
            S.club_cache_logged = true
            local unique, total = 0, 0
            for _, c in pairs(S.club_chars) do unique = unique + 1; total = total + (c.count or 1) end
            tr("预评分：社团快照命中缓存 唯一=%d 总次数=%d", unique, total)
        end
        return
    end
    if not club_all_dump then return end
    local ok, txt = pcall(club_all_dump)
    if not ok or type(txt) ~= "string" then return end
    local tbl = parse_club_all_dump(txt)
    local unique, total = 0, 0
    for _, c in pairs(tbl) do unique = unique + 1; total = total + (c.count or 1) end
    if unique > 0 then
        S.club_chars = tbl
        S.club_ts = now
        S.club_cache_logged = true
        tr("预评分：社团支援快照 唯一=%d 总次数=%d", unique, total)
        -- 临时诊断：把社团角色的预评分明细打出来，方便核对池选择。
        local arr = {}
        for _, c in pairs(tbl) do arr[#arr + 1] = c end
        table.sort(arr, function(a, b) return (a.count or 1) > (b.count or 1) end)
        for i = 1, math.min(8, #arr) do
            local c = arr[i]
            tr("社团预评分 #%d mid=%s name=%s count=%d type=%s attr=%s pos=%s role=%s",
                i, tostring(c.mid), tostring(c.name), tonumber(c.count) or 1,
                tostring(c.ctype), tostring(c.attr), tostring(c.pos), tostring(c.role))
        end
    end
end

local function all_snapshot_chars()
    local merged = {}
    local function add(c)
        local mid = c.mid
        if not mid then return end
        local old = merged[mid]
        if old then
            old.count = (old.count or 1) + (c.count or 1)
            if char_dump_score(c) > char_dump_score(old) then
                local count = old.count
                merged[mid] = {
                    mid = c.mid, name = c.name, ctype = c.ctype, attr = c.attr,
                    pos = c.pos, role = c.role, rarity = c.rarity,
                    level = c.level, power = c.power, count = count,
                }
            end
        else
            merged[mid] = {
                mid = c.mid, name = c.name, ctype = c.ctype, attr = c.attr,
                pos = c.pos, role = c.role, rarity = c.rarity,
                level = c.level, power = c.power, count = c.count or 1,
            }
        end
    end
    for _, c in pairs(S.own_chars or {}) do add(c) end
    for _, c in pairs(S.club_chars or {}) do add(c) end
    local out = {}
    for _, c in pairs(merged) do out[#out + 1] = c end
    return out
end

local function pool_score(kind, value)
    -- 仓库角色：按战力/评分取前 N；
    -- 社团角色：无法预知实际战力，只按出现数量加权。
    local own_vals = {}
    local party = S.party_mids or {}
    local own_skipped = 0
    for _, c in pairs(S.own_chars or {}) do
        local v = kind == "attr" and c.attr or c.ctype
        if v == value then
            if party[c.mid] then
                own_skipped = own_skipped + 1
            else
                local sc = char_dump_score(c)
                for _ = 1, (c.count or 1) do own_vals[#own_vals + 1] = sc end
            end
        end
    end
    table.sort(own_vals, function(a, b) return a > b end)
    local top = tonumber(MAZE.helper_pool_top_n) or 4
    local sum = 0
    for i = 1, math.min(top, #own_vals) do sum = sum + own_vals[i] end

    local club_count = 0
    for _, c in pairs(S.club_chars or {}) do
        local v = kind == "attr" and c.attr or c.ctype
        if v == value then club_count = club_count + (c.count or 1) end
    end
    local weight = tonumber(MAZE.helper_club_pool_weight) or 10
    return sum + club_count * weight, club_count
end

local function slot_text(b)
    local parts = {}
    for _, t in ipairs(text_items and text_items() or {}) do
        local p = t.path or ""
        if p:find(b.path or "", 1, true) then
            local s = strip_tags(t.text or "")
            if s ~= "" and not helper_is_empty_label(s) then parts[#parts + 1] = s end
        end
    end
    return table.concat(parts, " ")
end

local function choose_pool(slots)
    if #slots == 0 then return nil end
    local is_attr = (slots[1].path or ""):find("AttributeContainer", 1, true) ~= nil
    local order = is_attr and POOL_ATTR_ORDER or POOL_TYPE_ORDER
    local best, best_sc, best_label
    for i, b in ipairs(slots) do
        local label = slot_text(b)
        local val = nil
        local guessed_pos = false
        if is_attr then
            for _, a in ipairs(order) do
                if label:lower():find(a:lower(), 1, true) then val = a; break end
            end
            if not val then val = order[i]; guessed_pos = true end
        else
            for _, t in ipairs(order) do
                local k = t == "Physical" and "物理" or (t == "EN" and "EN" or "敏捷")
                if label:lower():find(t:lower(), 1, true) or label:find(k, 1, true) then val = t; break end
            end
            if not val then val = order[i]; guessed_pos = true end
        end
        local sc, cnt = pool_score(is_attr and "attr" or "type", val)
        if is_attr then sc = sc + (ATTR_BONUS[val] or 0) end
        -- 按钮上的「选择できるキャラが 居ません / 無可選 角色」是占位文字，
        -- 不代表池是空的（必须点进去才会异步加载候选），不能据此跳过。
        -- 按钮文字读不到属性时只能按位置猜，日志要标明，避免把猜测当成事实。
        tr("外援：池候选 %s %s 分=%.1f 数量=%d%s",
            is_attr and "属性" or "类型", tostring(val), sc, cnt,
            guessed_pos and "（按钮文字不可用，按位置猜测）" or "")
        if not best_sc or sc > best_sc then best, best_sc, best_label = b, sc, val end
    end
    return best, best_label, best_sc, is_attr
end

-- ---------- 外援判据（最小版，2026-12-06） ----------
-- 输入：helper_dump()（候选）+ formation_dump()（队伍槽位）
-- 规则：有空位必补；满员 + 近满血 + 候选明显弱 -> 跳过；否则换血最少的成员
-- 当前只算/只记日志，不点卡（HELPER_DRY_RUN）
local HELPER_DRY_RUN = false

-- helper_dump 行格式：card \t masterId \t name \t type \t attr \t pos \t role \t rarity \t level \t power \t ...
local function helper_dump_cands()
    if not helper_dump then return {} end
    local ok, txt = pcall(helper_dump)
    if not ok or type(txt) ~= "string" then return {} end
    local out = {}
    for line in txt:gmatch("[^\r\n]+") do
        local f = {}
        for seg in (line .. "\t"):gmatch("(.-)\t") do f[#f + 1] = seg end
        if #f >= 10 and tonumber(f[1]) and tonumber(f[2]) then
            out[#out + 1] = {
                card   = tonumber(f[1]),
                mid    = tonumber(f[2]),
                name   = f[3] or "",
                ctype  = f[4] or "",
                attr   = f[5] or "",
                pos    = f[6] or "",
                role   = f[7] or "",
                rarity = f[8] or "",
                level  = tonumber(f[9]) or 0,
                power  = tonumber(f[10]) or 0,
                char_id = 0,   -- IconCharacterArgs 不暴露实例 ID；进入 Organization 后再补
            }
        end
    end
    return out
end

-- formation_dump 行格式：slot[0] pos=1 master=123 exists=true opt=- 名前 type=Physical attr=Cute pos=Front
local function slot_truthy(v)
    return tostring(v or ""):lower() == "true"
end

-- 真正的仓库 Character.Id 是较小的服务端 ID（如 6405318 / 41857933）；
-- 2^31 以上的大数是运行时句柄/指针，不能传给 SelectCharacter。
local function valid_char_id(cid)
    cid = tonumber(cid) or 0
    return cid >= 100000 and cid < 1000000000
end

-- 同一次编入里 available_dump 会被查 3~5 次；读一次传下去，
-- 避免重复做全表扫描（C# 侧虽然已改成 O(n)，仍能省掉多次场景扫描）。
local function read_available_dump()
    if not available_dump then return nil end
    local ok, txt = pcall(available_dump)
    if not ok or type(txt) ~= "string" then return nil end
    return txt
end

-- 当前 Organization 角色面板里是否真的有这个实例。
-- 有些外援实例不在 CharacterScrollView（只存在于 MazeHelperDecision），
-- 这时按 mid 去点卡会点到同 master 的仓库角色，把原角色解编。
local function cid_in_available_panel(cid, txt)
    if not valid_char_id(cid) then return true end
    if txt == nil then txt = read_available_dump() end
    if not txt then return true end
    for line in txt:gmatch("[^\r\n]+") do
        local first = line:match("^(%d+)")
        if tonumber(first) == cid then return true end
    end
    return false
end

local function available_has_mid(mid, txt)
    if txt == nil then txt = read_available_dump() end
    if not txt then return false end
    for line in txt:gmatch("[^\r\n]+") do
        local f = {}
        for seg in (line .. "\t"):gmatch("(.-)\t") do f[#f + 1] = seg end
        if tonumber(f[2]) == mid then return true end
    end
    return false
end

-- 支援界面里“未编队”的自有角色，按 available_dump 行顺序映射面板卡索引。
-- 支援卡本身不在这里；它走 supporter=True / 支援卡索引。
local function own_bench_candidates(slots, avail_txt)
    local txt = avail_txt or read_available_dump()
    if not txt then return {} end
    local in_party = {}
    for _, s in ipairs(slots or {}) do
        if s.exists and valid_char_id(s.char_id) then in_party[s.char_id] = true end
    end
    local out, i = {}, 0
    for line in txt:gmatch("[^\r\n]+") do
        local f = {}
        for seg in (line .. "\t"):gmatch("(.-)\t") do f[#f + 1] = seg end
        local mid = tonumber(f[2])
        local own = tonumber(f[10]) or 0
        if mid and mid > 0 then
            i = i + 1
            if not slot_truthy(f[8]) and valid_char_id(own) and not in_party[own] then
                out[#out + 1] = {
                    mid = mid, char_id = own, card = i - 1,
                    name = f[9] or "", level = tonumber(f[3]) or 0,
                    power = tonumber(f[4]) or 0, rarity = f[5] or "",
                    role = f[6] or "", pos = f[7] or "",
                    source = "own_bench",
                }
            end
        end
    end
    return out
end

local function helper_party_slots()
    if not formation_dump then return {} end
    local ok, txt = pcall(formation_dump)
    if not ok or type(txt) ~= "string" then return {} end
    local out = {}
    for line in txt:gmatch("[^\r\n]+") do
        -- 空位行没有 type/attr/pos：slot[4] ... exists=False opt=nochar ?
        -- 所以不能强制要求后面三个字段，否则空位会被整行丢掉。
        local i, pos, mid, exists, rest =
            line:match("^slot%[(%d+)%] pos=(%d+) master=(%d+) exists=(%a+) opt=%S+ ?(.*)$")
        if i then
            local name, ctype, attr, cpos = "", "", "", ""
            local nm, t, a, p = (rest or ""):match("^(.-) type=(%S+) attr=(%S+) pos=(%S+)")
            if nm then name, ctype, attr, cpos = nm, t, a, p end
            out[#out + 1] = {
                index  = tonumber(i),
                pos    = tonumber(pos),
                mid    = tonumber(mid),
                exists = slot_truthy(exists),
                name   = name or "",
                ctype  = ctype or "",
                attr   = attr or "",
                cpos   = cpos or "",
            }
        end
    end
    return out
end

-- party_dump 行：index pos master exists supporter power level rarity hp
local function party_dump_slots()
    if not party_dump then return {} end
    local ok, txt = pcall(party_dump)
    if not ok or type(txt) ~= "string" then return {} end
    local out = {}
    for line in txt:gmatch("[^\r\n]+") do
        local f = {}
        for seg in (line .. "\t"):gmatch("(.-)\t") do f[#f + 1] = seg end
        if tonumber(f[1]) and #f >= 9 then
            out[#out + 1] = {
                index = tonumber(f[1]), pos = tonumber(f[2]) or 0, mid = tonumber(f[3]) or 0,
                exists = slot_truthy(f[4]), supporter = slot_truthy(f[5]),
                power = tonumber(f[6]) or 0, level = tonumber(f[7]) or 0,
                rarity = f[8] or "", hp = tonumber(f[9]),
                party_char_id = tonumber(f[10]) or 0,
                -- C# 用 IMemoryDB.PartyCharacters[].Character.Id 映射出的仓库实例 ID。
                char_id = (tonumber(f[11]) or 0) > 0 and tonumber(f[11]) or (tonumber(f[10]) or 0),
                -- 新版 DLL 直接带出 Master 信息，省掉 formation_dump 全量扫描。
                name = f[12] or "", ctype = f[13] or "", attr = f[14] or "", cpos = f[15] or "",
            }
        end
    end
    return out
end

-- 统一槽位：party_dump 提供 exists/supporter/power/hp，formation_dump 补名字/type/attr/pos。
-- 两者用 pos 合并；party_dump 为主，避免两边 exists 解析不一致。
local function remember_party_mids(slots)
    if not slots or #slots == 0 then return end
    local mids = {}
    for _, s in ipairs(slots) do
        if s.exists and (s.mid or 0) > 0 then mids[s.mid] = true end
    end
    if next(mids) then S.party_mids = mids end
end

local function read_party_slots()
    local pd = party_dump_slots()
    -- 新版 DLL 的 party_dump 直接带 name/type/attr/pos，不需要再跑一次
    -- formation_dump（那个会遍历全部角色并拼大字符串，是编入阶段卡顿的来源）。
    local need_fs = (#pd == 0)
    if not need_fs then
        for _, s in ipairs(pd) do
            if s.exists and s.mid and s.mid > 0 and (s.name or "") == "" then
                need_fs = true
                break
            end
        end
    end
    if not need_fs then
        remember_party_mids(pd)
        return pd
    end
    local fs = helper_party_slots()
    if #pd == 0 then
        remember_party_mids(fs)
        return fs
    end
    if #fs > 0 then
        local by_pos = {}
        for _, s in ipairs(fs) do by_pos[s.pos] = s end
        for _, s in ipairs(pd) do
            local f = by_pos[s.pos]
            if f then
                if (s.name or "") == "" then s.name = f.name end
                s.ctype, s.attr, s.cpos = f.ctype, f.attr, f.cpos
            end
        end
    end
    remember_party_mids(pd)
    return pd
end

local function party_members(slots, include_support)
    local out = {}
    for _, s in ipairs(slots or {}) do
        if s.exists and (include_support or not s.supporter) then out[#out + 1] = s end
    end
    return out
end

local function party_total(slots)
    local n = 0
    for _, s in ipairs(slots or {}) do
        if s.exists then n = n + 1 end
    end
    return n
end

local function slot_hp(s)
    if s.hp and s.hp > 0 then return s.hp end
    -- party_dump 的 HpPercent 常常是 0/空；按 pos 回退到战斗界面读到的 S.hp。
    local idx = (s.pos or s.index or 0) + 1
    local v = S.hp and S.hp[idx]
    if v and v >= 0 then return v end
    return 100
end

local function first_empty_party_slot(slots)
    for _, s in ipairs(slots or {}) do
        if not s.exists and not s.supporter then return s end
    end
end

-- 替换目标：不是永远 slot0，而是按“血量 + 战力 + 主 DPS 保护”选最该换的。
local function choose_replacement(slots)
    local members = party_members(slots)
    if #members == 0 then return nil end

    local main_dps_mid, main_dps_power = nil, -1
    for _, s in ipairs(members) do
        local meta = helper_meta(nil, s.mid)
        if meta and meta.role == "dps" and (s.power or 0) > main_dps_power then
            main_dps_mid, main_dps_power = s.mid, s.power or 0
        end
    end

    local best, best_cost = nil, nil
    for _, s in ipairs(members) do
        local hp = slot_hp(s)
        local power = s.power or 0
        -- cost 越低越该换：血少、战力低优先；主 DPS 加保护分。
        local cost = hp * 1.0 + power / 1000.0 * 2.0
        local meta = helper_meta(nil, s.mid)
        local role = meta and meta.role or "unknown"
        if role == "support" or role == "control" then cost = cost - 5.0 end
        if main_dps_mid and s.mid == main_dps_mid then cost = cost + 1000.0 end
        if not best_cost or cost < best_cost then best, best_cost = s, cost end
    end
    return best
end

local function helper_healthy()
    local slots = read_party_slots()
    local members = party_members(slots)
    local total = party_total(slots)
    if total > 0 then
        local mhp = 101
        for _, s in ipairs(slots) do
            if s.exists then
                local hp = slot_hp(s)
                if hp < mhp then mhp = hp end
            end
        end
        return total >= (MAZE.party_max or 5) and mhp >= (MAZE.helper_healthy_hp or 80)
    end
    -- 没有槽位数据时退回旧的 S.hp 逻辑
    local count = #S.hp
    local mhp = min_hp()
    return count >= 5 and mhp >= 0 and mhp >= (MAZE.helper_healthy_hp or 80)
end

local team_plan

local function helper_decide(cands, slots)
    if #cands == 0 then return { action = "skip", reason = "no_candidates" } end
    slots = slots or read_party_slots()

    -- 选人界面只有 MasterId，没有实例 CharacterId；这里不能用 mid 判重，
    -- 否则同 master 的不同实例会被误杀。重复检查推迟到编队阶段（有实例 ID 时）。
    local party_char_ids = {}
    for _, s in ipairs(slots) do
        if s.exists and (s.char_id or 0) > 0 then party_char_ids[s.char_id] = true end
    end
    -- 候选选择交给统一 plan；这里只做 select，不猜目标槽。
    local picked = team_plan and team_plan(cands, slots, { mode = "select" })
    if not picked or picked.action ~= "select" then
        return { action = "skip", reason = (picked and picked.reason) or "no_candidate" }
    end
    local best, best_sc = picked.candidate, picked.value

    -- 决策阶段拿不到队伍数据：先点候选卡，进编队后再按实际槽位补位/换人。
    if #slots == 0 then
        return { action = "place", cand = best, score = best_sc, healthy = false, reason = "no_slot_data" }
    end

    -- ① 只有总人数 <5 才补空位；支援槽也算人数。
    local party_max = MAZE.party_max or 5
    local total = party_total(slots)
    if total < party_max then
        local empty = first_empty_party_slot(slots)
        if empty then
            return { action = "fill", slot = empty, cand = best, score = best_sc, reason = "empty_slot" }
        end
    end

    -- ② 满员：按“血量 + 战力 + 主 DPS 保护”选最该换的，而不是固定 slot0
    local weakest = choose_replacement(slots)
    local worst_hp = weakest and slot_hp(weakest) or nil

    -- ③ 满员 + 近满血：候选必须比被换成员更强才换，否则宁可不换。
    -- 空位已经在上面直接 fill，不受这里影响。
    local healthy = helper_healthy()
    local skip_score = MAZE.helper_skip_score or 150
    if healthy and weakest then
        local best_core = candidate_core(best)
        local weak_core = member_core(weakest)
        local margin = MAZE.helper_replace_margin or 0
        if best_core <= weak_core + margin then
            return {
                action = "skip", cand = best, score = best_sc,
                weakest = weakest, weakest_hp = worst_hp, healthy = true,
                best_core = best_core, weakest_core = weak_core,
                reason = "weaker_than_team",
            }
        end
    elseif healthy and best_sc < skip_score then
        return {
            action = "skip", cand = best, score = best_sc,
            weakest = weakest, weakest_hp = worst_hp, healthy = true,
            reason = "full_healthy_weak",
        }
    end

    if not weakest then
        return { action = "place", cand = best, score = best_sc, healthy = healthy, reason = "no_replace_target" }
    end

    -- ④ 否则换评估出的最弱成员
    return {
        action = "swap", slot = weakest, cand = best, score = best_sc,
        weakest_hp = worst_hp, healthy = healthy, reason = "replace_evaluated",
    }
end

local function pick_support_card_index(mid, supporters_only)
    if not card_dump then return nil end
    local ok, txt = pcall(card_dump)
    if not ok or type(txt) ~= "string" then return nil end
    local best_idx, best_rar, best_lv = nil, "", -1
    for line in txt:gmatch("[^\r\n]+") do
        local idx, m, lv, rar = line:match("^%[(%d+)%] master=(%d+) lv=(%d+) rarity=(%S+)")
        if idx and tonumber(m) == mid and (not supporters_only or line:find("supporter=True", 1, true)) then
            if best_idx == nil or #rar > #best_rar or (rar == best_rar and tonumber(lv) > best_lv) then
                best_idx, best_rar, best_lv = tonumber(idx), rar, tonumber(lv)
            end
        end
    end
    return best_idx
end

-- CardDump 不含 supporter 字段；支援卡用 available_dump 的行顺序映射到面板卡索引。
local function available_support_card_index(mid, avail_txt)
    local txt = avail_txt or read_available_dump()
    if not txt then return nil end
    local i = 0
    for line in txt:gmatch("[^\r\n]+") do
        local f = {}
        for seg in (line .. "\t"):gmatch("(.-)\t") do f[#f + 1] = seg end
        local m = tonumber(f[2])
        if m and m > 0 then
            i = i + 1
            if m == mid and slot_truthy(f[8]) then return i - 1 end
        end
    end
    return nil
end

-- 支援卡明细（index / mid / rarity / level / power）：同一 master 可能有多张
-- 不同稀有度/等级的卡，用 mid 无法唯一定位；明细可以把候选精确映射到卡索引。
local function read_support_cards_detail()
    if not formation_support_cards_detail then return {} end
    local ok, txt = pcall(formation_support_cards_detail)
    if not ok or type(txt) ~= "string" then return {} end
    local out = {}
    for line in txt:gmatch("[^\r\n]+") do
        local f = {}
        for seg in (line .. "\t"):gmatch("(.-)\t") do f[#f + 1] = seg end
        local idx, m = tonumber(f[1]), tonumber(f[2])
        if idx and m and m > 0 then
            out[#out + 1] = {
                index = idx, mid = m, rarity = tostring(f[3] or ""),
                level = tonumber(f[4]) or 0, power = tonumber(f[5]) or 0,
            }
        end
    end
    return out
end

local function find_support_card_index(detail, mid, rarity, level)
    local by_mid = {}
    for _, d in ipairs(detail or {}) do
        if d.mid == mid then by_mid[#by_mid + 1] = d end
    end
    if #by_mid == 0 then return nil end
    if #by_mid == 1 then return by_mid[1].index end
    local exact = {}
    for _, d in ipairs(by_mid) do
        local ok_r = (not rarity or rarity == "" or tostring(d.rarity) == tostring(rarity))
        local ok_l = (not level or level <= 0 or (tonumber(d.level) or 0) == (tonumber(level) or 0))
        if ok_r and ok_l then exact[#exact + 1] = d end
    end
    if #exact == 1 then return exact[1].index end
    return nil
end

local function place_support(mid, target_pos, char_id)
    if not formation_place and not formation_click then
        return false, "no formation_place/formation_click"
    end
    if not valid_char_id(char_id) then char_id = 0 end
    -- 调用方已等到编队界面；这里最多再等 2 秒防抖（旧版固定 wait(1.5)+最多5秒）。
    for _ = 1, 8 do
        if #party_dump_slots() > 0 then break end
        wait(0.25)
    end
    local slots = read_party_slots()
    if #slots == 0 then slots = helper_party_slots() end
    local same_mid_slots = {}
    for _, s in ipairs(slots) do
        if s.exists and (s.mid or 0) == mid then same_mid_slots[#same_mid_slots + 1] = s end
    end
    -- 同一次编入里 available_dump 只读一次，后面所有查询共用。
    local avail_txt = read_available_dump()
    -- 支援卡明细：用于区分同 master 的多张卡（稀有度/等级不同）。
    local support_detail = read_support_cards_detail()
    local cand_rarity = (S.current_helper and S.current_helper.rarity) or ""
    local cand_level = (S.current_helper and S.current_helper.level) or 0
    local detail_idx = find_support_card_index(support_detail, mid, cand_rarity, cand_level)
    S.party_support_uid = S.party_support_uid or {}
    for _, s in ipairs(slots) do
        if s.exists and s.supporter and not S.party_support_uid[s.pos] then
            local uid
            if valid_char_id(s.char_id) then
                uid = "own_support:" .. tostring(s.char_id)
            else
                uid = string.format("support:slot:%s:%s", tostring(s.pos), tostring(s.mid))
            end
            S.party_support_uid[s.pos] = uid
            tr("外援：已有支援槽 %s -> %s", tostring(s.pos), uid)
        end
    end

    -- 同一角色可以有多个副本；用“已编入队伍的支援卡索引”来区分：
    -- S.party_support_uid[slot] 记录了编入时点的卡片 index（support:card:<idx>:<mid>）。
    -- 面板里同一 master 有多张卡时，排除已编入的那张，剩下的就是新副本。
    local used_support_cards = {}
    for _, s in ipairs(slots) do
        if s.exists and s.supporter and (s.mid or 0) > 0 then
            local uid = S.party_support_uid and S.party_support_uid[s.pos]
            local idx = uid and tonumber(tostring(uid):match("^support:card:(%d+):"))
            if idx then
                used_support_cards[s.mid] = used_support_cards[s.mid] or {}
                used_support_cards[s.mid][idx] = true
            end
        end
    end

    -- 支援卡在 Organization 里是 supporter=True 的独立卡片。
    -- 同 master 的仓库角色不是同一个可借用实例，必须优先点支援卡。
    local support_idx = available_support_card_index(mid, avail_txt)
    local support_idx_real = false
    local support_card_matches = 0
    local found_list = {}
    if formation_support_cards then
        local okc, ctxt = pcall(formation_support_cards)
        if okc then
            for idx, mm in tostring(ctxt):gmatch("(%d+):(%d+)") do
                if tonumber(mm) == mid then found_list[#found_list + 1] = tonumber(idx) end
            end
            support_card_matches = #found_list
            if support_card_matches == 1 then
                support_idx = found_list[1]
                support_idx_real = true
                tr("外援：界面支援卡 master=%s -> index=%s", tostring(mid), tostring(found_list[1]))
            end
        end
    end

    local used_cards = used_support_cards[mid] or {}
    if support_card_matches > 1 then
        local idx_list = {}
        for _, idx in ipairs(found_list) do idx_list[#idx_list + 1] = tostring(idx) end
        local used_list = {}
        for idx in pairs(used_cards) do used_list[#used_list + 1] = tostring(idx) end
        tr("外援：同 master 支援卡 %d 张 index=%s，已编入 index=%s",
            #found_list, table.concat(idx_list, ","), table.concat(used_list, ","))
        local remain = {}
        for _, idx in ipairs(found_list) do
            if not used_cards[idx] then remain[#remain + 1] = idx end
        end
        if #remain == 1 then
            support_idx = remain[1]
            support_idx_real = true
            support_card_matches = 0
            tr("外援：排除已编入的卡后，使用 index=%s", tostring(remain[1]))
        elseif #remain > 1 then
            -- 剩余多张：用明细按稀有度/等级再筛一次
            local detail_remain = {}
            for _, d in ipairs(support_detail) do
                if d.mid == mid and not used_cards[d.index]
                    and (cand_rarity == "" or tostring(d.rarity) == tostring(cand_rarity))
                    and (cand_level <= 0 or (tonumber(d.level) or 0) == tonumber(cand_level)) then
                    detail_remain[#detail_remain + 1] = d.index
                end
            end
            if #detail_remain == 1 then
                support_idx = detail_remain[1]
                support_idx_real = true
                support_card_matches = 0
                tr("外援：同 master 支援卡明细匹配 -> index=%s", tostring(detail_remain[1]))
            else
                tr("外援：同 master 支援卡 %d 张（已编入 %d 张），仍无法唯一定位，放弃本次支援",
                    #found_list, #found_list - #remain)
                return false, "ambiguous support card"
            end
        else
            tr("外援：同 master 支援卡全部已编入（%d 张），放弃本次支援", #found_list)
            S.helper_skipped = true
            return false, "all support cards already in party"
        end
    elseif support_card_matches == 1 and used_cards[support_idx] then
        tr("外援：该支援卡已编入队伍（index=%s），放弃重复编入", tostring(support_idx))
        S.helper_skipped = true
        return false, "support card already in party"
    end

    if detail_idx and not used_cards[detail_idx] then
        support_idx = detail_idx
        support_idx_real = true
        support_card_matches = 0
        tr("外援：支援卡映射 mid=%s rarity=%s lv=%s -> index=%s",
            tostring(mid), tostring(cand_rarity), tostring(cand_level), tostring(detail_idx))
    end

    -- 同名角色映射：依次选中编队里同 master 的槽，读 formation_selection 的 card=，
    -- 建立 slot → 仓库/面板卡 index 的映射。这样能判断“候选卡是不是已经在某个槽里”，
    -- 而不是只按 mid 硬判重（同名不同实例应该允许）。
    local slot_card_map = {}
    if #same_mid_slots > 0 and formation_select_slot and formation_selection then
        for _, s in ipairs(same_mid_slots) do
            local rs = formation_select_slot(s.pos)
            wait(0.2)
            local ok, txt = pcall(formation_selection)
            if ok then
                local c = tonumber(tostring(txt):match("card=(%-?%d+)"))
                local sl = tonumber(tostring(txt):match("slot=(%-?%d+)"))
                if c and c >= 0 and (not sl or sl == s.pos) then
                    slot_card_map[s.pos] = c
                    tr("外援：同名映射 slot=%s(mid=%s) -> card=%s",
                        tostring(s.pos), tostring(s.mid), tostring(c))
                else
                    tr("外援：同名映射 slot=%s 读不到选中卡（%s）", tostring(s.pos), tostring(rs))
                end
            end
        end
    end
    if support_idx and next(slot_card_map) then
        for pos, card in pairs(slot_card_map) do
            if card == support_idx then
                tr("外援：候选卡 index=%s 已编入槽 %s（同名映射），放弃重复实例",
                    tostring(support_idx), tostring(pos))
                S.helper_skipped = true
                return false, "same card instance already in party"
            end
        end
    end
    -- formation_selection 会遍历卡片；这次编入只读一次，后面复用。
    local sel_txt = nil
    if formation_selection then
        local oks, stxt = pcall(formation_selection)
        if oks then sel_txt = tostring(stxt) end
    end
    if not support_idx_real and sel_txt then
        local list = sel_txt:match("support_cards=([%d,]*)")
        if list and list:find(",", 1, true) then
            tr("外援：面板有多张支援卡（%s）但没有可靠 master 映射，放弃本次支援", tostring(list))
            return false, "ambiguous support cards"
        end
    end
    -- 优先用界面真实的支援卡索引（support_cards），available_dump 的行序
    -- 和 CharacterScrollView 的卡片索引并不总是一一对应。
    if not support_idx_real and sel_txt then
        local list = sel_txt:match("support_cards=([%d,]*)")
        if list and list ~= "" and not list:find(",", 1, true) then
            local real_idx = tonumber(list)
            if real_idx then
                support_idx = real_idx
                tr("外援：使用界面支援卡索引 %s（available 索引 %s）",
                    tostring(real_idx), tostring(available_support_card_index(mid, avail_txt) or "-"))
            end
        end
    end
    local external = support_idx ~= nil
    if external then
        -- 支援卡是独立实例；清掉 canonical ID，避免 team_plan 把同 master 的
        -- 仓库角色当成重复候选过滤掉。
        char_id = 0
        tr("外援：检测到支援卡 index=%s（同 master 仓库角色不算重复）", tostring(support_idx))
    end

    local desc = {}
    for _, s in ipairs(slots) do
        desc[#desc + 1] = string.format("%s:%s(char=%s)/%s%s",
            tostring(s.pos), tostring(s.mid), tostring(s.char_id or 0),
            s.exists and "有" or "空", s.supporter and "(援)" or "")
    end
    if #desc > 0 then tr("外援：编入前槽位 %s", table.concat(desc, " ")) end

    -- 只有拿到候选实例 CharacterId 才判重；没有实例 ID 时不要用 mid
    -- 误杀“同 master、不同实例”的支援。
    if (char_id or 0) > 0 and not external then
        for _, s in ipairs(slots) do
            if s.exists and valid_char_id(s.char_id) and s.char_id == char_id then
                tr("外援：候选 mid=%s char=%s 已在槽=%s，放弃重复编入",
                    tostring(mid), tostring(char_id), tostring(s.pos))
                return false, "candidate already in party pos=" .. tostring(s.pos)
            end
        end
    elseif not external then
        -- 实例 ID 拿不到时，支援卡点击只能按 master 选卡；同 master 已有角色时
        -- 游戏会把原角色解编，而不是把新实例放进去。这里保守按 master 判重。
        for _, s in ipairs(slots) do
            if s.exists and s.mid == mid then
                tr("外援：候选 mid=%s 与槽=%s 同 master（实例未知），放弃以防解编",
                    tostring(mid), tostring(s.pos))
                return false, "candidate same master pos=" .. tostring(s.pos)
            end
        end
        tr("外援：候选 char_id 未知，普通槽无同 master，先尝试编入")
    end

    if not external and not cid_in_available_panel(char_id, avail_txt) then
        local mid_in_party = false
        for _, s in ipairs(slots) do
            if s.exists and s.mid == mid then mid_in_party = true; break end
        end
        if char_id > 0 and available_has_mid(mid, avail_txt) and not mid_in_party then
            -- 自己的角色被当作支援卡选进来时，面板里可能不标 supporter，
            -- 也不在 available_dump 里暴露 canonical ID；此时按 mid 点卡。
            tr("外援：mid=%s 是面板里的支援卡（未标 supporter），按 mid 点卡", tostring(mid))
            char_id = 0
        else
            tr("外援：候选实例 char=%s 不在当前角色面板（同 master 卡会误点原角色），放弃",
                tostring(char_id))
            return false, "candidate char not in available panel"
        end
    end

    -- 执行阶段不再自己选目标，交给统一的 team_plan（fill/replace/skip）。
    local decided_pos = target_pos
    local cand = S.current_helper or {
        mid = mid, char_id = char_id or 0, pos = "", power = 0,
    }
    cand.char_id = char_id or cand.char_id or 0
    local plan = team_plan and team_plan({ cand }, slots, {
        mode = "place",
        support_mode = false,
        allow_same_master = external,
        allow_fill = true,
        allow_replace = true,
        margin = MAZE.helper_replace_margin or 0,
    })
    if plan and (plan.action == "fill" or plan.action == "replace") then
        target_pos = plan.slot.pos
        tr("外援：team_plan action=%s slot=%s reason=%s value=%s target=%s gain=%s",
            tostring(plan.action), tostring(target_pos), tostring(plan.reason),
            tostring(plan.value or "-"), tostring(plan.target_value or "-"),
            tostring(plan.gain or "-"))
    elseif plan then
        -- 支援卡不可用/同实例被过滤时，从当前“未编队”的自有角色里补一个。
        -- 卡索引可能因同名支援卡错位，默认关闭；需要时在配置里打开
        -- helper_own_fallback。
        if MAZE.helper_own_fallback and external then
            local bench = own_bench_candidates(slots, avail_txt)
            local best_b, best_s = nil, -1e9
            for _, b in ipairs(bench) do
                local sc = char_dump_score(b)
                if sc > best_s then best_b, best_s = b, sc end
            end
            if best_b then
                local plan2 = team_plan and team_plan({ best_b }, slots, {
                    mode = "place", allow_fill = true, allow_replace = true,
                    margin = MAZE.helper_replace_margin or 0,
                })
                if plan2 and (plan2.action == "fill" or plan2.action == "replace") then
                    plan = plan2
                    target_pos = plan2.slot.pos
                    support_idx = best_b.card
                    char_id = best_b.char_id
                    external = false
                    tr("外援：支援卡未编入，改用未编队角色 %s(mid=%s) slot=%s card=%s",
                        tostring(best_b.name), tostring(best_b.mid),
                        tostring(target_pos), tostring(support_idx))
                end
            end
        end
        if not (plan and (plan.action == "fill" or plan.action == "replace")) then
            S.helper_skipped = true
            return false, "team_plan skipped: " .. tostring(plan and plan.reason)
        end
    else
        -- 旧 DLL/模块未初始化时的兜底
        local pick = first_empty_party_slot(slots) or choose_replacement(slots)
        if pick then target_pos = pick.pos end
        if not target_pos then return false, "no party slots/target (refuse blind slot)" end
    end
    if decided_pos and target_pos and decided_pos ~= target_pos then
        tr("外援：决策槽=%s，实际改到槽=%s", tostring(decided_pos), tostring(target_pos))
    end

    -- 先选槽（走 OrganizationController.SelectCharacterSlot），等 UI 更新后再点卡。
    -- 旧实现把“选槽 + 点卡”放在同一个 C# 调用里，卡点击常常还落在 slot0。
    local r = nil
    local used = ""
    if formation_select_slot and formation_click_card then
        local rs = formation_select_slot(target_pos)
        tr("外援：选槽 pos=%s -> %s", tostring(target_pos), tostring(rs))
        if tostring(rs):find("selected", 1, true) then
            wait(0.5)
            local idx = support_idx or pick_support_card_index(mid)
            -- 选槽可能让右侧面板过滤/重排，选槽前的支援卡索引不一定还指向同一张卡。
            -- 重新按 mid 找一次；同 master 多张时放弃，避免点到已选中的仓库卡。
            if external then
                -- 优先用支援卡明细按 mid+稀有度/等级重映射（可区分同 master 的多张卡）。
                local detail2 = read_support_cards_detail()
                local didx = find_support_card_index(detail2, mid, cand_rarity, cand_level)
                if didx then
                    if idx and didx ~= idx then
                        tr("外援：选槽后支援卡索引 %s -> %s（按稀有度/等级重映射）",
                            tostring(idx), tostring(didx))
                    end
                    idx = didx
                elseif formation_support_cards then
                    local okc, ctxt = pcall(formation_support_cards)
                    if okc then
                        local flist = {}
                        for ci, mm in tostring(ctxt):gmatch("(%d+):(%d+)") do
                            if tonumber(mm) == mid then flist[#flist + 1] = tonumber(ci) end
                        end
                        local count = #flist
                        if count == 1 then
                            if idx and flist[1] ~= idx then
                                tr("外援：选槽后支援卡索引 %s -> %s（面板重排）", tostring(idx), tostring(flist[1]))
                            end
                            idx = flist[1]
                        elseif count > 1 then
                            local rem = {}
                            for _, ci in ipairs(flist) do
                                if not used_cards[ci] then rem[#rem + 1] = ci end
                            end
                            if #rem == 1 then
                                tr("外援：选槽后同 master 支援卡 %d 张，排除已编入的，使用 index=%s",
                                    count, tostring(rem[1]))
                                idx = rem[1]
                            elseif support_idx_real and idx then
                                tr("外援：选槽后同 master 支援卡 %d 张仍无法唯一定位，沿用选槽前 index=%s",
                                    count, tostring(idx))
                            else
                                return false, "ambiguous support card after slot select"
                            end
                        end
                    end
                end
            end
            if idx then
                local rc = formation_click_card(idx)
                r = string.format("select=%s card=%s", tostring(rs), tostring(rc))
                used = "select+card=" .. tostring(idx)
                tr("外援：选槽后点卡 pos=%s card=%s -> %s", tostring(target_pos), tostring(idx), tostring(rc))
                if formation_selection then
                    local oks, stxt = pcall(formation_selection)
                    if oks then
                        local s = tostring(stxt)
                        local sc = tonumber(s:match("card=(%-?%d+)"))
                        local ss = tonumber(s:match("slot=(%-?%d+)"))
                        local supp_list = s:match("support_cards=([%d,]*)")
                        local actual_card = sc
                        if supp_list then
                            local first = tonumber(supp_list:match("^(%d+)"))
                            local only_one = first ~= nil and not supp_list:find(",")
                            if sc and sc >= 0 then
                                local in_list = ("," .. supp_list .. ","):find("," .. tostring(sc) .. ",", 1, true) ~= nil
                                if not in_list and only_one then actual_card = first end
                            elseif only_one then
                                actual_card = first
                            end
                        end
                        tr("外援：即时选中 %s", s)
                        local uid = S.current_helper and S.current_helper.uid
                        if uid and actual_card and actual_card >= 0 then
                            local new_uid = string.format("support:card:%s:%s", tostring(actual_card), tostring(S.current_helper.mid))
                            if new_uid ~= uid then
                                S.current_helper.uid = new_uid
                                uid = new_uid
                            end
                            S.support_uids = S.support_uids or {}
                            S.support_uids[uid] = S.support_uids[uid] or {}
                            S.support_uids[uid].card = actual_card
                            S.support_uids[uid].slot = ss
                            if ss and ss >= 0 then
                                S.party_support_uid = S.party_support_uid or {}
                                S.party_support_uid[ss] = uid
                            end
                        end
                    end
                end
            else
                r = "select=" .. tostring(rs) .. " no card index"
            end
        end
    end

    -- 分步接口不可用/没点中时，再退回直接编入，最后才退回旧的两连点。
    if not r or not tostring(r):find("clicked card", 1, true) then
        if formation_place and (char_id or 0) > 0 then
            r = formation_place(target_pos, char_id)
            used = "direct"
            tr("外援：直接编入 pos=%s char=%s mid=%s -> %s", tostring(target_pos), tostring(char_id), tostring(mid), tostring(r))
        end
    end
    if (not r or not tostring(r):find("^ok")) and formation_click and not tostring(r or ""):find("clicked card", 1, true) then
        local idx = pick_support_card_index(mid)
        if idx then
            r = formation_click(target_pos, idx)
            used = "click card=" .. tostring(idx)
            tr("外援：点卡编入 pos=%s card=%s -> %s", tostring(target_pos), tostring(idx), tostring(r))
        elseif not r then
            r = "no formation_select/place/click"
        end
    end
    -- 点卡后轮询槽位（旧版固定等 1.2s 再读）：通常 0.3~0.8s 就能确认。
    -- 注意：同名角色的 canonical char_id 可能相同，不能全表看到第一个匹配就当成功；
    -- 先确认「目标槽」的 mid 是否变成候选，再谈 actual_pos。
    local function slot_at(list, pos)
        for _, s in ipairs(list) do if s.pos == pos then return s end end
        return nil
    end
    local function target_hit(list)
        local s = slot_at(list, target_pos)
        if not s or not s.exists then return false end
        if s.mid ~= mid then return false end
        if (char_id or 0) > 0 and valid_char_id(s.char_id) and s.char_id ~= char_id then
            return false
        end
        return true
    end
    local after = {}
    for _ = 1, 10 do
        after = read_party_slots()
        if target_hit(after) then break end
        wait(0.25)
    end
    local ad = {}
    for _, s in ipairs(after) do
        ad[#ad + 1] = string.format("%s:%s(char=%s)/%s",
            tostring(s.pos), tostring(s.mid), tostring(s.char_id or 0),
            s.exists and "有" or "空")
    end
    if #ad > 0 then tr("外援：编入后槽位 %s", table.concat(ad, " ")) end

    local actual_pos = nil
    if target_hit(after) then
        actual_pos = target_pos
    else
        -- 目标槽没中：全表找一下，仅用于日志诊断
        for _, s in ipairs(after) do
            if s.exists and s.mid == mid then actual_pos = s.pos end
        end
    end
    if actual_pos == target_pos then
        -- 全量 formation_dump 只在排查时打（会遍历全部角色，平时没必要）。
        if MAZE.verbose and formation_dump then
            local okd, dtxt = pcall(formation_dump)
            if okd then tr("外援：编队后\n%s", tostring(dtxt)) end
        end
        -- 编队完成必须点「确定」，否则会停在 Organization 界面
        click("Root Lifetime Scope/Layout Manager/Foreground Canvas/SafeArea/GameUi/Organization/RightDown/OKButton")
        wait(0.8)
        if S.current_helper and S.current_helper.uid then
            S.party_support_uid = S.party_support_uid or {}
            S.party_support_uid[target_pos] = S.current_helper.uid
            tr("外援：编入映射 slot=%s -> %s", tostring(target_pos), tostring(S.current_helper.uid))
        end
        return true, string.format("slot=%s %s %s", tostring(target_pos), tostring(used), tostring(r))
    end
    return false, string.format("verify failed target=%s actual=%s %s %s",
        tostring(target_pos), tostring(actual_pos), tostring(used), tostring(r))
end

local function handle_helper_decision(pool_is_attr, pool_val)
    if helper_stage == "hold" then return end
    block_rules(true)
    handling = "外援选择"
    wait(1.0)
    if capture then pcall(capture, "外援_决定") end

    local cards = helper_cards()
    trv("外援：决策界面候选卡 %d 张", #cards)
    local best, best_score = nil, -1
    for i, b in ipairs(cards) do
        local info = helper_card_info(b)
        local sc = helper_score(info)
        trv("外援：候选%d 名=%s 稀有度=%s 战力=%d 借出者=%s 按钮=%s 分数=%.1f 路径=%s",
            i, info.name, info.rarity, info.power, info.user, info.buttonText, sc, tostring(b.path))
        if sc > best_score then best, best_score = b, sc; helper_pick_name = info.name end
    end
    if capture then pcall(capture, "外援_决定_停留") end

    -- 外援判据：按 helper_dump 的 MasterId/分数决策，再真实点卡/编入
    local dump_cands = helper_dump_cands()
    -- 如果点击的属性/类型池与候选属性不一致（例如选了「無可選」的空池，
    -- 游戏仍打开完整列表），优先过滤到池对应的属性/类型，避免选到池外角色。
    if pool_val and pool_val ~= "" and #dump_cands > 0 then
        local matched, attrs = {}, {}
        for _, cc in ipairs(dump_cands) do
            local v = pool_is_attr and cc.attr or cc.ctype
            attrs[#attrs + 1] = tostring((v ~= nil and v ~= "") and v or "?")
            if v == nil or v == "" or v == pool_val then matched[#matched + 1] = cc end
        end
        local uniq = {}
        for _, v in ipairs(attrs) do uniq[v] = true end
        local uniq_list = {}
        for v in pairs(uniq) do uniq_list[#uniq_list + 1] = v end
        tr("外援：候选属性/类型=%s（选择时猜测池=%s）",
            table.concat(uniq_list, ","), tostring(pool_val))
        if #matched == 0 then
            tr("外援：池=%s 没有属性/类型匹配的候选（候选=%s），按完整列表选择",
                tostring(pool_val), table.concat(attrs, ","))
        elseif #matched < #dump_cands then
            tr("外援：池=%s 过滤候选 %d -> %d（候选=%s）",
                tostring(pool_val), #dump_cands, #matched, table.concat(attrs, ","))
            dump_cands = matched
        end
    end
    -- 决策界面没有 Organization，读不到队伍槽位（旧代码在这里白跑
    -- party_dump + formation_dump 两次全量扫描）。真正槽位在编队界面由 place_support 读。
    local party_slots = {}
    for ci, cc in ipairs(dump_cands) do
        tr("外援候选 #%d mid=%s name=%s attr=%s lv=%s power=%s rarity=%s role=%s pos=%s card=%s score=%.1f",
            ci, tostring(cc.mid), tostring(cc.name), tostring(cc.attr), tostring(cc.level), tostring(cc.power),
            tostring(cc.rarity), tostring(cc.role), tostring(cc.pos), tostring(cc.card),
            helper_score(cc))
    end
    -- 决策界面还没有 Organization，支援卡索引表这时读不到，没必要每次调用。
    if MAZE.verbose and formation_support_cards then
        local okc, ctxt = pcall(formation_support_cards)
        if okc then tr("外援：支援卡索引表 %s", tostring(ctxt)) end
    end
    local dec = nil
    if #dump_cands > 0 then
        dec = helper_decide(dump_cands, party_slots)
        tr("外援决策：action=%s reason=%s slot=%s cand=%s(mid=%s) score=%.1f weakest_hp=%s healthy=%s core=%s/%s",
            dec.action, dec.reason,
            tostring(dec.slot and dec.slot.pos or "-"),
            tostring(dec.cand and dec.cand.name or "-"),
            tostring(dec.cand and dec.cand.mid or "-"),
            dec.score or -1,
            tostring(dec.weakest_hp or "-"),
            tostring(dec.healthy or false),
            tostring(dec.best_core or "-"),
            tostring(dec.weakest_core or "-"))
    else
        tr("外援决策：helper_dump 无候选（界面未就绪/旧 DLL）")
    end

    if not dec or not dec.cand or dec.action == "skip" then
        tr("外援：不选（%s），离开", dec and dec.reason or "no_candidates")
        wait(1.0)
        helper_leave_any()
        wait(1.0)
        helper_stage = nil
        release("外援")
        return
    end

    tr("外援：选「%s」mid=%s 分数=%.1f 目标槽=%s", tostring(dec.cand.name),
        tostring(dec.cand.mid), dec.score or -1, tostring(dec.slot and dec.slot.pos or "-"))
    local cr = "no helper_click"
    if helper_click then cr = tostring(helper_click(dec.cand.card)) end
    tr("外援：点卡 -> %s", cr)
    -- 等编队界面出槽位（通常 0.5~1.5s；旧版固定等 2s）
    for _ = 1, 12 do
        if #party_dump_slots() > 0 then break end
        wait(0.25)
    end

    -- helper_dump 的卡只有 masterId；进入 Organization 后用 mid+level+power
    -- 找当前候选的实例 CharacterId，后续判重/直接编入都用它。
    local char_id = 0
    if helper_char_id then
        local cs = helper_char_id(dec.cand.mid, dec.cand.level or 0, dec.cand.power or 0)
        tr("外援：实例查找 -> %s", tostring(cs))
        char_id = tonumber(tostring(cs):match("char=(%d+)")) or 0
        if not valid_char_id(char_id) then char_id = 0 end
    end
    if char_id > 0 then
        tr("外援：候选实例 char=%s mid=%s", tostring(char_id), tostring(dec.cand.mid))
    else
        tr("外援：没找到候选实例 ID，暂用 mid=%s", tostring(dec.cand.mid))
    end

    if capture then pcall(capture, "外援_已选") end
    helper_stage = "formation"
    S.current_helper = {
        mid = dec.cand.mid, char_id = char_id or 0,
        uid = string.format("support:card:%s:%s", tostring(dec.cand.card), tostring(dec.cand.mid)),
        name = dec.cand.name, pos = dec.cand.pos,
        power = dec.cand.power, level = dec.cand.level,
        rarity = dec.cand.rarity, role = dec.cand.role,
        ctype = dec.cand.ctype, attr = dec.cand.attr,
    }
    local ok, msg = place_support(dec.cand.mid, dec.slot and dec.slot.pos or nil, char_id)
    tr("外援：编入 %s -> %s", tostring(ok), tostring(msg))
    if ok then
        S.helper_placed = true
        helper_stage = nil
    else
        -- 外援决策已经处理过（重复/无可用目标/编入失败），
        -- 不要再让 formation_eval_fix 用 available_dump 做一次重复编队评估。
        S.helper_skipped = true
        helper_stage = "hold"
    end
    wait(1.0)
    release("外援")
end

local function available_chars()
    if not available_dump then return {} end
    local ok, txt = pcall(available_dump)
    if not ok or type(txt) ~= "string" then return {} end
    local out = {}
    for line in txt:gmatch("[^\r\n]+") do
        local f = {}
        for seg in (line .. "\t"):gmatch("(.-)\t") do f[#f + 1] = seg end
        local cid, mid = tonumber(f[1]), tonumber(f[2])
        if cid and mid and mid > 0 and #f >= 9 and valid_char_id(cid) then
            out[#out + 1] = {
                char_id = cid, mid = mid,
                level = tonumber(f[3]) or 0, power = tonumber(f[4]) or 0,
                rarity = f[5] or "", role = f[6] or "",
                pos = f[7] or "", supporter = slot_truthy(f[8]),
                name = f[9] or "", own_id = tonumber(f[10]) or 0,
            }
        end
    end
    return out
end

local function slot_side(pos)
    -- 用户确认：0~2 前排，3~5 后排。
    return (tonumber(pos) or 0) <= 2 and "Front" or "Back"
end

local function pos_fit(cpos, side)
    local c = tostring(cpos or "")
    if c == "" or c == "?" then return true end
    if side == "Front" then return c ~= "Back" end
    return c ~= "Front"
end

local function pos_bonus(cpos, side)
    local c = tostring(cpos or "")
    if c == "" or c == "?" then return 0 end
    if c == side then return 10 end
    if c == "FrontBack" then return 5 end
    return -1000
end

local function available_priority(c, side)
    if not pos_fit(c.pos, side) then return -1e9 end
    return helper_dump_score(c) + pos_bonus(c.pos, side)
end

local function member_priority(s, side)
    if not pos_fit(s.cpos, side) then return member_core(s) - 1000 end
    return member_core(s) + pos_bonus(s.cpos, side)
end

local function team_candidate_dup(c, slots)
    -- 只有拿到有效实例 CharacterId 才判重。
    -- 3/UINT_MAX 这类占位 ID 会和随机槽位误匹配，不能用来判重。
    if not valid_char_id(c.char_id) then return nil end
    for _, s in ipairs(slots or {}) do
        if s.exists and valid_char_id(s.char_id) and s.char_id == c.char_id then
            return s
        end
    end
end

-- 同 master 已在队里时给候选一个软惩罚：不是禁止同名，而是要求它明显更强，
-- 避免无脑往队里堆三只一样的；同名但确实强得多的仍然安排。
local function same_mid_penalty(c, slots)
    local n = 0
    for _, s in ipairs(slots or {}) do
        if s.exists and c.mid and s.mid == c.mid then n = n + 1 end
    end
    return n * (tonumber(MAZE.helper_same_mid_penalty) or 15)
end

-- 统一的编队/支援计划：select / fill / replace / skip。
-- 差异由 opts 补：allow_fill / allow_replace / margin。
team_plan = function(cands, slots, opts)
    opts = opts or {}
    local mode = opts.mode or "formation"
    local maxp = MAZE.party_max or 5
    local margin = opts.margin or MAZE.formation_replace_margin or 0
    local total = party_total(slots)
    local members = party_members(slots, true)

    local best_c, best_v
    for _, c in ipairs(cands or {}) do
        if candidate_allowed(c) and not team_candidate_dup(c, slots) then
            local v = helper_dump_score(c) - same_mid_penalty(c, slots)
            if not best_v or v > best_v then best_c, best_v = c, v end
        end
    end
    if not best_c then return { action = "skip", reason = "no_candidate" } end

    if mode == "select" then
        return { action = "select", candidate = best_c, value = best_v, reason = "best_candidate" }
    end

    -- 外援是“支援位”角色：已有支援槽时只换支援槽，绝不去正常槽挤人。
    if opts.support_mode then
        local sup = nil
        for _, s in ipairs(slots) do
            if s.exists and s.supporter then sup = s; break end
        end
        if sup then
            local sup_side = slot_side(sup.pos)
            if not pos_fit(best_c.pos, sup_side) then
                -- 支援卡点击在游戏里会优先操作现有支援槽，不会去点普通槽。
                -- 因此位置不兼容时不能退回普通槽，否则会把原支援槽解编。
                tr("外援：候选 pos=%s 不适合现有支援槽 %s(%s)，放弃本次支援",
                    tostring(best_c.pos), tostring(sup.pos), tostring(sup_side))
                return { action = "skip", reason = "support_position_mismatch" }
            else
                if (not valid_char_id(best_c.char_id)) and sup.mid == best_c.mid then
                    return { action = "skip", reason = "candidate_already_support" }
                end
                return {
                    action = "replace", slot = sup, candidate = best_c,
                    value = best_v, target_value = nil, gain = nil,
                    reason = "replace_support_slot",
                }
            end
        end
        -- 没有既有支援：和普通角色一样，空位补位 / 满员替换，
        -- 不再因为“队伍已满”直接拒绝外援。
    end

    -- 空位：总人数 <5 才补；同一个空位/候选只选一次。
    if opts.allow_fill ~= false and total < maxp then
        local best_slot, best_c2, best_p
        for _, s in ipairs(slots) do
            if not s.exists and not s.supporter then
                local side = slot_side(s.pos)
                for _, c in ipairs(cands) do
                    if candidate_allowed(c) and not team_candidate_dup(c, slots) then
                        local p = available_priority(c, side) - same_mid_penalty(c, slots)
                        if not best_p or p > best_p then
                            best_slot, best_c2, best_p = s, c, p
                        end
                    end
                end
            end
        end
        if best_slot and best_c2 then
            return { action = "fill", slot = best_slot, candidate = best_c2, value = best_p, reason = "empty_slot" }
        end
    end

    -- 满员：同位置兼容的“候选 - 目标”净收益，取最大。
    if opts.allow_replace ~= false and #members > 0 then
        local best_slot, best_c2, best_gain, best_tv
        for _, s in ipairs(members) do
            local side = slot_side(s.pos)
            local tv = member_priority(s, side)
            for _, c in ipairs(cands) do
                if candidate_allowed(c) and not team_candidate_dup(c, slots) then
                    -- 没有实例 ID 时，不能拿同 master 的槽做替换目标：
                    -- 否则“原本就在这个槽的同一角色”会被误判成编入成功。
                    local same_master = (not opts.allow_same_master)
                        and ((c.char_id or 0) == 0 and s.mid == c.mid)
                    if not same_master then
                        local cp = available_priority(c, side)
                        local gain = cp - tv
                        if gain > margin and (not best_gain or gain > best_gain) then
                            best_slot, best_c2, best_gain, best_tv = s, c, gain, tv
                        end
                    end
                end
            end
        end
        if best_slot and best_c2 then
            return {
                action = "replace", slot = best_slot, candidate = best_c2,
                value = best_tv + best_gain, target_value = best_tv,
                gain = best_gain, reason = "better_position_value",
            }
        end
    end

    return { action = "skip", reason = "no_improvement" }
end

local function team_apply(plan)
    if not plan or not plan.slot or not plan.candidate then
        return false, "no plan"
    end
    if not formation_place then return false, "no formation_place" end
    local cid = plan.candidate.char_id or 0
    if not valid_char_id(cid) then return false, "invalid character id=" .. tostring(cid) end
    local before = read_party_slots()
    local before_by_pos = {}
    local before_desc = {}
    for _, s in ipairs(before) do
        before_by_pos[s.pos] = s
        before_desc[#before_desc + 1] = string.format("%s:%s/%s", tostring(s.pos), tostring(s.mid), s.exists and "有" or "空")
    end
    local cand_name = plan.candidate and (plan.candidate.name or plan.candidate.mid) or "?"
    tr("编队：准备 slot=%s reason=%s cand=%s(%s) before=%s",
        tostring(plan.slot.pos), tostring(plan.reason), tostring(cand_name), tostring(cid),
        table.concat(before_desc, " "))
    local r = formation_place(plan.slot.pos, cid)
    wait(0.8)
    local after = read_party_slots()
    local after_by_pos, after_desc, lost = {}, {}, {}
    for _, s in ipairs(after) do
        after_by_pos[s.pos] = s
        after_desc[#after_desc + 1] = string.format("%s:%s/%s", tostring(s.pos), tostring(s.mid), s.exists and "有" or "空")
    end
    for pos, s in pairs(before_by_pos) do
        local a = after_by_pos[pos]
        if s.exists and pos ~= plan.slot.pos and (not a or not a.exists) then
            lost[#lost + 1] = tostring(pos) .. ":" .. tostring(s.mid)
        end
    end
    tr("编队：结果 target=%s after=%s lost=%s",
        tostring(plan.slot.pos), table.concat(after_desc, " "),
        #lost > 0 and table.concat(lost, ",") or "-")
    if #lost > 0 then
        tr("编队异常：非目标槽被清空 %s", table.concat(lost, ","))
    end
    for _, s in ipairs(after) do
        if (s.char_id or 0) == cid then
            return true, string.format("slot=%s %s", tostring(plan.slot.pos), tostring(r))
        end
    end
    return false, string.format("verify failed target=%s %s", tostring(plan.slot.pos), tostring(r))
end
local function formation_eval_fix()
    if not formation_place or not available_dump then
        tr("外援：编队评估跳过（旧 DLL 或没有 available_dump）")
        return
    end
    local slots = read_party_slots()
    if #slots == 0 then
        tr("外援：编队评估跳过（读不到槽位）")
        return
    end

    local members = party_members(slots)
    local total = party_total(slots)
    local role_count, front, back = {}, 0, 0
    for _, s in ipairs(members) do
        local meta = helper_meta(nil, s.mid)
        local r = meta.role or "unknown"
        role_count[r] = (role_count[r] or 0) + 1
        if s.pos <= 2 then front = front + 1 else back = back + 1 end
    end
    local parts = {}
    for k, v in pairs(role_count) do parts[#parts + 1] = k .. "=" .. tostring(v) end
    table.sort(parts)
    local avail = available_chars()
    tr("外援：编队评估 非支援=%d 总人数=%d 前排=%d 后排=%d avail=%d roles=%s",
        #members, total, front, back, #avail, table.concat(parts, ","))

    local plan = team_plan(avail, slots, {
        mode = "formation",
        allow_fill = true,
        allow_replace = true,
        margin = MAZE.formation_replace_margin or 0,
    })
    tr("外援：team_plan action=%s reason=%s cand=%s slot=%s gain=%s",
        tostring(plan.action), tostring(plan.reason),
        tostring(plan.candidate and plan.candidate.char_id or "-"),
        tostring(plan.slot and plan.slot.pos or "-"),
        tostring(plan.gain or "-"))
    if plan.action ~= "fill" and plan.action ~= "replace" then return end

    tr("编队评估：action=%s slot=%s reason=%s cand=%s(%s) gain=%s",
        tostring(plan.action), tostring(plan.slot and plan.slot.pos), tostring(plan.reason),
        tostring(plan.candidate and plan.candidate.name), tostring(plan.candidate and plan.candidate.mid),
        tostring(plan.gain or "-"))
    local ok, msg = team_apply(plan)
    tr("外援：team_apply %s -> %s", tostring(ok), tostring(msg))
end
local function handle_helper_formation()
    block_rules(true)
    handling = "外援编队"
    if helper_stage ~= "formation" then helper_stage = "formation" end
    if S.helper_placed or S.helper_skipped then
        tr("外援：支援已处理（placed=%s skipped=%s），跳过二次编队评估，直接确定",
            tostring(S.helper_placed or false), tostring(S.helper_skipped or false))
        S.helper_placed = false
        S.helper_skipped = false
        helper_stage = nil
        click("Root Lifetime Scope/Layout Manager/Foreground Canvas/SafeArea/GameUi/Organization/RightDown/OKButton")
        wait(1.0)
        release("外援")
        return
    end
    formation_eval_fix()
    tr("外援：编队界面残留（选择外援），点确定返回")
    click("Root Lifetime Scope/Layout Manager/Foreground Canvas/SafeArea/GameUi/Organization/RightDown/OKButton")
    for i = 1, 12 do
        wait(0.5)
        if not helper_formation_present() then break end
    end
    if helper_formation_present() then
        tr("外援：点了确定仍在编队界面")
        helper_stage = "hold"
    else
        helper_stage = nil
    end
    release("外援")
end

local function handle_helper()
    if helper_stage == "hold" then return end
    S.helper_placed = false
    S.helper_skipped = false
    block_rules(true)
    handling = "外援"
    helper_stage = "option"

    -- 上次误开的「探索状况」浮窗会挡住按钮：先关掉
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        if p:find("MazeSearchStatusWindow", 1, true)
            and (p:find("Close", 1, true) or p:find("Scale Button", 1, true)) then
            click(p)
            wait(0.8)
            break
        end
    end

    -- 候选/类型槽是异步加载的：轮询到槽出现就立即继续，
    -- 不再固定死等 3 秒（之前面板会明显卡一下）。
    local waited = 0
    while waited < 3.0 do
        if helper_decision_present() or #helper_type_slots() > 0 then break end
        wait(0.3)
        waited = waited + 0.3
    end
    if capture then pcall(capture, "外援_进入") end

    if helper_decision_present() then
        tr("外援：进入时已经是角色选择界面")
        handle_helper_decision()
        return
    end

    local slots = helper_type_slots()
    table.sort(slots, function(a, b) return (a.x or 0) < (b.x or 0) end)
    local labels = {}
    for _, b in ipairs(slots) do labels[#labels + 1] = tostring(b.label) end
    trv("外援：属性/类型槽 %d 个（%s）", #slots, table.concat(labels, "/"))

    -- 池决策：先用 own/club 预评分选“想要的角色质量最高”的类型/属性池；
    -- 没有快照时退回原来的优先级。
    ensure_own_chars()
    ensure_club_chars()
    -- 若能读到当前编队，刷新一次 party_mids，池评分时排除已编队角色。
    local party_now = read_party_slots()
    if #party_now > 0 then remember_party_mids(party_now) end
    local TYPE_ORDER = { "Physical", "EN", "Agility" }
    local by_type = {}
    for i, b in ipairs(slots) do
        local t = TYPE_ORDER[i]
        if t then by_type[t] = { b = b, i = i } end
    end
    local priority = MAZE.helper_type_priority or TYPE_ORDER
    local order, seen = {}, {}
    local chosen, chosen_val, chosen_sc, chosen_is_attr = choose_pool(slots)
    if chosen then
        order[#order + 1] = { b = chosen, label = tostring(chosen_val), score = chosen_sc }
        seen[chosen.path] = true
        tr("外援：预评分池首选 %s（分=%.1f）", tostring(chosen_val), chosen_sc or -1)
    end
    for _, t in ipairs(priority) do
        local ent = by_type[t]
        if ent and not seen[ent.b.path] then
            order[#order + 1] = { b = ent.b, label = t }
            seen[ent.b.path] = true
        end
    end
    for _, b in ipairs(slots) do
        if not seen[b.path] then
            order[#order + 1] = { b = b, label = "?" }
            seen[b.path] = true
        end
    end
    for _, ent in ipairs(order) do
        tr("外援：池决策 -> %s（%s）", tostring(ent.label), tostring(ent.b.label))
        click(ent.b.path)
        local hit = false
        for k = 1, 20 do
            wait(0.5)
            if helper_decision_present() then hit = true; break end
        end
        if hit then
            tr("外援：进入角色选择")
            if capture then pcall(capture, "外援_角色选择_进入") end
            local pool_is_attr, pool_val = nil, nil
            if chosen and ent.b.path == chosen.path then
                pool_is_attr, pool_val = chosen_is_attr, chosen_val
            end
            handle_helper_decision(pool_is_attr, pool_val)
            return
        end
        tr("外援：%s 槽没有进入角色选择", tostring(ent.label))
        if not MAZE.helper_try_all_types then break end
    end

    -- boss 支援的列表可能更慢：再等 3 秒抓一次
    wait(3.0)
    if capture then pcall(capture, "外援_空_等待后") end
    if helper_decision_present() then
        handle_helper_decision()
        return
    end

    tr("外援：没有可借角色，停留（helper_auto_leave=%s）", tostring(MAZE.helper_auto_leave))
    if MAZE.helper_auto_leave then
        helper_leave_any()
        wait(1.0)
    else
        helper_stage = "hold"
    end
    release("外援")
end
