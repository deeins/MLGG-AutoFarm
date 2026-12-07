# 外援选择判据：优化要求（2026-12-06）

> 背景：外援（助っ人）的读取 API 已搭好，缺的是**判据**——何时用、选谁、换谁、换完值不值。
> 现有：[73-SUPPORT-STRATEGY.md](73-SUPPORT-STRATEGY.md) 有候选评分；[74-PRESCORE-PLAN.md](74-PRESCORE-PLAN.md) 有池选择规划；[82-FORMATION-DESIGN.md](82-FORMATION-DESIGN.md) 有编入界面路径。
> 本文只定**要求与验收**，不写实现。

---

## 0. 现状与缺口

| 已有 | 缺口 |
|---|---|
| 候选卡读取、职责/稀有度/评级/战力评分 | 判据仍以"绝对分最高"为主，没有净收益 |
| 艾维 60、沙耶 40 等特例 | 依赖 `nameText`，称号/角色名混用会错配 |
| 减员/残血的候选侧修正 | 不知道**队伍里已有几个坦、谁最弱** |
| 池选择公式（74） | 未接进决策；没有"属性档位收益"的量化 |
| 编入界面路径（82） | `helper_stage = "formation"` 设了但没执行 |

---

## 1. 判据总体流程

```
① 触发判定：这次外援该不该用？
      ↓ 用
② 池选择：先选类型/属性池（决定能借到谁）
      ↓
③ 候选评分：池内每张卡打分（含编成收益）
      ↓
④ 替换判定：换谁？净收益够不够？
      ↓ 够
⑤ 执行与校验：点卡 → 编入 → 确认 → 复核
      ↓ 不够
   跳过（不点「离开」，直接返回）
```

**核心原则：不再用"最高分"直接选，而是"净收益 ≥ 阈值"才动手。** 外援本身不花矿，但换人会打断节奏、可能拆掉关键职责，净收益判据是防"为了换而换"。

---

## 2. R1 数据输入（判据的前提）

| 要求 | 说明 |
|---|---|
| R1.1 唯一键用 `MasterId` | 不再用 `nameText` 判断角色/版本；称号与角色名混用时特例会失效 |
| R1.2 候选字段 | `masterId / level / rarity / power / role / attribute / position / isSupporter` |
| R1.3 队伍快照 | 每个槽：`masterId / role / position / power / hp% / 是否空位` |
| R1.4 属性档位 | 能算出当前队伍与"换人后"的属性档位（见 R3） |
| R1.5 缺失降级 | 任一字段缺失时退回旧评分，但**必须打日志标记** `degraded=true` |

> 依赖：`helper_dump()`（候选）、`party_dump()`（队伍）。若 `party_dump` 还没好，R5 的"最弱成员"只能先用 HP 代理，净收益按"战力差"粗算。

---

## 3. R2 机会模型与触发判据

### 3.0 机会模型（决定了判据的松紧）

| 来源 | 频率 | 说明 |
|---|---|---|
| Boss 后 | 每局 **3 次**（深度 3 / 8 / 13） | 稳定出现 |
| 随机 HELP 节点 | 低概率 | 路线层面偶发 |

两个直接推论：

1. **机会不累积、过期作废**——这次不用，下一次不会补给你。所以"用不用"的默认答案是**用**；
2. **每局只有约 3 次**，所以每次都要争取"换得值"，而不是"见到就无脑换"。

### 3.1 触发判据（在机会窗口内）

| 情况 | 动作 |
|---|---|
| 有空位 | **必用**：直接补位，不需要净收益判据 |
| 候选最佳 value ≥ 最弱成员 value（含满血价值） | **用**：换掉最弱成员 |
| 候选最佳 value < 最弱成员 value | 跳过（换了是 downgrade），**不点「离开」**，交回流程 |
| 候选为空 / `help_on=false` | 跳过 |
| 残血（`min_hp<20%` 或 `avg_hp<40%`） | **必用**：满血外援相当于一次治疗，优先换最残成员 |

> margin 从 15 降到 **0~5**：满血 + 免费 + 不累积，保守阈值会让机会白白浪费。只有明显 downgrade 才跳过。

### 3.2 时机

- **Boss 后立即评估、立即用**：下一段战斗压力最大，满血单位现在最值钱；
- 随机 HELP 节点：遇到就用同一套判据，不额外等待；
- 不要在"队伍满血且无弱员"时硬换——那是唯一该跳过的情况（换人收益为负）。

---

## 4. R3 池选择判据（先选哪类池）

进入界面后若先让选**类型**或**属性**，用池价值选：

```
pool_value[pool] = Σ(该池内候选评分 Top N) + attr_bonus_delta × W_ATTR
```

- `N` 默认 4（可配）；候选不足时用实际数量；
- `attr_bonus_delta`：换人后属性档位提升带来的收益，量化方式：
  - 档位表：3 同 +10% / 3+2 +15% / 4 同 攻+15% HP+20% / 5 同 +25%；
  - 近似成战力：`delta_power × 队伍均战力 / 1000 × 0.5`（系数可调，别当成精确值）；
- **Comical 可当任意属性（除 Clever）**，Clever 独立——池计算时必须按这条规则折算，否则 4→5 的判断会错；
- 多个维度都要选时：先选"池价值更高"的维度，再用剩余信息选第二个。

**验收**：同一批候选下，池选择结果与"手工按属性档位算出的最优池"一致率 ≥ 90%。

---

## 5. R4 候选评分（选谁）

在 73 的公式上加两项，且全部参数化：

```
score = ROLE_SCORE[role] + RARITY_SCORE[rarity] + TIER_SCORE[tier]
      + power / 1000 + special
      + role_fit_gap          -- 队伍缺什么就补什么
      + synergy               -- 属性档位提升
      - position_penalty      -- 放不进前排/后排的惩罚
```

- `role_fit_gap`：队伍缺坦（0 坦）时坦 +20；已有 1 坦时坦 −25；缺输出时输出 +15；缺回复时辅助/回复机制 +15；
- `synergy`：见 R3 的档位收益，**只有提升才加分，下降要扣分**；
- `position_penalty`：候选是 Front 但前排已满（>3）时 −15；Back 角色塞前排 −20；
- 特殊机制单独标注（不混进 tier）：AOE、复活、护盾、减伤、吸血，各给一个可配权重。

**验收**：给定 6 张候选 + 队伍快照，输出排序可复现；同一输入两次结果一致（纯函数）。

---

## 6. R5 替换判据（换谁、值不值）

外援**满血入场**，所以候选价值要加一项"满血收益"：

```
member_value    = power/1000 × role_weight + hp_factor + position_factor
candidate_value = score + synergy_delta + full_hp_bonus
net_gain        = candidate_value − member_value(被换者)

换 ⟺ net_gain ≥ margin（默认 0~5，因为机会不累积）
full_hp_bonus   = (100 − 被换者HP%) / 100 × W_FULLHP   -- W_FULLHP 默认 10
```

- **满血就是收益**：换掉 40% 血的成员，等于白赚 60% 血 + 一次治疗，这一项经常足以让"战力略低"的外援仍然值得换；
- **空位优先**：有空槽时只补位、不换人；
- `role_weight`：输出 1.0 / 坦 0.9 / 控制 0.8 / 辅助 0.75（可调）；
- `hp_factor`：`(50 − hp%) / 50`，残血成员更容易被换；
- **保护规则**：不换掉队伍里唯一的坦；不换掉唯一的回复/复活来源；不换掉属性档位的关键拼图（换了会从 5 掉到 4 的不换）；
- **位置约束**：前排 2~3、坦克 ≤1（第一场 Boss 后），换完必须满足。

> 因为每局只有约 3 次机会，`margin` 不要设高：**只有"明显 downgrade"才跳过**。真正的优化空间在"换谁"和"属性档位"，不在"用不用"。

**验收**：健康且满血队伍下跳过率可以接近 100%（不硬换）；残血/减员时必换；`net_gain<0` 的换人占比 = 0。

---

## 7. R6 编成约束（换完必须合法）

| 约束 | 规则 |
|---|---|
| 前排数量 | 2~3 |
| 坦克数量 | Boss 前 ≤1；Boss 窗口可临时 2 |
| 属性档位 | 不允许因换人从高挡位掉到低挡位（除非净收益远超 margin） |
| 人数 | 换完 = 5（或游戏允许的上限） |
| 空位 | 优先补满，再考虑替换 |

---

## 8. R7 执行与校验（落地判据）

1. 选池 → 等候选（异步，最多 10s）；
2. 按 R4 排序，取 Top1；
3. `formation_click(slot, cardIndex)` 编入；
4. 点「确定」；
5. **复核**：重读队伍——人数、属性档位、总战力是否按预期变化；
6. 复核失败：重试 1 次；仍失败则**不点「离开」**，回主界面并记 `helper_failed`；
7. 全程受 `block_rules` 租约保护（避免 `leave_helper` 抢点击）。

**验收**：连续 10 次外援，编入成功率 ≥ 90%，无一次误点「离开」。

---

## 9. R8 日志与实验（判据要能被验证）

每次外援记录一行：

```json
{"depth":7,"area":110,"hp":[62,41,88,70,55],
 "pool":"attribute:Cute","cands":[{"mid":132301,"score":242},{"mid":117302,"score":212}],
 "chosen":132301,"replaced":105301,"net_gain":37,"margin":15,"degraded":false,
 "party_before":{"attrs":"4Cute+1Smart","tanks":1},
 "party_after":{"attrs":"5Cute","tanks":1},
 "next_battle":{"hp_loss":12,"win":true}}
```

A/B 实验（每项 1 晚，约 100 局）：

| 实验 | 对照 | 实验组 | 看什么 |
|---|---|---|---|
| E1 用/不用 | `help_on=true` | `help_on=false` | 战损/场、通关率、矿/时 |
| E2 判据 | 最高分直接选 | 净收益 ≥ margin | 跳过率、战损、矿/时 |
| E3 阈值 | margin=0 | margin=15 / 30 | 换人次数 vs 战损 |
| E4 池选择 | 固定属性池 | 池价值最优 | 属性档位命中率 |

**验收指标**：外援后 3 场平均战损下降 ≥15%；无收益换人（net_gain<0）占比 = 0；池选择最优率 ≥90%。

---

## 10. R9 参数化（全部进 `MAZE.helper_*` 或 `params.json`）

| 参数 | 默认 | 说明 |
|---|---|---|
| `helper_margin` | 3 | 换人净收益阈值（机会不累积，别设高） |
| `helper_fullhp_weight` | 10 | 满血收益权重 |
| `helper_trigger_hp` | 20 | 硬触发 B 的最低血 |
| `helper_trigger_avg_hp` | 40 | 硬触发 B 的均血 |
| `helper_boss_avg_hp` | 70 | 软触发 C 的均血 |
| `helper_margin` | 15 | 换人净收益阈值 |
| `helper_tank_cap` | 1 | 坦克上限 |
| `helper_front_min/max` | 2/3 | 前排数量 |
| `helper_pool_n` | 4 | 池价值取 TopN |
| `helper_attr_weight` | 0.5 | 属性档位收益权重 |
| `helper_replace_margin` | 15 | 同 R5 |
| `helper_force_leave` | false | 失败时是否点离开（默认否） |

---

## 11. 待确认（影响判据）

已确认：外援**满血入场**；Boss 后**每局 3 次**（深度 3/8/13）；随机 HELP 节点**低概率**。

仍需确认：

1. **持续时间**：外援持续到本局结束，还是只打一场？如果只打一场，"换人"就是一次性的，满血价值更高；
2. **被换下的成员**：之后会不会回到队伍、以什么 HP 回来？如果原 HP 保留，换残血成员 = 白赚治疗；如果回满，价值更高；
3. **已有外援时**：下一次 Boss 后能否再换（替换的是外援本人还是原成员）？
4. 随机 HELP 节点是否有**独立次数**，还是与 Boss 机会共享；
5. 借用角色是否吃**属性档位加成**（若不吃，R3 的 synergy 要重新定义）；
6. `Comical` 万能规则是否对**外援**同样生效；
7. 等级同步（74 提到）导致卡片战力与仓库战力不一致时，以卡片为准还是以仓库为准。

---

## 12. 最小落地顺序

1. `party_dump()` 补上（否则 R5 只能粗算）；
2. 把 73 的评分改成 R4（加 role_fit / synergy / position）；
3. 池选择接进流程（R3）；
4. `HELPER_PROBE=false`，先只做"填空位"（不换人）；
5. 加净收益与保护规则（R5/R6）；
6. 跑 E1/E2 两晚，校准 margin；
7. 再开替换。

---

## 13. 当前实现（2026-12-06，dry-run）

已在 `bot/scripts/maze/80_helper.lua` 的「外援判据」段实现最小版，**只算、只记日志、不点卡**：

- `HELPER_DRY_RUN = true`：决策只写 `maze.log`，不执行；
- `helper_dump_cands()`：解析 `helper_dump()`（card/masterId/name/type/attr/pos/role/rarity/level/power）；
- `helper_party_slots()`：解析 `formation_dump()` 的 `slot[i] ...`；
- `helper_decide()`：空位必补 → 满员+近满血+候选分 <150 → 跳过 → 否则换血最少的成员；
- 日志格式：`外援决策：action=... reason=... slot=... cand=...(mid=...) score=... weakest_hp=... healthy=... dry=true`；
- 新增参数：`MAZE.helper_healthy_hp=80`、`MAZE.helper_skip_score=150`。

验证方式：下一次外援界面，看 `maze.log` 的决策行与 `helper_dump/formation_dump` 是否一致；确认后再把 `HELPER_DRY_RUN` 改 false，并在 `formation_click` 后补「确定」。

---

## 14. 性能（2026-12-07：支援流程卡顿）

实测一次编入约 12 秒，其中纯固定等待 ~6 秒，其余是 C# 侧的全表扫描/GC：

| 问题 | 位置 | 处理 |
|---|---|---|
| 每个槽位都重拷整张 `IMemoryDB.Characters` | `DumpPartySlots` | 每次 dump 建一次 `masterId -> [(level,power,id)]` 索引 |
| 面板里每个角色都全表扫描一次 | `DumpAvailableCharacters` | 同上，一次建索引后 O(1) 查询 |
| 每次 dump 都 `FindObjectOfType<LifetimeScope>` | `GetMemoryDB` | 缓存 `IMemoryDB` 2 秒 |
| 每个 dump 强制 `RefreshCharacters`（有的地方两次） | `DumpAvailableCharacters` / `FindHelperCharacterId` | 1 秒节流，避免反复重建可选角色列表 |
| `FindObjectsOfType<IconBase>()` 扫全场景 | `DumpHelperCandidates` / `HelperClick` | 限定到 `MazeHelperDecisionComponent` 子树 |
| 读槽位时同时跑 `party_dump` + `formation_dump` | Lua `read_party_slots` | `party_dump` 直接带 name/type/attr/pos，省掉 `formation_dump` |
| 一次编入查 3~5 次 `available_dump` | Lua `place_support` | 只读一次，传给 `available_support_card_index` / `cid_in_available_panel` / `available_has_mid` / `own_bench_candidates` |
| 点候选等 2s、点卡后等 1.2s、点确定等 1.5s | Lua | 改成 0.25s 轮询（最多 2.5~3s），命中立即继续 |

> C# 优化需要重启游戏加载新 DLL；Lua 侧改动可热重载。


