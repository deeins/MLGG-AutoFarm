# 发布手册

从源码打出可发布的 zip、包里放了什么、玩家侧会看到什么、发版前要检查什么。
命令默认在**仓库根目录**执行；`<game>` 指游戏根目录（含 `muv_luv_girlsgarden*_Data` 的目录，Steam 版是 `..._cl_Data`，DMM e 服是 `...x_cl_Data`）。

---

## 1. 快速发布

```powershell
# 1) 改 VERSION 和 CHANGELOG.md
# 2) 退出游戏，然后打包
pwsh -File tools\release.ps1
```

产物：

```
dist\release\MLGG-AutoFarm-v0.4.2-win-x64.zip   64.4 MB   ← 上传这个
dist\release\SHA256SUMS.txt                                ← 和 zip 一起上传
dist\release\MLGG-AutoFarm-v0.4.2\AutoFarm\                ← 组装目录，可直接试装
```

> 包里的 `bot\dist\config.json` 来自 **`packaging\default-config.json`**（干净的默认值），
> 不是 `bot\dist\config.json`——后者是本机正在用的配置（区域、开关、故事自动等），
> 不会被打进包。要改新用户的默认设置，改 `packaging\default-config.json`。
>
> 发布文案（GitHub Release 正文/群短版）是自用文件，放在
> **`dist\release\RELEASE_NOTES-v<版本>.local.md`**（`.local.md` 后缀表示不入库），
> `dist\release\` 本身也在 `.gitignore` 里；上传 Release 时从 CHANGELOG 对应段落
> 或这份本地文案里贴。

上传到 GitHub Release：

1. 打 tag：`git tag v0.4.2` → `git push --tags`
2. Releases → Draft a new release → 选 tag → 说明直接贴 `CHANGELOG.md` 对应段落
3. 附件放 zip + `SHA256SUMS.txt`

> 公开仓库的 Release 会自动附带 `Source code (zip/tar.gz)`，删不掉。不想附源码
> 只能私有仓库 / 双仓库 / CI 分离，见 §9。

### 发布前测试更新器（不联网、不用先发 Release）

新包还没上传时，用本地候选包 + 一份安装副本做沙箱测试：

```powershell
# 1) 打候选包（不发布）
pwsh -File tools\release.ps1 -Version 0.4.3 -OutDir "$env:TEMP\rel"

# 2) 准备安装副本（用 release 组装目录，或真实安装的拷贝）
Copy-Item "dist\release\MLGG-AutoFarm-v0.4.2\AutoFarm" "$env:TEMP\af-old" -Recurse
# 想测“保留用户配置”，先改副本里的 config.json / rules.txt / custom.json

# 3) 跑测试：默认只 -WhatIf；-Apply 才在沙箱里真正替换
pwsh -File tools\test_update.ps1 `
    -InstalledDir "$env:TEMP\af-old" `
    -PackageZip "$env:TEMP\rel\MLGG-AutoFarm-v0.4.3-win-x64.zip" `
    -SumsFile "$env:TEMP\rel\SHA256SUMS.txt" `
    -Apply -Rollback
```

它会逐项检查：版本号、用户 config/rules/custom 是否保留、冲突时 `rules.txt.new`、
`.update\state.json`、上一版目录、回滚。全程只操作 `%TEMP%` 下的副本，不碰真实安装。

也可以直接用更新器的测试接口：

```powershell
# 只看差异计划（不写盘）
pwsh -File packaging\update.ps1 -AppDir "$env:TEMP\af-old" -FromZip <zip> -SumsFile <SHA256SUMS.txt> -WhatIf
# 在副本上真正应用（不加 -WhatIf 就是应用）
pwsh -File packaging\update.ps1 -AppDir "$env:TEMP\af-old" -FromZip <zip>
# 同版本重装（测修复）
pwsh -File packaging\update.ps1 -AppDir "$env:TEMP\af-old" -FromZip <zip> -Force
```

### 打包参数

| 参数 | 作用 |
|---|---|
| `-Version 0.5.0` | 指定版本号（默认读仓库根的 `VERSION`） |
| `-SkipBuild` | 复用已有 C#/Qt 产物，只重新组装 |
| `-SkipZip` | 只组装目录，不打 zip（本地试装用） |
| `-DataOnly` | 只刷新发布目录的脚本/规则/配置，不重编、不重拷 BepInEx |
| `-SkipBepInEx` | 打不含 BepInEx 的轻量包（约 13MB，玩家需自备 BepInEx）。**只用于高级用户/已装 BepInEx 的环境；正式发布默认必须带 BepInEx。** |
| `-SyncRules` | 先用 `tool\rules.txt` 覆盖 `bot\dist\rules.txt` 再打包 |
| `-GameDir` / `-QtDir` / `-VcVars` | 覆盖自动探测（见 §5） |

### 流水线

编 C# 插件（`-p:Version` 写程序集版本）→ 合成 Lua（语法检查 + 修改时间校验）→
编 Qt 配置器（图标资源、VERSIONINFO、GUI 子系统）→ 白名单组装（不带 `.cs/.cpp/.obj/.log/.bak`）
→ 校验（必需文件、源码泄漏、`config.json` 合法性、PE 子系统、exe `FileVersion`）
→ 打 zip + `SHA256SUMS.txt`。任一步失败立即停止，不产出半成品。

> `tool\rules.txt`（源）与 `bot\dist\rules.txt`（游戏里正在跑的副本）不一致时会警告，
> 并**按 dist 发布**——那才是验证过的版本。想以 `tool\rules.txt` 为准，加 `-SyncRules`
> 或先跑 `bot\tools\sync_rules.ps1`。

---

## 2. 发布物结构

```
MLGG-AutoFarm-v0.4.2-win-x64.zip
└─ AutoFarm\
   ├─ AutoFarmConfigurator.exe          配置器（双击运行，GUI 子系统无控制台）
   ├─ Qt6Core.dll / Qt6Gui.dll / ...    Qt 运行库
   ├─ vcruntime140.dll / msvcp140*.dll  app-local VC++ 运行库（玩家不用另装）
   ├─ platforms\qwindows.dll            平台插件（缺了配置器起不来）
   ├─ styles\qmodernwindowsstyle.dll
   ├─ install.bat / install.ps1         安装：补 BepInEx + 建目录联接 + 快捷方式
   ├─ uninstall.bat / uninstall.ps1     卸载：删联接/快捷方式，按清单精确回滚 BepInEx
   ├─ README.txt                        用户说明（版本号/日期自动填）
   ├─ CHANGELOG.md
   ├─ build-info.json                   构建信息 + 每个文件的 SHA256
   ├─ bepinex\                          内置 BepInEx 6（见 §3）
   │  ├─ winhttp.dll + doorstop_config.ini + .doorstop_version
   │  ├─ BepInEx\core\                  BepInEx 框架
   │  ├─ BepInEx\config\BepInEx.cfg     框架默认配置
   │  ├─ BepInEx\unity-libs\            生成 interop 用的 Unity 基础库
   │  ├─ dotnet\                        BepInEx 自带的 .NET 6 运行时
   │  └─ LICENSE / NOTICE.txt / VERSION  LGPL-2.1 全文、来源与版本
   └─ bot\
      ├─ dist\                          插件运行数据（引擎实际加载的目录）
      │  ├─ MLGG.AutoFarm.dll           C# 插件本体
      │  ├─ MoonSharp.Interpreter.dll   Lua 解释器
      │  ├─ logic.lua                   bot/scripts 合成的脚本（引擎只读这个）
      │  ├─ rules.txt                   界面规则
      │  ├─ config.json                 默认配置（来自 packaging\default-config.json）
      │  ├─ textmap\                    多版本文本适配表（官方中文/日文/繁中/英文/汉化）
      │  └─ catalog\shop_catalog.json   商品名称目录（配置器多语言显示用）
      ├─ scripts\                       Lua 模块源码（17 个模块 + build_order.txt）
      ├─ data\scoring\                  评分表源表（relics/routes/characters.xlsx）
      └─ tools\
         ├─ sync_scripts.ps1           改完模块重新合成 dist\logic.lua
         ├─ scoring\                   scoring_api.py 等评分表接口
         ├─ python\                    随包 Python 运行时（标准库 + openpyxl，约 13.5MB）
         └─ 导入*.cmd / 导出*.cmd      评分表导入导出入口
```

### 安装做了什么

`install.bat` 会：找游戏目录（`AutoFarm` 位置向上找 → Steam 库扫描 → `-GameDir`）
→ 没有 BepInEx 就用内置那份装好 → 在 `BepInEx\plugins` 下建一个指向
`AutoFarm\bot\dist` 的**目录联接（junction）** → 建桌面快捷方式。

用联接而不是复制，是为了让**配置器写的 `config.json` 和插件读的是同一份**（复制会出现
两份配置，改了不起作用）；卸载先删链接，BepInEx 是否移除按 §3 的逐文件清单判断。

> 联接存的是**绝对路径**。安装后移动/重命名 `AutoFarm` 会让联接断链（`plugins\AutoFarm`
> 变成空目录、插件不加载），在新位置重跑一次 `install.bat` 即可修复——只重建联接，
> BepInEx 与 interop 不动，下次启动不会重新生成。
>
> 跨盘迁移游戏目录前**只删联接**：`rmdir "BepInEx\plugins\AutoFarm"`（不带 `/s`）
> 或 `uninstall.bat -KeepBepInEx`。只有 BepInEx 是安装包装的、且没有别的插件/补丁时，
> 普通 `uninstall.bat` 才会连 BepInEx/interop 一起清掉；否则会保留。
>
> 以上操作都要在**游戏退出**时做：游戏运行时插件 DLL 被加载、数据文件被占用，
> 删/移目录会失败（Windows 常把这个报成"需要管理员权限"）。

---

## 3. 内置 BepInEx

玩家最容易卡住的一步是"先装 BepInEx 6 IL2CPP"，所以包里直接带了一份
（BepInEx 6.0.0-be.793 / Doorstop 4.6.0）。

包含：`winhttp.dll` + `doorstop_config.ini` + `.doorstop_version` + `BepInEx\core`
+ `BepInEx\config\BepInEx.cfg` + `dotnet\` + `BepInEx\unity-libs\`。
不包含：`BepInEx\interop`、`cache`、`plugins`、日志。

**unity-libs 为什么要带**：BepInEx 首启要生成 interop，而生成它需要 Unity 基础库，
正常流程是从 `unity.bepinex.dev` 下载 `<Unity 版本>.zip`（本作 `6000.0.59.zip`，
2.3MB → 71 个 `UnityEngine.*.dll`）。不带的话玩家首启必须联网，连不上就起不来。
**interop 本身（约 174MB）仍然本地生成**：按当前游戏程序集现场反编译，游戏一更新就失效，
所以永远不打包。

体积：内置 BepInEx 81MB（其中 unity-libs 9.1MB、dotnet 65.9MB），zip 里约占 37MB。

### 玩家侧运行前置

| 需要 | 说明 |
|---|---|
| Windows 10 / 11 x64 | 唯一系统要求 |
| 游戏本体 | Steam 版 / DMM e 服版（同一个完整包；e 服免安装目录用 `-GameDir` 指定路径） |
| .NET 运行时 | **不需要**，`dotnet\` 是 BepInEx 自带的 |
| VC++ 运行库 | **不需要**，`vcruntime140*` / `msvcp140*` 以 app-local 随包 |
| 首次启动 | 本地生成 interop，约 1-5 分钟（Cpp2IL 约 1-2 分钟），一次性；不需要联网 |

### 安装 / 卸载行为

- `install.ps1` 检测：
  - 已有 BepInEx 6 → 本体完全不动（包括汉化补丁自带的那份），只在缺
    `BepInEx\unity-libs` 时补这一层；
  - BepInEx 5.x → 拒绝安装（5 和 6 不能共存）；
  - 目录里只有不完整的 BepInEx 残留 → 默认停止，不覆盖；确认要覆盖时加 `-Force`；
  - 什么都没有 → 复制内置那份，并写 `AutoFarm\.bepinex-installed.json`：
    逐文件记录相对路径 + sha256，以及 `frameworkOwned=true/false`。
  - 检测到 `MuvluvMod` / `MuvluvUiTranslate` 时只打印提示，不删除、不覆盖。
- `uninstall.ps1`：
  - 联接、快捷方式一定删；
  - 只有 `frameworkOwned=true` 且清单里每个文件 hash 仍匹配、并且
    `BepInEx\plugins` / `config` 没有别人的东西时，才按清单删文件；
  - 补丁覆盖过 `winhttp.dll` / `BepInEx\core`（hash 变了）或检测到别的插件，
    整个 BepInEx 保留，并保留安装记录，补丁卸了以后再跑一次可继续清理；
  - 绝不 `Remove-Item BepInEx -Recurse` 整目录删除。

### 升级内置版本

```powershell
pwsh -File tools\make_bepinex_bundle.ps1                     # 从本机已装好的 BepInEx 提取
pwsh -File tools\make_bepinex_bundle.ps1 -FromZip C:\Downloads\bep_win_x64.zip
```

`third_party\bepinex\` 是二进制（已 gitignore），`third_party\LGPL-2.1.txt` 要提交。

> 许可：BepInEx 是 LGPL-2.1，随包分发需要附许可证和来源，包内 `bepinex\LICENSE` +
> `NOTICE.txt` 已处理。`unity-libs` 是 Unity 引擎的引用程序集（© Unity Technologies），
> 原本由 BepInEx 首启时下载，随包只为离线可用，`NOTICE.txt` 里写明了来源。

---

## 4. Lua 脚本与热加载

Lua 不是单个文件：`bot/scripts/` 下 17 个模块按 `build_order.txt` 拼成一个 chunk
写进 `bot/dist/logic.lua`，引擎只加载后者（改完 1 秒内热加载）。

发布包**同时带模块源码和合成工具**，所以拿到包也能按模块调：

```powershell
# 改 AutoFarm\bot\scripts\maze\50_decision.lua 之后
powershell -NoProfile -ExecutionPolicy Bypass -File AutoFarm\bot\tools\sync_scripts.ps1
```

- `bot/dist/logic.lua` 是生成物，**不要手改**（下次合成会覆盖）。
- 打包时会校验 `dist/logic.lua` 含 `build_order.txt` 里每个模块的
  `-- ===== 模块名 =====` 标记，少一个直接报错。
- 发布目录里的 `bot/scripts` 是副本：开发目录改完要重新打包（或 `-DataOnly`）才会进包。

### 三条工作流

| 想做什么 | 怎么做 | 生效方式 |
|---|---|---|
| 日常调脚本 | 改 `bot/scripts/...` → `bot\tools\sync_scripts.ps1` | 游戏 1 秒内热加载 |
| 把改动同步进发布包 | `tools\release.ps1 -DataOnly`（要 zip 就别加 `-SkipZip`） | 只刷数据/模块，不重编 |
| 测"要发出去的包" | `tools\switch_plugin.ps1 -Mode release` | 联接指向发布目录 |

`switch_plugin.ps1 -List` 看当前指向和所有可切换版本；游戏运行时会拒绝切换（加 `-Force` 强切）。
测完切回 `-Mode dev`，否则改 `tool\bot\dist` 游戏不生效。

---

## 5. 路径与环境变量

仓库里没有写死的机器路径，全部自动探测：

| 需要 | 探测顺序 |
|---|---|
| 项目根目录 | 从脚本位置向上找「同时有 `VERSION` 和 `bot\`」的目录（`tools\common.ps1` 的 `Get-RepoRoot`） |
| 游戏目录 | `-GameDir` → `MLGG_GAME_DIR` → 仓库上两级（`<game>\tool` 布局）→ Steam 库扫描 |
| Qt 6 | `-QtDir` → `AF_QT` → `QTDIR` → `D:\QT` / `C:\Qt` / `%USERPROFILE%\Qt` 下的 `msvc*_64` |
| MSVC | `-VcVars` → `AF_VCVARS` → `vswhere` → `Program Files\...\Visual Studio\2022\*` |

```powershell
# 仓库不在游戏目录下时，编插件要知道游戏在哪
$env:MLGG_GAME_DIR = "X:\SteamLibrary\steamapps\common\XXXX"

pwsh -File tools\release.ps1 -GameDir "X:\...\XXXX"    # 一次性指定，优先级最高
pwsh -File tools\release.ps1 -QtDir "<Qt msvc2022_64 目录>"
```

- 脚本不依赖自己所在目录名/层级；显式 `-GameDir` 指错会直接报错，不会静默回退到别的游戏。
- 配置器构建的探测在 `ui\QtConfigurator\env.bat`，`build.bat` / `deploy_qt.bat` / `run*.bat` 都走它。
- `.bat` 必须是 CRLF 换行（LF 会让 cmd 把 `%~dp0`、`goto :label` 解析错）。

---

## 6. 图标

| 位置 | 来源 | 作用 |
|---|---|---|
| exe 图标 + 文件属性 | `assets/app.ico` → `mkres.ps1` 生成 `app.rc` | 资源管理器 / 文件属性 |
| 窗口 + 任务栏 | `assets/app.png` 内嵌为 `:/app.png` | 配置器运行时 |
| 桌面快捷方式 | 指向 exe，`IconLocation = exe,0` | 安装脚本创建 |

换图标：覆盖 `assets/app.ico` + `assets/app.png`（名字别改）→ 重跑 `release.ps1`。
想生成占位图：`python tools/gen_icon.py`。

坑：`.ico` 要含 16/32/48/256 多尺寸；别用游戏原画/官方 logo（版权 + 易被误认官方）。

---

## 7. 工作区 → 正式仓库

开发工作区（`<game>\tool`）没有 git；正式版本是另一个 git 仓库。两者用
`tools\sync_to_repo.ps1` 对齐：

```powershell
pwsh -File tools\sync_to_repo.ps1 -Target E:\work\OtherWork\MLGG-AutoFarm          # 只看差异
pwsh -File tools\sync_to_repo.ps1 -Target ... -Patch                               # 看 unified diff
pwsh -File tools\sync_to_repo.ps1 -Target ... -Apply -Prune                        # 同步 + 删旧文件
pwsh -File tools\sync_to_repo.ps1 -Target ... -Apply -Commit -Message "feat: ..."  # 同步 + 提交
```

- 提交范围由 `tools\common.ps1` 的 `Test-SourcePath` 决定：构建产物、日志、抓包、
  `dist\release`、`third_party\bepinex` 全部排除；`bot\dist` 只留 5 个运行文件。
- `A` 新增 / `M` 修改 / `D` 目标多出（只有 `-Prune` 才删）；目标独有的 `LICENSE` 默认保留。
- 有差异退出码 `2`，一致 `0`；`-Patch` 跳过二进制和 >200KB 的文件。
- 也可以设 `$env:MLGG_REPO_DIR` 免去每次 `-Target`。

---

## 8. 发版检查清单

- [ ] 游戏已退出（DLL 不被占用）
- [ ] `VERSION` 已更新；`CHANGELOG.md` 补了对应条目
- [ ] `third_party\bepinex` 可用（换过 BepInEx 版本就重跑一次生成脚本）
- [ ] `pwsh -File tools\release.ps1` 全绿
- [ ] 在干净环境试装一次（没装过 BepInEx 的机器/目录最容易暴露问题）
- [ ] 启动游戏确认 `BepInEx\LogOutput.log` 里有 `AutoFarm vX.Y.Z loaded`；配置器能读到 `status.json` 并点「开始」
- [ ] zip 与 `SHA256SUMS.txt` 已上传，tag 已打
- [ ] Release 说明里写明：内置 BepInEx 无需另装；首次启动 1-5 分钟（Cpp2IL 约 1-2 分钟，一次性）

---

## 9. 限制与 FAQ

**为什么 Release 页面一定会带源码 zip？**
GitHub 对公开仓库的每个 release 自动生成 `Source code (zip/tar.gz)`，删不掉。
完全不给源码只有三种做法：

| 方案 | 做法 |
|---|---|
| 私有仓库 | 仓库设 Private，Release 附件仍可公开 |
| 双仓库 | 源码私有，另开一个空公开仓库专放 Release |
| CI 分离 | 私有仓库跑 Actions，构建后把 zip 传到公开仓库 |

只提交源码、二进制走 Release 附件（公开仓库）已经能避免"把中间产物传上去"。

**"不给源码"能到什么程度？**
- C++ 配置器：编成 exe，反编译门槛高。
- C# 插件：DLL 能被 ILSpy/dnSpy 还原；已不发 PDB，想进一步要混淆（ConfuserEx 等），但容易被杀软误报。
- Lua：`logic.lua` 是明文脚本，属于本项目允许发布的"可热改数据"；真要藏可预编译字节码（需改 `LuaHost.cs`，牺牲可调试性）。
- `rules.txt` / `config.json`：本来就给用户改，必须明文。

**为什么 GitHub Actions 编不了 C# 插件？**
`AutoFarm.csproj` 引用游戏目录下的 BepInEx / Il2CppInterop / UnityEngine 程序集，
这些不能随仓库分发。可行做法：CI 只编 Qt 配置器；或用装了游戏的 self-hosted Windows runner
跑完整 `release.ps1`。

**首启为什么慢？需要联网吗？**
慢在本地生成 interop（Cpp2IL 约 73 秒 + 生成 184 个 dll 约 45 秒；Unity 自身启动另算）。
unity-libs 已随包，不需要联网。第二次启动会复用 interop（`assembly-hash.txt` 匹配），
通常几十秒。

**包为什么 49.7MB？**
内置 BepInEx 原始 81MB（dotnet 运行时 65.9MB + unity-libs 9.1MB + core 6.3MB），
压缩后约占 37MB；插件本体和 Qt 运行库占其余部分。
