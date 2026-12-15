# 更新记录

## v0.4.3 — 2026-12-15

### 固定次数模式超过轮次上限

#### 修复

- 调装商店的 `SHOP_UNRESOLVED` 分支（有页面未满/没读到商品行，且还有矿）以前
  花完余额后直接点「完成」并 `return`，没有调用 `finish_shop`，所以固定次数模式
  的 `loops` 上限被绕过，会继续刷到 5/2 这种超轮次。
- 该分支现在统一走 `finish_shop`：固定次数按 `loops` 继续/停止；目标完成模式
  仍按目标/停滞/上限判断；目标完成（不设上限）仍然只认目标。
- 进店时残留弹窗被点掉、已经离开商店的分支也补上 `finish_shop`，不再漏过轮次检查。
- 回归测试新增 S12：商店有买不到/未满商品时，固定次数未到次数继续、到次数停止；
  `run_shop.ps1` 现在 29 项通过。

### 剧情选项前误点 Skip，选完退回普通模式

#### 修复

- `story_close_menu_for_choice` 的 `click=MenuButton` 是“路径包含”匹配；
  `MenuButtons/Container/SkipButton` 也包含 `MenuButton`，所以关菜单时误点了
  SkipButton，把 Skip 从粉色（on）切回蓝色（off），选完选项就退回普通模式。
- `story_close_menu_for_choice` 和 `story_menu` 改用精确
  `clickpath=.../Scenario/UI/RightTop/Menu/Container/MenuButton`，不再命中 SkipButton。
- Skip 图标状态检测（`StorySkipState` / `icon_adv_skip_0` 蓝/粉）未改动，仍然生效；
  新 UI 里的 `FrameSkipButton` 是透明点击层，不是 Skip 开关。
- 规则文件热加载生效，不需要重新编译插件或重启游戏。

### 2026-12-13 稳定性 / 200+ 区域 / 商店提速

#### 摘要

- 调装商店：矿见底立即离开，不再翻页扫描；升级动画卡顿修复；
  「连续 3 轮没有进展」不再因缓存页/矿空误判。
- 迷宫结算：正常通关不再误报「战斗失败」。
- 社团预取：一次「开始」只取一次，Lua 热重载不再重复回社团。
- 外援：同名不同实例可以编入；同一实例跳过；同名软惩罚，避免堆三只一样的。
- 区域：配置器解除 200 上限（可填 999）；200+ 区域选择先读真实最大层级再定位。
- 循环：每次「开始」已完成轮数归零，不再沿用上次的计数。
- 201+ 圣遗物结晶、目标完成（不设上限）见下方对应章节。

#### 调装商店

- 矿 `<=0` 时直接提交离开：不再只读扫描剩余页、解析本页、切后续页签；
  只有还有余额时才等「没花完」确认弹窗。
- 矿见底的那一轮不累计「连续无进展」，避免因为没翻页被误判为停滞。
- 升级动画卡顿：
  - Lua 每页买过东西后等 0.6s 再解析/切页签；
  - C# `UiScan.Collect` 改为只遍历场景中激活的 Button/Toggle/TMP_Text，
    不再扫预制体/资源，周期性扫描不再卡主线程。
- 进度签名改为「每个商品最后已知等级之和」，缓存页仍计入；
  不再因为跳过满级页导致总和变小、连续 3 轮误停。
- 目标全部完成/未完成、离开确认弹窗、缓存页算达标、离店前花光余额等
  12-11 的修复一并保留。

#### 迷宫结算

- C# `CheckAnomalies` 在迷宫结算页（`MazeSearchResult`）不再按文本判 DEFEAT；
  正常通关不会弹「战斗失败」。
- Lua `scout_settle` 只看 `depth < max` 判失败，`on_screen` 先按深度判断是否已通关。

#### 社团预取

- C# `Runner` 持久化 `club_prefetched` / `mark_club_prefetched`：
  Lua 热重载不会重置，只有重新点「开始」才清空。
- `club_preflight` / `club_prefetch_needed` / `maze_tick` 都会先检查这个标记；
  一次运行只取一次社团。

#### 外援 / 支援

- 同名映射：依次选中编队里同 master 的槽，读 `formation_selection` 的 `card=`，
  建立 slot → 面板卡 index；候选卡已在该槽则判为同一实例，跳过。
- 同名不同实例允许编入；同 master 已有成员时给软惩罚
  `helper_same_mid_penalty`（默认 15/只），明显更强才会安排，避免堆三只一样的。
- `formation_support_cards_detail` 输出每张支援卡的 index/mid/rarity/level/power；
  同 master 多张卡按稀有度/等级映射，必要时用 `S.party_support_uid` 排除已编入卡。
- 编入校验先看目标槽，不再全表找第一个同 `char_id` 的槽
  （修复同名 canonical ID 导致的 `actual=其他槽` 误报）。
- 外援池按钮的「無可選/选择できるキャラが 居ません」是占位文字，不再当空池跳过；
  候选日志打印实际 `attr`/`ctype`，属性池按真实候选过滤。
- 支援卡编入失败默认不再回退「未编队自有角色」（`helper_own_fallback=false`），
  避免同名卡索引错位点进别的角色。
- 支援性能：`party_dump`/`available_dump` 索引缓存、`GetMemoryDB` 2 秒缓存、
  `helper_dump`/`helper_click` 限定子树、固定等待改轮询。

#### 区域 / 循环 / 配置器

- 配置器「区域」上限从 200 提到 999；旧 `config.json` 里 `area.max=200`
  加载时自动升级；`levelCap()` 不再 `qBound(...,200)`，200+ 按每 10 区 +5 外推。
- 区域选择：目标 >200 或高于当前可见最大时，先滚到顶部读真实最大层级再算位置；
  目标高于列表最大会放弃/暂停，不再盲目漂移。
- C# `CurrentArea` 的 AreaContainer 兜底取消 `<=200` 限制。
- C# `_loops` 在 armed 上升沿清零，每次「开始」从第 1 轮重新计数。

#### 验证

- `research/mazesim/run_shop.ps1`：23/23 通过。
- 配置器用新源码构建通过（`build_test_area/AutoFarmConfigurator.exe`）。
- 需要重启游戏加载新 DLL 的 C# 改动：支援明细/同名映射、区域 200+、
  结算 DEFEAT、社团标记、UI 扫描、循环清零。

### 201+ 圣遗物结晶、无上限刷取、调装商店本地化补齐

#### 摘要

- 201 层起每个圣遗物子类新增 3 个可强化物，共 9 个「圣遗物结晶」。
- 配置器按区域处理：200 层及以下置灰并逐条提示，201 层起解锁。
- 新增「目标完成（不设上限）」刷取模式：只看目标，不看循环上限和连续无进展。
- 英文调装商店名称按游戏实际格式补齐；日文名确认来自游戏 MasterData。
- `config.json` 升到 v4，旧配置自动迁移；商店回归 27 项通过。

#### 圣遗物结晶（201 层起）

- 每个圣遗物子类（物理型 / EN型 / 敏捷型）追加 3 种可强化物：
  **圣遗物结晶【HP】 / 【攻击力】 / 【防御力】**，共 9 个。
- 配置器在 **200 层及以下仍显示这 9 行，但整行置灰**，并逐条提示
  「区域 200 以上开放强化」；201 层起自动解锁。配置项保留，不会因切区域丢失。
- 等级上限先按「初始 20 级，每 10 层 +10」外推（201 → 20，210 → 30，300 → 120）。
  默认勾「满级」；实际刷取用游戏内读到的 `cap`，不依赖这个公式。
- `config.json` 升到 v4：旧配置首次加载时自动补这 9 项（默认启用、满级），
  只迁移一次，之后用户删掉不会反复冒出来。

#### 刷取模式「目标完成（不设上限）」

- 刷取模式下拉新增第三项：**目标完成（不设上限）**。
- 该模式只会在所有已勾选目标都完成时停止：
  - 不看 `loops` 上限（输入框禁用，单位显示「次（此模式不生效）」）；
  - 不再因「连续 3 轮没有进展」停止。
- 适用场景：201+ 只打得过第一场战斗，靠每轮拿到的矿慢慢升级；
  连续几轮看不到等级变化也不会被误停。需要停止时手动点「停止」。
- 原「目标完成」保持不变（仍受 `loops` 上限和连续无进展保护）。
- 底部状态同步为「轮次 N（不设上限）」，不再显示有上限的 `N/50`。
- 模式下拉不再固定宽度，按最长选项计算最小宽度；中 / 日 / 英都不截断。

#### 调装商店本地化

- **中文 canonical**：配置里固定存 `圣遗物结晶【HP / 攻击力 / 防御力】`，
  稳定 ID 为 `artifact.{phys,en,agile}.crystal_{hp,atk,def}`；ID 不随翻译变化。
- **日文**：`アーティファクト結晶【HP / 攻撃力 / 防御力】`，来自游戏 MasterData
  `MazeBonusMaster/Name`（真实日文，不是直译），与 `textmap/jp.json` 逐字一致。
- **繁体中文**：沿用 `textmap/zh-tw.json` 的 `聖遺物 → 圣遗物`、`結晶 → 结晶` 规则。
- **英文**：按游戏实际格式 `Artifact Crystal - HP / - ATK / - DEF` 写入名称目录和
  `textmap/en.json`；旧圣遗物也统一为 `Artifact - HP / - ATK / - DEF / - AS / - CRT`。
  Lua 侧保留 `Artifact Crystal - HP` 等别名，即使没走 textmap 也能匹配。
- 配置器按界面语言显示目录名；用户改过名的商品仍显示自定义名。

#### 修复 / 小改

- 去掉商品名的「双击可重命名」浮窗提示（实际没有这个功能）。
- 200 层以下结晶行整行置灰，勾选框 / 目标等级 / 满级都不可操作；
  「全选」不会误改这些锁定项。

#### 验证

- 配置器中 / 日 / 英三语言截图检查：新模式不截断、底部轮次显示正确、
  结晶在 201 解锁 / 200 置灰并逐条提示、英文名称与实际 UI 一致。
- `research/mazesim/run_shop.ps1` 新增 S9/S10/S11：
  到上限但目标未完成继续；目标全部完成才停止；英文行名
  `Artifact Crystal - HP` 能匹配中文 canonical 配置。共 27 项通过。

#### 已知限制

- 结晶等级上限公式是「20 + 每 10 层 +10」的外推，游戏内更高层若再次提高上限，
  勾「满级」不受影响；手动填目标等级时可能需要再校正。
- 日文其他商品名（每日报告 / 类型装备 / 采掘）仍有暂定直译；圣遗物和结晶已确认。

### 删除联接更稳 + 失败诊断

- 「删除联接」/「卸载」删 `BepInEx\plugins\AutoFarm` 时不再只试 `DirectoryInfo.Delete()`：
  依次尝试 .NET 删除、`cmd rmdir`（不带 `/s`）、句柄 + `FileDispositionInfoEx`
  （`FILE_FLAG_OPEN_REPARSE_POINT`，不跟进目标）、以及 `fsutil reparsepoint delete`
  后再删空目录；每轮间隔重试，总计约 10 秒。
- 仍然失败时打印诊断，区分两类原因：
  - **当前进程对游戏目录没有写权限**（受限终端 / 沙盒 / 安全软件）：提示直接双击配置器、
    必要时以管理员身份运行；
  - **目录可写但联接被拒绝删除**：提示退出游戏 / DMM GAME PLAYER、关闭资源管理器窗口、
    临时排除杀软。
  同时打印当前用户、是否管理员、游戏目录可写、进程当前目录，以及每种删除方式的 Win32 错误。
- `uninstall.ps1` 使用同一套删除/诊断逻辑；`install.ps1` 重建联接前删除旧联接也走同一套。
- 退出码仍是 17（删联接失败），配置器会把诊断原文显示在失败提示和日志里。

### 配置器里直接安装 / 连接游戏

#### 一键连接（配置器 UI）

- 标题栏的「未连接 / 已停止」改成可点按钮；左侧「工具」下新增「连接游戏」。
  点开弹窗后列出检测到的游戏（Steam / DMM / 本目录），e服 / 免安装版手填
  游戏根目录（只接受根目录，实时校验 `muv_luv_girlsgarden*_Data`），点「安装」
  即可准备 BepInEx 并建立插件联接。
- 已安装状态按「联接是否指向本工具的 bot\dist」判断：本工具 / 其他副本 / 未安装；
  复制过 AutoFarm 文件夹时会显示「已安装（其他副本）」，重新安装即把联接指回本副本。
- 安装过程走 `install.ps1 -Json` 的事件流：步骤进度、错误、完成都由脚本输出，
  配置器只负责展示；安装中不允许关窗，避免半套 BepInEx。
- 新增 39 条界面文案（日本語 / English），三语言截图检查无截断。

#### 安装脚本（install.ps1）

- 新增 `-Detect`（只探测，输出 JSON 候选，不动任何文件）和 `-Json`（事件流）
  两个开关；`install.bat` 不带参数时行为不变。
- 自动探测扩到三个平台：
  - **Steam**：`appmanifest_4789870.acf` + `libraryfolders.vdf`（`installdir` 按
    UTF-8 读，日文目录名不再乱码）；appmanifest 缺失时仍兜底扫 `steamapps\common`。
  - **DMM**：DMM GAME PLAYER 的 `%APPDATA%\dmmgameplayer*\dmmgame.cnf` 里
    `contents[].detail.path`（5.5.29 实测没有写注册表）；再兜底扫 `defaultInstallDir`。
  - **本目录 / e服**：往上找 AutoFarm 所在的游戏目录；免安装版仍可手输。
- 初始化目标时优先「工具就在这个游戏目录里」的那一个；检测到多个安装又没指定
  `-GameDir` 时列出候选并退出（退出码 16），不再瞎猜。
- 安装前检查游戏是否在运行（进程路径 + 插件 DLL 独占读），在跑就退出码 10；
  目标盘不是 NTFS（e服放在 exFAT/移动盘）时给明确提示，退出码 15。
- 退出码：0 成功、10 游戏运行中、13 不是游戏目录、15 建联接失败、16 多个候选。
- `.bepinex-installed.json` 增加 `platform` 与 `linkMode` 字段，配置器用它
  回填 e服路径 / 显示安装来源。
- 子进程输出（配置器侧）走临时文件而不是管道，避开受限环境里 `CreatePipe` 失败。

#### 更新器（P0）

- 新增 `update.bat` / `update.ps1`：查 GitHub Release → 下载 + sha256 校验 →
  解包 → 逐文件三方比对 → 保留用户配置 → 整目录替换（上一版保留，可 `-Rollback`）。
- 用户文件默认保留：`config.json`、`rules.txt`、`textmap\custom.json`、
  `bot\data\scoring\*.xlsx`。`rules.txt` 有冲突时保留用户版，新版本写
  `rules.txt.new`，并列出新增 / 修改 / 顺序变化的规则 id。
- `rules.txt` 原始副本存 `.update\rules-<版本>.txt`；状态存 `.update\state.json`。
- 参数：`-Check` / `-WhatIf` / `-FromZip` / `-Force` / `-Rollback` / `-Prerelease`。
- 新增 `-AppDir`（对指定副本执行，发布前沙箱测试）和 `-SumsFile`
  （离线用本地 `SHA256SUMS.txt` 校验）；资产没有 digest 时自动改用
  Release 里的 `SHA256SUMS.txt`。
- 新增 `tools\test_update.ps1`：把安装副本复制到 `%TEMP%`，自动跑
  `-WhatIf` / 应用 / 回滚并逐项校验，不需要先把新包发到 Release。
- 版本比较改为完整 SemVer：`0.5.0-rc.1 < 0.5.0-rc.2 < 0.5.0`，且
  `0.5.0-rc.1 > 0.4.9`（忽略 `+build`）。当前是预发布版时不会提示降级到
  旧稳定版；同号正式版发布后会提示升级。
- 版本检查改为拉 `/releases` 列表按 SemVer 取最大（不再依赖 `/releases/latest`
  的发布时间顺序）；`-Channel stable|beta`（`-Prerelease` 等同 beta）。
- `-Check` 增加 15 分钟结果缓存（`.update\check-cache.json`），API 失败时回退
  上次结果；`-NoCache` 强制刷新。新增 `-WaitPid`、`-Json`、`-ResultFile`。
- 配置器「工具 → 检查更新」与启动自动检查（默认开，可在弹窗关闭）：
  显示当前/最新版本、更新说明；提供「立即更新」「跳过此版本」「打开发布页」；
  「启用预发布版（抢先体验）」复选框；选项存 `update-prefs.json`。
- 「立即更新」会关闭配置器并拉起 `update.ps1 -WaitPid`，游戏需先退出。
- 更新弹窗与「检查更新」入口的 46 条新文案补全日语/英语（lupdate 194 条全部完成）。
- 旁路文件只给 `rules.txt`（`rules.txt.new`）和评分表（`*.new.xlsx`）；
  `config.json` / `custom.json` 冲突时只保留用户版，不生成 `.new`。
- `release.ps1` 把更新器打进发布包，并加进必需文件校验。
- 用 v0.4.2 造 0.4.3 测试包验证：用户 config / rules / custom 保留、
  `rules.txt.new` 生成、新文件加入、旧文件删除、版本号更新、重复执行幂等、回滚正常。

#### 删除联接 / 卸载（配置器 UI）

- 「连接游戏」底部新增两个按钮：
  - **删除联接**：只删 `BepInEx\plugins\AutoFarm` 联接，保留 `bot\dist`、
    `config.json`、`rules.txt` 和 BepInEx；适合搬迁文件夹或临时断开插件。
  - **卸载**：删除联接 + 桌面快捷方式，并按安装记录清理安装包放进游戏目录的
    BepInEx 文件；汉化补丁等第三方插件和游戏本体保留。
- 两个操作都先弹确认框，完成/失败后自动刷新列表；执行中禁止关窗。

#### 安装 / 卸载脚本

- 联接的创建与删除改成 8 次指数退避重试（250 ms 起、封顶 2 s，总窗口约 10 s）：
  刚退出游戏、杀软扫描、资源管理器占用时不再直接抛 `access denied`；仍失败会
  列出该目录下仍在运行的进程，并提示手动删除。
- 安装/卸载的“游戏是否在运行”检测不再打开插件 DLL 做锁探测（那会触发杀软扫描，
  紧接着删除联接就可能被拒绝），改为按 exe 名匹配进程；读不到进程路径
  （提权运行）时按“在跑”处理，避免漏判。
- `install.ps1` 新增 `-RemoveLink`（只删联接；退出码 0/10/13/17）。
- `uninstall.ps1` 新增 `-Json` 事件流、游戏运行检查（退出码 10）和联接删除重试；
  开发布局下也能读到上一级的 `.bepinex-installed.json`。
- 两个脚本统一为 UTF-8 BOM（Windows PowerShell 5.1 读无 BOM 的中文脚本会按
  ANSI 解析，直接语法错误）。

## v0.4.2 — 2026-12-12

### 配置器自身多语言（日本語 / English）

- 配置器界面支持 **中文 / 日本語 / English**：标题栏新增语言按钮，
  切换后写设置并提示重启（可立即重启）；未设置时跟随系统语言
  （`ja→日本語`、`zh*→中文`、`en→English`，其余回落中文）。
  也可以用 `AutoFarmConfigurator.exe --lang ja` 强制指定。
- 新增 `I18n` 模块与 `i18n/*.ts`（108 条文案，日/英均已完成）；
  `QMessageBox` 的 OK/取消也随语言（打包内嵌 `qtbase_*.qm`）。
- 语言设置存 exe 同目录的 `ui-language.txt`：受限账户/沙箱里注册表可能不可写
  （`QSettings` 返回 `AccessError`，表现为「选了语言重启还是原样」）。
- 字体按语言切换首选字族（日文 `Yu Gothic UI`、英文 `Segoe UI`），并保留 CJK 兜底。
- 界面布局适配：参数标签、游戏文本下拉按内容自适应；最小窗口 1000×620，
  三语言 × 1120×740 / 1000×620 截图验证无截断。

### 多版本适配：新增繁體中文 / English

- 新增 `textmap/zh-tw.json`、`textmap/en.json`；配置器「游戏文本」下拉增加
  「繁體中文」「English」（原「文本」改名「游戏文本」，避免和界面语言混淆）。
- `TextMap` 支持 `ignoreCase` / `normalizeWidth` / `normalizeWhitespace` / `passthrough`：
  英文大小写、全角字母/数字、连续空白都能匹配；`MazeRouteSelection` 下的
  `BATTLE / REST / EVENT / HELP / BOSS` 按路线枚举保护，不会被英文表翻成中文。
- 新增 `textmap_unmapped.txt`：记录没命中 `exact/replace` 的 UI 原文 + 路径，
  给繁中/英文补表；`textmap_miss.txt` 继续只收日文假名。

### config v3：商品内置 ID + 名称目录

- `config.json` v3 给商品/子类/模式加稳定 `id`（`items[].id`、`subs[].id`、
  `params[].optionIds`），旧 v2 配置打开配置器时按（分类, 子类, 商品名）自动补 ID。
- 新增 `bot/dist/catalog/shop_catalog.json`：44 个商品 / 10 个子类 / 模式的中/日/英名称，
  配置器按界面语言显示商品名；用户改过名的仍显示自定义名。
  存放的 `name` / `value` 仍是中文 canonical，Lua 侧现有匹配不受影响。
- 发布链路：`release.ps1` 增加名称目录同步与必需文件校验。

### 商店购买：多语言文本补漏

- 英文：`Today's Limit:` / `Stock:` 未映射导致每日类读不到购买次数、整类跳过；
  补 `en.json` 的 replace 与每日/装备商品名 exact。英文磁盘商品实际写作
  **`Update Disc`**（不是 Disk），两条都保留。
- 繁中：磁盘/单元写作「更新磁碟」「更新單元」，之前没有对应映射；
  `zh-tw.json` 补 exact + replace（磁碟/單元/持有數/報告/機敏/聰慧/可愛/專用/電池…）。
- Lua `canon_shop_name` 增加别名归一（`Phys. Type ...`、`Artifact - ...`、日文/繁中商品名）
  并**忽略冒号**：「物理型装备：传感器」和「物理型装备传感器」现在能对上，
  不再把未满级商品当成"商店里没有"跳过；同时补了 單元/磁碟/盤 的繁简转换兜底。
- 配置器「当前持有」按名称目录里的中/日/英名逐个匹配 `itemMeta`，不再只认中文键。

### 多语言行为补强（区域 / 中断 / 遗物）

- 英文区域：`Area 195`、繁中 `區域 195` 现在能被 C# `AreaRe`
  （`区域|區域|エリア|Area`）解析，区域弹窗不再被误判为“没有打开”。
- 英文中断：顶栏 `Suspend` 打开 `End Dive / Suspend Dive` 弹窗后，
  优先按 `Ok Button Variant` 路径点“结束探索”，不再依赖 `确定/OK/はい` 文字；
  繁中/日文使用同一结构路径。
- 遗物 `mid`：C# 增加 `MazeRelicMaster.Names` 字典反查兜底（不是 `Name/Title`），
  并保留 AssetId 精确/数字匹配、`icon.Id` 兜底；英文客户端 `AssetId` 为空时
  仍能按遗物名拿到 ID。详见 `bot/docs/75-SCORING-TABLES.md` 的「遗物 mid 获取顺序」。
- 遗物点击改为 `pick.btn` 路径优先、文字兜底；生命核心改按 `mid=4002` 识别。
- 迷宫内商店新增 `shop_relics_dump()`，按图标 AssetId 反查 `mid`，
  Lua 侧 `score_relic` / `relic_tags` 优先按 ID 评分；英文/繁中商品名不再只靠关键词。

### 评分表：配置器读写 + 接口化

- 新增「工具 → 评分表」页（P1，只读）：三张表可切换，支持搜索、按列排序、按评级/定位/开关筛选，
  数据走 `scoring_api.py`（Python 子进程 + JSON），xlsx 仍是唯一真源。
- 评分页懒创建、切走保留；默认真实保持 Excel 顺序，点表头才排序。
- 新增调试参数：`--page scoring [--table relics|routes|chars]`、`--shot <png>`、
  `--selftest <txt>`（无界面自测：dump 行数、排序、筛选、搜索）。
- Python 探测顺序：`bot/tools/python`（随包运行时）→ `.venv` → DSH 运行时 → PATH；
  子进程不用管道（stdin 走 NUL、输出走临时文件），兼容受限环境。
- **随包 Python 运行时**：`bot/tools/python/`（约 13.5MB，`make_python_runtime.ps1` 生成），
  只带标准库 + openpyxl；配置器和 `导入*.cmd` 优先生效，不再要求用户装 Python。
  （`.gitignore` 已忽略，发布打包时从工作区带入即可。）
- Python 探测补全：`AF_PYTHON` 环境变量、python.org 默认安装目录、`py` 启动器、PATH；
  **探测失败不再缓存**（装好 Python 后点「刷新」即可重试），失败提示会列出每个候选的失败原因。
- 修复「TEMP 不可写」导致评分表打不开：子进程输出的临时文件改成先实测可写的目录
  （`TempLocation → tempPath → exe 目录 → 用户目录`），仍不可用时退回管道；
  探测过程写 `<exe 目录>\scoring.log` 便于排查。
- 评分表默认隐藏内部列（遗物 `ID`/`稀有度`/`最高稀有度`、角色 `角色ID`），搜索跳过隐藏列；
  滚动条加宽到 15px、灰色手柄。
- 角色页：`总分`（xlsx 里是 `=SUM(...)` 公式、没有缓存值）改为后端现算，位置在「特殊加成」之后，
  默认按总分降序；页面顶部提示「权重列暂未实装」。
- 外援「属性偏好分」（评分规则页「属性」组）全部设为 0：它只在选属性池时当偏置，
  不参与角色评分；原值（Cute 20 / Shy −10 …）没有可复现依据，且与现有角色数据不符。
- 评分规则对齐：评级「—」改为 0（未评级一律当弱），97 行「评分」全部等于评级换算值；
  （为 P2「评分随评级派生」做准备。）
- 评分表字段权限定稿：只有评级/特殊加成/备注/启用（角色）、评级/备注（遗物）、
  基础分/数值/开关/备注（路线）可写，其余列只读；数字列带范围（特殊加成 -50~50、
  基础分 0~100、路线参数按语义），表头用 `✎` 标可写列并附图例。
- 新增 `scoring_api.py check` 与配置器「校验」按钮：结构、重复键、数值范围、评分与评级一致性。
- 路线三页新增可写「备注」列（导出时保留用户备注）。
- 加载体验：切换表格时立即清空旧表并显示转圈遮罩（自绘，无图片资源），状态栏显示「加载中…」；
  有未保存改动时切换/刷新会先确认，避免误丢修改。
- 遗物页默认按「评级」降序（S → E，F 暂无数据）；`rank` 改为「越强越大」，点表头仍可切换。
- 保存失败可诊断：写回成功但重建失败（退出码 5）会弹详情对话框并展示导入脚本日志；
  Excel 删行导致的失败可直接「允许删除并重建」（新增 `scoring_api.py sync --allow-drop`）。
- 编辑交互优化：枚举/布尔列单击直接弹出下拉；编辑器（文本框/数字框/下拉）改为深色，不再白底看不清字；新增 --sheet <n> 调试参数。
- 评分表支持编辑与保存（P2）：双击编辑可写列（评级/特殊加成/备注/启用、遗物评级/备注、
  路线基础分/数值/开关/备注），改评级自动重算评分与总分；「保存」先预览 diff 再写回 xlsx
  并重建 dist，「撤销」丢弃本次改动；mtime 改字符串传输避免 double 丢精度。

### 工具与数据

- 同步工具：`tools/sync_to_repo.ps1` / `tools/common.ps1` 扫描遇到不可读文件不再崩溃；
  源码范围排除 `bot/tools/python/`（随包运行时）与 `bot/data/scoring/.backup/`（自动备份），
  避免把 13MB 二进制和备份提交进仓库；新增的名称目录 `bot/dist/catalog/` 纳入源码范围。
- 打包：评分表依赖随包——`bot/tools/python`（运行时）、`bot/tools/scoring`、
  `bot/data/scoring/*.xlsx` 与导入/导出脚本都会进发布包，并在校验里检查。
  默认配置改由 `packaging/default-config.json` 提供，避免把本机在用的
  `bot/dist/config.json`（区域、开关、故事自动）当成新用户默认；`release.ps1`
  构建前把 `VERSION` 写进 `BuildVersion.cs`，插件自报版本与发布版本一致
  （之前 DLL 里仍是旧版本号）。
- 数据：路线 `EVENT` 基础分 40、僵尸黑客特殊加成 35、遗物评级微调（`擦除者＋` 为测试用 E）。

### 外援编成与去重（2026-12-12）

- 外援池选择：池按钮上的「無可選 角色 / 选择できるキャラが 居ません」是占位
  文字，不代表池为空，必须点进去才会异步加载候选。之前误把它当空池跳过，已恢复。
  按钮文字读不到属性时 `choose_pool` 只能按位置猜测，日志会标「按位置猜测」；
  `handle_helper_decision` 会打印候选的实际 `attr`/`ctype`，与猜测不一致时记录，
  避免再把猜测当成事实。
- 外援同名角色编队：同名不同实例允许进队，不再按 mid 硬判重。
  - 新增同名映射：依次选中编队里同 master 的槽，读 `formation_selection` 的
    `card=`，建立 slot → 面板卡 index；候选卡 index 已在某个槽 → 同一实例，跳过。
  - 同 master 已有成员时给候选软惩罚（`helper_same_mid_penalty`，默认 15/只），
    只有增益超过惩罚才编入，避免无脑堆三只；明显更强时仍会安排。
  - 编入校验先看目标槽，不再全表找第一个同 `char_id` 的槽
    （修复同名 canonical ID 导致的 `actual=其他槽` 误报）。
  - 支援卡编入失败不再默认回退“未编队自有角色”（`helper_own_fallback=false`），
    避免同名卡导致 available 卡索引错位、点进别的角色。
- 外援同 master 多张卡：`formation_support_cards_detail` 只能按稀有度/等级区分；
  同一角色两张卡稀有度和等级都相同时仍会判歧义。现在用
  `S.party_support_uid[slot] = support:card:<idx>:<mid>` 记录已编入的卡索引，
  面板里排除这张卡，剩下的就是新副本；选槽后同样按这个索引排除/回退。
- 外援同角色多副本判定细化：`formation_support_cards_detail` 能按稀有度/等级区分时
  优先用它映射；稀有度/等级也相同的两张卡，用 `S.party_support_uid` 排除已编入的
  卡索引，剩下的就是新副本；只有该 mid 的所有卡都已编入才放弃。
  借来的支援卡拿不到可用的全局 CharacterId（`helper_char_id` 无匹配、队伍侧
  `char=0`），所以不能靠全局 ID 判重，卡索引是可靠映射。

## v0.4.1 — 2026-12-09

### 多版本 / 汉化适配

- 新增 `TextMap.cs`：扫描 UI 后先把按钮/文本按 `bot/dist/textmap/*.json`
  归一成官方中文，再交给 `rules.txt` / `logic.lua` / 商店解析。
  官方中文、日文原版、第三方汉化的 UI 文字现在共用同一套规则。
- 新增 `textmap/` 配置：`official-cn` / `jp` / `fan-cn` / `custom`；
  配置器底部「文本」下拉框可切换，`auto` 默认同时识别所有版本。
- 日文覆盖：`クエスト開始` / `ボイスなし` / `敗北` / `所持数` / `本日の購入回数` /
  `エリア` 等会映射到官方中文；`textmap_miss.txt` 列出没覆盖的原文，补
  `custom.json` 后约 1 秒生效。
- 结算失败识别改为 `TextMap.IsDefeat()`，同时认 `DEFEAT / 战斗失败 / 敗北 / 击败 / 战败`。
- 商店「持有数」「今日购买次数」「强化/购买」识别同时兼容日文与常见汉化写法。

### 修复

- 修复遗物选择约 8-10 秒才动作：`relic_cards_dump` 解析用了 Lua 的 `(.-)\t`，
  长遗物描述会触发 MoonSharp `pattern too complex`，`handle_relic` 每轮报错，
  直到 8 秒超时才交回 `rules.txt`。改为 plain `string.find` 分割，并给解析加
  `pcall` 兜底；解析失败时继续用文本扫描，不再卡 8 秒。

### 评分不再依赖翻译名

- 角色评分本来就按 `masterId`（`helper_meta` 第一优先级），这里确认并补齐文档。
- 遗物评分新增按 `MazeRelicMaster.Id`：
  - `relic_apply.py` 从 `relics.xlsx` 的 ID 列生成
    `maze/46_relic_mid.lua`（`RELIC_SCORE_BY_MID` / `RELIC_TAGS_BY_MID`）；
  - C# 新增 `relic_cards_dump()`，从遗物三选一卡片的
    `IconRelicArgs.AssetId` 反查 `MazeRelicMaster.Id`；
  - Lua 先按 ID 查分/标签，拿不到 ID 才退回名字 / 描述关键词。
- 旧 xlsx 没有 ID 列时，`relic_apply.py` 会从 `bot/dist/relics_list.txt` 按名字兜底补 ID。

### 与汉化补丁（BepInEx）共存

- 安装脚本不再整目录覆盖 BepInEx：已有 BepInEx 6（包括 `MuvluvMod` 自带的那份）
  就完全保留，只新增 `BepInEx\plugins\AutoFarm` 联接；检测到 `MuvluvMod` /
  `MuvluvUiTranslate` 只提示。
- 安装时写 `.bepinex-installed.json` 逐文件清单（路径 + sha256），
  卸载只删「清单里 + 内容没被改过」的文件；共享文件被补丁覆盖、或发现别的
  插件/配置时，整个 BepInEx 保留。
- 安装遇到不完整的 BepInEx 残留默认停止，不再静默改名；确认要覆盖时加 `-Force`。
- 卸载会清掉自己安装的 `interop\` / `cache\` / 日志，但只在这些目录没有外来内容时。
- 安装器目录识别改为 `muv_luv_girlsgarden*_Data`，同时支持 Steam、DMM 和 e 服免安装版；
  显式 `-GameDir` 会转成绝对路径，避免清单写成相对路径。
- 统一发布一个完整包：干净目录自动安装 BepInEx 6.0.0-be.793，已有 BepInEx 则复用；
  e 服免安装目录也使用同一个包，不再单独发 e 服包。
- 实测 Steam 与 e 服分别按各自 interop 重编的 DLL 字节相同（SHA256 一致），
  当前不需要单独变体；游戏更新导致类型变化时再按 -GameDir 重编。

## v0.4.0 — 2026-12-08

首个公开版本：迷宫自动探索、战斗副本、调装商店、外援编队，配 Qt 图形配置器；
安装包内置 BepInEx 6 IL2CPP，解压后双击 `install.bat` 即可使用。

### 功能

- 迷宫自动探索：区域推进、路线选择、遗物选择、事件处理
- 战斗副本：主线关卡 / 模拟战斗自动循环，失败自动暂停
- 调装商店自动购买：按优先级、百分比 / 目标等级、每日次数与矿量预算
- 外援自动选择与支援编队
- 图形配置器（Qt6）：副本参数、商店策略、实时状态、日志查看
- 规则 `rules.txt` / 配置 `config.json` / 脚本 `logic.lua` 全部热加载，改完秒级生效

### 评分表（可编辑）

- 遗物 / 路线 / 角色三张评分表统一成 Excel 维护：源文件在 `bot/data/scoring/*.xlsx`，
  双击 `bot/tools/导入*.cmd` 先预览再导入，自动重建 `dist/logic.lua`。
- 角色评分从 CSV 迁到 `characters.xlsx`（97 条逐字段校验一致）；生成
  `45_helper_meta.lua` 时额外输出 `HELPER_SCORE_CFG`（主定位 / 稀有度 / 评级 / 属性四张换算表），
  `80_helper.lua` 优先读它，生成表缺失时回退到代码里的默认值。
- 路线评分支持从 `40_config.lua` 反向导出（`导出路线评分.cmd`），表改乱了可一键重置；
  导入只改数值，不动注释和排版。
- 新增文档 [`bot/docs/75-SCORING-TABLES.md`](bot/docs/75-SCORING-TABLES.md)（流程、字段、排障）。

### 界面

- 配置器窗口可以调整大小：拖窗口四边/四角即可缩放（最小 940×620），
  标题栏新增「□ 最大化 / ❐ 还原」按钮，双击标题栏也能最大化/还原；
  最大化时按住标题栏拖动会先还原再跟随鼠标，和普通 Windows 窗口行为一致。
- `run.bat` 改成用 `start` 拉起配置器后立即退出，不再留一个一直开着的控制台窗口
  （调试 Qt 插件加载时改用 `run_debug.bat`，日志仍写 `run.log`）。
- 配置器加入应用图标与版本信息，改为 GUI 子系统（不再弹控制台窗口）。

### 修复

- 支援（外援）流程性能：
  - C# `DumpPartySlots` / `DumpAvailableCharacters` 原来是 O(n²)：每个槽位/每个可选
    角色都重新 `CopyTo` 整张角色表。现在每次 dump 只建一次索引（按 masterId /
    CharacterId），`GetMemoryDB` 缓存 2 秒，`RefreshCharacters` 1 秒内不重复调用。
  - `helper_dump` / `helper_click` 的 `FindObjectsOfType<IconBase>()` 全场景扫描
    限定到 `MazeHelperDecisionComponent` 子树。
  - Lua 侧：一次编入只读一次 `available_dump`；`party_dump` 直接带 name/type/attr/pos，
    省掉每次读槽位都跑的 `formation_dump` 全量遍历；编队后的大段 `formation_dump`
    诊断日志改到 `MAZE.verbose` 才输出。
  - 固定等待改成轮询：点候选后等编队界面、选槽后等编入结果都按 0.25s 轮询，
    典型情况省 2~4 秒；`place_support` 的最多 5 秒防抖缩短为 2 秒。
- 区域校验慢 / 反复校验：
  - 社团预取**没有真正离开迷宫主页**（在迷宫里打不开社团、未解锁）时不再
    `area_invalidate()`；旧逻辑每轮结束都会因此重新切区域，卡在主页几十秒。
  - 刚回主页区域数字还没渲染（读到 0）时先等文本可读，不再盲开区域弹窗：
    旧逻辑白等 7~9 秒，还可能把原本正确的 160 点成 161 再切回来。
  - 区域选择入口按钮 / 滚动条 / 弹窗行改成轮询，命中立刻点；入口没出现时不再空等。
- 顺序：区域校验发现社团预取还没做时先 `area_ok()` 让行，由 `run()` 先做
  `club_preflight`，预取完自动 `area_invalidate()` 再正式校验；
  避免「先切区域 → 去社团 → 回来区域又被重置」的重复工作。
- 社团预取重复：`maze_tick` 原来用 `club_preflight(true)` + 30 秒冷却强制重取，
  只要 `S.club_chars` 为空（未加入社团/解析失败）**每轮都会再回一次社团**。
  现在 `club_preflight` 在真正开始时置 `S.club_attempted`，`maze_tick` 只在
  「还没尝试过」时补一次，一次会话只取一次。
- 社团预取只在**迷宫主页**触发：脚本在战斗中/路线/关卡准备热重载时不再硬闯社团
  （旧逻辑会点左上返回，把当前流程点乱并误判“掉线回首页”）。
  迷宫主页按安全页处理：最多试 3 次、每次等 2 秒，社团界面加载慢不会再被误判成“打不开”。
- 目标全部完成后**不停止、不提醒**：离开商店的瞬间 C# 会清掉 `shop()` 协程，
  原来的 `stop_all()` 写在离开之后，永远执行不到。现在把停止原因放在
  「点结束」的同一帧写入（`leave_shop_checked` 的 `on_left` 回调）。
- 第二次进店误判「目标未完成」：整页已缓存为满级时不再跳过目标统计，
  缓存页直接算达标，避免已满目标因 `buy_sub` 未执行而缺 `SHOP_TRACK`。
- 进店通知弹窗误判：只有 OK 的 `TextModalWindow`（例如「每日兑换奖励量已更新」）
  被当成「还有货币没花完」的离开确认，点掉后直接结束本轮 → 卡在商店。
  现在只有带「取消」的弹窗才按离开确认处理；只有 OK 的通知点掉后继续购买。
- 调装商店「还有龙宫矿没花完」确认弹窗导致卡死：
  - 点「完成」后自动识别 `TextModalWindow`，点「结束 / 暂时离开 / OK」确认离开；
  - 有残留弹窗时先点「取消」回商店继续买，不再卡在弹窗上。
- 离开商店前先花光余额：`spend_all_rest` 扫所有页签（含未勾选商品），
  避免「升满一个商品后还剩一点矿就想走」；已确认全部页满级时跳过扫描。
- 购买可靠性：MAX / ×10 买不起时退回 ×1；×1 购买前确认倍率；列表刷新导致商品行
  瞬间读不到时重试 3 次；满级判定不再只信 `Maxed` 字段（等级到上限也算满）。

### 工程

- Lua 按模块拆分（`bot/scripts/`），打包时合成为单一 chunk
- 新增发布流水线 `tools/release.ps1`：编译 → 组装 → 校验 → zip + SHA256
- 发布包内置 BepInEx 6 IL2CPP（LGPL-2.1）：没装过 BepInEx 的玩家一键装好，
  已装过的完全不覆盖；卸载时按安装记录回滚，检测到别的插件则保留 BepInEx
- 发布包附带模块化脚本源码（`bot\scripts\` + `build_order.txt`）和合成工具
  `sync_scripts.ps1`，打包后仍可按模块调脚本；打包时校验 `logic.lua` 含全部模块
- 新增 `tools\release.ps1 -DataOnly`：不重编，只把脚本/规则/配置刷进已有发布目录
- 新增 `tools\switch_plugin.ps1`：开发目录 ↔ 发布包 一键切换插件联接（游戏运行时拒绝）
- 全项目去掉写死的机器路径：新增 `tools\common.ps1` 统一探测项目根 / 游戏目录 / Qt / MSVC，
  支持 `MLGG_GAME_DIR`、`AF_QT`、`AF_VCVARS`、`QTDIR` 覆盖；`AutoFarm.csproj` 缺目录时直接报错提示
- `build.bat` / `deploy_qt.bat` / `run*.bat` 统一走 `ui\QtConfigurator\env.bat` 自动定位工具链
- 修复从仓库根目录调用 `build.bat` 时 `%~dp0` 解析失败（批处理统一 CRLF 换行）
- 配置器链接补 `user32.lib`（`nativeEvent` 用到 `GetWindowRect`）
- 新增 `tools\sync_to_repo.ps1`：工作区 ↔ 正式仓库的差异对比与同步
  （`-Patch` 看 diff、`-Apply` 复制、`-Prune` 删旧文件、`-Commit` 提交；差异时退出码 2）
- 发布包内置 `BepInEx\unity-libs`（Unity 基础库，9.1MB）：BepInEx 首启本需联网从
  unity.bepinex.dev 下载，带上后可离线首启；安装脚本在目标缺这一层时自动补装，
  `interop` 仍按当前游戏版本本地生成（不打包）
- `tools\switch_plugin.ps1` 增加 `-List`（看当前指向与所有可切换版本），
  并补成"新克隆首次接入"也能直接用；README 增加首次上手步骤
- 显式 `-GameDir` 不再静默回退到 Steam 扫描：指错目录直接报错，避免改到别的游戏
  （`release` / `make_bepinex_bundle` / `install` 同步这个语义）
- 脚本失败改为红字退出，不再打印 PowerShell 堆栈
- 工具脚本不再依赖 `tools\` 这一层：仓库根改为按 `VERSION` + `bot\` 标记向上查找
  （`release` / `make_bepinex_bundle` / `switch_plugin` / `sync_to_repo` / `mkres` / `gen_icon`），
  脚本整体换目录名或层级也能工作
- 配置器随包附带 app-local VC++ 运行库（vcruntime140 / msvcp140 系列），
  玩家不需要另外安装 VC++ Redistributable；.NET 运行时本来就由 BepInEx 自带
- 首启时间口径改为 1-5 分钟（实测 Cpp2IL 约 73 秒 + 生成 interop 约 45 秒，一次性）
- README 澄清 AutoFarm 不一定要放在游戏根目录，放别处可用 `install.bat -GameDir` 指定
- 文档补充：目录联接是绝对路径，移动 AutoFarm 后在新位置重跑 `install.bat` 即可修复，
  只重建联接、不动 BepInEx/interop；跨盘迁移游戏目录用 `rmdir`（不带 `/s`）或
  `uninstall.bat -KeepBepInEx`，普通 `uninstall.bat` 会连 BepInEx/interop 一起删
- 安装/卸载改为目录联接（junction），配置器与插件共用同一份 `config.json`

### 测试

- 新增 `research/mazesim/run_shop.ps1`：调装商店离线回归（8 个场景，23 条断言，
  包含「离开时协程被清掉」「进店通知弹窗」等时序模拟）。
- `research/mazesim/run.ps1` 新增「区域校验为社团预取让行」用例；
  商店相关旧用例全部通过。

### 已知问题

- 杀毒软件可能对 BepInEx 注入行为误报
- 剧情选项按扫描到的第一个处理，遇到特殊分支需要手动介入
