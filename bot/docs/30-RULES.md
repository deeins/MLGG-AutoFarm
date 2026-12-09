# rules.txt —— 迷宫流程规则

文件位置：`bot/dist/rules.txt`（热加载，改完 1 秒内生效）

规则引擎每个扫描周期（约 0.5~1.5 秒）评估一次，**按文件顺序**取第一条满足条件且不在冷却中的规则执行。

---

## 1. 语法

```
[rule]
id=唯一标识
has=路径片段            (必填) 界面里存在包含该片段的按钮
not=路径片段            (可选) 界面里不存在包含该片段的按钮
hastext=文本片段        (可选) 存在包含该片段的文本
nottext=文本片段        (可选) 不存在包含该片段的文本
dungeon=副本id          (可选) 只在该副本生效（逗号分隔多个；不写=所有副本通用）
click=路径片段          (可选) 点击目标（按路径匹配）
clicklabel=文字         (可选) 点击目标（按按钮文字匹配，可单独用）
index=数字              (可选) click 命中多个时取第几个（0 基）
wait=秒                 (默认 0.8) 点击后等待界面变化的最长时间
cooldown=秒             (默认 1.5) 同一规则两次执行的最小间隔
delay=秒                (可选) 条件首次满足后先观察 N 秒再执行
action=名字             (可选) 内置动作：pause = 写 pause.txt 暂停
```

匹配细节：

- `has` / `not` / `click` 都是**子串匹配**，大小写敏感
- `wait` 不是硬等待：界面一变化就提前继续，最长等 `wait` 秒
- `cooldown` 只有在**同一屏**（界面签名代数没变）反复重试时才会按退避放大，且封顶 **4 秒**；
  流程走完一圈回到同一屏属于新一次交互，不受上一圈冷却影响
- **响应预算 5 秒**：组件出现且可点后，引擎最多 1.5 秒扫到、再加上冷却/延迟/点击等待，
  正常情况下应在 5 秒内完成点击。每条动作都会在 `actions.log` 写 `lat=`（实际延迟），
  超过 5 秒会写 warning
- 同一屏连续 4 次点击后界面毫无变化 → 进入 5 秒重试，之后 30 秒一次共 4 次，
  仍无响应才 `stop_all`（给网络问题留出更长的等待）
- `hastext` / `nottext` / `clicklabel` 看到的文本**已经过 textmap 归一化**：
  日文「クエスト開始」、汉化「开始战斗」在匹配前都会变成官方中文「开始关卡」。
  所以这里继续写官方中文即可；个别没覆盖的词看 `bot/dist/textmap/textmap_miss.txt`
  补 `custom.json`，不要为每个版本复制一份 rules.txt。切换见 [35-TEXTMAP.md](35-TEXTMAP.md)。

---

## 2. 现有规则（迷宫循环）

| id | 触发条件 | 动作 | 说明 |
|---|---|---|---|
| `title_start` | 存在 `Start/Title/.../StartButton` | 点它 | 冷启动标题界面进入游戏 |
| `title_start_ingame` | 存在 `GameUi/Title/.../StartButton` | 点它 | 掉线/网络错误后从游戏内回标题 |
| `leave_shop` | 存在 `GameUi/Maze/MazeShop/` | 点 `Button Variant Leave` | 迷宫内商店离开 |
| `route_confirm` | 存在 `RouteSelectButton` | 点它 | 路线选择确认 |
| `relic_pick` | 存在 `Relics/Container/RelicCard` | 点第 3 张卡 | 遗物三选一 |
| `boss_result_next` | BOSS 战结算（有 `Boss Health Gauge`） | 等 6 秒后点下一步 | 给「支援」弹窗留时间 |
| `battle_next` | 存在 `Result Navigation/Next Button` | 点它 | 迷宫战斗结算下一步 |
| `result_next` | 存在 `MazeSearchResult` | 点 `Button Variant Next` | 迷宫结算下一步 |
| `open_prep` | 存在 `Button Variant Preparation` | 点它 | 打开探索准备 |
| `sortie` | 存在 `Sortie Scale Button` | 点它 | 开始探索 |

> `skip_battle` 与 `leave_helper` 已注释：跳过战斗/外援选择由 Lua
> （[`battle/10_combat.lua`](../scripts/battle/10_combat.lua) 的 `maybe_skip_battle` /
> [`maze/80_helper.lua`](../scripts/maze/80_helper.lua) 的 `handle_helper`）接管，
> 需要 BOSS 判定，规则层做不了。
>
> `result_next` 每触发一次，`_loops` 加一（完成一轮迷宫）。

---

## 3. 典型流程

```
标题
 └─(title_start)→ 迷宫主界面
      ├─ 区域未校验 → Lua area()（阻塞规则）
      └─(open_prep)→ 探索准备
           └─(sortie)→ 战斗中
                ├─ Lua maybe_skip_battle → 战斗结算
                │    └─(battle_next)→ 遗物选择
                │         └─(relic_pick)→ 外援（Lua handle_helper）
                │              └─(leave_shop)→ 路线选择
                │                   └─(route_confirm)→ 下一场战斗 …
                └─ DEFEAT → 迷宫结算
                     └─(result_next)→ SEARCH RESULTS
                          └─(result_next)→ 调装商店（Lua shop()）
                               └─ 购买完成，停在此处等用户
```

---

## 4. 写新规则的建议

1. **优先用 `has` + `click`**，路径取最有辨识度的一段（通常是界面根节点名）
2. **务必设 `cooldown`**，否则同一界面会被反复点；战斗类规则建议 ≤4 秒
3. `wait` 宁短勿长：它只是上限，界面变化会提前继续
4. 新界面先用 `current_buttons.txt` 看真实路径，别猜
5. 改完看 `actions.log` 确认命中与延迟（`lat=` 是「组件可点→实际点击」的秒数）：

```
[17:23:11.482] rule=route_confirm click="路线选择" path=".../RouteSelectButton" items=30 lat=0.52
```

---

## 5. 战斗副本（主线关卡 / 模拟战斗）

配置器左侧「副本」里选「战斗副本」，点「开始」即可。两条流程共用同一套规则：

| id | 触发 | 动作 |
|---|---|---|
| `net_ok` | `EmergencyModal` 网络错误弹窗 | 点「确认」回标题（旧 DLL 的兜底；新 DLL 由引擎直接处理） |
| `battle_main_start` | 主线关卡地图按钮文字「开始关卡」（同一按钮通关后会变成「播放剧情」） | 点它进入关卡准备；「播放剧情」不点 |
| `battle_sim_no_attempts` | 模拟战斗 toast「今日挑战次数已用尽/已用完」 | **直接暂停**，避免反复点「出击准备」 |
| `battle_sim_prep` | 模拟战斗关卡选择页 `Preparation Scale Button`（文字「出击准备」） | 点它进入关卡准备 |
| `sortie` | 关卡准备页 `Sortie Scale Button`（文字「出击」） | 开始战斗 |
| `battle_result_next` | 战斗结算 `Result Navigation/Next Button`（文字「下一步」） | 等 1.5 秒确认不是失败后点下一步 |
| `battle_levelup_close` | 指挥官/采掘等级提升弹窗 `LevelUpWindow/Button` | 点覆盖层关闭 |
| `battle_defeat` | 结算文本/图片出现失败 | **直接暂停**（写 `pause.txt`） |
| `story_play` / `story_choice` | 主线「播放剧情」按钮 / 剧情选项 | 自动剧情开启时：点播放剧情；选项默认选扫描到的第一个 |
| `story_menu` / `story_skip` | 剧情右上角展开按钮 / 展开后的 Skip | 先展开菜单，再点 Skip 快速过剧情 |
| `story_voice_off` | 剧情语音弹窗 | 选「无语音」 |
| `story_ok` | 剧情结束后的 `RewardModalWindow` OK | 点 OK 关掉确认弹窗 |
| `story_advance` | 剧情页无菜单/Skip 时的兜底 | 点全屏继续推进对白 |

战斗流程的时序（2026-12 调整，目标 5 秒内响应）：

| 规则 | wait | cooldown | delay |
|---|---|---|---|
| `battle_main_start` | 1.5 | 2.5 | — |
| `battle_sim_prep` | 1.5 | 2.5 | — |
| `sortie` | 1.5 | 3.5 | — |
| `battle_result_next` | 1.5 | 2.5 | 1.5 |
| `battle_levelup_close` | 1.0 | 2.0 | — |
| `battle_formation_ok` | 1.5 | 3.0 | — |

> 之前这些规则是 8~10 秒冷却，叠加引擎的指数退避（8→16→32→64 秒），
> 才会出现「打完一场停半分钟」的卡顿。现在冷却都 ≤4 秒，退避只在同一屏重试时生效。

要点：

- 这些规则都带 `dungeon=battle`，只在配置器选中「战斗副本」时生效；迷宫流程完全不受影响。
- **剧情默认手动**；只有配置器勾选「自动过剧情」后，`story_` 开头的规则才生效（引擎按 `storyAuto` 门控）。开启后自动选第一个选项、展开右上角菜单点 Skip、过完点 OK；关闭时其它点击规则用 `not=` 禁止点到底层按钮，自动化停在剧情页等待人工处理。
- `battle_result_next` 带 `delay=1.5`：结算页先等文本扫描，确认不是 `DEFEAT` 才点「下一步」；失败时上面的暂停规则/引擎异常检测会先命中。界面变化后文本会立即重扫，所以 1.5 秒足够。
- 结算页的 VICTORY/DEFEAT 是图片（`txt_result_*.png` / `bg_result_*.jpg`），引擎在结算页读 `ResultBackground` 组件，比较当前 sprite 与 `victoryBackground`/`defeatBackground`/`victoryLabel`/`defeatLabel`；识别到 defeat 会暂停。
- `battle_next` 已限定 `dungeon=maze`，不会抢在战斗副本的失败判断之前点掉结算页。
- 战斗副本没有商店，`activeDungeon=battle` 时引擎不会跑调装商店/区域校验。
- **模拟战斗次数用完**：`Preparation Scale Button` 在「今日还剩 0 次」时仍然报告可交互，
  游戏只会弹 toast。所以 Lua 会读 `TodaysRemainingContainer` 的「今日还剩 N 次」，
  N=0 时自动 `pause` 并提示；`battle_sim_no_attempts` 是 toast 的兜底规则。
- 网络错误（`EmergencyModal`）优先级最高，弹窗存在期间不执行其它规则，重试间隔 5→15→30 秒。

