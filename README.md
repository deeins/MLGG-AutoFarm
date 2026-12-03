# MLGG AutoFarm

《MUV-LUV GIRLS GARDEN X》（マブラヴ ガールズガーデン）迷宫自动化的 BepInEx 插件 + Qt 配置器。

![配置器界面](docs/screenshot-configurator.png)

> **本项目的定位**：把"点按钮"这类重复操作自动化，并把**业务逻辑做成可热更新的 Lua 脚本**，
> 改策略不用重新编译、不用重启游戏。

---

## 功能特性

| 模块 | 能力 |
|---|---|
| **迷宫循环** | 自动进副本 → 跳过战斗 → 选遗物 → 选路线 → 结算，循环 N 轮 |
| **区域切换** | 自动检测当前区域，与配置不符时打开区域选择并滚动定位到目标区域 |
| **调装商店** | 按优先级购买每日商品 / 类型装备 / 圣遗物 / 采掘，自动选倍率，余额灌入等级商品 |
| **异常处理** | 战斗失败（DEFEAT）提醒但不中断；界面卡死自动停止；余额/次数不足正确收尾 |
| **配置器** | Qt 图形界面，拖动排序优先级、分层全选、实时状态、结束提醒（弹窗 + 任务栏闪烁） |
| **热更新** | Lua 逻辑、规则文件、配置文件都支持改完即生效 |

---

## 工作原理

```
┌────────────────────────────┐
│ Qt 配置器                   │  写 config.json / armed.txt，读 status.json
└──────────┬─────────────────┘
           │ 文件通信
┌──────────▼─────────────────┐
│ BepInEx 插件（C#）          │  进程内扫描 Unity UI、点击按钮、解析数据
│  扫描 → 规则 → 脚本         │
└──────────┬─────────────────┘
           │ 热更新
┌──────────▼─────────────────┐
│ Lua 脚本（logic.lua）       │  区域选择、商店购买策略
└────────────────────────────┘
```

**关键点**：插件不截图、不做 OCR，而是直接操作游戏进程内的 Unity 组件
（`Button` / `TMP_Text` / `Scrollbar` / `Image`），所以速度与稳定性远高于图像识别方案。

详细架构见 [`docs/00-INDEX.md`](docs/00-INDEX.md)。

---

## 目录结构

```
.
├── plugin/                 BepInEx 插件（C#）
│   ├── src/                 引擎源码
│   ├── libs/                第三方依赖（需自行下载 MoonSharp）
│   └── AutoFarm.csproj
├── script/
│   └── logic.lua            ★ 业务逻辑（区域/商店），热更新
├── configurator/            Qt 图形配置器
│   ├── src/
│   ├── res/
│   └── build.bat
├── config-sample/
│   ├── config.json          示例配置
│   └── rules.txt            迷宫流程规则
├── tools/
│   ├── swap_plugin.ps1      部署插件（等游戏退出后拷贝）
│   └── sync_scripts.ps1     同步 Lua 脚本到插件目录
└── docs/                    架构 / API / 规则 / 流程 / 扩展指南
```

---

## 环境要求

| 依赖 | 版本 | 用途 |
|---|---|---|
| .NET SDK | 6.0+ | 编译插件 |
| BepInEx | 6.0.0-be.793（IL2CPP, win-x64） | 插件宿主 |
| Qt | 6.5+（MSVC 2022 64bit） | 编译配置器 |
| Visual Studio | 2022（含 MSVC 生成工具） | 编译配置器 |

> 插件目标框架 `net6.0`；配置器为 C++17 + Qt Widgets。

---

## 快速开始

### 1. 安装 BepInEx

把 [BepInEx 6 IL2CPP win-x64](https://github.com/BepInEx/BepInEx/releases) 解压到游戏根目录，
先启动一次游戏让它生成目录结构。

### 2. 获取依赖 MoonSharp

插件用 [MoonSharp](https://www.nuget.org/packages/MoonSharp/2.0.0) 执行 Lua。
由于体积和许可证原因**不随仓库提供**，请自行下载并放到 `plugin/libs/`：

```powershell
# 用 nuget 下载后解压，取出 lib/netstandard1.6/MoonSharp.Interpreter.dll
Invoke-WebRequest 'https://www.nuget.org/api/v2/package/MoonSharp/2.0.0' -OutFile moonsharp.zip
Expand-Archive moonsharp.zip -DestinationPath moonsharp
Copy-Item 'moonsharp/lib/netstandard1.6/MoonSharp.Interpreter.dll' 'plugin/libs/'
```

### 3. 编译插件

```powershell
cd plugin
dotnet build -c Release -o ..\build
```

### 4. 部署

把 `build/` 里的 DLL 和 `script/logic.lua`、`config-sample/*` 一起放进：

```
<游戏目录>/BepInEx/plugins/AutoFarm/
```

或者用仓库里的脚本（会自动等游戏退出后再拷贝，避免文件占用）：

```powershell
powershell -ExecutionPolicy Bypass -File tools\swap_plugin.ps1
```

### 5. 编译配置器（可选）

```powershell
cd configurator
build.bat
```

没有 Qt 环境时，直接改 `config.json` 也能用。

### 6. 使用

1. 启动游戏，进入迷宫主界面
2. 打开配置器，设置**区域**、**循环次数**、**商店优先级**
3. 点「开始」
4. 想暂停就点「暂停」，想彻底停下点「停止」

> 每次启动游戏都是"未开始"状态，必须手动点「开始」。

---

## 配置说明

### 刷取设置

| 项 | 说明 |
|---|---|
| 循环次数 | 跑几轮迷宫 |
| 区域 | 目标区域（1~200），与游戏当前区域不符时会自动切换 |

### 商店策略

四个大类按顺序执行，每个大类下可排序子类，子类下可排序商品。

| 大类 | 购买规则 |
|---|---|
| **每日** | 按「今日购买次数」实时值，用权重（占比）分配给组内商品 |
| **类型装备** | 目标等级 / 满级，自动选倍率（×1 / ×10 / MAX） |
| **圣遗物** | 同上 |
| **采掘** | 同上（无子类） |

- **是否刷取**：每个大类、子类、商品都有独立开关，支持分层全选
- **优先级**：拖动 `⠿` 手柄调整顺序
- **权重**：每日类商品用「占比」列，默认 100（= 平均分配）

### 停止条件

1. 所有购买项已达标
2. 循环次数跑完
3. 货币清空后离开商店
4. 余额清不掉或没有可买商品时停在商店
5. 同一按钮连点 4 次界面无变化（游戏请求失败）

---

## 热更新

| 文件 | 生效方式 |
|---|---|
| `logic.lua` | 保存后点「停止」→「开始」重载（无需重启游戏） |
| `rules.txt` | 保存后 1 秒内自动生效 |
| `config.json` | 保存后 1~2 秒自动生效 |
| 插件 DLL | **需要重启游戏** |

改完 Lua 建议先自检语法：

```powershell
# 需要先编译 tools/luacheck 或使用自己的 Lua 解释器
lua -e "assert(loadfile('script/logic.lua'))"
```

---

## 常见问题

**Q：点了「开始」但游戏没动？**
A：确认 `BepInEx/plugins/AutoFarm/armed.txt` 已生成。另外标题界面进入游戏可能因游戏自身网络等待 1~3 分钟，与插件无关。

**Q：区域自动切换失败？**
A：看日志里的 `找到区域 X @ v=...`。滚动定位失败时会自动全范围扫描兜底；仍失败会停止并等待手动处理。

**Q：商店买不了？**
A：日志会写明原因：`找不到购买按钮`（商品名不匹配）、`没买成（连续 2）`（余额/次数不足）、`该子类可购买次数为 0`（当天次数用完）。

**Q：游戏卡在某个界面？**
A：看 `BepInEx/LogOutput.log` 和游戏目录的 `Player.log`。常见原因是游戏的服务器请求失败（`PostApiMazeCommand`），此时插件会自动停止。

---

## 已知限制

- 商品名必须与游戏内完全一致，异体字/括号差异会导致匹配失败
- 敏捷型的商品与常见的物理型/EN型命名不同，需确认配置
- 只能读取"经验进度条比例"，读不到具体经验数值
- 余额小于商品单价时无法清空（游戏机制）

---

## 免责声明

本项目仅供**学习与个人研究**使用，用于自动化重复操作。
使用前请确认不违反游戏的用户协议；因使用本工具导致的任何后果由使用者自行承担。

---

## License

MIT
