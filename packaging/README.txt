MLGG AutoFarm v{{VERSION}}
========================================

《マブラヴ ガールズガーデン》的自动刷本工具：自动过图 / 迷宫探索 / 商店购买 /
外援选择，带一个图形配置器，规则与配置都支持游戏内热改。

本版本：{{VERSION}}    打包时间：{{DATE}}
压缩包：{{ZIP}}


一、前置要求
----------------------------------------
1. Windows 10 / 11 64 位
2. 游戏本体（Steam 版，或 DMM e 服版）

就这两条。

{{BEPINEX_NOTE}}

不需要另外装 .NET 运行时（BepInEx 自带 dotnet\），也不需要 VC++ 运行库
（配置器要用的 vcruntime140 / msvcp140 系列已经随包放在 AutoFarm 目录里）。

如果你之前自己装过 BepInEx 6，安装脚本会识别出来并且完全不动它。
汉化补丁（例如 MuvluvMod）自带的 BepInEx 也一样：谁的版本在先就用谁的，
本工具不会覆盖 winhttp.dll / BepInEx\core / dotnet\，只新增自己的插件目录。

DMM e 服 / 免安装版注意：
- 官方只发**一个完整包**，e 服也用同一个包；干净目录安装器会自动装
  BepInEx 6.0.0-be.793，已有 BepInEx 则直接复用。
- 配置器能自动找到 Steam（appmanifest）和 DMM（DMM GAME PLAYER 的
  dmmgame.cnf）安装的游戏；免安装版没有安装记录，在「连接游戏」里选
  「其他 / 免安装版（e服）」填游戏根目录，或用命令行：
  install.bat -GameDir "E:\Game\1208_3_1_MuvLuvGirlsGardenX"
- e 服的 GameAssembly / build-guid 和 Steam 版不同，但当前插件用到的类型兼容，
  实际产出的 DLL 与 Steam 包字节相同；以后游戏更新如果出现类型/版本错误，
  再按 e 服目录重编 variant 即可，不需要单独发一套包。

如果你装的是 BepInEx 5.x（Mono 版），两者不能共存，需要先删掉
winhttp.dll、doorstop_config.ini、.doorstop_version 和 BepInEx 目录再安装。


多版本 / 汉化说明
----------------------------------------
同一个游戏有官方中文、日文原版、第三方汉化等版本，UI 文字可能不一样
（例如「开始关卡」/「クエスト開始」、「无语音」/「ボイスなし」）。
本工具在扫描 UI 后会用 bot\dist\textmap\ 里的「文本适配表」把文字归一成
官方中文，再交给规则匹配，所以一般不用改规则。

配置器底部有一个「文本」下拉框：
  自动（推荐）    同时识别所有版本，通常保持这个即可
  官方中文        只按官方中文匹配
  日文原版        只按日文匹配（装了剧情汉化、UI 仍是日文时用）
  其它汉化        只按常见第三方译法匹配
  自定义          只用自己的 textmap\custom.json（仍会和所选版本叠加）

遇到个别没匹配上的文字：看 bot\dist\textmap\textmap_miss.txt，把里面的
原文补到 custom.json 即可，保存后 1 秒生效。详见 textmap\README.md。

同时装了 Steam 版和 DMM e 服怎么办？
----------------------------------------
推荐**每个游戏各用一份 AutoFarm 文件夹**，例如：
  D:\Tools\AutoFarm-Steam
  D:\Tools\AutoFarm-DMM
分别运行各自的 install.bat -GameDir "对应游戏根目录"。

如果两个游戏的 BepInEx\plugins\AutoFarm 都指向同一个 AutoFarm\bot\dist，
那么 armed.txt / pause.txt / config.json / status.json 是共用的：
  - 只开一个游戏：没问题，配置器控制的就是当前这一个；
  - 两个游戏同时开：点一次「开始」两边都会执行，状态也会互相覆盖。
这种情况下请复制一份 AutoFarm 再分别安装；安装器检测到同一个 AutoFarm
装到第二个游戏目录时也会打印警告。

注意：MuvluvMod 通常只翻剧情 + 部分 MasterData，装备/道具/遗物名在日文版里
可能仍是日文。商店的装备、圣遗物、技能报告、采掘效率已内置日文别名；
角色评分按 masterId，遗物评分按 MazeRelicMaster.Id（不是名字），
所以换版本/换汉化不会影响评分。


二、安装
----------------------------------------
1. 把压缩包里的 AutoFarm 文件夹整个解压出来。
   推荐放在游戏根目录（最省事），例如：
       ...\steamapps\common\マブラヴ ガールズガーデン\AutoFarm
   放在别的位置也可以（比如 D:\Tools\AutoFarm），只是运行 install.bat 时要指定游戏目录：
       install.bat -GameDir "...\steamapps\common\マブラヴ ガールズガーデン"
   DMM e 服示例：
       install.bat -GameDir "E:\Game\dmm\muv_luv_girlsgardenx_cl"
   AutoFarm 放在哪，插件就从哪读 logic.lua / config.json，不要求必须在游戏目录里。
2. 双击 AutoFarm\install.bat
   脚本会自动：
     - 找到游戏目录；
     - 没有 BepInEx 就用内置的那份装好；已经有的（包括汉化补丁带的）完全不动，
       只补 BepInEx\unity-libs；
     - 在 BepInEx\plugins 下建立指向 AutoFarm\bot\dist 的目录联接；
     - 建一个桌面快捷方式。
   如果检测到 MuvluvMod / MuvluvUiTranslate，会打印出来但不碰它们。
   【另一种安装方式】双击 AutoFarm\AutoFarmConfigurator.exe，点标题栏的
   「未连接 / 已停止」按钮（或左侧「工具 → 连接游戏」），在弹窗里选
   Steam 版 / DMM 版 / 其他（e服，手填游戏根目录），点「安装」即可；
   不用关配置器，也不用管命令行参数。
3. 从 Steam 正常启动游戏。
   ★ 第一次启动会比较慢：BepInEx 要在本机生成 interop 适配层（约 180MB），
     可能白屏 / 卡 1-5 分钟（其中 Cpp2IL 分析约 1-2 分钟，占大头），之后每次
     启动就快很多（通常几十秒）。这是一次性成本，不是卡死。
   ★ 这一步不需要联网：生成 interop 用的 Unity 基础库（BepInEx\unity-libs）
     已经随包带上了。如果之前用的是轻量包、游戏里缺这一层，安装脚本会自动补。
4. 游戏进标题后，打开桌面「AutoFarm 配置器」，状态栏显示「已停止」即表示
   插件加载成功；点「开始」才真正接管操作。


三、使用
----------------------------------------
1. 打开桌面「AutoFarm 配置器」（或 AutoFarm\AutoFarmConfigurator.exe）
2. 左侧选副本（迷宫探索 / 战斗副本），调好参数
3. 点「开始」（armed），然后切回游戏

- 规则文件：AutoFarm\bot\dist\rules.txt（改完 1 秒内生效，注释里写了写法）
- 配置文件：AutoFarm\bot\dist\config.json（配置器自动读写，也是热加载）
- 文本表：AutoFarm\bot\dist\textmap\*.json（改完 1 秒内生效）
- 想临时停手：点配置器「暂停」，或在该目录新建 pause.txt；恢复就删掉它。
- 战斗失败（DEFEAT / 战斗失败 / 敗北 / 击败）会自己暂停，不会继续空转。


四、升级
----------------------------------------
1. 退出游戏（更新期间不要启动游戏）。
2. 在配置器里更新（推荐）：
   - 启动配置器时默认自动检查一次；有新版会弹窗提示。
     不想自动检查可在弹窗里取消「启动配置器时自动检查更新」。
   - 左侧「工具 → 检查更新」可随时手动再次检查。
   - 弹窗显示当前版本、最新版本、更新说明，提供：
       立即更新 / 跳过此版本 / 打开发布页
     「跳过此版本」只影响启动时的自动提示，手动检查仍会显示。
   - 勾选「启用预发布版（抢先体验）」会同时检测 vX.Y.Z-rc.N 这类预发布版；
     取版本号最大的候选，正式版优先于同号预发布。
   - 点「立即更新」会关闭配置器并拉起 update.ps1；游戏必须先退出。
   - 当前若是预发布版（例如 0.5.0-rc.1）：它比 0.4.x 稳定版新，不会提示降级；
     等 0.5.0 正式版发布后才会提示升级到正式版。
   - 选项保存在 AutoFarm\update-prefs.json（预发布开关、自动检查、跳过的版本）。
3. 命令行：双击 AutoFarm\update.bat。
4. 更新器会：查 GitHub Releases → 下载 zip 并校验 sha256 → 逐文件比对
   （程序文件覆盖，用户配置保留）→ 整目录替换，上一版留在 AutoFarm.old-<版本>。
5. 用户文件默认保留：
   - bot\dist\config.json、bot\dist\rules.txt、bot\dist\textmap\custom.json、
     bot\data\scoring\*.xlsx；
   - 如果 rules.txt 你改过、新版本也改了：保留你的版本，新版本写到
     rules.txt.new；控制台和 update.log 会列出新增/修改/顺序变化的规则 id。
     想采用新规则就自己比对后替换，不替换也不会影响使用。
6. 高级参数（一般用不到）：
     update.bat -Check            只看有没有新版
     update.bat -WhatIf           只打印计划，不写盘
     update.bat -FromZip <zip>    用本地包（离线，或 GitHub 下载慢）
     update.bat -Force            同版本也重装（修复被杀软删掉的文件）
     update.bat -Rollback         回滚到上一版
     update.bat -Prerelease       允许预发布版（等同 -Channel beta）
     update.bat -Channel beta     稳定版 / 含预发布版（stable 默认）
     update.bat -NoCache          跳过 15 分钟检查缓存，强制查 GitHub
7. 日志在 AutoFarm\update.log；状态在 AutoFarm\.update\state.json、检查缓存
   在 AutoFarm\.update\check-cache.json（不要手改）。
8. 游戏或配置器在运行时更新会拒绝执行；更新期间目录会短暂改名为
   AutoFarm.update-new / AutoFarm.old-<版本>，所以 AutoFarm 文件夹不要改名、不要放只读盘。
9. 发版前自测：见仓库 RELEASE.md 的「发布前测试更新器」，用
   tools\test_update.ps1 在临时副本上跑，不需要先发 Release。


五、卸载
----------------------------------------
两种方式，按需要选：

A. 配置器 →「连接游戏」→ 选中游戏：
   - 「删除联接」：只删 BepInEx\plugins\AutoFarm 联接；
     保留 bot\dist、config.json、rules.txt 以及 BepInEx 本身。
     适合搬迁 AutoFarm 文件夹、临时断开插件。
   - 「卸载」：删联接 + 桌面快捷方式，并按安装记录移除安装包放进游戏目录的
     BepInEx 文件；汉化补丁等第三方插件、游戏本体都保留。

B. 命令行（在 AutoFarm 目录里）：
   install.bat -RemoveLink       只删联接
   uninstall.bat                 完整卸载
   uninstall.bat -KeepBepInEx    只卸插件，保留 BepInEx
   都可以加 -GameDir "X:\...\游戏根目录" 指定游戏。

不管用哪种，游戏都要先退出（DLL / 联接被占用时会失败并提示）。

uninstall.bat 的删除规则：
- 一定删除：BepInEx\plugins\AutoFarm 目录联接、桌面快捷方式；
- 会删除：只有 BepInEx 是「本安装包装的」、且没有别的插件/补丁、文件也没被改过时，
  才会按 .bepinex-installed.json 里的逐文件 sha256 精确移除 winhttp.dll /
  dotnet\ / BepInEx\ 中属于本工具的文件；
- 会保留：
  * 安装前就有的 BepInEx（frameworkOwned=false，一律不动）；
  * 检测到 MuvluvMod / MuvluvUiTranslate 等插件时，整个 BepInEx 保留；
  * 共享文件被补丁覆盖过（hash 变了）时，保留被改的文件和整个 BepInEx；
  * 想只卸插件就加 -KeepBepInEx。

补丁以后卸载了，再运行一次 uninstall.bat 就能继续清理（安装记录还在）。
游戏本体不会被改动。之后删掉 AutoFarm 文件夹即可。
如果安装时备份过旧文件，会留下 *.autofarm-bak-*，可自行删除。


六、目录说明
----------------------------------------
AutoFarm\
  AutoFarmConfigurator.exe   配置器（双击运行）
  Qt6*.dll, platforms\, styles\   配置器运行库，不要删
  install.bat / uninstall.bat     安装 / 卸载（会调用同名 .ps1）
  update.bat / update.ps1         检查并应用更新（保留用户配置，上一版可回滚）
  .update\                        更新状态与规则原始副本（不要手改）
  update.log                      更新日志（只记最近几次）
  README.txt                 本说明
  CHANGELOG.md               更新记录
  build-info.json            构建信息（反馈问题时可附上）
  bepinex\                   内置的 BepInEx 6（含 LICENSE / NOTICE.txt）
      winhttp.dll            Unity Doorstop（把 .NET 运行时注入游戏）
      doorstop_config.ini
      BepInEx\core\          BepInEx 框架
      BepInEx\unity-libs\    Unity 基础库（生成 interop 用，随包免得首启联网）
      dotnet\                BepInEx 用的 .NET 运行时
  bot\dist\                  插件运行数据
      MLGG.AutoFarm.dll      BepInEx 插件本体
      MoonSharp.Interpreter.dll  Lua 解释器（插件依赖）
      logic.lua              迷宫 / 战斗决策脚本（由 bot\scripts 合成，不要手改）
      rules.txt              界面规则
      config.json            配置（配置器读写）
      textmap\               多版本文字适配表（日文 / 官方中文 / 汉化 / 自定义）
      status.json / *.log    运行状态与日志（运行后自动生成）
  bot\scripts\               Lua 模块源码（17 个模块 + build_order.txt）
      logic.lua              入口模块（run()）
      shared\ maze\ battle\  各功能模块
  bot\tools\sync_scripts.ps1 改完模块后重新合成 dist\logic.lua

注意：BepInEx 第一次跑完会在游戏根目录的 BepInEx\ 下生成 interop\（约 180MB），
这是按当前游戏版本在本机现场生成的，不属于安装包；unity-libs\ 已经随包带上，
不需要联网下载。升级/卸载时不用手动管这两个目录。


七、常见问题
----------------------------------------
Q: 配置器打不开 / 一闪而过？
   A: 确认 Qt6Core.dll、platforms\qwindows.dll 和 exe 在同一目录层级里
      （整个 AutoFarm 文件夹要一起解压，不要只拖 exe 出来）。

Q: 双击 install.bat 提示找不到游戏目录？
   A: 用参数指定：install.bat -GameDir "X:\...\マブラヴ ガールズガーデン"

Q: 游戏里没反应，状态栏一直是「已停止」？
   A: 先看游戏根目录 BepInEx\LogOutput.log 里有没有
      "AutoFarm v{{VERSION}} loaded"。没有 → BepInEx 没装好或版本不对；
      有 → 配置器里没点「开始」。

Q: 第一次启动游戏卡白屏 / 很久才进去？
   A: BepInEx 在生成 interop，等 1-5 分钟即可（Cpp2IL 约 1-2 分钟），之后正常；
      这一步不需要联网，第二次启动就不会再等了。

Q: 装好之后我把 AutoFarm 文件夹挪到了别的位置，插件就不加载了？
   A: 目录联接里存的是绝对路径，移动 AutoFarm 后联接会断（BepInEx\plugins\AutoFarm
      会变成一个空目录）。在新位置重新运行 install.bat 即可，它会删掉旧联接、
      按新路径重建，数据（config.json 等）跟着文件夹一起走。
      如果要迁移游戏目录：同一磁盘直接移动即可（联接会跟着走）；跨盘复制前
      只删联接，不要卸载：
          install.bat -RemoveLink      （只删联接；也可以手动 rmdir "BepInEx\plugins\AutoFarm"）
      或者用 uninstall.bat -KeepBepInEx（保留 BepInEx 和 interop）。
      不要用普通 uninstall.bat 做这一步——如果 BepInEx 是安装包装的、
      且没有别的插件/补丁，它会连 BepInEx 和 interop 一起清掉，
      下次启动要重新生成（多等几分钟）。

Q: 没网能装能用吗？
   A: 能。安装包已经带了 BepInEx 和生成 interop 所需的 Unity 基础库，
      装完直接进游戏即可（首启只是本地计算慢一点）。

Q: 以前装过轻量版 / 自己装过干净的 BepInEx，还要联网吗？
   A: 不用。安装脚本检测到 BepInEx 已存在时会保持不动，但发现缺
      BepInEx\unity-libs 会自动补上这一层。

Q: 提示 DLL 被占用 / 覆盖不了？
   A: 游戏运行时会锁住 MLGG.AutoFarm.dll，更新前先完全退出游戏。

Q: 杀毒软件报毒？
   A: 这类注入型工具（BepInEx / Unity Doorstop）被误报很常见。
      不放心可以先看源码仓库，或只在离线环境使用。

Q: 改了 bot\scripts 里的模块，游戏没反应？
   A: 模块只是源码，引擎只读 bot\dist\logic.lua。改完要跑一次
      bot\tools\sync_scripts.ps1 重新合成（见下一节）。

Q: 支持哪些分辨率 / 语言？
   A: 靠界面节点路径识别，不依赖截图坐标，16:9 任意分辨率都可以。
      语言方面默认「自动」会同时识别官方中文 / 日文原版 / 常见汉化；
      如果装了改动很大的汉化补丁，看 textmap\textmap_miss.txt 补词即可。


八、改脚本 / 调规则（进阶）
----------------------------------------
脚本是模块化的：真正的源码在 bot\scripts\ 下（17 个模块），
bot\dist\logic.lua 只是按 build_order.txt 拼接出来的产物，不要手改。

改某个模块（比如迷宫决策）：
  1. 编辑 bot\scripts\maze\50_decision.lua
  2. 运行：
       powershell -NoProfile -ExecutionPolicy Bypass -File bot\tools\sync_scripts.ps1
  3. 游戏里 1 秒内自动重载（不用重启）

改 rules.txt / config.json：直接改 bot\dist\ 里的文件即可，同样是热加载。

注意：
- 动了 build_order.txt（增删模块、调顺序）必须重新跑一次 sync_scripts.ps1，
  否则 dist\logic.lua 还是旧内容；
- 模块顺序就是 Lua 的 local 作用域顺序：后面的模块能用前面的 local，
  反过来不行。报 "attempt to call a nil value" 先怀疑顺序；
- 各模块职责见 bot\scripts\README.md。


八、免责声明
----------------------------------------
本工具是第三方技术研究与自动化实践，与游戏开发商、发行商、运营商无任何关联，
未获其授权、认可或赞助。

- 用途：仅供个人学习、技术研究与个人游戏环境下的自动化实践。本工具不包含游戏
  本体的任何资源、数据或密钥，不提供修改服务器数据、伪造网络通信或绕过技术
  保护措施/反作弊机制的功能。
- 用户协议：使用自动化工具很可能违反游戏的用户协议/服务条款，可能导致账号被
  警告、封停或永久封禁。是否使用由你自行判断，账号及由此产生的一切后果由使用者
  自行承担。
- 合法来源：使用者应自行通过合法渠道获得游戏本体，并遵守所在国家/地区的法律法规。
- 禁止用途：不得用于商业用途、售卖、代练、工作室批量刷号、破坏游戏公平性
  （如排行榜、PvP、公会战）或任何侵犯他人合法权益的行为。
- 责任限制：作者不对因使用、误用或无法使用本工具造成的任何直接或间接损失负责，
  包括但不限于账号处罚、数据丢失、设备损坏、时间损失。本工具按“现状”提供，
  不附带任何明示或默示的担保。
- 权利主张：如权利人认为本工具侵犯其合法权益，请通过项目仓库的 Issue 联系，
  核实后将及时删除或调整相关内容。

安装包内附的 BepInEx 遵循 GNU LGPL-2.1（见 bepinex\LICENSE），
版权归 BepInEx 项目及其贡献者，上游：https://github.com/BepInEx/BepInEx

继续使用或分发本工具，即视为已阅读并同意上述声明。
