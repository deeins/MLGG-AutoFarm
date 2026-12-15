# 自动更新方案（AutoFarm）

> 状态：**方案稿 v1（2026-12-12），未实现。**
> 目标：玩家不用再走「退出游戏 → 备份 config/rules/custom → 解压新包 → 重跑 install.bat」，
> 而是双击 `update.bat` 就能升到 GitHub Releases 上的新版本，**且用户改过的配置与规则不被覆盖**。
>
> 相关文档：[RELEASE.md](../../RELEASE.md)（打包）、[30-RULES.md](30-RULES.md)（规则语法）、
> [10-ENGINE.md](10-ENGINE.md)（引擎层）、`packaging/install.ps1`（安装器，是本文最重要的参照物）。

---

## 0. 一页结论

| 问题 | 结论 |
|---|---|
| 能不能做？ | **能。** 现有的 `build-info.json` 已经逐文件记了 `sha256`（v0.4.2 有 467 条），Release 资产也带 GitHub 计算的 sha256，做文件级差量不缺数据。 |
| 怎么判断"该更新"？ | 先比版本号（`releases/latest` 的 tag vs 包内 `build-info.json.version`），有新版才下载 64.4 MB 的 zip。 |
| 怎么判断"用户改过没有"？ | **三方比对**：旧包基线 `O`、当前磁盘 `C`、新包 `N`。只比新旧包会把"用户改动"和"旧版残留"混在一起。 |
| 用户配置怎么保？ | `config.json` / `rules.txt` / `textmap/custom.json` / `bot/data/scoring/*.xlsx` / `.bepinex-installed.json` 按用户资产处理；**`rules.txt` 默认保留用户版 + 生成 `rules.txt.new`，不自动合并**。 |
| 能原地覆盖吗？ | 不能裸覆盖。必须"解压到暂存目录 → 生成计划 → 校验 → 改名交换 → 失败回滚"。 |
| 跟 BepInEx 有什么关系？ | `bot/dist` 被游戏通过**目录联接**加载；更新只换 `AutoFarm` 里的文件，联接、`BepInEx\interop`、`dotnet\` 都不动、也不需要重跑 `install.bat`。 |

三个不可省略的前提（缺一个就会出事）：

1. **游戏和配置器必须先关闭**（DLL / exe 被进程锁住，替换会半途失败）。
2. **不能靠 git**（玩家拿到的是 zip，不是仓库），只能读 Release。
3. **`AutoFarm` 目录路径不能变**（安装器建的联接是绝对路径）。

---

## 1. 现在的安装形态（先对齐概念）

### 1.1 游戏根目录（安装后）

以本机 Steam 版为例：`E:\SteamLibrary\steamapps\common\マブラヴ ガールズガーデン\`

| 路径 | 是什么 | 谁创建 | 大小（本机实测） | 更新器 |
|---|---|---|---|---|
| `winhttp.dll` | Doorstop 注入器：游戏启动时先加载它，再由它拉起 BepInEx | `install.ps1`（仅当没有 BepInEx 时从包里装） | 小 | **不碰** |
| `doorstop_config.ini` / `.doorstop_version` | Doorstop 配置与版本戳 | 同上 | 小 | **不碰** |
| `dotnet\` | BepInEx 6 自带的 .NET 运行时（玩家不需要另装 .NET） | 同上 | 65.9 MB / 187 文件 | **不碰** |
| `BepInEx\core\` | BepInEx 6 IL2CPP 本体（Harmony、Cpp2IL、Il2CppInterop 等） | 同上 | 6.3 MB / 37 文件 | **不碰** |
| `BepInEx\unity-libs\` | 生成 interop 用的 Unity 基础库；随包带，首次启动免联网 | 同上 | 9.1 MB / 72 文件 | **不碰** |
| `BepInEx\interop\` | **首次启动现场生成**的 IL2CPP 适配层，和本机游戏程序集绑定 | 游戏 + BepInEx（运行期） | 173.8 MB / 184 文件 | **不碰**（换了 DLL 也不用重建） |
| `BepInEx\config\` | BepInEx 自己的配置（`BepInEx.cfg`） | 运行期 | 小 | **不碰** |
| `BepInEx\plugins\AutoFarm` | **目录联接（Junction）**，不是拷贝；指向 `AutoFarm\bot\dist` | `install.ps1` | 0（只是链接） | **不碰**（内容随 `bot/dist` 更新） |
| `BepInEx\plugins\MuvluvMod` 等 | 玩家自己的汉化补丁/其它插件 | 第三方 | 大 | **不碰** |
| `AutoFarm\` | 本工具（见 1.2） | 玩家解压 | 142.2 MB / 780 文件（v0.4.2） | 更新目标 |

本机联接的实际指向：

```
BepInEx\plugins\AutoFarm  →  ...\tool\bot\dist
```

开发机上是直接联到工作区 `bot\dist`，正式安装则是 `AutoFarm\bot\dist`。两者都是**绝对路径**——这一点决定了更新方式，见 1.3。

### 1.2 AutoFarm 目录

| 路径 | 内容 | 更新时 |
|---|---|---|
| `AutoFarmConfigurator.exe` + `Qt6*.dll` + `platforms\` + `styles\` + `vcruntime*` | 配置器 GUI | 覆盖 |
| `install.ps1` / `install.bat` / `uninstall.*` / `README.txt` / `CHANGELOG.md` / `build-info.json` | 安装与说明 | 覆盖 |
| `bepinex\` | **内置的 BepInEx 6 底座副本**（BepInEx 6.0.0-be.793，81.3 MB / 303 文件），只在"游戏里没有 BepInEx"时由 `install.ps1` 拷进游戏根目录 | 覆盖（不影响已装好的游戏） |
| `.bepinex-installed.json` | `install.ps1` 写的安装标记：`gameDir`、BepInEx 版本、`frameworkOwned`、**我们装进游戏目录的每个文件 + sha256**（卸载时按它精确删） | **保留**（它描述的是游戏目录侧，不是包内文件） |
| `bot\dist\` | **插件真正加载的目录**（通过联接）：`MLGG.AutoFarm.dll`、`MoonSharp.Interpreter.dll`、`logic.lua`、`rules.txt`、`config.json`、`textmap\`、`catalog\` | 按 §2 分类处理 |
| `bot\scripts\` | Lua 模块源码（`shared/` `maze/` `battle/`）、`build_order.txt`、`sync_scripts.ps1` | 覆盖 |
| `bot\data\scoring\*.xlsx` | 角色 / 遗物 / 路线评分表，**玩家可在配置器里编辑并保存** | **保留用户版** |
| `bot\tools\` | 评分脚本 + 随包 Python 运行时（13.7 MB / 416 文件） | 覆盖 |

### 1.3 目录联接（junction）——为什么更新方式被它"框住"

- 联接里存的是**目标绝对路径**。把 `AutoFarm` 改名成 `AutoFarm.old`，联接立刻失效；再把 `AutoFarm.new` 改名成 `AutoFarm`，路径复原，联接又好了。
- 所以"改名交换"可行，但**中间不能停**，也不能把 `AutoFarm` 搬家/改名后不恢复。玩家若把 `AutoFarm` 手动挪走，联接就断了——更新器要用 `.bepinex-installed.json` 里的 `gameDir` 反查联接，发现指向不对就提示"重跑 install.bat"。
- 反过来说：**更新内容不需要重跑 `install.bat`**，也不需要重建快捷方式。

### 1.4 `BepInEx\interop` 为什么不用重建

`interop` 是把游戏 IL2CPP 程序集反编译出来的 C# 适配层，只跟**游戏版本**绑定，跟本工具的 DLL 无关。更新 `AutoFarm` 不改变游戏程序集，所以：

- 不触发 Cpp2IL 重跑（省 1–2 分钟）；
- 玩家更新后首次启动仍然是"几十秒"，不是"1–5 分钟"；
- 游戏本身更新（Unity/程序集变了）时，BepInEx 自己会重新生成，与更新器无关。

---

## 2. 文件分五类（更新规则的基础）

| 类别 | 路径模式 | 典型文件 | 更新动作 |
|---|---|---|---|
| **P 程序** | `AutoFarmConfigurator.exe`、`Qt6*.dll`、`platforms\`、`styles\`、`*.dll`、`bot\dist\*.dll`、`bot\dist\logic.lua`、`bot\scripts\**`、`bot\tools\**`、`install.*`/`uninstall.*`、`README.txt`、`CHANGELOG.md`、`bot\dist\textmap\{official-cn,jp,zh-tw,en,fan-cn}.json`、`bot\dist\catalog\**` | 运行时/工具 | 用新包覆盖；玩家改过的旧文件备份为 `.user-bak-<时间>` |
| **U 用户配置** | `bot\dist\config.json`、`bot\dist\rules.txt`、`bot\dist\textmap\custom.json` | 玩家自己的设置/规则/词表 | 默认保留；规则见 §4.4 |
| **D 用户数据** | `bot\data\scoring\*.xlsx` | 评分表（配置器里改过） | 保留；新包版本放 `*.new.xlsx` 供对照 |
| **V 第三方底座** | `bepinex\**`、`.bepinex-installed.json` | 内置 BepInEx 副本 / 安装标记 | 副本覆盖（不生效于已装好的游戏）；标记**保留** |
| **R 运行期产物** | `bot\dist\{armed,pause,status}.{txt,json}`、`bot\dist\textmap\textmap_{unmapped,miss}.txt`、`bot\dist\*.log`、`bot\dist\*.bak-*`、`captures/`、`AutoFarm\*.log`、`scoring.log`、`afscoring-*.out/.err`、`ui-language.txt` | 状态、日志、备份 | **一律不碰**（既不加也不删） |

两条由此推出的硬规则：

1. **不能"删掉所有不在新包里的文件"**。`bot\dist` 里有大量运行期产物（玩家的日志、`.bak`、`textmap_miss.txt`），新包里没有，但它们不是"被上游删除"。
2. **不能只按新包清单判断**。`build-info.json` 不含 `bepinex\`（只记摘要），也不含安装后才生成的 `.bepinex-installed.json`；"新包有、清单没有"是正常情况。

---

## 3. `rules.txt` 解剖（为什么它是最麻烦的一个文件）

### 3.1 语法

由 `bot/AutoFarm/src/Rules.cs` 解析，`#` 或 `//` 开头为注释：

```ini
[rule]
id=route_confirm
has=RouteSelectButton        # 界面里出现这个路径才触发
click=RouteSelectButton      # 点它
wait=1.5                     # 点击后最多等界面切换 1.5s（界面一变就提前继续）
cooldown=6.0                 # 同一规则两次执行的最小间隔
delay=0.5                    # 条件满足后先观察 0.5s 再点
dungeon=maze                 # 只在该副本生效；不写 = 通用
index=2                      # 多个候选时点第几个
```

支持的键：`id` `enabled` `has` `not` `hastext` `nottext` `dungeon` `click` `clickpath` `clicklabel` `labeled` `wait` `cooldown` `delay` `index` `action` `pos`。

三个与"自动合并"直接冲突的性质：

1. **顺序即优先级**：按文件中出现顺序，先匹配先执行。`rules.txt` 自己就写着"必须放在 `battle_sim_prep` 前面，否则会先点按钮、永远轮不到暂停"。
2. **未知键静默忽略**：新版本加了新键、玩家用旧版 DLL 时不会报错，但也**不会生效**——所以"规则文件新、DLL 旧"是一种隐蔽的错配。
3. **注释也是逻辑**：大量"别加这条规则"的警告写在注释里，合并工具会把它们当普通文本处理。

### 3.2 现在这份文件里有什么

源文件 `tool\rules.txt`：328 行、**30 条 `[rule]`**，按用途分六组：

| 组 | 规则 id | 作用 |
|---|---|---|
| 通用兜底 | `net_ok` | 网络错误弹窗先点「确认」（新 DLL 已由引擎处理，这条是旧 DLL 的兜底） |
| 标题/入口 | `title_start` `title_start_ingame` | 标题页点 Start（含"游戏内回标题"多一层 `GameUi/Title/`） |
| 主线战斗 | `battle_main_start` `battle_sim_prep` `battle_sim_no_attempts` `battle_formation_ok` `battle_levelup_close` `battle_result_next` `battle_next` `battle_defeat` `battle_defeat_cn` `battle_defeat_jp` `open_prep` `sortie` | 出击准备 → Sortie → 结算「下一步」→ 循环；次数用完/战败 → 暂停 |
| 剧情 | `story_ok` `story_voice_off` `story_confirm_ok` `story_choice` `story_skip` `story_menu` `story_play` `story_advance`（+ 部署目录里还有 `story_close_menu_for_choice`） | 仅配置器勾选「自动过剧情」时生效；选项默认选第一个 |
| 迷宫 | `route_confirm` `relic_pick` `event_outcome_next` `event_option_rest` `boss_result_next` `result_next` `leave_shop` | 路线确认、遗物选第 3 张（`index=2`）、事件休息、BOSS 结算先等 6 秒、商店离开 |
| 已注释的"别开" | `leave_helper` `skip_battle` | 会抢在 Lua 之前点击，注释里写明原因 |

**两份副本会漂移**：`tool\rules.txt`（源）与 `bot\dist\rules.txt`（部署/发布用）现在差 18 行——部署那份多一条 `story_close_menu_for_choice`，`route_confirm` 多了 `delay=0.5`。`release.ps1` 已经会就此打警告，更新器也必须以**已安装的那份**为基线，而不是仓库源文件。

### 3.3 玩家会改什么

- 时间参数：`wait` / `cooldown` / `delay`（最常见的"调快点/调稳点"）；
- `index`（遗物选第几张、选项选第几个）；
- 追加自己的规则（某个副本专用按钮路径、某段剧情跳过）；
- 注释掉不想要的规则（例如 `skip_battle`、`leave_helper`）。

### 3.4 为什么不能直接覆盖

- 覆盖 = 玩家调好的节奏、自己加的路线/按钮路径**全部消失**，且没有提示；
- 而保留 = 新版本针对新按钮路径、语言差异的修复**拿不到**，可能"更新了反而不能跑"。

两边都有代价，所以这不该由脚本来赌。

### 3.5 为什么也不建议自动合并

- 合并工具不知道"规则顺序即优先级"：把新规则插在中间，可能让 `battle_sim_no_attempts` 抢到/抢不到 `battle_sim_prep`；
- 冲突标记（`<<<<<<<` / `=======`）没有 `=` 键名以外能被解析的语义，带 `<<<` 的行会被当成无效行跳过，上下两段则被并进同一条规则或拆成两条，表现为"某条规则凭空消失/参数错乱"，非常难排查；
- 语义合并（按 `id` 对齐）能处理"参数改了"，但处理不了"玩家把 A 挪到 B 前面"这种有意排序。

### 3.6 推荐策略（待确认）

| 方案 | 行为 | 评价 |
|---|---|---|
| **A（推荐）保留 + 提示** | 保留玩家 `rules.txt`；新包默认规则写成 `rules.txt.new`；控制台打印新增/修改的规则 id 列表 | 行为绝不悄悄变；玩家想用新规则时自己比对 |
| B 按 id 语义合并 | 同 id 只改未被动过的键；新 id 追加到末尾 | 能吃到大部分修复，但顺序问题仍在，需要额外校验 |
| C 总是覆盖 | 玩家改动全丢 | 只在"玩家从没改过"时才对 |
| D 双向提示 | 更新器检测到玩家改过就停下，让玩家先选（覆盖/保留/看 diff） | 最稳，但多一步交互 |

无论选哪个，都保留一条底线：**`rules.txt` 写盘前先备份**（`rules.user-bak-<时间>`），并校验"合并后仍能被解析出 ≥ 原有规则数"。

---

## 4. 版本检测与差异判定

### 4.1 版本从哪来

| 位置 | 用途 |
|---|---|
| GitHub tag（如 `v0.4.2`） | 远端版本（`releases/latest`，默认排除 prerelease） |
| 包内 `build-info.json.version` | 已安装版本（**权威**；v0.4.0/0.4.1/0.4.2 都有这个文件，已核对） |
| 仓库根 `VERSION` | 只给打包用，**不在发布包里**，更新器不看它 |
| 资产 `digest` | zip 的 sha256（GitHub 自动算；v0.4.2 实测 `1d898351…a7f2`） |

### 4.2 检查接口

```
GET https://api.github.com/repos/deeins/MLGG-AutoFarm/releases/latest
Headers: User-Agent: MLGG-AutoFarm-Update/1.0
         Accept: application/vnd.github+json
         If-None-Match: <上次的 ETag>   ← 命中 304 就省流量也省额度
```

- 匿名限流 **60 次/小时/IP**（按安装量算足够），但要处理 `403 rate limit`，给出"稍后再试"而不是"更新失败"。
- 版本比较用 `[version]` 或逐段数字比较，不比较字符串（`0.10.0` > `0.9.0`）。
- 结果缓存到 `AutoFarm\.update\state.json`（`lastCheck`、`etag`、`latestTag`），默认**每天最多查一次**，`--force` 跳过缓存。
- 断网/超时/证书错误 → 打印原因并退出 0（"没检查成功"不是错误），不阻断玩家使用。

### 4.3 三方基线：`.update\state.json`

只靠 `build-info.json` 有一个坑：更新时"保留"下来的用户文件，在下一轮会被当成"用户改过"，永远冲突。所以需要一份**上次更新结束时的实际状态**：

```json
{
  "version": "0.4.2",
  "packageSha256": "1d89…",
  "baseline": {
    "bot/dist/config.json": { "sha256": "…", "origin": "user"  },
    "bot/dist/rules.txt":   { "sha256": "…", "origin": "user"  },
    "bot/dist/logic.lua":   { "sha256": "…", "origin": "package" }
  }
}
```

- `baseline[path].sha256` = **上次更新结束时磁盘上的哈希**（不是包内哈希）；
- `origin` = 这个文件当时是"按包覆盖的"还是"保留用户的"。

判定（`b` = baseline，`c` = 当前磁盘，`n` = 新包）：

| 条件 | 含义 | 动作 |
|---|---|---|
| `origin == user` | 上次就判定为用户资产并保留 | **永远保留**，只写 `.new` 旁路文件；不看哈希 |
| `origin == package` 且 `c == b` | 上次装的是包内版本，玩家没动过 | 安全换成新版 |
| `origin == package` 且 `c != b` | 玩家改了包内文件 | 程序类覆盖 + 备份；配置类保留 + `.new` |

> `origin == user` 这一条不能省：否则"用户改过的 `rules.txt` 在 0.4.2 被保留（origin=user）→ 0.4.3 更新时哈希没变 → 被当成'没改过'而换回默认"——用户的规则会在**第二次更新**时悄悄消失。

首次运行（没有 `state.json`）时，用 `build-info.json` 的 `files` 初始化 `baseline`（`origin=package`）；若连 `build-info.json` 都没有（极老版本或开发目录），**不自动应用**，只提示"请用完整包重装/先跑 install.bat"。

### 4.4 冲突矩阵

下表"没改"均指 `origin == package 且 C == baseline`；**只要 `origin == user`，U/D 类一律保留**，不再看哈希、也不删。

| 文件类别 | 没改 | 改过（`origin=package`） | 新包新增 | 新包删除 |
|---|---|---|---|---|
| P 程序 | 覆盖 | 覆盖 + `.user-bak-<ts>` 备份 | 新增 | 删除 |
| U `config.json` | 覆盖（新默认配置） | **保留**，提示"新版本新增字段：…"（配置器打开时会自动补 id / 缺省） | 新增 | — |
| U `rules.txt` | 覆盖 | **保留** + 写 `rules.txt.new` + 打印新增/变更规则 id | 追加到 `rules.txt.new` 末尾（不直接写进用户文件） | 不删（用户文件里自留） |
| U `textmap/custom.json` | 覆盖（仍是空模板） | 保留 | 保留 | — |
| D `bot/data/scoring/*.xlsx` | 覆盖 | **保留** + `*.new.xlsx` | 新增 | — |
| V `bepinex/**` | 覆盖 | 覆盖（第三方运行时，玩家不该改） | 新增 | 删除 |
| V `.bepinex-installed.json` | 保留 | 保留 | 保留 | — |
| R 运行期产物 | 不碰 | 不碰 | 不碰 | 不碰 |

更新成功后写回 `state.json` 时，按**实际落盘结果**记 `origin`：程序类 `package`，被保留的配置/数据 `user`，换成了新默认的配置 `package`。

---

## 5. 更新流程（分步）

```
update.bat [--check] [--apply] [--zip <path>] [--force] [--rollback] [--yes]
```

| 步 | 动作 | 失败时 |
|---|---|---|
| 0 | **预检**：读 `build-info.json`、`.bepinex-installed.json`；检测游戏/配置器进程；检测磁盘 ≥ 500 MB；检查 `AutoFarm` 是否可写 | 打印原因，退出码 10–19，不改任何文件 |
| 1 | **查版本**（§4.2）；`--check` 到此为止 | 退出 0（未检查成功）或 20（网络错误） |
| 2 | **下载** zip 到 `%TEMP%\MLGG-AutoFarm-update-<guid>\pkg.zip`；3 次重试（指数退避）；显示进度 | 清理临时目录，退出 21 |
| 3 | **校验** sha256（资产 `digest` 优先；缺失则用 Release 附带的 `SHA256SUMS.txt`） | 重新下载一次，仍失败 → 退出 22 |
| 4 | **解压** 到 `...\new\AutoFarm\`（用 `System.IO.Compression` 手动展开，条目必须是 `/` 分隔，顶层必须是 `AutoFarm/`） | 清理，退出 23 |
| 5 | **生成计划**：基线 / 当前 / 新包 三方比对（§4.3）；输出"新增 / 覆盖 / 保留 / 冲突 / 删除"清单与总字节数；`--yes` 之前先给玩家看 | 计划异常（如清单文件数 0）→ 退出 24 |
| 6 | **写盘**：① 复制旧 `AutoFarm` → `AutoFarm.update-new`（含运行期产物、U/D/V 保留文件）② 按计划覆盖 P 类 ③ 处理 U/D 类保留与 `.new` ④ 写 `state.json`、校验必需文件 | 失败 → 删除 `update-new`，原目录未动 |
| 7 | **交换**：`AutoFarm` → `AutoFarm.old-<旧版本>`；`AutoFarm.update-new` → `AutoFarm`；校验联接仍可访问 `logic.lua` | 交换失败 → 改回；退出 25 |
| 8 | **收尾**：打印 CHANGELOG 摘要；提示"下次启动游戏即可"；保留上一版目录（供 `--rollback`），清理更老的 | — |

> 注：步 6 的"复制旧目录"会多占一份磁盘（142 MB），换来的是"任何一步失败都原样可回退"。
> 如果嫌慢，可以做"只复制需要保留的文件 + 硬链接复用其余文件"，但第一版不必优化。

### 5.1 为什么不是"原地逐文件覆盖"

- 逐文件覆盖时，第 300 个文件失败 → 安装处于半新半旧，玩家看到的现象是"插件加载失败"而不是"更新失败"；
- 改名交换在 NTFS 上是**元数据操作，瞬间完成**，失败点只有一个，回滚就是把两个改名反过来；
- 代价：交换期间（毫秒级）联接短暂失效——只要游戏/配置器已关闭，无影响。

---

## 6. 原子性、回滚、锁

### 6.1 进程检测

| 进程 | 锁住什么 | 处理 |
|---|---|---|
| `muv_luv_girlsgarden_cl.exe`（Steam）/ DMM 版 exe | `bot\dist\MLGG.AutoFarm.dll`、`MoonSharp.Interpreter.dll`、`logic.lua`（读取中） | 拒绝更新，提示"请先退出游戏" |
| `AutoFarmConfigurator.exe` | 自身 exe、`config.json`（读写）、`bot\tools\python\python.exe`（评分表） | 拒绝更新，提示"请先关闭配置器" |
| 资源管理器预览 / 杀软扫描 | 偶发占用 | 重试 3 次（200 ms 间隔），仍失败 → 退出 26 |

优先用"尝试以 `FileShare.None` 打开目标 DLL"来判定，而不是只比进程名——玩家可能改过 exe 名，或用启动器。

### 6.2 回滚

- 保留上一版目录 `AutoFarm.old-<version>`，`update.bat --rollback` 直接改名换回并恢复 `state.json`；
- 只保留一份旧版本（再往前的删除），避免磁盘无限增长；
- 玩家手动回滚 = 把 `AutoFarm.old-*` 改回 `AutoFarm`（README 里写一句）。

### 6.3 磁盘占用

| 项 | 大小 |
|---|---|
| zip（临时） | 64.4 MB |
| 解压新包 | 142 MB |
| 旧版保留 | 142 MB |
| **峰值** | **≈ 350 MB**（含临时目录与旧版），建议提示"预留 500 MB" |

### 6.4 幂等

同一版本重复执行 `--apply` → 检测到 `version` 相同且 `baseline` 与实际一致，直接退出"已是最新"；`--force` 可强制重装当前版本（用于修复被杀软删掉的文件）。

---

## 7. 网络与分发

| 问题 | 处理 |
|---|---|
| GitHub API 限流 | 带 `User-Agent`；`If-None-Match`；每日缓存；403 时提示"每小时 60 次，稍后再试" |
| TLS | Windows PowerShell 5.1 需 `[Net.ServicePointManager]::SecurityProtocol = 'Tls12'` |
| 国内下载慢/失败 | 支持 `-FromZip <本地文件>`（玩家用浏览器/迅雷下好再更新）；可选配置镜像前缀 `MLGG_MIRROR`，默认不启用 |
| 校验 | 先 sha256，再检查 zip 顶层只有 `AutoFarm/`、条目用 `/`、文件数合理（与 `build-info.json` 数量级一致） |
| 现在缺的东西 | Release **只上传了 zip**，`SHA256SUMS.txt` 没传；虽然资产 `digest` 可用，但建议一起传，给手动下载的用户 |
| 断点续传 | 第一版不做；失败重下（64 MB，可接受） |

**安全边界**：更新器只做"下载 → 校验 → 解包 → 替换文件"，**不执行**包里的任何脚本（`install.ps1`、`sync_scripts.ps1` 都不跑），也不联网上报。玩家若需要重装联接，自己跑 `install.bat`。

---

## 8. 发布侧要配合改的地方

| 改动 | 位置 | 说明 |
|---|---|---|
| 把 `update.bat` / `update.ps1` 打进包 | `tools/release.ps1` 白名单 + `$required` 校验；`-DataOnly` 也复制 | 更新器必须随包分发，不能靠玩家单独下 |
| 单独上传清单资产 | `release.ps1` 打包后 | 建议名 `manifest-v<版本>.json`（= `build-info.json` 的裁剪版：`version` + `files[]`，gzip 后几十 KB）。这样"检查更新"能先拉几 KB 算出变化文件，再决定是否下 64 MB |
| 上传 `SHA256SUMS.txt` | `RELEASE.md` 上传清单 | 现在只传了 zip |
| 清理打包残留 | `release.ps1` 的 `$leak` 检查 | v0.4.2 包里混进了 `scoring.log`、`afscoring-*.out/.err`（打包后生成），说明"目录内容 ≠ 清单内容"；顺便把 `.update\`、`ui-language.txt` 加进排除 |
| 版本一致性校验 | `release.ps1` | `VERSION` / `build-info.version` / tag 三者一致才允许打 zip |
| README 升级段改写 | `packaging/README.txt` | 从"手动备份三件套"改成"双击 update.bat；升级前请退出游戏" |

---

## 9. 分阶段实施

| 阶段 | 内容 | 预估 | 验收 |
|---|---|---|---|
| **P0** | `update.ps1` + `update.bat`：检查、下载、校验、三方比对、交换、回滚 | 1–1.5 天 | 用 v0.4.1 安装包 + 手改 `config.json`/`rules.txt`，升到 v0.4.2，改动保留、新文件到位 |
| **P1** | 配置器加「检查更新」按钮（只负责调 `update.bat --check` 并展示结果，不做下载） | 0.5 天 | 点击后能显示"当前 / 最新 / 变化文件数" |
| **P2** | 启动时静默检查（每周一次）+ 有新版时状态栏提示；不自动下载 | 0.5 天 | 断网不弹错、不卡启动 |
| **P3** | 可选：difflog、失败上报（本地日志）、镜像 | — | — |

先把 P0 做扎实；P1/P2 都建立在"比对逻辑已经被真实升级验证过"之上。

---

## 10. 验收清单（P0 必须全过）

- [ ] `0.4.1 → 0.4.2` 真实升级：`config.json`、`rules.txt`、`custom.json`、`scoring/*.xlsx` 内容不变
- [ ] 玩家改过 `rules.txt` → 保留，且生成 `rules.txt.new`，汇总里能看到新增规则 id
- [ ] 玩家没改过 `config.json` → 换成新默认配置（不是旧默认）
- [ ] 新增文件（v0.4.2 的 400+ 个 `bot/tools` 文件）全部到位
- [ ] 游戏运行中执行 → 拒绝，退出码 10，现场无改动
- [ ] 配置器开着执行 → 拒绝，退出码 11
- [ ] 断网 / sha256 不符 → 清理临时目录，原目录完好
- [ ] 交换后 `BepInEx\plugins\AutoFarm\logic.lua` 仍可访问（联接未坏）
- [ ] `--rollback` 能回到旧版本，且 `state.json` 一致
- [ ] 重复执行 → "已是最新"，不做任何写操作
- [ ] 删除一个程序文件后 `--force` 重装能补回

---

## 11. 未决问题（需要产品决定）

1. **`rules.txt` 默认策略**：§3.6 的 A（保留 + `.new`）还是 D（停下让玩家选）？——推荐 A，D 作为 `--interactive` 的可选行为。
2. 是否允许玩家在更新器里勾"覆盖我的 rules.txt"（一次性的）？
3. 检查更新的时机：只在玩家点按钮，还是游戏启动/配置器启动时静默查一次？
4. 镜像/代理要不要内置（默认不启用，但读环境变量）？
5. 是否把"更新日志摘要"也做成中文/日文/英文（跟配置器 i18n 对齐）？

---

## 12. 工作分解（可执行清单）

> 状态：**P0 核心 + P2 配置器入口已实现（2026-12-15）**——
> `packaging/update.ps1` / `update.bat`、`tools/test_update.ps1`、配置器
> 「检查更新」对话框（启动自动检查、预发布开关、跳过版本、立即更新），
> 新 UI 文案已补日语/英语。未做：单独上传 manifest 资产、Release 附
> `SHA256SUMS.txt`。
> 按「先让一条真实升级跑通，再谈 UI/发布」的顺序排。
> 这里的勾选项就是后续实现时的任务单。

### 12.1 P0：更新器核心（先做这个）

| # | 工作 | 产物 / 改动点 | 说明 |
|---|---|---|---|
| 1 | 清单加分类字段 | `release.ps1` 的 `Write-BuildInfo`：每个文件加 `kind`（program / config / data / vendor / runtime） | 现在只有 path/size/sha256；分类写进清单，更新器就不用把"哪些是用户文件"硬编码在脚本里 |
| 2 | 更新器骨架 | 新增 `packaging/update.ps1` + `update.bat` | 参数见附录 C；日志写 `AutoFarm\update.log`（滚动保留 2 份） |
| 3 | 预检 | `update.ps1` | 复用 `install.ps1` 的游戏运行检测（按 exe 名，提权也能识别）、磁盘 ≥ 500 MB、目录可写、`build-info.json` 存在 |
| 4 | 版本检查 | `update.ps1` | `releases/latest`；UA、TLS12、ETag/304、每日缓存、403 限流提示、语义版本比较 |
| 5 | 下载 + 校验 | `update.ps1` | 临时目录、3 次重试、进度；sha256 用资产 `digest`，缺失才读 `SHA256SUMS.txt` |
| 6 | 解包校验 | `update.ps1` | 顶层必须 `AutoFarm/`、条目 `/` 分隔、文件数/大小合理（防下错包） |
| 7 | 三方比对 | `update.ps1` | 基线（`state.json`，首次用 `build-info.json` 初始化）+ 现场哈希 + 新包哈希；`-WhatIf` 只打印计划 |
| 8 | 应用 | `update.ps1` | 复制旧目录 → `AutoFarm.update-new` → 按计划覆盖/保留 → 写旁路文件（`rules.txt.new` 等）→ 写 `state.json` → 校验必需文件 |
| 9 | 交换 + 回滚 | `update.ps1` | 两次 Rename；失败回滚；保留 `AutoFarm.old-<版本>`；`-Rollback` |
| 10 | 用户资产策略 | `update.ps1` + 清单 `kind` | `config.json` 保留；`rules.txt` 保留 + `.new`；`custom.json` 保留；`scoring\*.xlsx` 保留 + `.new`；`.bepinex-installed.json`、`ui-language.txt`、运行期产物不动 |
| 11 | 失败诊断 | `update.ps1` | 列出占用进程、磁盘余量、日志路径；退出码按附录 B |
| 12 | 测试夹具 | `tools/` 或临时目录 | 下载 v0.4.1（52,115,669 B，sha256 `457820…`）做"旧包"，v0.4.2 做"新包"；准备改过 config/rules/custom/xlsx 的样本 |

### 12.2 P1：发布链路（P0 跑通后）

| # | 工作 | 改动点 |
|---|---|---|
| 1 | 更新器随包 | `release.ps1` 白名单 + `$required` 加 `update.ps1`/`update.bat`；`-DataOnly` 也复制 |
| 2 | 单独上传 manifest | 新增 `manifest-v<版本>.json`（version + files，几十 KB）；发布时作为资产上传，让"检查更新"不必先下 64 MB |
| 3 | 上传 `SHA256SUMS.txt` | 现在只生成在本地；v0.4.2 Release 只有 zip（已核对） |
| 4 | 版本一致性 | `VERSION` / `build-info.version` / tag 三者一致才允许打 zip |
| 5 | 清理打包残留 | `scoring.log`、`afscoring-*.out/.err`、`ui-language.txt`、`.update/` 进排除名单（v0.4.2 包里混进过前三个） |
| 6 | `bepinex\` 的哈希 | 二选一：单独 manifest（推荐，精确差量）或"新包有就覆盖"（每次多拷 81 MB） |

### 12.3 P2：UI（可选，但复用了现成设施）

| # | 工作 | 说明 |
|---|---|---|
| 1 | 「检查更新」按钮 | 放在「连接游戏」或主界面；复用 `startJob()` 跑 `update.ps1 -Check -Json`，展示版本/变更文件数；确认后再跑 `-Apply` |
| 2 | 启动静默检查 | 每周一次，状态栏提示"有新版本"；不自动下载 |
| 3 | 更新前协调 | 提示退出游戏/配置器；更新后重新检测联接 |

### 12.4 P3：增强

- 镜像/代理（`-Mirror` / 环境变量）、断点续传、发布说明展示、三语言文案。

### 12.5 需要先定的事（否则 P0 会返工）

1. **`rules.txt` 默认策略**：A 保留 + `.new`（推荐）/ B 按 id 合并 / C 覆盖 / D 交互。**这条不定，P0 的"应用"没法写死。**
2. 更新触发：手动按钮 / 启动检查 / 每周一次。
3. 是否允许玩家在更新器里一次性选择"覆盖我的 rules/config"。
4. 首次运行（没有 `state.json`）的基线：按 `build-info.json` 初始化（推荐），还是要求重装。

### 12.6 验收（P0 完成的标准）

- [ ] v0.4.1 → v0.4.2 真实升级：`config.json`、`rules.txt`、`custom.json`、`scoring\*.xlsx` 内容不变
- [ ] 玩家改过 `rules.txt` → 保留 + `rules.txt.new`，汇总里能看到新增/变更的规则 id
- [ ] 玩家没改过 `config.json` → 换成新默认配置
- [ ] 新包新增的 400+ 个文件全部到位；新包删掉的文件按规则处理
- [ ] 游戏运行中执行 → 拒绝（退出码 10），现场无改动
- [ ] 断网 / sha256 不符 / 解压失败 → 清理临时目录，原目录完好
- [ ] 交换后 `BepInEx\plugins\AutoFarm\logic.lua` 仍可访问（联接未坏）
- [ ] `-Rollback` 能回到旧版本；重复执行是幂等的

---


## 附录 A：`build-info.json`（v0.4.2 实测节选）

```json
{
  "name": "MLGG AutoFarm",
  "version": "0.4.2",
  "builtAt": "2026-12-12 18:04:51 +08:00",
  "builtWith": { "dotnet": "…", "qt": "…", "vs": "…", "os": "…" },
  "files": [
    { "path": "AutoFarmConfigurator.exe", "size": 1015808, "sha256": "7e63…" },
    { "path": "CHANGELOG.md", "size": 25471, "sha256": "af05…" }
  ],
  "bepinex": { "version": "…", "…": "…" }
}
```

- `path` 用 `/` 分隔；`files` **不含** `bepinex\**`（第三方运行时只记摘要）；
- 共 467 条（v0.4.2）；v0.4.0 只有 42 条、v0.4.1 48 条——都能作为旧基线使用。

## 附录 B：退出码约定

| 码 | 含义 |
|---|---|
| 0 | 成功 / 已是最新 / 检查未完成（不算失败） |
| 10 | 游戏正在运行 |
| 11 | 配置器正在运行 |
| 12 | 磁盘空间不足 |
| 13 | 目录不可写 / 找不到 `build-info.json` |
| 20 | 无法查询 Release |
| 21 | 下载失败 |
| 22 | 校验失败 |
| 23 | 解压失败 |
| 24 | 比对计划异常 |
| 25 | 交换失败（已回滚） |
| 26 | 文件被占用 |
| 27 | 保留文件写盘失败（已回滚） |

## 附录 C：`update.ps1` 参数草案

```
-Check            只检查，不下载
-Apply            检查 + 下载 + 应用（默认）
-FromZip <path>   用本地 zip，不联网下载
-Mirror <url>     覆盖下载前缀（默认 GitHub）
-Prerelease       允许 prerelease
-Force            同版本也重装 / 覆盖用户 rules
-Rollback         回滚到上一版
-Yes              不交互确认（给脚本调用）
-WhatIf           只打印计划，不写盘
```

## 附录 D：名词速查

| 名词 | 一句话 | 在本项目里的具体值 |
|---|---|---|
| SHA-256 | 对任意内容算出的 256 位指纹，固定 64 个十六进制字符；内容改一个字节结果就完全不同；不可逆。**不是加密，也不是签名** | 整包：`1d898351…a7f2`；逐文件：`build-info.json.files[].sha256` |
| Release 资产（asset） | 发布页上挂在某个 tag 下的附件，**普通 HTTPS 文件下载，和 git 无关** | `MLGG-AutoFarm-v0.4.2-win-x64.zip`，67,503,047 字节 |
| 源码 zip | GitHub 每个 Release 自动附的 `Source code (zip/tar.gz)`，是快照、需要自行构建 | 不能直接给玩家用 |
| manifest | "路径 → 大小/哈希"的清单，用来做文件级比对 | `build-info.json`（467 条，不含 `bepinex\`） |
| `digest` | GitHub 对资产自动算的 sha256，API 里以 `sha256:` 前缀给出 | `sha256:1d89…`，下载后比对用 |
| ETag / 304 | 服务器给资源的版本标记；请求带上它，未变化时返回 304，省流量也省限流额度 | 检查更新时缓存 |
| 三方比对 | 基线 / 当前磁盘 / 新包 三份哈希一起判断，见 §4.3 | — |

**下载示例（不依赖 git）**：

```powershell
$u = 'https://github.com/deeins/MLGG-AutoFarm/releases/download/v0.4.2/MLGG-AutoFarm-v0.4.2-win-x64.zip'
Invoke-WebRequest -Uri $u -OutFile "$env:TEMP\pkg.zip" -UseBasicParsing
(Get-FileHash "$env:TEMP\pkg.zip" -Algorithm SHA256).Hash   # 应等于资产的 digest
```

curl 版本：`curl.exe -L -o pkg.zip <同一个 URL>`（`-L` 不能省：GitHub 会 302 跳到 CDN）。

