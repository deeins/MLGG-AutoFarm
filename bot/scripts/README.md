# bot/scripts —— 模块化 Lua 源码

这里放 Lua 的**源码模块**。引擎实际加载的是 `bot/dist/logic.lua`，
它由 [`bot/tools/sync_scripts.ps1`](../tools/sync_scripts.ps1) 按
[`build_order.txt`](build_order.txt) 的顺序把本目录下的模块**拼接**而成。

## 为什么是“拼接”而不是 require

- 引擎（`LuaHost.cs`）只加载 `dist/logic.lua` 一个文件；改成运行时 `require`
  需要改 C# 并重启游戏。
- 拼接后仍然是一个 Lua chunk：**后面的文件可以直接引用前面定义的 `local`**，
  写法和原来的单文件完全一样，不需要 `require` / `module` / 改 DLL。
- 热加载不变：`sync_scripts.ps1` 重写 `dist/logic.lua`，引擎检测到 mtime 变化就重载。

> 这意味着模块**不能单独运行**，也**不能调整顺序后随意引用后面的 local**。
> 新增模块时，把它加到 `build_order.txt` 的正确位置即可。

## 目录结构

```
scripts/
├─ build_order.txt        # 拼接顺序（唯一需要手工维护的清单）
├─ logic.lua              # 入口：run() + 迷宫/战斗分流 + 界面切换状态
├─ shared/                # 两个副本共用
│  ├─ 00_boot.lua         # 兼容层、log/tr/trv、老 DLL 的 API 空实现
│  ├─ 10_util.lua         # norm / strip_tags / to_num / items_matching / ends_with / ui_has_path ...
│  └─ 20_recover.lua      # 网络错误、标题、掉线回首页（含 5s→15s→30s 重试）
├─ maze/                  # 迷宫探索专用
│  ├─ 10_area.lua         # 区域弹窗读取 + area() 校验
│  ├─ 20_shop.lua         # 调装商店购买
│  ├─ 30_on_screen.lua    # on_screen("迷宫结算") 失败提醒
│  ├─ 40_config.lua       # MAZE 调参表 + S 运行时状态 + maze_cfg()（路线参数会被导入脚本就地改数值）
│  ├─ 45_helper_meta.lua  # 角色评分表 HELPER_META + HELPER_SCORE_CFG（自动生成，勿手改）
│  ├─ 46_relic_mid.lua    # 遗物 masterId→分数/标签表（自动生成；按 ID 评分，名字翻译不影响）
│  ├─ 50_decision.lua     # 队伍读取、遗物/路线评分、事件、handle_*（RELIC_TABLE 是生成块）
│  ├─ 60_scout.lua        # 关卡准备战力侦察、结算侦察
│  ├─ 70_shop_floor.lua   # 迷宫内商店（龙宫矿买遗物）
│  ├─ 80_helper.lua       # 外援/支援选择
│  └─ 90_tick.lua         # maze_tick(s)：迷宫界面分流
├─ battle/                # 战斗副本专用
│  ├─ 10_combat.lua       # 跳过战斗 + 战斗诊断（maze 也会用）
│  └─ 20_tick.lua         # battle_tick(s)：战斗中跳过 / 掉线提示
└─ logic.lua              # 入口（最后一块）
```

## 改代码的流程

```powershell
# 1. 改 bot/scripts/ 下的某个模块
# 2. 合成 + 语法检查 + 部署到 dist/logic.lua
powershell -NoProfile -ExecutionPolicy Bypass -File bot\tools\sync_scripts.ps1

# 只看语法、不部署
powershell -NoProfile -ExecutionPolicy Bypass -File bot\tools\sync_scripts.ps1 -CheckOnly
```

然后在配置器里点「停止」再点「开始」（或重启游戏）。`dist/logic.lua` **不要手改**，
下次同步会被覆盖。

## 加一个新模块

1. 在本目录下新建 `.lua` 文件（建议按 `NN_名字.lua` 命名，NN 表示同目录内的顺序）。
2. 把它加到 `build_order.txt`：共享代码放前面，迷宫/战斗放中间，`logic.lua` 永远最后。
3. 运行 `sync_scripts.ps1 -CheckOnly`，确认没有 `SYNTAX:`。
4. 需要的话在 `maze_tick` / `battle_tick` / `run` 里调用它。

## 两个入口

- `run()` 在 `logic.lua`：所有副本共用的主循环，处理界面切换、截图、网络弹窗，
  然后按 `dungeon()` 分流到：
  - `maze_tick(s)`：`maze/90_tick.lua`
  - `battle_tick(s)`：`battle/20_tick.lua`
- `area()` / `shop()` / `on_screen(name)` 仍由引擎直接调用；
  `area()` 在 `maze/10_area.lua`，`shop()` 在 `maze/20_shop.lua`，
  `on_screen()` 在 `maze/30_on_screen.lua`。

## 注意

- `build_order.txt` 的顺序就是 Lua 的 `local` 作用域顺序：后面的文件能用前面的，
  前面的不能用后面的。新增/移动模块后如果运行时报 `attempt to call a nil value`，
  先检查是不是被引用方排在了引用方后面。
- **有些内容不是手写的**：`maze/45_helper_meta.lua` 整文件由 `bot/tools/scoring/char_apply.py` 生成；
  `maze/46_relic_mid.lua` 由 `relic_apply.py` 从 `relics.xlsx` 的 ID 列生成（按 masterId 评分，名字随版本变也不影响）；
  `50_decision.lua` 里的 `RELIC_TABLE` 标记块由 `relic_apply.py` 生成；`40_config.lua` 的路线参数由
  `route_apply.py` 就地改数值。改这些请改 `bot/data/scoring/*.xlsx`，说明见
  [docs/75-SCORING-TABLES.md](../docs/75-SCORING-TABLES.md)。
- `sync_scripts.ps1` 带 UTF-8 BOM，PowerShell 5.1 / 7 都可运行。
- 引擎 DLL 的改动仍然需要重编译 + 重启游戏；本目录只影响 Lua。
