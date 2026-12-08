# 发版与打包说明

这份文档回答三件事：**GitHub 上的项目一般怎么发 release**、**这个项目怎么打包**、
**图标和"不给源码"分别能做到什么程度**。

---

## 一、GitHub 项目一般怎么发 release

标准的做法就四步，几乎所有项目（包括 BepInEx 插件）都这样：

1. 代码在仓库里，**二进制不进 git**（用 `.gitignore` 排除 `build/`、`dist/`、日志）。
2. 用 `git tag v0.4.0` 打一个版本标签，并推送。
3. 在 GitHub 上 **Releases → Draft a new release**，选择刚推的 tag，写更新说明
   （通常就是把 `CHANGELOG.md` 里对应那节贴上去）。
4. 把打包好的压缩包作为 **附件（Assets）** 传上去，再补一个 `SHA256SUMS.txt`
   方便别人校验下载是否完整。

GitHub 会为每个 release 自动生成 `Source code (zip)` / `Source code (tar.gz)` 两个附件——
**只要仓库是公开的，这两个附件就删不掉**。所以"完全不给源码"只有三种可行方案：

| 方案 | 做法 | 适合 |
|---|---|---|
| A. 私有仓库 | 仓库设为 Private，Release 仍然可以公开发附件 | 想彻底藏源码，自己单人开发 |
| B. 双仓库 | 源码放私有仓库，另开一个空的公开仓库专门放 Release 附件 | 想保留公开的 issue / 下载页 |
| C. CI 分离 | 私有仓库跑 GitHub Actions，构建后把 zip 传到公开仓库的 Release | 想要自动构建 + 公开下载 |

如果只是"不想让人一眼看到源码、不想把一堆中间产物传上去"，那其实**公开仓库 + 只提交源码、
二进制走 Release 附件**就够了——这也是大多数项目的做法。

其它常见的工程约定：

- 版本号用语义化版本 `主.次.补丁`（`0.4.0`），tag 写成 `v0.4.0`。
- 一个 `CHANGELOG.md` 记录每个版本改了什么。
- Release 附件命名带上平台：`MLGG-AutoFarm-v0.4.0-win-x64.zip`。
- 运行数据（日志、配置、抓包 dump）绝不提交，也不进压缩包。

---

## 二、这个项目的发布物长什么样

```
MLGG-AutoFarm-v0.4.0-win-x64.zip
└─ AutoFarm\
   ├─ AutoFarmConfigurator.exe          配置器（双击运行，无控制台窗口）
   ├─ Qt6Core.dll / Qt6Gui.dll / ...    Qt 运行库
   ├─ vcruntime140.dll / msvcp140*.dll  app-local VC++ 运行库（玩家不用另装）
   ├─ platforms\qwindows.dll            平台插件（缺了配置器起不来）
   ├─ styles\qmodernwindowsstyle.dll
   ├─ install.bat / install.ps1         安装：补 BepInEx + 建目录联接 + 快捷方式
   ├─ uninstall.bat / uninstall.ps1     卸载：删联接/快捷方式，BepInEx 按记录回滚
   ├─ README.txt                        用户说明（版本号/日期自动填）
   ├─ CHANGELOG.md
   ├─ build-info.json                   构建信息 + 每个文件的 SHA256
   ├─ bepinex\                          内置 BepInEx 6（没装过的玩家直接用）
   │  ├─ winhttp.dll                    Unity Doorstop
   │  ├─ doorstop_config.ini / .doorstop_version
   │  ├─ BepInEx\core\                  BepInEx 框架
   │  ├─ BepInEx\config\BepInEx.cfg
   │  ├─ dotnet\                        BepInEx 用的 .NET 运行时（66MB）
   │  ├─ LICENSE                        LGPL-2.1 全文
   │  ├─ NOTICE.txt / VERSION           来源与版本
   └─ bot\
      ├─ dist\                          插件运行数据（就是开发时的 dist 去掉垃圾）
      │  ├─ MLGG.AutoFarm.dll           C# 插件本体
      │  ├─ MoonSharp.Interpreter.dll   Lua 解释器
      │  ├─ logic.lua                   bot/scripts 合成的脚本（引擎只读这个）
      │  ├─ rules.txt                   界面规则
      │  └─ config.json                 默认配置
      ├─ scripts\                       Lua 模块源码（16 个模块 + build_order.txt）
      │  ├─ logic.lua                   入口模块（run()）
      │  ├─ shared\ maze\ battle\       功能模块
      │  └─ README.md                   模块说明
      └─ tools\sync_scripts.ps1         改完模块重新合成 dist\logic.lua
```

解压到**游戏根目录**，双击 `install.bat`，它会自动找到游戏、
在 `BepInEx\plugins` 下建一个指向 `AutoFarm\bot\dist` 的**目录联接**（junction），
这样配置器改的 `config.json` 和插件读的是同一份文件。

> 为什么用目录联接而不是直接复制：配置器读写的是 `AutoFarm\bot\dist\config.json`，
> 复制一份到 plugins 下就会有两份配置，改了不起作用。联接是零成本的，
> 卸载就是删链接，游戏和 BepInEx 都不动。

> 注意：联接存的是**绝对路径**。安装后移动/重命名 `AutoFarm` 会让联接断链
> （`plugins\AutoFarm` 变成空目录，插件不加载），在新位置重新跑一次 `install.bat`
> 即可修复——**只重建联接，BepInEx 与 interop 不动，下次启动不会重新生成**。
> 跨盘迁移游戏目录前只删联接（`rmdir` 不带 `/s`，或 `uninstall.bat -KeepBepInEx`）；
> 普通 `uninstall.bat` 会连 BepInEx/interop 一起删，导致下次启动重新生成。

### 脚本是模块化的，包里也带源码

Lua 不是单个文件：`bot/scripts/` 下是 16 个模块（`shared/` `maze/` `battle/`），
按 `build_order.txt` 拼成一个 chunk 写进 `bot/dist/logic.lua`，引擎只加载后者。
所以发布包**同时带上了模块源码和合成工具**：

```
AutoFarm\bot\
├─ scripts\                 ← 模块源码 + build_order.txt（+ README.md）
└─ tools\sync_scripts.ps1   ← 重新合成 dist\logic.lua（发布包内可直接跑）
```

这样在发布包上继续调脚本是按模块改的，而不是去改几百 KB 的合并文件：

```powershell
# 1. 改 AutoFarm\bot\scripts\maze\50_decision.lua
# 2. 重新合成（游戏里 1 秒内热加载，不用重启）
powershell -NoProfile -ExecutionPolicy Bypass -File AutoFarm\bot\tools\sync_scripts.ps1
```

- `sync_scripts.ps1` 就是仓库里那份，路径全靠 `$PSScriptRoot` 推导，所以挪到发布目录照样能用；
  发布包里没有 `research/luacheck`，它会自动跳过语法检查（只看文件是否存在）。
- 打包时会校验 `dist/logic.lua` 里包含 `build_order.txt` 列出的**每一个模块**的
  `-- ===== 模块名 =====` 标记。少一个就报错，避免发出"模块改了但 logic.lua 是旧的"这种包。
- `bot/dist/logic.lua` 仍然是自动生成的，**不要手改**（下次合成会覆盖）。

> 注意：发布目录里的 `bot/scripts` 是副本。你在开发目录里改模块后，要重新打包
> （或 `-DataOnly`）才会进到发布包；反过来在发布包里改的模块，下次重打包会被覆盖。

### 打包之后继续调脚本：三条路径

| 你想做的事 | 怎么做 | 生效方式 |
|---|---|---|
| 日常调脚本（自己的游戏在跑） | 改 `bot/scripts/...` → `bot\tools\sync_scripts.ps1` | 游戏 1 秒内热加载（改动打到 `tool\bot\dist`） |
| 把改动同步进发布包 | `tools\release.ps1 -DataOnly`（要 zip 就别加 `-SkipZip`） | 只刷新发布目录的数据/模块，不重编、不重拷 BepInEx |
| 测"我要发出去的那个包"本身 | `tools\switch_plugin.ps1 -Mode release` | 把 BepInEx 的联接指到发布目录，游戏加载的就是包里的东西 |

测完记得 `tools\switch_plugin.ps1 -Mode dev` 切回开发目录，否则你改 `tool\bot\dist`
游戏不会有反应（这是最容易踩的坑：两份数据长得一模一样，但联接只指向其中一份）。

`switch_plugin.ps1` 会先检查游戏是否在运行——运行中切换会让状态文件分叉到两个目录，
所以默认拒绝，确实要切加 `-Force`。加 `-List` 可以随时查看当前指向和所有可切换版本
（开发目录 + `dist\release` 下的每份发布包）。

### 内置 BepInEx 是怎么回事

玩家最容易卡住的一步就是"先装 BepInEx 6 IL2CPP"，所以包里直接带了一份：

- 内容：`winhttp.dll` + `doorstop_config.ini` + `.doorstop_version` + `BepInEx\core`
  + `BepInEx\config\BepInEx.cfg` + `dotnet\` + `BepInEx\unity-libs\`，
  **不含** `BepInEx\interop`、`cache`、`plugins`、日志。
- 为什么带 `unity-libs`：BepInEx 6 IL2CPP 首次启动要生成 interop，而生成它需要
  "Unity 基础库"——正常流程是从 `https://unity.bepinex.dev` 下载
  `<Unity 版本>.zip`（本作是 `6000.0.59.zip`，2.3MB → 71 个 `UnityEngine.*.dll`）。
  不带的话，玩家首启必须有网而且能连上那个域名，否则 BepInEx 起不来。
  **interop 本身（180MB）仍然必须本地生成**：它是按当前游戏程序集现场反编译出来的，
  版本一变就失效，所以永远不打包。
- 体积：81MB 原始（其中 unity-libs 9.1MB），zip 里大约 +37MB（总包 ~49MB）。
- 运行前置：Windows 10 / 11 x64 + 游戏本体，就这两条。**不需要 .NET**——
  `dotnet\` 是 BepInEx 自带的 .NET 6 运行时；**不需要 VC++ 运行库**——配置器要用的
  `vcruntime140*` / `msvcp140*` 以 app-local 方式随包（`build.bat` 从 VS 可再发行目录
  或 System32 拷进输出目录）。
- 行为：`install.ps1` 先检测
  - 已有 BepInEx 6 → 本体**完全不动**；只在缺 `BepInEx\unity-libs` 时补这一层；
  - 检测到 BepInEx 5.x → 拒绝安装并提示先清理（5 和 6 不能共存）；
  - 什么都没有 → 复制内置的那份，并写 `AutoFarm\.bepinex-installed.json` 记录版本和路径。
- 卸载：有记录文件才回滚；回滚前会检查 `BepInEx\plugins` / `BepInEx\config` 里
  有没有**别人**的东西，有就保留 BepInEx（只卸插件），避免误删你另外装的 mod。
- 升级：BepInEx 换版本后重跑 `tools\make_bepinex_bundle.ps1` 再打包即可，
  `VERSION` / `NOTICE.txt` 会自动跟着更新。

> 许可：BepInEx 是 LGPL-2.1，允许随包分发，但必须附带许可证并指明来源。
> 仓库里放 `third_party\LGPL-2.1.txt`（来自 gnu.org 的全文），打包时会复制成
> `bepinex\LICENSE`，同目录 `NOTICE.txt` 写明版本和上游地址。
> `unity-libs` 里是 Unity 引擎的引用程序集（© Unity Technologies），
> 原本由 BepInEx 在首启时下载；随包分发只为让首启离线可跑，`NOTICE.txt` 里也写了来源。

生成/更新这份内置包：

```powershell
pwsh -File tools/make_bepinex_bundle.ps1                        # 从本机已装好的 BepInEx 提取
pwsh -File tools/make_bepinex_bundle.ps1 -FromZip C:\Downloads\bep_win_x64.zip
```

`third_party\bepinex\` 是二进制，已进 `.gitignore`；`third_party\LGPL-2.1.txt` 要提交。

---

## 三、打包：`tools/release.ps1`

一条命令，从源码到可上传的压缩包：

```powershell
pwsh -File tools/release.ps1                 # 版本号取 VERSION 文件
pwsh -File tools/release.ps1 -Version 0.5.0  # 临时指定版本
pwsh -File tools/release.ps1 -SkipBuild      # 复用已有构建产物，只重新组装
pwsh -File tools/release.ps1 -SkipZip        # 只组装目录，不打 zip（本地试装用）
pwsh -File tools/release.ps1 -SyncRules      # 先用 tool\rules.txt 覆盖 bot\dist\rules.txt
pwsh -File tools/release.ps1 -SkipBepInEx    # 打不含 BepInEx 的轻量包（~12MB）
pwsh -File tools/release.ps1 -DataOnly       # 只把脚本/规则/配置刷进已有发布目录（可再 -SkipZip）
```

它做的事（每一步失败都会直接报错停下，不会产出半成品）：

1. **编译 C# 插件**：`dotnet build -c Release`，并用 `-p:Version` 把版本号写进程序集属性。
2. **合成 Lua**：调用现有的 `bot/tools/sync_scripts.ps1`，顺手跑语法检查；
   检查 `logic.lua` 的修改时间，防止"脚本有语法错误、悄悄用了旧文件"。
3. **编译 Qt 配置器**：走 `ui/QtConfigurator/build.bat`（已加图标资源、版本信息、GUI 子系统）。
4. **组装**：**白名单**复制——只拿运行必需的 exe、Qt 库、5 个数据文件、安装脚本和文档。
   源码（`.cs/.cpp/.h`）、中间产物（`.obj/.res/.pdb`）、日志、`.bak` 一律不会进包。
5. **校验**：
   - 必需文件齐全；
   - 扫描 release 目录，混进源码/中间产物就报错；
   - `config.json` 必须是合法 JSON（防止把损坏的配置发出去）；
   - 读 PE 头确认 exe 是 `WINDOWS` 子系统（否则双击会弹黑框）；
   - 核对 exe 的 `FileVersion` 与版本号一致。
6. **打 zip**：压缩包顶层就是 `AutoFarm\`，解压到游戏根目录即用（也可以放别处，
   `install.bat -GameDir` 指定游戏目录）；
   同时生成 `SHA256SUMS.txt`。

产物都在 `dist/release/`：

```
dist/release/
├─ MLGG-AutoFarm-v0.4.0-win-x64.zip   ← 传这个
├─ SHA256SUMS.txt                     ← 和 zip 一起传
└─ MLGG-AutoFarm-v0.4.0/AutoFarm/     ← 组装好的目录，可以先本地试装
```

> 发版前记得**先退出游戏**：游戏运行时会锁住 `MLGG.AutoFarm.dll`，
> `sync_scripts.ps1` 写 `dist/logic.lua` 倒是没关系，但手工替换 DLL 会失败。

> 脚本会对比 `tool\rules.txt`（源）和 `bot\dist\rules.txt`（游戏里正在跑的副本），
> 不一致时给出警告并**按 dist 发布**——因为那才是你验证过的版本。
> 想反过来以 `tool\rules.txt` 为准，先跑 `bot\tools\sync_rules.ps1` 或加 `-SyncRules`。

---

## 四、图标

图标分三层，现在都已接好：

| 位置 | 文件 | 作用 |
|---|---|---|
| exe 文件图标 + 属性里的版本信息 | `assets/app.ico` → `ui/QtConfigurator/mkres.ps1` 生成 `app.rc` | 资源管理器 / 任务栏 / 文件属性 |
| 窗口 + 任务栏图标 | `assets/app.png` → 内嵌成 `:/app.png` | 配置器运行时（任务栏、Alt+Tab） |
| 桌面快捷方式 | 指向 exe，用 `exe,0` 即 exe 自带图标 | 安装脚本自动创建 |

**换图标只要两步**：

1. 用你自己的 256×256 多尺寸 `.ico` 覆盖 `assets/app.ico`，
   再把同图的 512px PNG 存成 `assets/app.png`（名字别改）；
2. 重跑 `pwsh -File tools/release.ps1`。

想快速生成一个占位/改配色，可以改 `tools/gen_icon.py` 里的颜色常量后运行：

```powershell
python tools/gen_icon.py
```

几个坑：

- `.ico` 里要包含 16/32/48/256 多个尺寸，只有 256 的话任务栏会糊。
- 图标别用游戏原画/官方 logo，容易踩版权，也容易被当成官方出品。
- 想再做安装器（开始菜单、控制面板卸载项）可以用 Inno Setup，
  把 `dist/release/.../AutoFarm` 当 `Files` 目录，图标设成同一个 `.ico` 即可；
  现在这个 zip + `install.bat` 的方案不需要额外安装器。

---

## 五、"没有源码"到底能做到什么程度

- **C++ 配置器**：编成 exe 后基本是机器码，反编译门槛高，这个方向没问题。
- **C# 插件**：DLL 用 ILSpy / dnSpy 能还原到接近源码。已经是 `DebugType none`（不发 PDB），
  但想去符号/混淆得额外上工具（ConfuserEx、.NET Reactor 等）。
  个人建议：没必要为了防破解过度加壳，反而容易被杀软误报。
- **Lua**：`logic.lua` 是明文脚本。它本来就是**可热改的数据**，属于你允许发布的"脚本"那一类。
  真想藏，可以考虑在构建时用 MoonSharp 把 chunk 预编译成字节码再加载（需要改 `LuaHost.cs`），
  但会牺牲可调试性，而且字节码也不是不可读。
- **`rules.txt` / `config.json`**：本来就是给用户改的，必须是明文。

所以合理的定位是：**发布"二进制 + 可改的规则/配置"，源码留在仓库里**。
真想连 DLL 都不给看，方案一是私有仓库（见第一节），方案二是加混淆。

---

## 六、路径与环境变量（换机器 / 仓库不在游戏目录下）

仓库里**没有任何写死的机器路径**，全部由脚本自己推：

| 需要什么 | 探测顺序 |
|---|---|
| 项目根目录 | 从脚本位置向上找「同时有 `VERSION` 和 `bot\`」的目录 |
| 游戏目录 | `-GameDir` → `MLGG_GAME_DIR` → 仓库上两级（`<game>\tool` 布局）→ 扫 Steam 库 `steamapps\common\*` |
| Qt 6 | `-QtDir` → `AF_QT` → `QTDIR` → `D:\QT` / `C:\Qt` / `%USERPROFILE%\Qt` 下找 `msvc*_64` |
| MSVC | `-VcVars` → `AF_VCVARS` → `vswhere` → `Program Files\...\Visual Studio\2022\*` 扫描 |

```powershell
# 仓库搬到游戏目录之外（比如 E:\work\...）时，编插件要告诉它游戏在哪：
$env:MLGG_GAME_DIR = "X:\SteamLibrary\steamapps\common\XXXX"

# 一次性指定（优先级高于环境变量）
pwsh -File tools\release.ps1 -GameDir "X:\...\XXXX"
pwsh -File tools\release.ps1 -QtDir "<Qt 的 msvc2022_64 目录>"
pwsh -File tools\release.ps1 -VcVars "C:\...\VC\Auxiliary\Build\vcvars64.bat"
```

- `dotnet build` 单独用时，找不到游戏目录会直接报错并提示上面两种写法（`AutoFarm.csproj` 里有 `CheckGameDir`）。
- **仓库根不是靠脚本位置猜的**：所有脚本（`tools\*.ps1`、`ui\QtConfigurator\mkres.ps1`、
  `tools\gen_icon.py`）都用「向上找同时含 `VERSION` 和 `bot\` 的目录」定位项目根
  （`tools\common.ps1` 的 `Get-RepoRoot`），所以把脚本整体挪到别的目录名/层级也能用。
  显式传 `-GameDir` 时也不会静默回退到 Steam 扫描结果，避免改错游戏。
- 配置器构建的探测在 `ui\QtConfigurator\env.bat`，`build.bat` / `deploy_qt.bat` / `run*.bat` 都走它。
- `bot\tools\*.ps1`、`research\*.ps1` 通过 `tools\common.ps1` 复用同一套探测。
- 批处理文件必须是 **CRLF** 换行（LF 会让 cmd 把 `%~dp0`、`goto :label` 解析错）；脚本里已经统一。
## 七、工作区 → 正式仓库：对比与同步

日常是在游戏目录下的 `tool\` 里改（没有 git），正式版本是 `E:\work\OtherWork\MLGG-AutoFarm`
（有 git）。两者之间用 `tools\sync_to_repo.ps1` 对齐，它就是这个项目缺的那个 diff 工具：

```powershell
# 1. 看差异（默认只读，不写文件）
pwsh -File tools\sync_to_repo.ps1 -Target E:\work\OtherWork\MLGG-AutoFarm

# 想看具体改了什么（用 git diff 生成 unified diff）
pwsh -File tools\sync_to_repo.ps1 -Target ... -Patch

# 2. 同步（A 新增 / M 修改），顺便删掉目标里已经没用的源码文件
pwsh -File tools\sync_to_repo.ps1 -Target ... -Apply -Prune

# 3. 提交（等价于 git add -A + git commit）
pwsh -File tools\sync_to_repo.ps1 -Target ... -Apply -Commit -Message "feat: ..."
```

设置一次环境变量就不用每次写 `-Target`：

```powershell
$env:MLGG_REPO_DIR = "E:\work\OtherWork\MLGG-AutoFarm"
```

要点：

- **哪些算"要提交的"由源码范围决定**，规则在 `tools\common.ps1` 的 `Test-SourcePath`：
  构建产物、日志、抓包快照、`dist\release`、`third_party\bepinex`、缓存全部排除；
  `bot\dist` 只留运行必需 5 个文件；`research\` 只留代码。
  报告里会写"被过滤 N 个"，加了 `-ShowExcluded` 能看到具体名单。
- `A`（工作区有、目标没有）= 新文件；`M` = 改过的；`D` = 目标里多出来的旧文件，
  只有 `-Prune` 才会删。
- 目标里 `LICENSE` 这类工作区没有的文件默认保留（`-Keep` 可调）。
- 有差异时退出码是 **2**，一致是 **0**，可以直接拿来做检查。
- `-Patch` 会跳过二进制（dll/png/ico…）和超过 200KB 的文件。

> 为什么能比：正式仓库是 git，可以拿它的工作区当基线；工作区没有 git，
> 所以每次同步/提交后，这份对比就是你唯一的"变更记录"。
> 提交一次之后，`-Apply -Commit` 的输出就是这一轮到底改了什么。

## 八、发版检查清单

- [ ] 游戏已退出（避免 DLL 被占用）
- [ ] `VERSION` 已改成新版本号（或 `-Version` 指定）
- [ ] `CHANGELOG.md` 补了这一版的条目
- [ ] `third_party\bepinex` 是好的（换过 BepInEx 版本就重跑一次生成脚本）
- [ ] `pwsh -File tools/release.ps1` 全绿
- [ ] **在一台没装过 BepInEx 的机器/干净目录上试装一次**（内置 BepInEx 这条路最容易漏测）
- [ ] 把 `dist/release/.../AutoFarm` 拷到游戏根目录，双击 `install.bat` 试装一次，
      启动游戏确认日志里有 `AutoFarm vX.Y.Z loaded`
- [ ] 配置器能读到 `status.json`、能点「开始」
- [ ] 上传 zip + `SHA256SUMS.txt`，打好 tag
- [ ] （可选）在 Release 说明里写清楚「内置 BepInEx，无需另装」和首次启动会慢 1-5 分钟
      （其中 Cpp2IL 约 1-2 分钟，一次性）

---

## 九、关于 GitHub Actions

这个项目**没法在干净的 GitHub Runner 上编 C# 插件**：`AutoFarm.csproj` 引用了
游戏目录下的 BepInEx / Il2CppInterop / UnityEngine 程序集（`GameDir` 属性），
这些文件不能随仓库分发。所以自动构建只有两种可行姿势：

1. 只让 CI 编 Qt 配置器：把 `ui/QtConfigurator` 单独拿出来，
   用 `jurplel/install-qt-action` + MSVC 构建，产出 exe 作为 artifact；
   C# 插件仍然本地编。
2. 自建一台装了游戏的 Windows runner（或 self-hosted），完整跑
   `tools/release.ps1`，再把 zip 传到 Release。

现阶段最省事的做法就是**本地跑 `tools/release.ps1`，手动把 zip 拖进 Release 页面**，
和你现在的工作流最接近。
