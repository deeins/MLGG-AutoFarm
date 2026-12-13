# MLGG AutoFarm

《マブラヴ ガールズガーデン》的自动刷本辅助：自动过图、迷宫探索、商店购买、外援选择，
配一个 Qt 图形配置器，规则和配置全部热加载，改完不用重启游戏。

> **使用前请先阅读文末的[免责声明](#免责声明)。**
> 本项目与游戏官方无关；使用自动化工具可能违反游戏用户协议，并导致账号被警告或封禁。

![配置器截图](assets/preview.png)

## 功能

- **迷宫探索**：区域推进、路线选择、遗物选择、事件与休息、Boss 战支援
- **战斗副本**：主线关卡 / 模拟战斗自动循环，跳过战斗、结算推进，失败自动暂停
- **调装商店**：按类别优先级、百分比 / 目标等级、每日次数与龙宫矿预算自动购买
- **外援**：按角色优先级自动选人、编队、替换
- **配置器**：副本参数、商店策略可视化编辑，实时状态、运行日志面板
- **可编辑评分表**：遗物 / 路线 / 角色的分数用 Excel 维护（`bot/data/scoring/`），双击导入脚本生效
- **多版本 / 汉化适配**：官方简体中文、繁體中文、English、日文原版、第三方汉化的
  UI 文字先归一化再匹配，配置器可切换文本表；不会因为换了语言/汉化就点不到按钮
- **与汉化补丁共存**：BepInEx 共用同一个底座，安装/卸载只动自己的文件，
  检测到 MuvluvMod 等补丁时保留其插件和框架
- **热加载**：`rules.txt` / `config.json` / `logic.lua` / `textmap/*.json` 改完 1 秒内生效

## 快速开始（普通用户）

> 只需要 Windows 10/11 x64 + 游戏本体：.NET 运行时、VC++ 运行库都随包带了，不用另装。

1. 到 [Releases](../../releases) 下载 `MLGG-AutoFarm-v*-win-x64.zip`
2. 解压到游戏根目录（推荐；也可以放任意位置，运行 `install.bat -GameDir "..."` 指定游戏目录），
   双击 `AutoFarm\install.bat`
   （没装过 BepInEx 会自动装好，装过的不动；会自动建桌面快捷方式）
   也可以直接打开 `AutoFarmConfigurator.exe`，点标题栏的「未连接」按钮 →
   「连接游戏」，在弹窗里选 Steam / DMM / e服（手填根目录）→「安装」。
3. 从 Steam 启动游戏（第一次启动要等 BepInEx 生成 interop，1-5 分钟；之后很快）
4. 打开「AutoFarm 配置器」，选副本 → 点「开始」
   （装了日文版或汉化补丁时，底部「文本」保持「自动」即可；个别没匹配上的词见
   `bot/dist/textmap/README.md` 补表）

详细步骤和常见问题见压缩包里的 `README.txt`；卸载双击 `uninstall.bat`。

## 从源码构建

需要：.NET 6 SDK+、MSVC 2022、Qt 6.12（msvc2022_64）、BepInEx 6 IL2CPP 游戏目录。

路径不用手填：游戏目录、Qt、MSVC 都会自动探测（见 [RELEASE.md](RELEASE.md) 的「路径与环境变量」）。
换机器、或仓库不在游戏目录下时：

```powershell
$env:MLGG_GAME_DIR = "X:\SteamLibrary\steamapps\common\XXXX"   # 游戏根目录
$env:AF_QT         = "X:\Qt\6.12.1\msvc2022_64"                 # 探测不到 Qt 时
$env:AF_VCVARS     = "C:\...\VC\Auxiliary\Build\vcvars64.bat"   # 探测不到 VS 时
```

```powershell
# 只编插件
dotnet build bot\AutoFarm\AutoFarm.csproj -c Release -o bot\stage2

# 只编配置器
ui\QtConfigurator\build.bat

# 一条命令出发布包（编译 + 组装 + 校验 + zip + SHA256）
pwsh -File tools\release.ps1

# 和正式仓库（另一个 git repo）对比 / 同步 / 提交
pwsh -File tools\sync_to_repo.ps1 -Target E:\work\OtherWork\MLGG-AutoFarm
```

### 首次上手（克隆之后）

1. 游戏里先装一次 **BepInEx 6 IL2CPP (x64)**（装完就不用再管）。
2. 把插件目录接到本仓库——在 `BepInEx\plugins` 下建一个**目录联接**指向本仓库的 `bot\dist`：

   ```powershell
   pwsh -File tools\switch_plugin.ps1 -Mode dev
   ```

   这一步是热加载的来源：插件的 `logic.lua` / `rules.txt` / `config.json`
   和配置器读写的是**同一份**，改完 1 秒内生效，不用重装、不用重启。
3. 随时看当前加载的是哪一份、有哪些可切换目标：

   ```powershell
   pwsh -File tools\switch_plugin.ps1 -List
   ```

4. 改完 C# 要重新编译并部署（游戏运行时会锁 DLL，先退游戏）：

   ```powershell
   dotnet build bot\AutoFarm\AutoFarm.csproj -c Release -o bot\stage2
   Copy-Item bot\stage2\*.dll bot\dist -Force     # 或跑 bot\tools\deploy_enable.ps1（等游戏退出后部署）
   ```

开发版和正式版可以**共存**：`dist\release\MLGG-AutoFarm-v*\AutoFarm\bot\dist` 想留几份都行，
`-List` 会全部列出来，`-Mode release -ReleaseDir <目录>` 切到指定版本。切换只改联接指向，
不复制任何文件，所以两份数据不会互相污染。

> 游戏不在默认位置、自动探测不到时，加 `-GameDir "X:\...\游戏根目录"`（显式指定后不会再自动猜，
> 指错了会直接报错，避免误改别的游戏）。

### 调「连接游戏 / 安装 / 删除联接」时的权限问题

配置器是在谁的进程树里启动的，它的子 PowerShell 就继承谁的权限：

- **要装到真实游戏**：在资源管理器里**双击** `ui\QtConfigurator\build\AutoFarmConfigurator.exe`
  （或 `run.bat`、桌面快捷方式）。不要从被沙盒/受限的终端（例如本仓库的 agent 终端）启动，
  否则子进程对工作区外的游戏目录没有写权限，安装/删除联接会报 `Access denied`。
- **只想在工作区内调 UI**：不用碰真实游戏。先造一个假游戏目录：

  ```powershell
  pwsh -File tools\dev_game.ps1
  ```

  然后在配置器里选「连接游戏 → 其他 / 免安装版（e服）」，粘贴它打印的 `.tmp\devgame`
  路径，安装 / 删除联接 / 卸载都能完整走通；清理用 `pwsh -File tools\dev_game.ps1 -Reset`。

打包细节、图标怎么换、"不给源码"能做到什么程度：见 **[RELEASE.md](RELEASE.md)**。

## 目录结构

```
bot/
  AutoFarm/           C# 插件源码（BepInEx 6 IL2CPP）
  scripts/            Lua 模块，按 build_order.txt 合成 logic.lua
  data/scoring/       评分表源文件（遗物 / 路线 / 角色 xlsx，导入后生成 Lua）
  dist/               运行时目录（插件从 BepInEx 加载的就是这里）
    textmap/          多版本文本适配表（官方中文 / 日文 / 汉化 / 自定义）
  docs/               设计文档：引擎、脚本 API、规则语法、迷宫流程、评分表
  tools/              同步/部署/看门狗脚本
    scoring/          评分表导入/导出脚本
ui/QtConfigurator/    配置器（Qt6 Widgets，纯手写 UI）
packaging/            发布包里的安装脚本与用户说明模板
tools/                发布流水线（release.ps1）、工作区↔正式仓库对比同步（sync_to_repo.ps1）、BepInEx 随包生成、图标生成
third_party/          BepInEx 随包内容（二进制 gitignore）+ LGPL 许可证
assets/               图标与截图
research/             分析、模拟器、工具（不参与发布）
```

## 文档

- 整体索引：[bot/docs/00-INDEX.md](bot/docs/00-INDEX.md)
- 评分表（遗物 / 路线 / 角色）：[bot/docs/75-SCORING-TABLES.md](bot/docs/75-SCORING-TABLES.md)
- 脚本 API：[bot/docs/20-SCRIPT-API.md](bot/docs/20-SCRIPT-API.md)
- 规则语法：[bot/docs/30-RULES.md](bot/docs/30-RULES.md)
- 发版说明：[RELEASE.md](RELEASE.md)

## 免责声明

本项目是第三方技术研究与自动化实践，**与游戏开发商、发行商、运营商无任何关联**，未获其授权、认可或赞助。

- **用途**：仅供个人学习、技术研究与个人游戏环境下的自动化实践。本项目不包含游戏本体的任何资源、数据或密钥，不提供修改服务器数据、伪造网络通信或绕过技术保护措施/反作弊机制的功能。
- **用户协议**：使用自动化工具很可能违反游戏的用户协议/服务条款，可能导致账号被警告、封停或永久封禁。是否使用由你自行判断，**账号及由此产生的一切后果由使用者自行承担**。
- **合法来源**：使用者应自行通过合法渠道获得游戏本体，并遵守所在国家/地区的法律法规。
- **禁止用途**：不得用于商业用途、售卖、代练、工作室批量刷号、破坏游戏公平性（如排行榜、PvP、公会战）或任何侵犯他人合法权益的行为。
- **责任限制**：作者不对因使用、误用或无法使用本工具造成的任何直接或间接损失负责，包括但不限于账号处罚、数据丢失、设备损坏、时间损失。本项目按“现状”提供，不附带任何明示或默示的担保。
- **权利主张**：如权利人认为本项目内容侵犯其合法权益，请通过仓库 Issue 联系，核实后将及时删除或调整相关内容。
- **第三方组件**：发布包内置的 BepInEx 遵循 LGPL-2.1（许可证全文见 `third_party/LGPL-2.1.txt`，版权归 BepInEx 项目）。

继续使用或分发本项目，即视为已阅读并同意上述声明。
