# rules.txt —— 迷宫流程规则

文件位置：`bot/dist/rules.txt`（热加载，改完 1 秒内生效）

规则引擎每个扫描周期（约 0.5~3 秒）评估一次，**按文件顺序**取第一条满足条件且不在冷却中的规则执行。

---

## 1. 语法

```
[rule]
id=唯一标识
has=路径片段            (必填) 界面里存在包含该片段的按钮
not=路径片段            (可选) 界面里不存在包含该片段的按钮
hastext=文本片段        (可选) 存在包含该片段的文本
nottext=文本片段        (可选) 不存在包含该片段的文本
click=路径片段          (可选) 点击目标（按路径匹配）
clicklabel=文字         (可选) 点击目标（按按钮文字匹配）
index=数字              (可选) click 命中多个时取第几个（0 基）
wait=秒                 (默认 2.0) 点击后等待界面变化的最长时间
cooldown=秒             (默认 5.0) 同一规则两次执行的最小间隔
action=名字             (可选) 内置动作（预留）
```

匹配细节：

- `has` / `not` / `click` 都是**子串匹配**，大小写敏感
- `wait` 不是硬等待：界面一变化就提前继续，最长等 `wait` 秒
- 同一规则连续 4 次点击后界面无变化 → 引擎判定卡死，自动 `stop_all`

---

## 2. 现有规则（迷宫循环）

| id | 触发条件 | 动作 | 说明 |
|---|---|---|---|
| `title_start` | 存在 `Start/Title/.../StartButton` | 点它 | 标题界面进入游戏 |
| `leave_helper` | 存在 `MazeHelperSelection` | 点 `Button Variant Leave` | 外援选择后离开 |
| `leave_shop` | 存在 `GameUi/Maze/MazeShop/` | 点 `Button Variant Leave` | 迷宫内商店离开 |
| `route_confirm` | 存在 `RouteSelectButton` | 点它 | 路线选择确认 |
| `relic_pick` | 存在 `Relics/Container/RelicCard` | 点第 3 张卡 | 遗物三选一 |
| `battle_next` | 存在 `Result Navigation/Next Button` | 点它 | 战斗结算下一步 |
| `skip_battle` | 存在 `Skip Button` 且不在结算页 | 点它 | 跳过战斗 |
| `result_next` | 存在 `MazeSearchResult` | 点 `Button Variant Next` | 迷宫结算下一步 |
| `open_prep` | 存在 `Button Variant Preparation` | 点它 | 打开探索准备 |
| `sortie` | 存在 `Sortie Scale Button` | 点它 | 开始探索 |

> `result_next` 每触发一次，`_loops` 加一（完成一轮迷宫）。

---

## 3. 典型流程

```
标题
 └─(title_start)→ 迷宫主界面
      ├─ 区域未校验 → Lua area()（阻塞规则）
      └─(open_prep)→ 探索准备
           └─(sortie)→ 战斗中
                ├─(skip_battle)→ 战斗结算
                │    └─(battle_next)→ 遗物选择
                │         └─(relic_pick)→ 外援
                │              └─(leave_helper)→ 迷宫内商店
                │                   └─(leave_shop)→ 路线选择
                │                        └─(route_confirm)→ 下一场战斗 …
                └─ DEFEAT → 迷宫结算
                     └─(result_next)→ SEARCH RESULTS
                          └─(result_next)→ 调装商店（Lua shop()）
                               └─ 购买完成，停在此处等用户
```

---

## 4. 写新规则的建议

1. **优先用 `has` + `click`**，路径取最有辨识度的一段（通常是界面根节点名）
2. **务必设 `cooldown`**，否则同一界面会被反复点
3. `wait` 宁短勿长：它只是上限，界面变化会提前继续
4. 新界面先用 `current_buttons.txt` 看真实路径，别猜
5. 改完看 `actions.log` 确认命中：

```
[17:23:11.482] rule=route_confirm click="路线选择" path=".../RouteSelectButton" items=30
```
