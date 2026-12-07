-- ============================================================
-- 热更逻辑脚本（保存即生效，不用重启游戏）
--   区域选择 + 调装商店购买
--
-- API：
--   log / screen / click / click_label / text / texts / wait
--   scroll / scrollbar / scrollbar_info
--   area_current / area_want / area_rows / area_ok / block_rules
--   shop_rows(variant) / ore_now() / daily_remain() / multiplier()
--   switch_multiplier() / can_click(path) / cfg_shop()
-- ============================================================

log("logic.lua 已加载")

-- ============================================================
-- 兼容层：插件版本可能比脚本旧，缺 API 时给空实现，避免 nil 调用把协程打断
-- ============================================================

if not item_done then item_done = function() return false end end
if not mark_done then mark_done = function() end end
if not notice then notice = function(msg) log("[notice] " .. tostring(msg)) end end
if not leave_shop then leave_shop = function() return false end end
if not stop_all then stop_all = function(msg) log("[stop] " .. tostring(msg)) end end

local VERBOSE = false

local function logf(fmt, ...)
    local ok, s = pcall(string.format, fmt, ...)
    log("[maze] " .. (ok and s or tostring(fmt)))
end

-- 关键决策：同时写 BepInEx 日志和 dist/maze.log（BepInEx 日志下次启动会被覆盖）
local function tr(fmt, ...)
    local ok, s = pcall(string.format, fmt, ...)
    local msg = "[maze] " .. (ok and s or tostring(fmt))
    log(msg)
    if trace then pcall(trace, msg) end
end

-- 详细日志：只在 MAZE.verbose=true 时写 BepInEx，不写 maze.log，避免刷屏/IO
local function trv(fmt, ...)
    if not VERBOSE then return end
    local ok, s = pcall(string.format, fmt, ...)
    log("[maze] " .. (ok and s or tostring(fmt)))
end


-- 你在 C# 里新加的 UI 读取 API：老插件没有时给空实现，避免 relic/route 逻辑报错
if not buttons     then buttons     = function() return {} end end
if not text_items  then text_items  = function() return {} end end
if not viewport    then viewport    = function() return 0, 0 end end
if not clock       then clock       = function() return 0 end end
if not capture     then capture     = function() return nil end end
if not fill        then fill        = function() return false end end
if not click_at    then click_at    = function() return false end end
