# 支援 / 外援选取策略

> 状态：**评分已接入，选人/编队还未真正落地**。  
> `HELPER_PROBE = true`，目前只读卡、算分、打日志，最后会离开，不会真的选人。  
> 代码位置：`bot/scripts/maze/80_helper.lua`（`handle_helper` / `handle_helper_decision` / `helper_*`）。

---

## 1. 触发条件

| 场景 | 条件 |
|---|---|
| 地图 HELP 格 | `MAZE.help_on = true`；高难区域才主动走：`help_hard_only = true` 且 `area >= help_hard_area`（默认 100） |
| HELP 路线分 | 基础 `HELP = 40`，高难额外 `+ help_bonus`（默认 45）→ 85，高于 BATTLE 50 |
| Boss 后支援 | 战斗中检测到 `MazeHelperSelection`，`help_on = true` 就接管 |
| 关闭支援 | `MAZE.help_on = false`，HELP 不入候选，Boss 支援也跳过 |

> 目前**没有**“队伍血量低/减员才用支援”的触发判断；那是路线 HELP 的选择，不是支援界面的判断。目标规则见第 7 节。

---

## 2. 界面流程

```
MazeHelperSelection（选属性/类型）
  → 逐个点 CharacterTypeContainer / AttributeContainer 的 SelectionButton
  → 等 MazeHelperDecision（最多 20 × 0.5s = 10s）
MazeHelperDecision（最多 6 张角色卡）
  → 读每张卡的 nameText / powerText / userName / buttonText / 稀有度 / Level
  → helper_score 排序
  → 选最高分（HELPER_PROBE=false 时）
PartyFormation（GameUi/Organization）
  → 目标：编入/替换；目前未实现
```

要点：

- 候选是异步加载的：进界面先等 3 秒，再读；
- 点属性/类型槽后，即使按钮写「无可选/居ません」也要点，才会发请求；
- 「探索状况」浮窗会挡住「离开」，先尝试关掉；
- 旧 `rules.txt` 的 `leave_helper` 已注释掉，支援流程由 Lua 接管。

---

## 3. 候选读取

`helper_card_info(b)` 读取：

| 字段 | 路径/来源 |
|---|---|
| `name` | 卡片内 `nameText`；没有就用按钮 label |
| `power` | `powerText`；没有就取卡内最大数字 |
| `user` | `userName` |
| `buttonText` | `buttonText` |
| `rarity` | 卡片文本里匹配 `LR+?n / UR+? / SSR+? / SR+?` |
| `level` | 卡片内 `Level` 路径 |

`helper_cards()` 只取 `MazeHelperDecision` 下 enabled 的按钮，排除 `Leave / SearchStatus / Close`。

---

## 4. 评分公式

```text
score = ROLE_SCORE[职责]
      + RARITY_SCORE[稀有度]
      + 角色评级（TIER_SCORE 或特例 rating）
      + 战力 / 1000
      + 角色特殊加成 special
      + 队伍状态修正
```

### 4.1 职责权重

| 职责 | 分 |
|---|---:|
| 输出（物理/EN） | 50 |
| 坦克 | 30 |
| 辅助 | 20 |
| 控制 | 25 |
| 未知 | 20 |

> 输出权重最高；有些“辅助”实际有输出/护盾，用 `special` 补。

### 4.2 稀有度权重

| 稀有度 | 分 |
|---|---:|
| R | 5 |
| R+ | 8 |
| SR | 12 |
| SR+ | 15 |
| SSR | 30 |
| SSR+ | 35 |
| UR | 40 |
| UR+ | 45 |
| **LR / LR+1~5** | **50** |

- **LR 以上同档 50**：只有属性数值差别，没有质变；LR+ 的数值差由 `战力/1000` 体现。
- 解析时 `LR+2` 归一到 `LR`；`SSR+`/`UR+` 保留 + 档。

### 4.3 角色评级

| 评级 | 分 |
|---|---:|
| EX | 50 |
| S | 40 |
| A | 30 |
| B | 15 |
| C | 5 |
| D | 0 |
| 未评级 | 20 |

**特例（覆盖评级）：**

| 角色/版本 | 评级 | 说明 |
|---|---:|---|
| 艾维（僵尸黑客） | **60** | 迷宫特例：普攻就是强力 AOE |
| 沙耶原皮（暗藏渴望的淑女） | **40** | 强力 AOE，有效减战损 |

### 4.4 战力（练度）

```text
战力分 = power / 1000
```

例：72,111 → 72.1；56,792 → 56.8；40,000 → 40。  
等级不再单独加分，避免和战力重复。

### 4.5 角色特殊加成

| 角色 | special |
|---|---:|
| 純夏 | +20（高生存 + 有伤害） |
| 梅露 | +15（辅助但有输出/护盾） |
| 尤利娅、艾维、沙耶、多萝西娅、艾莲娜、生駒葵、莉莉娅 | +10 |
| 阿妮丝、姜小花 | +5 |
| 希罗 | 0（B 级，旧白名单 +150 已删除） |

> 艾维、沙耶原皮的 `rating` 已经包含原 A 级 + special 10 的收益，所以不再另加 special。

---

## 5. 队伍状态修正（目前是候选侧）

```lua
members = #S.hp
mhp = min_hp()
urgent = members < 5 or (mhp and mhp < 20)
```

| 状态 | 修正 |
|---|---|
| 减员（<5 人）或有人 <20% | 坦克/辅助 +15；输出 +5 |
| 队伍健康 | 输出 +15；坦克 −10 |
| 中期（`S.depth >= MAZE.boss_progress_mod`，第一场 Boss 后） | 候选坦克再 −15 |

> 这些是**候选侧修正**，还不知道当前队伍有几个坦/几个前衛，所以不能精确执行“最多一个坦”。

---

## 6. 角色元数据映射（`HELPER_META`）

`HELPER_META` 不再手写，而是由 **Excel 表** 生成：

- 人工维护：[`data/scoring/characters.xlsx`](../data/scoring/characters.xlsx)（「角色评分」+「评分规则」两页）
- 导入脚本：[`tools/scoring/char_apply.py`](../tools/scoring/char_apply.py)（双击 `bot/tools/导入角色评分.cmd`）
- 生成结果：[`scripts/maze/45_helper_meta.lua`](../scripts/maze/45_helper_meta.lua)（bundle 中排在 `80_helper.lua` 前）

「角色评分」页的列：

| 列 | 说明 |
|---|---|
| `角色ID` | `CharacterMaster.Id`，唯一键 |
| `称号` | 完整称号（卡面 `nameText` 通常就是它），HELPER_META 按它精确匹配 |
| `名字` | 角色名（如 桃园梅露 / 鉴纯夏）；全表唯一时自动加入匹配别名 |
| `别名` | 可选的短名/别名，竖线（`\|`）分隔；不会自动填“另一套称号” |
| `主定位` | `dps/tank/support/control` |
| `输出/坦克/辅助/控制权重` | 复合定位权重 0~1（旧 CSV 的 `roles`）；四个都为 0 时自动给主定位 1.0 |
| `评级` | `EX/SS/S+/S/A/B/C/D/—` |
| `评分` | 数值评级；留空则按「评分规则」页的评级换算 |
| `特殊加成` | 角色特殊加成；默认 0 |
| `备注` | 人工备注，不参与计算 |
| `启用` | FALSE 的行不写进 lua |

「评分规则」页是四张全局换算表（主定位 / 稀有度 / 评级 / 属性），生成成 Lua 的 `HELPER_SCORE_CFG`；
`80_helper.lua` 优先读它，生成表缺失时回退到代码里的默认值。

维护流程：

```powershell
# 改 bot/data/scoring/characters.xlsx 后
python bot/tools/scoring/char_apply.py --write   # 生成 45_helper_meta.lua 并重建 dist
# 或者直接双击 bot/tools/导入角色评分.cmd（会先预览，按 y 才写）
```

> 旧版会把 GameKee 的“另一套称号”自动塞进 `aliases`，看起来像称号写了两遍；
> 现在 `name` 单独一列，`aliases` 只保留人工填的短名/别名（可留空）。

> 表结构、导入命令、校验规则的完整说明见 [75-SCORING-TABLES.md](75-SCORING-TABLES.md)。

`helper_meta` 的匹配优先级：

1. `HELPER_META` 里 `mid` 精确匹配（`helper_dump` 有 masterId 时）；
2. 完整 `title` 精确匹配；
3. `aliases` 精确匹配；
4. `pattern`（默认等于 title）子串兜底。

这样不再依赖“纯夏/纪律/沙滩”这种短词首匹配，也不会同角色多版本互相串。

## 7. 队伍编成规则（目标）

用户的默认思路：

1. **默认 2~3 个前排**；
2. 前排已有 1 个坦克时，**中期最多保留 1 个坦克**，其余换输出，提高输出；
3. 输出权重最高，优先 LR 純夏 / 高练度尤利娅这类“本身收益很高”的角色；
4. **减员（<5 人）或有成员 HP <20%** → 使用支援；
5. 队伍状态良好 → 用**高练度角色替换已有角色**，不是无脑加人；
6. 替换目标：当前队伍里“最弱”的成员（按职责/战力/HP 综合）。

### 7.1 当前替换实现（2026-12-06）

- 空位（`exists=false` 且非支援槽）**优先补位**，不再先换人；
- 满员时按 `cost = HP + power/1000*2` 选最该换的成员：
  - HP 越低、战力越低越优先；
  - 主 DPS（同队最高战力 `dps`）加保护分，不再优先换输出大哥；
  - 辅助/控制略微优先于其他职责；
  - 坦克不额外保护，弱就换；
- 决策阶段拿不到队伍数据时，先点候选卡，进入编队后用 `party_dump` 的**实际槽位**重新决定目标；
- 候选 `mid` 已在队伍里时跳过，避免“用同一个角色换自己”；
- 编入前会重新读空位/最弱，**不沿用决策阶段可能过期的 slot**；没有槽位数据时拒绝盲选。

目标决策伪代码：

```text
need_support = (#members < 5) or (min_hp < 20)
if not need_support:
    # 队伍健康，只有明显升级才换
    if best_candidate.score < weakest_member.score + replace_margin:
        skip_support
    else:
        replace weakest_member
else:
    # 减员/残血：优先补生存/职责缺口
    pick best candidate by score + survival_bonus
    fill empty slot or replace lowest-HP member
```

编成约束：

```text
front_count  = 2..3
tank_count   <= 1（第一场 Boss 后）
prefer DPS if tank_count >= 1
```

---

## 8. 当前实现 vs 待办

### 已实现

- 支援界面识别、属性/类型槽点击、候选卡读取；
- 职责/稀有度/评级/战力/special 评分；
- `HELPER_META` 由 `data/scoring/characters.xlsx` 生成（97 条，按 masterId/完整称号匹配）；
- 减员/残血/健康/中期坦克的**候选侧**修正；
- 真实点卡 + `place_support` 编入/替换（但受下面槽位 bug 影响）；
- 评分日志（`verbose = true` 时输出每张卡明细）。

### 未实现 / 待修

| 项目 | 状态 | 需要 |
|---|---|---|
| 真正选人 | ✅ `HELPER_PROBE=false`，点卡/编入已执行 | 仍需验证不同界面 |
| 编入/替换 | ✅ 实际槽位补位 / 评估替换；空位优先，不再固定 slot0 | 继续验证不同队伍 |
| 当前队伍职责 | ⚠️ 用 `HELPER_META` 主定位保护主 DPS，未统计前排/坦克数 | 队伍侧完整 `roles/pos` |
| 前排数量/坦克数量 | ❌ | `PositionType` / `RoleType` |
| 最弱成员评分 | ✅ 基础版：`HP + power/1000*2`，主 DPS 保护 | 后续加净收益/职责权重 |
| 净收益（候选 vs 被换者） | ❌ 仍是候选绝对分 | 候选 value - 被换者 value ≥ margin |
| 复合定位计分 | ⚠️ `roles` 已入表，评分仍只用 `role` | 按队伍缺口加权 |
| 版本区分 | ✅ 候选卡用 masterId；UI 卡名/旧 DLL 仍走名称兜底 | 继续用 masterId |

---

## 9. 调参位置

| 参数 | 位置 | 说明 |
|---|---|---|
| 是否启用支援 | `MAZE.help_on` | false 则 HELP 不选、Boss 支援不接管 |
| 只在高难走 HELP | `MAZE.help_hard_only` / `help_hard_area` | 默认 area >=100 |
| HELP 路线加分 | `MAZE.help_bonus` | 默认 45 |
| 职责分 | `ROLE_SCORE` | dps 50 / tank 30 / support 20 / control 25 |
| 稀有度分 | `RARITY_SCORE` | LR 50 同档；SSR 30/SSR+ 35；UR 40/UR+ 45 |
| 评级分 | `TIER_SCORE` | EX 50 / S 40 / A 30 / B 15 / C 5 / D 0 |
| 角色特例 | `data/scoring/characters.xlsx` 的 `rating` | 例如艾维/沙耶；不再写死在 Lua |
| 角色特殊加成 | `data/scoring/characters.xlsx` 的 `special` | 默认 0；需要时填（如純夏 +20、梅露 +15） |
| 角色复合定位 | `data/scoring/characters.xlsx` 的 `roles` | 如纯夏 `dps:1.0,tank:0.6,support:0.4` |
| 探针开关 | `HELPER_PROBE` | true = 只观察不选人 |
| 队伍状态阈值 | `helper_score` 内 | `#S.hp < 5`、`min_hp < 20`、坦克 +15/−10/−15 |
| Boss 进度 | `MAZE.boss_progress_mod` | 3/8/13 对应地图层 5/10/15 |

> 目前队伍状态的 `20 / 15 / 10 / 15` 还是 `helper_score` 里的裸数字；后续可以统一挪到 `MAZE.helper_*`。

---

## 10. 示例分数

以「SSR、战力 72k、等级忽略」为例：

| 角色 | 计算 | 分数 |
|---|---|---:|
| 純夏 LR | 50 + 50 + 50(EX) + 72 + 20 | **242** |
| 艾维（僵尸）SSR | 50 + 30 + 60 + 72 | **212** |
| 梅露 SSR | 20 + 30 + 50(EX) + 72 + 15 | **187** |
| 多萝西娅 SSR | 50 + 30 + 40(S) + 55 + 10 | **185** |
| 尤利娅 SSR | 50 + 30 + 30(A) + 56 + 10 | **176** |
| 沙耶原皮 SSR | 50 + 30 + 40 + 40 | **160** |
| 艾莲娜 SSR | 30 + 30 + 40(S) + 48 + 10 | **158** |
| 希罗 SSR | 50 + 30 + 15(B) + 50 | **145** |
| 蕾拉 SSR | 25 + 30 + 30(A) + 50 | **135** |
| 莉莉娅 SSR | 20 + 30 + 15(B) + 50 + 10 | **125** |
| 阿妮丝 SSR | 25 + 30 + 30(A) + 35 + 5 | **125** |
| 生駒葵 SSR | 30 + 30 + 15(B) + 38 + 10 | **123** |
| 姜小花 SSR | 30 + 30 + 5(C) + 38 + 5 | **108** |

> 实际分数会随战力、稀有度 + 档、队伍状态修正变化；这是“候选绝对分”，不是替换后的净收益。
>
> 上面的示例基于旧手写 `special`；现在 `rating/special` 以 `data/scoring/characters.xlsx` 为准，
> 默认 `special=0`，需要角色特例时在 CSV 里填 `special` 列。

---

## 11. 已知问题

1. `HELPER_PROBE` 默认 `false`；改成 `true` 时只观察不选人；
2. `helper_stage` 只用于防重复/等待编队；编入校验依赖 `party_dump`/`formation_dump`，失败会 hold；
3. 已用 `HELPER_META` 主定位保护主 DPS，但没有完整的前排/坦克数量统计；
4. 已有基础“最弱成员”评分（HP/power/主 DPS 保护），但**没有净收益**（候选 value vs 被换者 value）；
5. `party_dump` 的 HP 经常是 0/空，实际 HP 靠 `S.hp[pos]` 回退，可能不准；
6. 复合定位 `roles` 已入表，但评分仍只用 `role`；
7. `nameText` 可能是称号也可能是角色名；短名未填 aliases 时可能匹配不到；
8. 稀有度正则可能从卡片其它文本误抓；
9. 编入校验失败时不会点确定/回退，可能停在 Organization；
10. 队伍状态的 20/15/10/15 还是裸数字，未配置化。

---

## 12. `HELPER_META` 生成流程（Excel → 脚本可读）

工作流就是“改表 → 导入 → 打包”，不再手写 Lua 映射表：

```text
bot/data/scoring/characters.xlsx   ← 人工维护（「角色评分」+「评分规则」两页）
        │
        ▼  双击 bot/tools/导入角色评分.cmd
           （或 python bot/tools/scoring/char_apply.py --write）
bot/scripts/maze/45_helper_meta.lua   ← 自动生成 HELPER_META + HELPER_SCORE_CFG
        │
        ▼  bot/tools/sync_scripts.ps1（或配置器停止→开始）
dist/logic.lua                  ← 80_helper.lua 使用 HELPER_META / HELPER_SCORE_CFG
```

常用命令：

```powershell
# 预览（不写文件，只报会写多少条）
python bot/tools/scoring/char_apply.py

# 写入 45_helper_meta.lua 并重建 dist
python bot/tools/scoring/char_apply.py --write
```

规则：

- `角色ID` 是唯一键，同一个角色不同版本不会互相覆盖；
- `称号` 必须全表唯一（HELPER_META 按它精确匹配）；
- `称号` 用完整称号；`别名` 才放短称号/角色名，避免“纯夏”“纪律”这种短词误匹配；
- 四种权重支持复合定位（例：纯夏 输出 1.0 / 坦克 0.6 / 辅助 0.4），但当前 `helper_score` / `helper_dump_score`
  仍只取主定位计分；复合权重已进表，下一步再接入选人/替换判据；
- 改表后导入，`45_helper_meta.lua` 会整体重写；不要手改生成文件。

### 12.1 旧的 `helper_meta.csv`

角色表最早是 `bot/data/helper_meta.csv`（97 条，GBK 编码，不是 UTF-8 BOM）。
现已迁移成 `characters.xlsx`，并逐字段校验过（角色ID / 评级 / 评分 / 特殊加成 / 定位权重全部一致）。
旧 CSV、旧生成脚本 `gen_helper_meta.py`，以及旧的遗物/路线脚本都归档在
[`bot/archive/20261207_scoring_migration/`](../archive/20261207_scoring_migration/)。

> `gen_helper_meta.py` **不要运行**：它会按旧 CSV 重写 `45_helper_meta.lua` 并丢掉 `HELPER_SCORE_CFG`
> （`80_helper.lua` 有默认值兜底、不会崩，但 Excel 里改的规则会被忽略）。
