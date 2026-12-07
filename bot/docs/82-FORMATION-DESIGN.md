# 编队 / 支援 / 商店：参考项目对照与实现方案（2026-12-05）

> 问题来源：手机端 auto-maze 有没有编队逻辑？角色怎么选、怎么交互？会不会中途用支援或商店？
> 参考：`.tmp/shonv-tingyuan-auto-maze`（Android）、`.tmp/Better-Muv`（WPF）、以及本机 `bot/dist/capture_编队_*.txt` 与游戏 `BepInEx/interop/GameUi.dll` 的反射结果。

---

## 1. 直接结论

| 能力 | 手机端 auto-maze | Better-Muv | 本项目 |
|---|---|---|---|
| 编队（换角色） | **没有** | 有交互、**无决策** | 只有"点确定"（`rules.txt:118-125`） |
| 角色选取决策 | 无 | 配置 ID 列表，缺省=全部已拥有角色 | 无（外援有评分，编队无） |
| 中途支援（助っ人） | **没有**，走到就离开 | **没有**，只有"立ち去る"兜底坐标 | 有（外援流程，但缺最后一段） |
| 商店 | **没有** | 有（结算商店/日常商店） | 有（迷宫内商店 + 调装商店） |

**手机端为什么没有**：全项目只有 10 个模板（`btn_leave / btn_skip / btn_skip_text / real_next / real_next2 / real_next3 / real_route / real_tansuo / real_zhunbei / ui/relic_title`、`events/event_box*`），没有任何编成、名册、助っ人、商店的模板或代码。`AutomationPhase.IN_FORMATION` 是死枚举；`LevelPicker` 里的 `HELP`/`SHOP` 只是**路线节点类型**（优先级 5/3），走到这类节点后主循环统一走"离开"分支（`MainLoop.kt:108-115`）。README 写的"编队"实际只是点「准备」→「探索」两个按钮。

**Better-Muv 有编队，但只是"手"**：`FormationEditor.ApplyOnPrepareScreenAsync`（`Core/FormationEditor.cs:37-107`）流程是：

```
准备页点站位 → 进「編成」→ 一括解除 → 逐位：点站位 → 名册滚动 → 头像模板匹配(0.55) → 点选
→ 全部点完 → 点「決定」
```

角色 ID 从哪来？`FormationPreferredCharacterIds` 配置；没配就用"所有已拥有角色"的**无序列表**（`Core/DailySimulationTowerAutomation.cs:446-448`）。也就是说**没有排序、没有属性/战力评估**，等于"把手里的角色随便塞满"。而且它只在"每日模拟战斗爬塔"调用，迷宫不用。

⚠️ 它有两个坑别学：

1. **先一括解除再补人**（`:68`）：中途任何一位失败就 `continue`，最后**仍然点「決定」**（`:87-102`）→ 可能留下一支残缺队伍。
2. 用头像模板匹配找角色（多尺度 1.8~3.4、阈值 0.55）：名册一换布局/遮挡就失效。

---

## 2. 我们游戏里编队的真实结构（来自你自己的 capture）

### 2.1 两个入口

- 关卡准备页 `GameUi/QuestPreparation/Container/`：
  - `AutoPartyButton` — **「一键编队」**（游戏自带）
  - `OrganizationListButton` — 「编队列表」
  - 直接点 `PlayerPartyOrganization/Slots/N/.../Button` — 进编队页
- 编队页 `GameUi/Organization`：**编队与外援编入共用同一个 UI**，靠标题文本区分：
  - `HeaderUi/LeftTop/Title/TitleTextContainer/TitleText` = `选择外援` 或编队标题

### 2.2 页面元素（capture 实测路径）

| 区域 | 路径 | 说明 |
|---|---|---|
| 我方槽位 | `PlayerPartyOrganization/Slots/0..5/PartyIconBase Variant N/Container/OverlayFrame/Button` | 6 个槽；`.../Parts/BottomRight/Text` = `战斗力\n40,774` |
| 总战力 | `VsBack/Player/PlayerPower` | 数值；旁边 `PlayerTitle/Text` = 总战力 |
| 回忆槽 | `MemoryPartyOrganization/Slots/0..5` | 回忆卡编成 |
| 加成角色 | `BonusCharacterSlots/0..4` | 加成位（活动/关卡加成） |
| 名册卡片 | `CharacterPanel/CharacterScrollView/Content/0..6/Container/OverlayFrame/Button` | 一屏 7 张；`OverlayFrame/NormalText` = `正在编队`；`Parts/BottomRight/Text` = `Lv. 76` |
| 属性筛选 | `CharacterPanel/CharacterSortFilter/FilterIcon {All,Fire,Water,Soil,Wind,Thunder,Dark}` | 6 属性 + 全 |
| 定位筛选 | `CharacterPanel/RoleSortFilter/FilterIcon {All,Physics,En,Tank,Support,Control}` | 5 定位 + 全 |
| 排序 | `AttributeButtonContainer/ChangeLvButton`（属性）、`LvButtonContainer/ChangeLvButton`（战力）、`OrderButton`、`FilterButton`（稀有度） | |
| 操作 | `RightDown/ResetButton`（一键解除）、`RightDown/OKButton`（确定） | |
| 提示 | Toast `最多可编入5人` | 与 6 个槽位数量不一致，需确认哪个是额外位 |

**关键限制**：这几张 capture 里名册卡片**只有 Lv 和「正在编队」标记，没有角色名字文本**。所以"按名字选人"在这套 UI 上做不到——要么按属性/定位筛选 + 战力排序，要么换数据源（见第 3 节）。

### 2.3 支援（外援）流程

```
MazeHelperSelection（选属性/类型，标题「请选择想要编入的外援属性」）
      → GameUi/Organization（标题「选择外援」，最多编入 5 人）
      → 确定 → 回战斗
```

我们 `logic.lua` 现在只处理到前两段（`MazeHelperSelection` 与 `MazeHelperDecision`），**第三段 `Organization` 没有任何分支**；而且 `ScreenName` 根本没映射 `GameUi/Organization`（只映射了 `MemoryOrganization`，`Runner.cs:655`），所以它返回"未知"，`run()` 落到 else 分支什么都不做。这是"外援一次都没选成"的直接原因之一。

---

## 3. 更省事的数据源：组件里已经全有了

`GameUi.dll` 的反射结果（`BepInEx/interop/GameUi.dll`，Mono.Cecil dump）：

| 类型 | 可读字段 |
|---|---|
| `OrganizationController.AvailableCharacterArgs` | `CharacterMasterId`、`Power`、`CharacterId`、`Level`、`Rarity`、`IsSupporter`、`IsUnusableCharacter`、`IsOptionalParticipationCharacter`、`CharacterSkills[]`、`CharacterModules[]`、`SortFilterArgs` |
| `OrganizationController.PartySlotViewModel` | `Position`、`Character`、`ExistsCharacter`、`CharacterMasterId` |
| `OrganizationController.PlayerPartyViewModel` | `CharacterSlots[]`、`Power`、`RecommendPower`、`CanDecision`、`Message` |
| `OrganizationComponent` | `playerParty`、`characterSelectionPanel`、`decisionButton`、`resetPartyButton`、`bonusButton`、`enemyParty` |
| `QuestPreparationComponent.PlayerParty` | `PartySlots`、`MemorySlots`、`AutoOrganizationButton`、`partyPowerText` |
| `QuestPreparationController` | `AutoOrganizationParty(AutoPartySettingTypes type, bool shouldSetMemories)` |
| `AutoPartyService.AutoPartySettingTypes` | **`Attack` / `Defense` / `Balance`** |
| `OrganizationListWindowComponent.OrganizationViewTypes` | `SavedParty` / `ClearedParty` |

也就是说：

1. **游戏自带"一键编队"且有三种策略**（攻/防/平衡），可以只调用它，不自己算；
2. 名册每张卡的 `Power/Level/Rarity/IsSupporter/IsUnusable` 都能直接读，**不需要 OCR**；
3. 当前队伍槽位、总战力、`RecommendPower`（推荐战力）也能读，可以做"够不够打"的判断；
4. 你之前的 dump 注释（`logic.lua:2644`）"Party pos2 = 姜小花 105301" 已经证明这条路可走。

---

## 4. 建议方案（按投入产出排序）

### 路线 A（推荐先做）：调用游戏自带「一键编队」

- 入口：准备页点 `AutoPartyButton`，或在插件里直接调 `AutoOrganizationParty(Attack|Defense|Balance, shouldSetMemories)`。
- 交互：点击后大概率弹确认窗（`OpenConfirmationAutoOrganizationWindow` 方法存在），需要抓一次界面确认窗口结构。
- 优点：游戏自己的最优解、零评分逻辑、不会出现"残缺队伍"；缺点是黑盒，不能保证 5 同属性（需要 A/B 对比总战力验证）。
- Lua 侧的用法：战前若 `party().power < 上次通关战力 × 0.9` 或当前是 Boss 层，就触发一次一键编队，然后读总战力确认。

### 路线 B（A 不够时）：结构化决策 + 精确换人

```
读取：party_slots()  → 6 个槽：ExistsCharacter / CharacterMasterId / Power
读取：org_cards()    → 名册：CharacterId / Power / Level / Rarity / IsSupporter / IsUnusable

决策（Lua，可离线单测）：
  1. 剔除 IsUnusable / IsSupporter（除非就是选外援）
  2. 按属性分组（属性需从 CharacterMaster 表补，或读名册卡的属性图标）
  3. 对每个属性组：取战力前 5 → 期望总战力 = sum × 1.25（5 同属性加成）
  4. 与当前队伍比较，只有提升 ≥ 5% 才动手
  5. 需要换的槽位 = 目标队伍 - 当前队伍（尽量只换差异位，不做一键解除）
执行：点槽位 → 点名册对应卡（先按战力排序，再点第 k 张）→ 确定
校验：重读 party_slots()，6 位全部 ExistsCharacter 且 power 提升；否则记日志并放弃本次
```

属性加成规则依据 `bot/docs/70-MAZE-STRATEGY.md:15`（3 体 +10%、5 体 +25%）。属性数据若读不到，可先用"筛选按钮点选属性 → 名册只剩该属性"的方式反推：点 `FilterIcon Fire` 后数卡片数量，分别评估 6 个属性。

### 路线 C（外援，补最后一段）

```
MazeHelperSelection（属性/类型）
  → Organization（标题=选择外援）
     · 读 org_cards()，只保留 IsSupporter 或可编入的卡
     · 按 Power 排序（或沿用现有 HELPER_STRONG 加分表）
     · 点空槽 → 点卡片 → 确定
  → 回战斗
```

最少改动：`Runner.ScreenName` 增加 `GameUi/Organization` → `"编队"` 或 `"外援编入"`（按 `TitleText` 区分）；`logic.lua` 增加 `handle_helper_formation()`；`rules.txt` 的 `battle_formation_ok` 改成让 Lua 接管（或加 `screen=编队` 条件）。

---

## 5. 交互细节与坑

1. **别用「一键解除」**：破坏性操作，失败会留下残缺队伍（Better-Muv 的现成反例）。优先"只补空槽/只换差异位"。
2. **名册是异步加载**：点属性/类型后要等 0.5~1 s 再读；一屏 7 张，滚动后重新读。
3. **「正在编队」标记**：可判断某人已上场，避免把同一角色重复编入。
4. **点击用 path，不用坐标兜底**：名册位置随滚动/筛选变化，坐标会点错人。
5. **确定后必须校验**：重读槽位与总战力；`PlayerPartyViewModel.CanDecision` 为 false 时不要点确定（比如人数不足）。
6. **6 槽 vs 最多 5 人**：需要确认哪个槽是额外位（可能是支援/队长位），否则会一直填不进去。

---

## 6. 支援与商店（问题原话的回答）

- **手机端**：中途不使用支援、不进商店买东西。支援/商店只作为**路线节点类型**存在（`LevelPicker` 优先级 5/3），走到就点「离开」（`MainLoop.kt:108-115`）；全项目没有任何"选助っ人"或"购买"的代码/模板。
- **Better-Muv**：不选支援，只有「立ち去る」的兜底坐标（`Core/AutomationConfig.cs:98`）；商店有每日商店与结算商店，但那是独立任务，不是迷宫途中。
- **我们**：迷宫 `HELP` 节点会触发外援（`MAZE.help_on`，高难才考虑），Boss 战也跳过（实测支援在 Boss 战后出现，等 Boss 没有收益）；商店有迷宫内商店与调装商店。也就是说"中途用支援/商店"这件事，**我们已经是三者里做得最多的**，缺的只是外援编入那一步。

---

## 7. 待验证

1. 一键编队（`AutoPartyButton`）点击后是否有确认窗、三种模式从哪里选。
2. `AutoOrganizationParty` 能否在插件里直接调用（参数类型 `AutoPartySettingTypes` 是否可解析）。
3. `AvailableCharacterArgs` 在运行期能否稳定取到（名册虚拟滚动时对象池复用问题）。
4. 名册卡片是否真的没有名字文本（换个布局/点开详情可能才有）。
5. 6 个槽位里哪个是"额外位"、`BonusCharacterSlots` 是否影响战力。
