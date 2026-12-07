# Lua 脚本 API（logic.lua）

源码在 `bot/scripts/`（按模块拆分，入口是 `logic.lua`），由
`bot/tools/sync_scripts.ps1` 按 `bot/scripts/build_order.txt` 拼接成
`bot/dist/logic.lua` 后热生效。引擎用 MoonSharp（Lua 5.2 语法）执行。
模块说明见 [`bot/scripts/README.md`](../scripts/README.md)。

---

## 1. 入口函数

| 函数 | 何时被调用 | 说明 |
|---|---|---|
| `run()` | 每次扫描（armed 且不在区域/商店流程时） | **常驻协程**，主循环入口，可用 `wait()`；迷宫决策写在这里 |
| `area()` | 在「迷宫探索」界面且区域未校验时 | 作为**协程**运行，可用 `wait()` |
| `shop()` | 进入调装商店时（每次进店一次） | 作为**协程**运行，可用 `wait()` |
| `on_screen(name)` | 屏幕名变化时 | 普通函数，**不要**在里面 `wait()` |

四者都可选：不存在就跳过，回退到引擎内置实现。

> `run()` 是 2026-12 新增：`Runner.Tick` 每轮都会驱动它，因此可以在里面轮询 `screen()`，
> 遇到「路线选择 / 选遗物 / 事件」时自己点。它跑的时候如果想独占控制，用 `block_rules(true)`
> 暂停 `rules.txt`（引擎会在 `RunRules` 入口直接 return）。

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
| `click_direct(路径片段)` | 直接调用 `Button.onClick` / 切换 `Toggle`，绕过指针事件和父 `CanvasGroup` 的 `IsInteractable` 拦截；事件结果页的「下一步」用这个 |
| `can_click(路径片段)` | 该按钮当前是否可交互（**不可靠**，切页签瞬间可能读到旧状态） |

> 为什么有 `click_direct`：有些界面（迷宫事件结果页）的按钮父级 `CanvasGroup.interactable=false`，
> 指针点击会先触发 `SoundEffectOnClick`（能听到音效），但 `Button.OnPointerClick` 拒绝调用
> `onClick`。`click_direct` 直接 `onClick.Invoke()`，并在 `actions.log` 写一行
> `direct path=...` 记录 `IsInteractable` / `onClick` 监听数 / 父 CanvasGroup 状态。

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
| `block_rules(bool)` | 阻断/放行 `rules.txt`（引擎已实现：true 时不再跑规则） |

## 8.1 通用读取（迷宫决策用，2026-12 新增）

| API | 返回 | 说明 |
|---|---|---|
| `buttons()` | array | 当前界面所有 Button/Toggle：`{label, path, x, y, enabled, active}`（x/y 为屏幕像素坐标） |
| `click_at(nx, ny)` | bool | 在归一化坐标 (0~1) 做一次射线点击，用于「自身不是 Button、靠位置区分」的卡片 |
| `fill(路径片段)` | number | 该 Image 的 `fillAmount`（血条/能量条），找不到返回 -1 |
| `viewport()` | table | `{w, h}` 屏幕像素尺寸 |
| `clock()` | number | 引擎内部时钟（秒，`Time.unscaledTime`），用于去抖 |
| `capture(tag)` | string | 把当前界面（按钮/文本/Image 填充/滑条）写到 `dist/capture_<tag>.txt` |

`buttons()` 是迷宫决策的核心：路线卡片、遗物卡片、事件选项都能从 label + path 里认出来，
再用 `click()` / `click_at()` 点。`capture()` 用来摸清新界面结构——脚本里 `MAZE.capture`
开着时，每进一个新界面就自动抓一份。

---

## 9. 协程与等待要点

- `area()` / `shop()` 是协程，内部 `wait()` 会挂起，由引擎恢复。
- 文本扫描约 1.5 秒一次（界面签名变化后会立即补扫一次），**点击后立刻读往往读到旧值**，必须轮询等待：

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

## 10. 现有脚本结构（模块化）

源码按职责拆分；`sync_scripts.ps1` 按 `build_order.txt` 拼成一个 chunk：

```
bot/scripts/
├─ build_order.txt          # 拼接顺序
├─ shared/                  # 两个副本共用
│  ├─ 00_boot.lua           # 兼容层 / log / tr / 老 DLL 空实现
│  ├─ 10_util.lua           # norm / strip_tags / to_num / items_matching / ends_with / ui_has_path
│  └─ 20_recover.lua        # 网络错误 / 标题 / 掉线回首页
├─ maze/                    # 迷宫探索
│  ├─ 10_area.lua           # 区域选择 + area()
│  ├─ 20_shop.lua           # 调装商店 shop()
│  ├─ 30_on_screen.lua      # on_screen() 结算失败提醒
│  ├─ 40_config.lua         # MAZE 调参 + S 运行时状态 + maze_cfg()
│  ├─ 50_decision.lua       # 队伍/遗物/路线/事件评分 + handle_*
│  ├─ 60_scout.lua          # 战力侦察 / 结算侦察
│  ├─ 70_shop_floor.lua     # 迷宫内商店
│  ├─ 80_helper.lua         # 外援/支援选择
│  └─ 90_tick.lua           # maze_tick(s)
├─ battle/                  # 战斗副本
│  ├─ 10_combat.lua         # 跳过战斗 / 战斗诊断（迷宫也用）
│  └─ 20_tick.lua           # battle_tick(s)
└─ logic.lua                # 入口：run() + 分流 + 跨界面状态
```

`run()` 只做共用部分（截图/状态重置/网络弹窗），然后：

```lua
if dungeon() == "battle" then battle_tick(s) else maze_tick(s) end
```

> 模块不是独立的 `require` 文件，而是拼接进同一个 chunk；后面的模块可以直接引用
> 前面定义的 `local`。顺序见 `build_order.txt`，不要随意调换。

