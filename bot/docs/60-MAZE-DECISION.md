# 迷宫决策层（maze/90_tick.lua `maze_tick()`）

这是 2026-12 新增的**决策层**：`rules.txt` 负责固定流程（跳过战斗、结算、离店），
「选哪条路线 / 选哪张遗物」由 `bot/scripts/maze/` 下的模块接管，
入口是 `maze/90_tick.lua` 的 `maze_tick(s)`（由 `logic.lua` 的 `run()` 按 `dungeon()` 分流）。

决策全部是 Lua，改完存盘即生效（不用重编译插件）；只有读取原语变了才需要重编译。

> 三张评分表（遗物 / 路线 / 角色）不在 Lua 里手改：改 `bot/data/scoring/*.xlsx` 后跑导入脚本，
> 见 [75-SCORING-TABLES.md](75-SCORING-TABLES.md)。

---

## 1. 引擎提供了什么

`run()` 由 `Runner.Tick` 每轮驱动（armed 且不在区域校验/商店流程中），可以 `wait()`。
新增的读取原语（`LuaHost.cs`）：

| API | 用途 |
|---|---|
| `text_items()` | 带路径的文本列表 → 按节点区分 5 个角色的 HP%、深度、遗物名/描述 |
| `buttons()` | 当前界面所有按钮（label / path / 是否可点 / 屏幕坐标） |
| `click_at(nx, ny)` | 归一化坐标射线点击（卡片不是 Button 时的兜底） |
| `fill(path)` | Image.fillAmount（血条/能量条） |
| `capture(tag)` | 把当前界面完整结构写到 `dist/capture_<tag>.txt` |
| `clock()` / `viewport()` | 去抖计时 / 屏幕像素尺寸 |

同时修了一个旧 bug：`block_rules(true)` 以前只是设了个没人读的字段，现在 `RunRules`
入口会真的 return，于是脚本可以独占控制权。

---

## 2. 决策读到的界面数据（实测）

| 数据 | 节点 |
|---|---|
| 队伍 HP% | `.../StatusLayout/Layout/CharacterIconContainer (n)/Hp/Text (TMP)` → `95%` |
| 队伍 EX% | 同上 `/Ex/Text (TMP)` |
| 迷宫深度 | `.../ProgressPercent/ProgressText` → `<size=50>9</size>/15` |
| 遗物候选 | `MazeRelicSelection/.../Relics/Container/RelicCard (n)/Container/HeadText`（名字）+ `Detail/DetailText`（描述） |
| 已持有遗物 | `.../StatusLayout/Layout/ScrollView Variant Relic/Content/<n>`（只有图标与 ×N） |
| 路线分支 | `MazeRouteSelection/.../MapScrollView Variant/Content/<列>/Container/Layout/{Top|Center|Bottom}RputeMapCard [Variant]/BackImage/TextBack/Text (TMP)` |
| 当前已选路线 | `MazeRouteSelection/.../RouteCard/Container/HeadText` |

只有「当前节点」那一列的分支卡是 `interactable`，其它列点不动；点卡片后
`RouteCard/HeadText` 会刷新，再点右下 `RouteSelectButton` 确认。

> **踩过的坑（2026-12-04 03:54）**：`RouteCard/HeadText` 是文本，扫描 1.5 秒才刷新一次，
> 进新界面时它可能还是**上一条路线**的类型。当时 HP 100%、可点是 `Bottom/REST` 和
> `Top/BATTLE`，HeadText 却写着 `BATTLE`（残留），脚本据此直接点了「路线选择」，
> 结果确认的是 REST —— 看起来就是「莫名其妙跑去休息」。
> 现在的做法：**永远先点卡片**，再轮询等 HeadText 真的变成目标类型（最多 3 秒），
> 没变成就用坐标补点一次，然后才确认。

---

## 3. 评分规则

### 遗物（`RELIC_RULES`）

| 类型 | 关键词 | 基础分 | 修正 |
|---|---|---|---|
| revive | 复活/苏生/复生/再生/再起/不屈 | 90 | 均血 < 55% ×1.5 |
| growth | 成长/每场战斗/每次战斗/战斗后/累积/层数 | 55 | 前期 ×1.6、后期 ×0.25 |
| defense | 最大HP/护盾/减伤/受到伤害/防御/恢复/回复/治疗 | 45 | 均血 < 55% ×1.5 |
| offense | 攻击力/暴击/伤害/增幅/技能/AP | 40 | 后期 ×1.35 |
| economy | 龙宫矿/报酬/获得/掉落 | 25 | 残血时 ×0.6 |

多个类型命中就累加（例：`恢复50%HP` 同时吃 revive+defense）。
全都没命中 → 点 `relic_fallback`（默认第 3 张），保持旧行为。

### 路线（`MAZE.route_score`）

`EVENT 70 / REST 55 / BATTLE 50 / SHOP 45 / HELP 45 / BOSS_BATTLE 40 / RISKY_BATTLE 15`，再按队伍状态修正：

- RISKY：均血 ≥80 且最低血 ≥60 → +55；均血 <60 → -60；有复活类遗物 → +30
- REST：均血 <65 → +45；均血 ≥90 → -25
- BATTLE：均血 ≥70 → +15
- EVENT：均血 <45 → -10

**没有策略的类型默认不主动选**（`event_on` / `help_on` / `shop_on`，默认都 false）：
EVENT、外援（HELP）、迷宫内商店（SHOP）目前都没有评估逻辑，硬点等于替游戏做决定。
只剩这类分支时，脚本不点卡片，交回 `rules.txt` 点右下「路线选择」走游戏默认项。

> **踩过的坑（2026-12-04 10:52）**：`Top` 分支卡的节点名是 `TopRputeMapCard/BackImage`，
> **没有 ` Variant`**（Center/Bottom 才有）。旧解析按 `RputeMapCard Variant/BackImage` 匹配，
> 顶部那一行永远读不到，于是「只剩底部 HELP 可选」，外援就这样被选中了。
> 现在按 `RputeMapCard` + `/BackImage/TextBack/Text (TMP)` 匹配，三行都能读到。

---

## 4. 安全阀

| 机制 | 说明 |
|---|---|
| 超时 | 遗物界面 8s、路线界面 12s、事件界面 12s 没解决 → 交回 `rules.txt` |
| 次数上限 | 同一界面最多尝试 4 次，之后放行默认 |
| 路线校验 | 点完卡片轮询 HeadText 是否变成目标类型（≤3s），没变再按坐标补点，仍不行才按现状确认 |
| 异常隔离 | 每个 handler 用 `pcall`；`run()` 每轮再包一层，出错就 `block_rules(false)` |
| 连续出错 | 累计 8 次 → 决策循环退出，`rules.txt` 继续跑 |

---

## 5. 离线回归

决策逻辑可以脱离游戏测试：

```powershell
powershell -ExecutionPolicy Bypass -File research\mazesim\run.ps1
```

`research/mazesim/stub.lua` 模拟引擎 API（`screen/text_items/buttons/click/...`），
`driver.lua` 用抓下来的真实路径形状造界面，驱动 `run()` 并断言：

```
[PASS] 满血时选 EVENT
[PASS] 残血时选 REST
[PASS] event_on=false 时避开 EVENT
[PASS] 末期不选成长类
[PASS] 无关键词走保底
===== 结果：11 通过 / 0 失败 =====
```

改完 `maze/` 下的模块后先跑 `sync_scripts.ps1 -CheckOnly`，再进游戏，能省很多来回。

---

## 6. 迷宫事件（MazeEvent）

`screen()` 对事件界面只返回「未知」，Lua 按路径判定：
`GameUi/Maze/MazeEvent/`。结构（实测）：

| 阶段 | 节点 |
|---|---|
| 选项页 | `MazeEvent/Container/DecisionContainer/DecisionLayout/Selections/SelectionContainerN/SelectionN`（标签在 `.../Text`） |
| 结果页 | `MazeEvent/Container/OutcomeContainer/ButtonContainer/Button Variant Next` |

处理顺序**必须先判结果页**：结果页上仍然留着选项文字（例如「进行休息」），
先判选项页就会在结果页反复点选项（2026-12-04 03:49 实测卡了约 1 分钟）。

> 2026-12-06 补充：`OutcomeContainer` 有时是**隐藏的预加载层**——`CanvasGroup`
> `alpha=0 / blocksRaycasts=false`，里面的「下一步」按钮仍然 active、仍然有
> `SoundEffectOnClick`，所以点它会响音效但 `onClick` 不执行（`onClick` 持久监听=0）。
> 这时真正的动作在**可见的 SelectionN 选项卡**上（alpha=1）。必须先点选项，
> 点完 `OutcomeContainer` 才会变成 `alpha=1 / blocks=true`，再点「下一步」。
> 当前实现：`handle_event` 先点可见选项，再用 `event_option_done` 防止重复点，
> 最后点结果页 Next；诊断信息在 `actions.log` 的 `direct path=... cg[...]` 行。

`rules.txt` 的兜底规则同理，顺序写反会互相打架：

```ini
[rule]
id=event_outcome_next
has=OutcomeContainer/ButtonContainer/Button Variant Next
click=OutcomeContainer/ButtonContainer/Button Variant Next

[rule]
id=event_option_rest
has=进行休息
not=OutcomeContainer/ButtonContainer
click=进行休息
```

选项评分：命中「遗物/宝物/宝箱/龙宫矿/强化/获得/报酬」加分，
命中「休息/休整/睡眠/离开/放弃/撤退」减分，但队伍均血 <55% 时休息反而加 40 分。

> 只有一个选项的事件（例如「片刻安宁」只有「进行休息」）没有选择余地，只能点它。

## 7. 决策日志：`dist/maze.log`

BepInEx 的 `LogOutput.log` 每次启动都会被覆盖，所以关键判断额外落一份
`bot/dist/maze.log`（引擎 `trace()`，Lua 用 `tr()` 调用）：

```
[03:49:57.120] [maze] 事件结果页 → 下一步（均血 99%）
[03:50:12.332] [maze] 路线评分 BATTLE=65 REST=30 EVENT=70 | 深度 7/15 均血 99%
[03:50:12.334] [maze] 选路线 EVENT（分 70，当前 BATTLE）→ 点卡片
```

排「为什么选了某条路 / 某张遗物」时先看这个文件。

## 8. 刷取模式（固定次数 / 目标完成）

配置器的「刷取模式」来自 `config.json` 的 `loops_mode` 参数（`type=cycle`，
配置器按 JSON 直接渲染下拉框，不需要重编译 Qt 程序）：

| 值 | 行为 |
|---|---|
| `固定次数`（默认） | 和以前一样，`loops` 次跑完就停 |
| `目标完成` | 每轮商店结束后检查所有启用目标，全达成才停；`loops` 退化为**上限** |

「目标」的判定（[maze/20_shop.lua](../scripts/maze/20_shop.lua) `shop_targets_summary`）：

- 等级商品：当前等级 ≥ `targetLevel`（`maxLevel=true` 时看是否 LvMAX）
- 每日商品：当天「今日购买次数」买完就算完成
- 商店里根本没有的商品（未解锁 / 换期）：记为 `skip`，不计入目标，避免永远刷不完
- 矿不够导致没买到目标：记为未完成 → 继续下一轮

停止条件（按顺序）：

1. 目标全部达成 → 停止（提示「目标全部完成 x/y」）
2. 连续 **3 轮** 等级总和没有增长 → 停止，并列出未完成清单（防止目标不可达时死循环）
3. 达到 `loops` 上限 → 停止，并列出未完成清单

决策轨迹同样写进 `dist/maze.log`。

---

## 9. 已知缺口 / 下一步

1. **多选项事件**（`ItemSelection` / `HelpDecision`）还没有样本，当前按关键词打分，
   遇到新选项会把标签写进 `maze.log`，据此再调权重。
2. **遗物协同**：现在主要靠 `RELIC_TABLE`（人工评级）+ 单张卡描述关键词；
   「已持有遗物」面板只有图标和 ×N，读不到名字。
3. **调装商店**仍走 `shop()`，不受决策层影响。
