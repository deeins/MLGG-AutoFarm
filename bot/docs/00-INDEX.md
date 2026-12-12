# AutoFarm 文档索引

面向 MUV-LUV GIRLS GARDEN X（Unity 6 / IL2CPP）的迷宫自动化工具。
本目录是**唯一的架构说明入口**，其余旧文档已归档到 `legacy/`。

---

## 1. 整体分层

```
┌──────────────────────────────────────────────┐
│  Qt 配置器 (tool/ui/QtConfigurator)          │  用户界面，写 config.json、读 status.json
└───────────────┬──────────────────────────────┘
                │ 文件（config.json / status.json / armed.txt / pause.txt）
┌───────────────▼──────────────────────────────┐
│  BepInEx 插件 (bot/AutoFarm, C#)             │  引擎层：扫描 UI、点按钮、解析数据
│    Runner.cs      主循环 / 门控 / 规则执行    │  只有引擎能力变化时才需要重编译
│    Ui.cs          扫描 + 点击原语             │
│    ShopScreen.cs  商店行解析                  │
│    Rules.cs       rules.txt 解析              │
│    TextMap.cs     多版本文本归一化            │
│    LuaHost.cs     Lua 宿主 + 原语导出         │
└───────────────┬──────────────────────────────┘
                │ 热更新（改文件即生效）
┌───────────────▼──────────────────────────────┐
│  Lua 脚本 (bot/scripts/ → dist/logic.lua)    │  逻辑层：入口 run() + 迷宫/战斗分流
│    shared/  公共工具/恢复                     │  源码模块化，sync 时拼成一个 chunk
│    maze/    区域/商店/路线/遗物/外援/事件      │
│    battle/  跳过战斗/战斗副本循环              │
└───────────────┬──────────────────────────────┘
                │ 数据
┌───────────────▼──────────────────────────────┐
│  rules.txt        迷宫流程规则（屏幕→点击）   │
│  config.json      用户配置（优先级/目标/权重）│
│  data/scoring/    评分表（xlsx→导入生成 Lua） │
└──────────────────────────────────────────────┘
```

**分工原则**

| 层 | 负责 | 改动频率 | 生效方式 |
|---|---|---|---|
| Lua `scripts/` | 业务逻辑（迷宫/战斗分流、区域、购买、外援） | 高 | 改模块 → `sync_scripts.ps1` → 点开始/重启游戏后重载 |
| `data/scoring/*.xlsx` | 遗物 / 路线 / 角色评分表 | 中 | 双击 `导入*.cmd` → 自动 sync → 重载（见 [75](75-SCORING-TABLES.md)） |
| `rules.txt` | 固定流程（屏幕 → 点哪个按钮） | 中 | 1 秒内生效 |
| `config.json` | 用户配置 | 高 | 1~2 秒生效 |
| C# 插件 | UI 扫描/点击/解析原语 | 低 | 需重启游戏 |

---

## 2. 文档目录

| 文件 | 内容 |
|---|---|
| `10-ENGINE.md` | C# 引擎层：文件职责、扫描机制、点击方式、数据解析 |
| `20-SCRIPT-API.md` | Lua 可用的全部 API（含参数与示例） |
| `30-RULES.md` | `rules.txt` 语法与现有 10 条规则 |
| `35-TEXTMAP.md` | 多版本文本适配表：官方中文/日文/汉化切换、补词、与汉化补丁共存 |
| `40-MAZE-FLOW.md` | 迷宫流程状态机：屏幕识别 → 动作 → 异常分支 |
| `50-SHOP.md` | 调装商店购买策略（每日/等级/余额） |
| `60-MAZE-DECISION.md` | 迷宫决策层：路线/遗物怎么评分、安全阀、离线回归测试 |
| `70-MAZE-STRATEGY.md` | 迷宫高胜率打法笔记：机制、实测数据、评分依据 |
| `71-CHARACTER-ROLES.md` | 角色职责/类型/属性总览 |
| `72-ROLE-PRIORITY.md` | 按官方职介的角色总表与优先级（97 人） |
| `73-SUPPORT-STRATEGY.md` | 支援/外援选取策略：触发、评分、编成规则、待办 |
| `74-PRESCORE-PLAN.md` | 支援预评分与类型/属性池选择（规划） |
| `75-SCORING-TABLES.md` | **三张评分表**（遗物 / 路线 / 角色）：xlsx 维护 → 导入脚本 → Lua 的完整流程、字段说明、排障 |
| `76-SCORING-UI.md` | **评分表 UI 技术方案**（设计稿）：配置器内查看/编辑/排序/筛选/搜索，写回 xlsx 并一键应用 |
| `80-BETTER-MUV-PORTING.md` | 桌面端竞品 Better-Muv 的可移植逻辑（失败恢复/进度心跳/规则校验/离线回放） |
| `81-MOBILE-AUTOMAZE-PORTING.md` | 手机端 auto-maze 的可移植逻辑（单写者点击仲裁/期望态/锚点门控）与反例 |
| `82-FORMATION-DESIGN.md` | 编队/外援/商店对照与实现方案（界面路径、组件字段、三条路线） |
| `83-DYNAMIC-DECISION.md` | 动态决策：特征化观测、趋势/续航、先手可观测性、observe/decide 分离 |
| `84-ADAPTIVE-POLICY.md` | 自适应策略与撤退：参数化打分、赌博机选风格、(1+1)-ES 调参、撤退 EV 公式 |
| `85-TRAINING-PIPELINE.md` | 训练/实验流程：指标、ABAB、序贯判决、任务卡、夜间护栏 |
| `86-HELPER-SELECTION-REQUIREMENTS.md` | 外援选择判据：触发分级、池选择、净收益替换、保护规则、A/B 验收 |
| `88-MULTI-INSTANCE.md` | 多游戏实例、单 UI 设计：Variant / Instance / tab、免安装目录发现、状态隔离 |
| `89-I18N-PLAN.md` | 多语言 UI 适配：繁體中文 / English / 日本語，textmap 引擎、路线保护、覆盖测试 |
| `90-EXTENDING.md` | 扩展指南：加商品、加界面、加原语、加脚本 |

---

## 3. 目录约定

```
tool/bot/
├── AutoFarm/            C# 源码（引擎层）
│   ├── src/*.cs
│   ├── libs/            MoonSharp 等第三方 DLL
│   └── AutoFarm.csproj
├── scripts/             ★ Lua 逻辑源码（唯一真源，改这里）
│   ├── build_order.txt  模块拼接顺序
│   ├── logic.lua        入口（run / 分流）
│   ├── shared/          公共：兼容层/工具/恢复
│   ├── maze/            迷宫：区域/商店/决策/外援/事件
│   └── battle/          战斗副本：跳过/主循环
├── dist/                运行时目录（BepInEx 插件目录的 junction 目标）
│   ├── MLGG.AutoFarm.dll     构建产物
│   ├── MoonSharp.Interpreter.dll
│   ├── logic.lua             由 scripts/ 合成（自动生成，不要手改）
│   ├── rules.txt             迷宫流程规则
│   ├── config.json           用户配置（UI 写）
│   ├── status.json           状态回传（UI 读）
│   ├── armed.txt / pause.txt 运行开关
│   └── *.log / *.txt         诊断产物
├── stage2/              构建输出（部署前暂存）
├── data/                人工维护的数据
│   └── scoring/         ★ 三张评分表（xlsx，导入后生成 Lua）
│       ├── relics.xlsx      遗物评级
│       ├── routes.xlsx      路线评分
│       └── characters.xlsx  角色评分
├── docs/                本目录
│   └── legacy/          旧文档归档
├── logs/                历史日志归档（可选）
├── tools/               部署与同步脚本
│   ├── scoring/         ★ 评分表导入/导出脚本（.py）
│   ├── 导入*.cmd        遗物 / 路线 / 角色评分表的双击入口
│   ├── swap_plugin.ps1  关游戏后自动替换 DLL
│   └── sync_scripts.ps1 按 build_order.txt 合成 dist/logic.lua
└── archive/             历史归档（含 20261207_scoring_migration）
```

> `tool/research/`（**不在 `bot/` 下**）：逆向调研与离线工具 —— `luacheck`（Lua 语法检查）、
> `mazesim`（决策层离线回归）、`metainspect`、`train`。

---

## 4. 常用操作

| 要做的事 | 命令 / 做法 |
|---|---|
| 改商店/区域/外援逻辑 | 改 `scripts/maze/*.lua` → 运行 `tools/sync_scripts.ps1` → 点「开始」重载 |
| 改战斗副本 Lua（跳过/恢复） | 改 `scripts/battle/*.lua` / `shared/20_recover.lua` → 运行 `tools/sync_scripts.ps1` |
| 改公共工具 | 改 `scripts/shared/10_util.lua`（注意拼接顺序） |
| 加一个 Lua 模块 | 新建文件 → 加到 `scripts/build_order.txt` → `sync_scripts.ps1 -CheckOnly` |
| 改迷宫/战斗固定流程 | 改 `dist/rules.txt`，1 秒生效 |
| 改用户配置 | 用 Qt 配置器，或直接改 `dist/config.json` |
| 改引擎能力 | 改 `AutoFarm/src/*.cs` → `dotnet build -o stage2` → 关游戏后部署 |
| 改配置器样式/弹窗颜色 | 改 `ui/QtConfigurator/res/theme.qss` → `build.bat` 重编译 → 关掉配置器重开 |
| 看运行日志 | 配置器底部「日志」按钮：可切 `maze.log` / `actions.log` / `LogOutput.log`，每秒自动刷新；只有滚动条已经在底部时才跟随，往上翻不会被拉回去（也可取消「跟随最新」） |
| 改遗物评分表 | 编辑 `data/scoring/relics.xlsx` → 双击 `bot/tools/导入遗物评级.cmd`（先预览，按 y 写入） |
| 改路线评分表 | 编辑 `data/scoring/routes.xlsx` → 双击 `bot/tools/导入路线评分.cmd`；需要从 Lua 反向导出时用 `导出路线评分.cmd` |
| 改角色评分表 | 编辑 `data/scoring/characters.xlsx` → 双击 `bot/tools/导入角色评分.cmd`，生成 `scripts/maze/45_helper_meta.lua` |
| 部署插件 | `tools/swap_plugin.ps1`（等游戏结束后自动拷贝） |
| 语法自检 | `research/luacheck/out/luacheck.exe dist/logic.lua`（"nil value" 属正常，表示语法通过） |

**现有副本**：`迷宫探索`（maze，带商店）、`战斗副本`（battle，主线关卡 / 模拟战斗自动战斗，无商店）。

> Lua 源码是模块化的，但 `dist/logic.lua` 是 `sync_scripts.ps1` 按 `build_order.txt`
> 合成的**单文件 bundle**；不要直接改 `dist/logic.lua`。详见 [`scripts/README.md`](../scripts/README.md)。

---

## 5. 关键约束（踩过的坑）

1. **UNITY 对象扫描很贵**：场景切换时对象数会到 19 万，全量扫描会卡死主线程 → 已做自适应降频（`_scanMs`），但最慢 1.5 秒，保证 5 秒响应预算。
2. **文本扫描约 1.5 秒一次**：改完界面要等，不能立刻读 → 所有"点了再看"的地方都带轮询等待；界面签名一变会立刻补扫一次文本。
3. **倍率就是购买数量**：×1=买 1、×10=买 10、MAX=买满；按钮文字随之变化（购买/购买×10/最大购买），**不能当商品名**。
4. **区域数字节点是倒序的**：`AreaDigitsTexts/0` 是个位、`/2` 是百位。
5. **商店余额 `0` 时没有千分位**：不能用"带逗号"启发式判断余额。
6. **配置只在特定时机重载**：已改为每 1 秒检查 mtime。
7. **响应预算 5 秒**：组件出现且可点后，`actions.log` 的 `lat=` 应 ≤5 秒；超过会写 warning 并累加 `status.json.slowActions`。网络错误弹窗按 5s → 15s → 30s 递增等待，不抢点底层按钮。
8. **改 C# 引擎必须重启游戏**：`dist/MLGG.AutoFarm.dll` 运行时被锁，改完源码要 `dotnet build -o stage2`，关游戏后拷进 `dist`；`rules.txt` / `logic.lua` 是热加载。`tools/sync_scripts.ps1` 已加 UTF-8 BOM，PowerShell 5.1 / 7 都可运行（之前 5.1 会按 ANSI 解码报语法错误）。
