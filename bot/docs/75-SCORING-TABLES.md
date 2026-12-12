# 评分表（遗物 / 路线 / 角色）

三张影响决策的表，统一成「**Excel 维护 → 导入脚本 → 生成 Lua**」。

- 真源：`bot/data/scoring/*.xlsx`（人工编辑，唯一需要改的地方）
- 生成物：Lua 里的表/字段（**不要手改**，下次导入会覆盖）
- 入口：`bot/tools/*.cmd`，双击即可

> 相关：[60-MAZE-DECISION.md](60-MAZE-DECISION.md)（决策层怎么用这些分）、
> [73-SUPPORT-STRATEGY.md](73-SUPPORT-STRATEGY.md)（角色评分怎么参与外援选择）、
> [76-SCORING-UI.md](76-SCORING-UI.md)（在配置器里直接编辑这些表的技术方案）。

---

## 1. 为什么不是「运行时直接读表」

游戏只加载 `dist/logic.lua` 这一个文件，而 Lua 沙箱（MoonSharp `CoreModules.Preset_SoftSandbox`）**没有文件读取能力**。实测：

```
io=nil  require=nil  load=nil  loadstring=nil  dofile=nil  loadfile=nil  debug=nil
json=table(parse/serialize)  print=function  table/string/math/coroutine/bit32=table
```

另外 xlsx 本质是个 zip 包，Lua 也不可能直接解析。

所以流程只能是：**Excel（人改）→ 导入脚本（转成 Lua 数据）→ 拼进 `dist/logic.lua`（游戏加载）**。
这样也顺带带来两个好处：导入时就能校验（非法值直接拒绝）、语法能离线检查。

> 想改成运行时读 JSON 也可以，但要在 `LuaHost.RegisterApi` 里加 `read_text`、重编译 DLL、关游戏重启，
> 而且仍然需要一步把 xlsx 转成 JSON。详见本文件第 11 节「以后要升级成运行时加载」。

---

## 2. 三张表一览

| 表 | 管什么 | 生成到哪里 | 启动器 |
|---|---|---|---|
| [relics.xlsx](../data/scoring/relics.xlsx) | 每张遗物值多少分 | `50_decision.lua` 的 `RELIC_TABLE` + `46_relic_mid.lua` | `导入遗物评级.cmd` |
| [routes.xlsx](../data/scoring/routes.xlsx) | 路线基础分 + 血量/阶段修正 + 开关 | `40_config.lua` 的 `MAZE` 字段 | `导入路线评分.cmd` / `导出路线评分.cmd` |
| [characters.xlsx](../data/scoring/characters.xlsx) | 每个角色的评分/定位 + 全局换算规则 | `45_helper_meta.lua`（整文件） | `导入角色评分.cmd` |

另外两个评分相关的阈值不在表里，仍在 `40_config.lua` 的 `MAZE` 里：商店（`shop_*`）、外援（`helper_*`）。

---

## 3. 目录与脚本

```
bot/
├─ data/scoring/                 ★ 表（人工改这里）
│   ├─ relics.xlsx
│   ├─ routes.xlsx
│   └─ characters.xlsx
├─ tools/
│   ├─ scoring/                  ★ 导入/导出脚本
│   │   ├─ common.py             公共：路径、Lua 转义、表头样式、sync、确认
│   │   ├─ relic_apply.py        遗物：xlsx → RELIC_TABLE
│   │   ├─ relic_build.py        遗物：从抓包重建骨架（会清空评级）
│   │   ├─ route_spec.py         路线：字段清单（Excel 行 ↔ MAZE 字段）
│   │   ├─ route_export.py       路线：Lua → xlsx
│   │   ├─ route_apply.py        路线：xlsx → Lua
│   │   ├─ char_spec.py          角色：表结构 / 评分规则定义
│   │   ├─ char_apply.py         角色：xlsx → 45_helper_meta.lua
│   │   ├─ scoring_api.py        给配置器用的 JSON 接口（dump/preview/apply）
│   │   ├─ make_python_runtime.ps1  生成随包 Python（bot/tools/python，约 13.5MB）
│   │   └─ tests/                scoring_api 的自测（unittest）
│   ├─ 导入遗物评级.cmd
│   ├─ 导入路线评分.cmd
│   ├─ 导出路线评分.cmd
│   └─ 导入角色评分.cmd
└─ scripts/maze/
    ├─ 50_decision.lua           含 RELIC_TABLE（标记块，生成物）
    ├─ 40_config.lua             含 route_score 等（字段被就地改数值）
    └─ 45_helper_meta.lua        整个文件是生成物
```

启动器都是**纯 ASCII + CRLF** 的 .cmd（cmd 对非 ASCII 批处理解析很脆，中文全部由 Python 输出）。
它们会自动找一个装了 `openpyxl` 的 Python：项目 `.venv` → DSH 运行时 → PATH 里的 `python`。

---

## 4. 通用流程

1. 用 Excel 打开对应的 `bot/data/scoring/*.xlsx` 改数值/评级，保存。
2. 双击对应的 `bot/tools/导入*.cmd`。
3. 看窗口里的预览（会列出每一处 `旧 → 新`；有问题的行会直接报错并**拒绝执行**）。
4. 输入 `y` 回车 → 写 Lua → 自动跑 `sync_scripts.ps1`（合成 `dist/logic.lua` + luacheck 语法检查）。
5. 到配置器点「停止」→「开始」让游戏重载脚本。

几点要记住：

- **预览阶段不会写任何文件**，按 `n` 就是纯查看。
- **导入一般可以在 Excel 开着的时候做**（脚本只读表）；但「导出」（覆盖 xlsx）必须先关 Excel，否则写不进去。
- **重载会重置运行状态**：`dist/logic.lua` 一变，`LuaHost` 就重建脚本和 `run()` 协程，当前这局跑图会中断重来。
  所以最好在「没在跑图」的时候导入。
- 不传参直接跑 Python 脚本时默认是**预览**；要落盘得加 `--write`（或 `--ask` 交互确认）。

---

## 5. 遗物表 `relics.xlsx`

### 页与列

| 页 | 内容 |
|---|---|
| `遗物评级` | 一行一张遗物：名称 / 描述 / 机制标签 / 自动分类 / 被选中次数 / **评级** / **备注** |
| `评级说明` | 评级 → 分数的对照表、自动分类说明 |

导入只读这几列：**名称（A）、评级（F）、备注（G）**，以及可选的 **ID（H）**。
ID 用来生成 `maze/46_relic_mid.lua` 的 `RELIC_SCORE_BY_MID` 和 `RELIC_TAGS_BY_MID`：

- 日文版 / 汉化版的遗物名字会变，但 `MazeRelicMaster.Id` 不变；
- 游戏里三选一时，C# `relic_cards_dump()` 带出每张卡的 `masterId`，
  Lua 先按 ID 查分，查不到才退回名字 / 关键词；
- Excel 没有 ID 列时，`relic_apply.py` 会按名字从 `bot/dist/relics_list.txt` 兜底补 ID。

所以以后换版本/换汉化，遗物评分不用重新做名字映射。

### 遗物 `mid` 的获取顺序（2026-12-12 实测）

`relic_cards_dump()` 每行字段：

```text
OptionId \t mid \t AssetId \t Name \t Detail \t Path
```

C# 侧按以下顺序拿 `mid`，不是只靠 AssetId：

1. **`mid` 字段本身**：正常情况下直接可用；
2. **`MazeRelicMaster.AssetIds` 精确匹配**：  
   `AssetId` 是资源键（如 `relic_1001`），通过
   `AssetIds[rarity] -> value` 反查 `MazeRelicMaster.Id`；
3. **AssetId 内嵌数字**：  
   形如 `relic_1001` / `1001_R` 时提取数字 `1001`，且必须能在
   `validIds` / `RELIC_SCORE_BY_MID` / `RELIC_TAGS_BY_MID` 中查到，避免误用资源序号；
4. **`icon.Id`**：部分版本 icon 自身就是 masterId；
5. **`MazeRelicMaster.Names` 按卡片标题反查**：  
   `Names` 是 `IDictionary<RelicRarities, string>`，**不是 `Name` / `Title` 字段**；  
   枚举 `Names.Values` / `GetEnumerator()` / 按稀有度索引，建立
   `英文/繁中/日文名 -> Id`，再用卡片的 `headText` 命中。

#### 英文实测：AssetId 为空，最终走 Names

英文客户端某次原始 dump：

```text
1	0		Vital Core	The pulse of a soldier...
2	0		Energy Cell	Restores 30% more...
3	0		Fast Code	Systems accelerated! SPD...
```

注意字段是 `OptionId=1, mid=0, AssetId=""`：  
**AssetId 是空字符串，所以 AssetId 数字兜底这条路没有输入**，不能靠它拿 `mid`。

实际恢复顺序是：

```text
mid = 0
AssetIds 精确匹配 = 失败（AssetId 空）
AssetId 数字 = 失败（空）
icon.Id = 失败（不是有效 masterId）
MazeRelicMaster.Names["Vital Core"] = 命中 -> mid
```

所以英文最终正常，是 **Names 名字反查** 生效，不是 AssetId。  
`relic dump: names=... assets=... cards=...` 日志里 `assets=0` 就表示这次没有 AssetId 可用。

#### 诊断日志

- `relic dump: names=<N> assets=<N> cards=<N>`：每次进遗物界面输出一次；
- `relic_cards_dump 没有拿到 mid: ...`：所有卡 `mid=0` 时输出原始行。

如果 `names=0` 且 `assets=0`，说明这个客户端既没有可用的 Names 也没有 AssetId；下一步才考虑从
`MazeState.Relics` / `RelicSelectionOption` 读 `RelicMasterId`，本轮暂不实现。

### 评级 → 分数

| 评级 | S | A | B | C | D | E | F |
|---|---|---|---|---|---|---|---|
| 分数 | 120 | 80 | 50 | 25 | 10 | 5 | 0 |

（必须严格递减；`relic_apply.py` 启动时会校验，写反了会直接报错。）

### 手调分数：`-- A*`

有时候你会想让某张遗物「评级是 A，但我想给 100 分」。做法是直接改 Lua 里那一行，并在评级后加 `*`：

```lua
["复苏"] = { score = 100, note = "防暴毙" },   -- A*
```

导入时：

- 评级还是 A → 保留手调的 100（日志里会列在「保留手调分数」下面）
- 你把 Excel 里改成 B → `*` 失效，按 B 的 50 分算
- 想取消手调：把 `*` 删掉再导入，或加 `--force-grades` 全部按评级重算

### 注意

- **`relic_build.py` 会清空评级列**（它只从抓包重建名字/描述骨架）。日常别跑。
- Excel 里已删除的条目，导入默认会报错（防止手滑删行）；确认要删加 `--allow-drop`。

---

## 6. 路线表 `routes.xlsx`

| 页 | 内容 |
|---|---|
| `路线基础分` | 7 种路线类型 + 未知类型默认分 |
| `路线加权` | 36 个阈值/加减分（按 RISKY / RISK_EARLY / REST / BATTLE / EVENT / HELP / BOSS 分组） |
| `开关` | `route_on` / `event_on` / `help_on` / `help_hard_only` / `shop_on`（TRUE/FALSE） |
| `说明` | 完整评分公式（就是 `choose_route` 的实现摘要） |
| `备注` | 三个页末尾都有一列，纯记录、不参与计算（可写） |

### 评分概况

`最终分 = 基础分 + 修正`，分数最高的那张卡会被点：

- **RISKY_BATTLE**：满血 +`risky_full_bonus`；中等血量 +`risky_mid_bonus`；否则 −`risky_low_penalty`；
  Boss 窗口内且血量低于 `risky_boss_hp` 再 −`risky_boss_penalty`；首 Boss 前的高难避战 −`risk_early_penalty`；
  持有复活/协同/精英增幅各有加成。
- **REST**：低血加成、高难中等血量加成、Boss 前加成；血满则扣分。
- **BATTLE**：均血 ≥ `battle_safe_hp` 时 +`battle_safe_bonus`。
- **EVENT**：均血低于 `event_low_hp` 时扣分。
- **HELP**：仅当 `help_hard_only=TRUE` 且区域 ≥ `help_hard_area` 时 +`help_bonus`。

### 四个坑

1. **0 分不是「禁用」**。`choose_route` 只取最高分，没有阈值，得 0 分照样会被点。真正关掉一类路线要用开关；
   而 REST / BATTLE / RISKY / BOSS **没有开关**，只能靠分数压制。
2. **未知类型默认 40 分**（`route_default_score`），所以别从表里删行，也别把默认分设得比你想选的类型高。
3. **`help_bonus` 与 `help_hard_only` 是耦合的**：只有 `help_hard_only=TRUE` 且高难区才加这个分；
   把它设成 FALSE 不是「任何区域都加成」，而是加成彻底失效。另外 `help_on=FALSE` 在高难区**仍可能**把外援当候选
   （现有代码行为），要彻底关掉得两个一起关。
4. `boss_*` 那 4 个参数同时影响**遗物评分**里的「Boss 前」加成，改之前想一下。

### 导出 vs 导入

- `导出路线评分.cmd`：把 `40_config.lua` 的**当前值**写成 xlsx（会覆盖你未导入的修改，所以先问一次）。
  用于「我在 Lua 里手改过，想同步回表」或「表改乱了想重置」。
- `导入路线评分.cmd`：把表写回 Lua。只改数值，不动注释和排版；未知参数/缺行/非数字一律拒绝。

---

## 7. 角色表 `characters.xlsx`

| 页 | 内容 |
|---|---|
| `角色评分` | 一行一个角色（97 条） |
| `评分规则` | 四张全局换算表：主定位 / 稀有度 / 评级 / 属性 |
| `说明` | 用法 + 评分公式 |

### 「角色评分」页的列

| 列 | 说明 |
|---|---|
| 角色ID | 游戏内角色 master ID，唯一键（只读，UI 隐藏） |
| 称号 | 完整称号，HELPER_META 按它精确匹配（必须全表唯一；只读） |
| 名字 | 角色名；全表唯一时会自动加入匹配别名（只读） |
| 别名 | 短名/别名，竖线分隔（只读） |
| 主定位 | `dps` / `tank` / `support` / `control` |
| 输出/坦克/辅助/控制权重 | 0~1 的复合定位；四个都是 0 时自动给主定位 1.0（只读，未实装） |
| 评级 | `EX/SS/S+/S/A/B/C/D/—` |
| 评分 | 评级换算值（= 规则表），**派生字段**；想微调请改「特殊加成」 |
| 特殊加成 | 额外加分，默认 0；范围 **-50~50**，这是唯一的手调入口 |
| 总分 | `=SUM(评分:特殊加成)` 的公式列；**UI 会自己算**（xlsx 没缓存值时也能显示），只读 |
| 备注 | 不参与计算（可写） |
| 启用 | FALSE 的行不写进 Lua（可写） |

### 「评分规则」页

四张表会生成 Lua 的 `HELPER_SCORE_CFG`，`80_helper.lua` 优先读它，读不到才回退到代码里的默认值：

| 分组 | 默认值 |
|---|---|
| 主定位 | dps 50 / tank 30 / support 20 / control 25 / unknown 20 |
| 稀有度 | R 5, R+ 8, SR 12, SR+ 15, SSR 30, SSR+ 35, UR 40, UR+ 45, LR 50, unknown 20 |
| 评级 | EX 50, SS 50, S+ 45, S 40, A 30, B 15, C 5, D 0, — 0（未评级一律当弱） |
| 属性 | 全部 0（2026-12 起中性化;之前是 Cute 20 / Smart 10 / Shy −10 / Comical 5） |

角色分 = 主定位分 + 稀有度分 + 评级分 + 战力/1000 + 特殊加成；
外援候选还会叠加队伍状态（减员/低血时 +坦克/辅助，健康时 +输出、−坦克）。

> 「属性」那组**不参与角色评分**，只在 `80_helper.lua` 的 `choose_pool` 里当偏好偏置：
> 外援选人时要先点某个「属性」筛选页，`该属性池评分和 + 属性偏好分` 决定先翻哪个池。
> 之前那组数没有可复现的推导，且和现有角色数据对不上（Shy 平均分最高却是 −10），
> 现已全部设为 0，等价于「纯按池内评分选」。想恢复偏好改这张表 + 重新导入即可。

> **设计约定（P2 编辑功能）**：这张页的数值只读，是常量；角色页「评级」是唯一入口，
> 「评分」由评级换算得到（派生只读），想微调就改「特殊加成」。
> 也就是说：**改评级 → 分数变；改规则 → 所有用该评级的角色变**。

### 匹配优先级

1. `mid`（masterId）精确匹配
2. 完整 `称号`
3. `别名`
4. `pattern`（默认等于称号）子串兜底

### 注意

- `45_helper_meta.lua` 是**整文件生成**的，不要手改。
- 校验会拦：角色ID/称号重复、主定位/评级拼错、权重非数字、评分非数字。有问题一行都不写。

---

## 8. 命令行用法（不想用启动器时）

```powershell
# 遗物
python bot/tools/scoring/relic_apply.py              # 预览
python bot/tools/scoring/relic_apply.py --write      # 写入 + 重建 dist
python bot/tools/scoring/relic_apply.py --ask        # 预览后确认（启动器用的就是这个）
#   其它：--force-grades（忽略手调）  --allow-drop（允许删条目）  --no-sync（只写不重建）

# 路线
python bot/tools/scoring/route_export.py [--ask]     # Lua → xlsx
python bot/tools/scoring/route_apply.py [--write|--ask] [--no-sync]

# 角色
python bot/tools/scoring/char_apply.py [--write|--ask] [--no-sync]

# 从抓包重建遗物骨架（会清空评级！）
python bot/tools/scoring/relic_build.py
```

`--no-sync` 只写 Lua 不重建 dist，用于「先看一眼生成结果」；之后要自己跑 `bot/tools/sync_scripts.ps1`。

---

## 9. 安全机制

| 机制 | 说明 |
|---|---|
| 预览 | 默认不写文件，逐条列出 `旧 → 新` |
| 校验 | 未知参数/路线类型/开关、缺行、非数字、评级拼错 → 报错退出，不改任何文件 |
| 定点修改 | 遗物只换标记块；路线只改 `KEY = 数字`；注释和排版不动 |
| 失败即停 | 找不到标记/字段就中止，不会写一半 |
| 语法检查 | 导入结束自动跑 luacheck，语法不过 **不会** 覆盖旧的 `dist/logic.lua` |
| 幂等 | 表没变时再导入会直接说「没有变化」，不写文件 |
| 可回滚 | xlsx 是真源：Lua 写坏了重新导入一次即可；`dist/logic.lua` 也可重新 `sync` |

> `sync_scripts.ps1` **不会**自动备份 `dist/logic.lua`（`dist/*.bak-*` 是以前手工留的）。
> 想留退路就把 `bot/scripts` 纳入 git，或改之前手动复制一份 `.lua`。

---

## 10. 排障

| 现象 | 原因 / 处理 |
|---|---|
| `No Python with openpyxl found` | 系统 Python 缺 openpyxl。装一个：`python -m pip install openpyxl`；或建 `.venv` |
| `找不到 RELIC_TABLE 标记` | `50_decision.lua` 里的 `-- >>> RELIC_TABLE` / `-- <<< RELIC_TABLE` 被删了，补回来 |
| `找不到这些字段`（路线） | `40_config.lua` 里的字段被改名/删了，对照 `route_spec.py` 的清单补 |
| `Excel 有问题，没动 lua` | 看下面列出的具体行，多半是拼错参数名或把整数列填成小数 |
| 改了没生效 | ① 没点配置器「停止→开始」；② 导入时按了 `n` 取消了；③ `sync` 失败（看窗口里的提示） |
| 导入后跑图中断了 | 正常：`dist/logic.lua` 变了会重建脚本，运行状态会重置。下次别在跑图时导入 |
| 不小心手改了生成物 | 重新导入一次即可复原；遗物手调分数记得用 `-- A*` 标记 |

---

## 11. 以后要升级成「运行时加载」

如果确实需要「不跑 Python / 不重新生成 Lua」，可以做，但要动 C#：

1. `LuaHost.RegisterApi` 加一个 `read_text(path)`（5 行左右），把 `dist/` 下的文本读给 Lua；
2. 导入脚本改为额外输出 `dist/scoring.json`；
3. 重载逻辑要额外 watch 这个 JSON（现在只 watch `logic.lua` 的 mtime），或者导入后 touch 一下 `logic.lua`；
4. `research/mazesim` 的 stub 补一个 `read_text`（否则离线回归跑不了）；
5. 重编译 DLL → 关游戏 → 换 DLL → 重启。

注意：即使做了，xlsx 仍然要先转成 JSON；而且重载照样会重置运行状态。

---

## 12. 校验（check）

不改任何文件，只读检查：

`at
python bot/tools/scoring/scoring_api.py check            :: 三张表
python bot/tools/scoring/scoring_api.py check --table chars
`

检查项：结构（未知参数/缺行/非数字/枚举拼错）、重复键（角色ID/称号/遗物名）、
数值范围（基础分 0~100、特殊加成 -50~50、路线参数按语义）、
评分与评级是否一致（不一致只提示，不报错）。

输出 JSON（ok + 每张表的 errors/warnings）；有问题时退出码 6。
配置器「评分表」页右上角的「校验」按钮跑的是同一条命令。

### 只重建、不写表

```bat
python bot/tools/scoring/scoring_api.py sync --table relics
python bot/tools/scoring/scoring_api.py sync --table relics --allow-drop
```

- `sync` 只跑导入脚本（重写 Lua + 重建 dist），不碰 xlsx；配置器保存失败后的「允许删除并重建」用的就是它；
- `--allow-drop`：**Excel 里删掉了、Lua 里还有的条目**默认会报错保护（防止手滑删行）；确认要删才加这个参数。

## 13. 字段权限（只读 / 可写）

| 表 | 可写 | 只读（开发者维护） |
|---|---|---|
| 遗物 | 评级、备注 | 名称/描述/机制标签/自动分类/被选择次数/ID/稀有度 |
| 路线 | 基础分、数值、开关、备注 | 路线类型/名称/说明、参数名/作用 |
| 角色 | 评级、特殊加成、备注、启用 | 角色ID、称号、名字、别名、主定位、四个权重、评分（派生）、总分 |
| 评分规则 | — | 全部 |

- 表头带 ✎ 的是可写列，配置器里**双击**即可编辑；「保存」会先列出 diff、再写回 xlsx 并重建 dist。
- 只读列是开发者维护的键/说明/派生值，**新增行或改只读数据请直接改 xlsx 再导入**。
- 范围：特殊加成 -50~50；路线基础分 0~100；路线参数按语义（血量 0~100、比率 0~1、区域 1~999、增减分 -100~100）。
