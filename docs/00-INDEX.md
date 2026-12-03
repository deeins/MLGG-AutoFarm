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
│    LuaHost.cs     Lua 宿主 + 原语导出         │
└───────────────┬──────────────────────────────┘
                │ 热更新（改文件即生效）
┌───────────────▼──────────────────────────────┐
│  Lua 脚本 (bot/scripts/logic.lua)            │  逻辑层：区域选择、商店购买
└───────────────┬──────────────────────────────┘
                │ 数据
┌───────────────▼──────────────────────────────┐
│  rules.txt        迷宫流程规则（屏幕→点击）   │
│  config.json      用户配置（优先级/目标/权重）│
└──────────────────────────────────────────────┘
```

**分工原则**

| 层 | 负责 | 改动频率 | 生效方式 |
|---|---|---|---|
| Lua `logic.lua` | 业务逻辑（区域、购买策略） | 高 | 保存即生效（armed 时） |
| `rules.txt` | 迷宫流程（屏幕 → 点哪个按钮） | 中 | 1 秒内生效 |
| `config.json` | 用户配置 | 高 | 1~2 秒生效 |
| C# 插件 | UI 扫描/点击/解析原语 | 低 | 需重启游戏 |

---

## 2. 文档目录

| 文件 | 内容 |
|---|---|
| `10-ENGINE.md` | C# 引擎层：文件职责、扫描机制、点击方式、数据解析 |
| `20-SCRIPT-API.md` | Lua 可用的全部 API（含参数与示例） |
| `30-RULES.md` | `rules.txt` 语法与现有 10 条规则 |
| `40-MAZE-FLOW.md` | 迷宫流程状态机：屏幕识别 → 动作 → 异常分支 |
| `50-SHOP.md` | 调装商店购买策略（每日/等级/余额） |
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
│   └── logic.lua
├── dist/                运行时目录（BepInEx 插件目录的 junction 目标）
│   ├── MLGG.AutoFarm.dll     构建产物
│   ├── MoonSharp.Interpreter.dll
│   ├── logic.lua             由 scripts/ 同步而来
│   ├── rules.txt             迷宫流程规则
│   ├── config.json           用户配置（UI 写）
│   ├── status.json           状态回传（UI 读）
│   ├── armed.txt / pause.txt 运行开关
│   └── *.log / *.txt         诊断产物
├── stage2/              构建输出（部署前暂存）
├── docs/                本目录
│   └── legacy/          旧文档归档
├── logs/                历史日志归档（可选）
├── tools/               部署与同步脚本
│   ├── swap_plugin.ps1  关游戏后自动替换 DLL
│   └── sync_scripts.ps1 把 scripts/*.lua 同步到 dist
└── research/            逆向调研产物（游戏内部数据模型调研）
```

---

## 4. 常用操作

| 要做的事 | 命令 / 做法 |
|---|---|
| 改购买策略 | 改 `scripts/logic.lua` → 运行 `tools/sync_scripts.ps1` → 点「开始」重载 |
| 改迷宫流程 | 改 `dist/rules.txt`，1 秒生效 |
| 改用户配置 | 用 Qt 配置器，或直接改 `dist/config.json` |
| 改引擎能力 | 改 `AutoFarm/src/*.cs` → `dotnet build -o stage2` → 关游戏后部署 |
| 部署插件 | `tools/swap_plugin.ps1`（等游戏结束后自动拷贝） |
| 语法自检 | `research/luacheck/out/luacheck.exe dist/logic.lua`（"nil value" 属正常，表示语法通过） |

---

## 5. 关键约束（踩过的坑）

1. **UNITY 对象扫描很贵**：场景切换时对象数会到 19 万，全量扫描会卡死主线程 → 已做自适应降频（`_scanMs`）。
2. **文本扫描约 1.5 秒一次**：改完界面要等，不能立刻读 → 所有"点了再看"的地方都带轮询等待。
3. **倍率就是购买数量**：×1=买 1、×10=买 10、MAX=买满；按钮文字随之变化（购买/购买×10/最大购买），**不能当商品名**。
4. **区域数字节点是倒序的**：`AreaDigitsTexts/0` 是个位、`/2` 是百位。
5. **商店余额 `0` 时没有千分位**：不能用"带逗号"启发式判断余额。
6. **配置只在特定时机重载**：已改为每 1 秒检查 mtime。
