# Lua 脚本 API（logic.lua）

脚本位于 `bot/scripts/logic.lua`（唯一真源），同步到 `bot/dist/logic.lua` 后热生效。
引擎用 MoonSharp（Lua 5.2 语法）执行。

---

## 1. 入口函数

| 函数 | 何时被调用 | 说明 |
|---|---|---|
| `area()` | 在「迷宫探索」界面且区域未校验时 | 作为**协程**运行，可用 `wait()` |
| `shop()` | 进入调装商店时（每次进店一次） | 作为**协程**运行，可用 `wait()` |
| `on_screen(name)` | 屏幕名变化时 | 普通函数，**不要**在里面 `wait()` |

三者都可选：不存在就跳过，回退到引擎内置实现。

---

## 2. 基础

| API | 返回 | 说明 |
|---|---|---|
| `log(msg)` | — | 写 BepInEx 日志（`[lua]` 前缀） |
| `screen()` | string | 当前屏幕名（见 10-ENGINE 的表格） |
| `wait(秒)` | — | 让出主线程，等待指定秒数（仅协程内可用） |

## 3. 点击

| API | 说明 |
|---|---|
| `click(路径片段)` | 点第一个路径包含该片段的按钮 |
| `click_label(按钮文字)` | 按按钮文字点 |
| `can_click(路径片段)` | 该按钮当前是否可交互（**不可靠**，切页签瞬间可能读到旧状态） |

## 4. 读取

| API | 返回 | 说明 |
|---|---|---|
| `text(路径片段)` | string | 第一个路径包含该片段的文本 |
| `texts()` | array | 当前界面所有文本（不含路径） |

## 5. 区域

| API | 返回 | 说明 |
|---|---|---|
| `area_current()` | int | 当前区域（解析 `AreaDigitsTexts`，**倒序拼接**） |
| `area_want()` | int | 配置里的目标区域 |
| `area_rows()` | array | 区域弹窗可见行 `{area, slot, path}` |
| `area_ok()` | — | 标记区域校验通过，放行迷宫规则 |

## 6. 滚动

| API | 说明 |
|---|---|
| `scroll(路径片段, 0~1)` | 设置普通 `ScrollRect` 的位置（区域弹窗**不适用**） |
| `scroll_info(路径片段)` | 查看 `ScrollRect` 状态 |
| `scrollbar(路径片段, 0~1)` | 设置滚动条（区域弹窗用这个，`LoopScrollRect`） |
| `scrollbar_info(路径片段)` | 查看滚动条状态 |

## 7. 商店

| API | 返回 | 说明 |
|---|---|---|
| `shop_rows(variant)` | array | 读某页签的商品行 |
| `cfg_shop()` | array | 配置里的商店策略 |
| `ore()` | int | 龙宫矿余额（启发式，可能 -1） |
| `daily_remain()` | int | 「今日购买次数」剩余（引擎侧解析） |
| `daily_raw()` | string | 该文本原文 |
| `multiplier()` | string | 当前倍率文本（`×1`/`×10`/`×MAX`） |
| `switch_multiplier()` | — | 点倍率按钮（循环 ×1→×10→MAX） |
| `leave_shop()` | bool | 点「完成」离开商店 |
| `loops_done()` / `loops_target()` | int | 已完成轮次 / 目标轮次 |

### `shop_rows` 每行字段

```lua
{
  index = 3,             -- 行序号（Content/<n>）
  name = "圣遗物【HP】",  -- 商品名（来自 /Name 节点）
  detail = "Lv10/90",    -- 状态文本
  level = 10, cap = 90,  -- 等级/上限
  maxed = false,         -- 是否 LvMAX
  value = 10,            -- 满级时返回 cap
  buy = "完整路径",       -- 购买按钮路径
  can_buy = true,        -- 按钮是否可交互（不可靠）
  held = -1,             -- 持有数（每日类）
  cost = 400,            -- 单次花费
  progress = 0.42,       -- 经验进度 0~1（-1 表示没有进度条）
}
```

页签变体名：`Daily` / `TypeEquipment` / `Artifact` / `Activity`。

## 8. 其他

| API | 说明 |
|---|---|
| `notice(msg)` | 提醒用户（非模态弹窗，**不停止**自动化） |
| `stop_all(reason)` | 停止自动化（弹模态窗） |
| `block_rules(bool)` | 手动阻断/放行迷宫规则 |

---

## 9. 协程与等待要点

- `area()` / `shop()` 是协程，内部 `wait()` 会挂起，由引擎恢复。
- 文本扫描约 1.5 秒一次，**点击后立刻读往往读到旧值**，必须轮询等待：

```lua
local function wait_rows(variant, timeout)
    local n = math.floor((timeout or 3.0) / 0.25)
    for i = 1, n do
        local rows = shop_rows(variant)
        if #rows > 0 then return rows end
        wait(0.25)
    end
    return shop_rows(variant)
end
```

- 判断"购买是否成功"要用 **矿余额是否减少**，不要用等级（存经验时等级不涨）。

---

## 10. 现有脚本结构

```
logic.lua
├── 工具函数        ore_now / mult_now / wait_rows / daily_available / row_by_name
├── 区域选择        visible_range / find_area_row / select_by_scrollbar / select_area
├── 倍率            ensure_multiplier（带缓存 cur_mult）
├── 购买原语        buy_once / buy_times / buy_until_level
├── 每日分配        split_by_weight（最大余数法）/ buy_daily
├── 分类购买        buy_sub / spend_rest
├── 入口            shop() / area()
└── 异常分支        on_screen()
```
