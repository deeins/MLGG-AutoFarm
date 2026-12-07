# AutoFarm

> 文档入口已迁移到 **[docs/00-INDEX.md](docs/00-INDEX.md)**（分层说明、Lua API、规则语法、迷宫流程、扩展指南）。
> 下面的内容是早期速查，可能已过时。

---
# 自动刷副本工具（Muv-Luv Girls Garden）

## 目录结构

```
tool/
├─ bot/
│  ├─ AutoFarm/           插件源码（C# / BepInEx 6 IL2CPP）
│  │  ├─ AutoFarm.csproj
│  │  └─ src/             Plugin.cs / Runner.cs / Ui.cs / Rules.cs
│  ├─ dist/               运行时目录（游戏里通过目录联接加载）
│  │  ├─ MLGG.AutoFarm.dll
│  │  ├─ rules.txt        规则（热加载）
│  │  ├─ status.txt       实时状态
│  │  ├─ actions.log      动作日志
│  │  ├─ current_*.txt    当前界面按钮/文本快照
│  │  └─ ui_dump.txt      界面变化快照
│  ├─ docs/               设计与数据文档
│  ├─ tools/              构建/部署脚本
│  ├─ logs/               历史日志归档
│  └─ config.sample.json  配置示例（待接入）
└─ 流程示意截图/            游戏流程截图（用户提供）
```

## 构建

```powershell
$env:DOTNET_CLI_HOME="$PWD\.dotnet_home"; $env:NUGET_PACKAGES="$PWD\.nuget"; $env:TMP="$PWD\.tmp"; $env:TEMP="$PWD\.tmp"
cd bot\AutoFarm
dotnet build -c Release -o ..\stage2
```

构建产物在 `bot/stage2`。把 DLL 拷进 `bot/dist` 即可（**游戏运行时会锁住 DLL，必须先关游戏**）。

## 部署

游戏根目录 `BepInEx/plugins/AutoFarm` 是指向 `tool/bot/dist` 的目录联接：
改 `dist` 里的 DLL 就等价于改插件。删除该联接即可卸载插件。

BepInEx 本体（`winhttp.dll`、`BepInEx/`、`dotnet/`）装在游戏根目录，删掉这三项即完全还原。

## 使用

1. 正常从 Steam 启动游戏
2. 插件自动加载，读 `bot/dist/rules.txt`
3. 修改规则/配置无需重启游戏（1 秒内生效）
4. 想暂停：在 `bot/dist` 下新建 `pause.txt`；恢复：删掉它
5. 配置器左侧「副本」选「战斗副本」→ 点「开始」，即可自动刷主线关卡 / 模拟战斗
   （自动识别「开始关卡」/「出击准备」；失败 DEFEAT 自动暂停；剧情默认手动，可勾选「自动过剧情」）

## 关键路径（游戏内 UI）

- 迷宫入口：`GameUi/Maze/MazeTop/.../Button Variant Preparation`（探索准备）
- 关卡准备：`GameUi/QuestPreparation/.../Sortie Scale Button`（探索）
- 战斗：`Battle Component/.../Skip Button`
- 结算：`.../Result Navigation/Next Button`
- 遗物：`GameUi/Maze/MazeRelicSelection/.../RelicCard*/Container`（点卡片根节点）
- 路线：`GameUi/Maze/MazeRouteSelection/.../RouteSelectButton`（右下角确认）
- 调装商店：`GameUi/Maze/TuneUpStore/...`（详见 docs/SHOP-STRUCTURE.md）

## 文档

- `docs/DESIGN.md` — 整体方案与购买逻辑
- `docs/SHOP-STRUCTURE.md` — 调装商店 UI 结构
- `docs/UI-PLAN.md` — 配置界面方案（待选）

## 插件源码结构（v0.3）

| 文件 | 职责 |
|---|---|
| `Plugin.cs` | BepInEx 入口 |
| `Runner.cs` | 主循环：扫描 UI、规则引擎、状态输出、商店执行调度 |
| `Rules.cs` | rules.txt 解析 |
| `Ui.cs` | Unity UI 扫描（Button/Toggle/TMP 文本 + 路径 + 屏幕坐标）、指针事件派发 |
| `Config.cs` | config.json 读取（与 Qt 配置器同一份文件） |
| `ShopScreen.cs` | 调装商店解析：商品行（名字/等级/购买按钮）、今日次数、龙宫矿、倍率 |
| `Executor.cs` | 购买执行器：大类→子类→商品，自动倍率，买后重读等级校验 |

## 运行时文件（bot/dist）

| 文件 | 说明 |
|---|---|
| `config.json` | 配置器写、插件读（热加载） |
| `status.json` | 插件写、配置器读（每秒刷新） |
| `rules.txt` | 迷宫流程规则（热加载） |
| `logic.lua` | 由 `bot/scripts/` 模块合成（自动生成，不要手改） |
| `shop_exec.log` | 购买执行日志 |
| `actions.log` | 规则点击日志 |
| `armed.txt` | 存在 = 已点「开始」；插件每次游戏启动都会清掉它，必须手动开始 |
| `pause.txt` | 存在即临时暂停（配置器「暂停」按钮） |

### Lua 源码结构（bot/scripts）

Lua 按 `build_order.txt` 拆成多个模块，`tools/sync_scripts.ps1` 把它们拼成
`dist/logic.lua`（同一个 Lua chunk，跨模块可直接引用前面定义的 local）：

```
scripts/
├─ logic.lua          入口：run() + maze/battle 分流
├─ shared/            公共：兼容层 / 工具 / 网络与标题恢复
├─ maze/              迷宫：区域 / 商店 / 决策 / 侦察 / 外援 / 事件 / maze_tick
└─ battle/            战斗副本：跳过战斗 / battle_tick
```

详见 [`scripts/README.md`](scripts/README.md)。


