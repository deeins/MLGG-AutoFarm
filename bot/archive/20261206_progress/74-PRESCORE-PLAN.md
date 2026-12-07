# 支援预评分与类型/属性池选择（规划）

> 目标：进迷宫前给自己的角色和社团可借角色做一次快照，按 `MasterId` 预评分；支援界面选类型/属性时，选“想要的角色最多/质量最高”的池子。

---

## 1. 数据源

### 1.1 自己的角色（关卡准备界面）

优先从内存读，不点 UI：

```text
IMemoryDB.Characters  (CharacterMemoryTable)
  Character:
    Id                 -- 角色实例 ID
    CharacterMasterId  -- 角色 master ID（唯一键）
    CharacterRarity
    Level
    CombatPower
    CharacterMaster    -- 导航属性
```

`CharacterMaster` 再提供：

```text
Name / Type / Attribute / PositionType / RoleType
```

**可行性**：`IMemoryDB.Characters` 是全局角色表，理论上在关卡准备界面就能读；需要一个 C# `own_dump()` 验证数量是否等于自己仓库。

**迭代方式**：`CharacterMemoryTable` 是 `KeyedCollection`，用 `Count` + `CopyTo` 到数组；如果 interop 不支持，再用反射读私有 `items` 列表。

**兜底**：如果 `IMemoryDB.Characters` 只有已编队/不完整，就点关卡准备界面的「编队 / 组织列表」按钮，或点已编队角色，打开 `Organization` 角色仓库，读：

```text
OrganizationController.Characters  (AvailableCharacterArgs[])
  CharacterMasterId / Power / Level / Rarity / IsSupporter
```

读完返回关卡准备界面。这个操作只在开头做一次。

### 1.2 社团角色（社团成员列表）

成员列表每个成员有 **3 个支援角色图标**：

```text
CircleMemberList/.../Content/<成员>/Container/SupportIcons/
  IconBase Variant Support
  IconBase Variant Support (1)
  IconBase Variant Support (2)
```

对应 `CircleSupportCharacterSet`：

```text
AttackerCharacterId / DefenderCharacterId / SupporterCharacterId
```

每个 `IconBase` 的 `CharacterArgs` 可读：

```text
MasterId / Level / CharacterRarity / CombatPower
CharacterType / CharacterAttribute / CharacterRole
```

再用 `MasterId` 查 `CharacterMaster` 得称号/角色名/PositionType。

**限制**：只能看到每个成员设置的 3 个支援角色，不是完整仓库；对支援预评分够用。

**玩家信息**：成员名/Rank/总战力/EXP 全部不读。

### 1.3 支援候选（MazeHelperDecision）

```text
MazeHelperDecision/.../Content/<n>/IconContainer/IconBase
```

`IconBase.CharacterArgs` 提供 `MasterId / Level / Rarity / CombatPower`；用 `MasterId` 做唯一键，不再用 `nameText` 猜。

---

## 2. 快照与缓存策略

```text
S.own_chars   : masterId -> { level, rarity, power, role, attr, pos, name, score }
S.club_chars  : masterId -> 同上（可能多个成员重复，取最高分）
S.own_ts      : 上次自己的快照时间
S.club_ts     : 上次社团快照时间
```

策略：

- **自己的角色**：进迷宫/关卡准备时读一次；本次会话内不再重复读。
- **社团角色**：开头读一次；如果循环超过 1 小时，再刷新一次（按 `clock()` 时间戳）。
- 同一个 `MasterId` 可能出现多个版本/多个成员：取 `power/level/rarity` 最高的那条。
- 支援卡本身有 `Level/Rarity/Power`，以卡片上的实际值为准；快照只用于“预评分/池选择”。

成本判断：

- `IMemoryDB.Characters` 是内存读，成本极低，可以每次进迷宫读一次。
- 社团成员列表要导航 UI，成本高；只开头读一次，或每小时一次。
- 如果 `CircleSupportCharacterSet` 能直接从内存拿到 3 个 ID，再按 ID 查 `CharacterMaster`，则社团快照也可以低成本；但角色等级/战力可能仍需 UI/接口。

---

## 3. 预评分

沿用支援评分权重：

```text
score = ROLE_SCORE[role]
      + RARITY_SCORE[rarity]
      + TIER_SCORE[tier]
      + power / 1000
      + special
```

- `role` 来自 `CharacterMaster.RoleType`；
- `rarity` 来自 `CharacterRarity`（LR 以上同档）；
- `tier` 来自 GameKee LR 表（按 `MasterId` 映射）；
- `special` 是角色特例（純夏/梅露/艾维/沙耶等）；
- 队伍状态修正（减员/残血/健康/中期坦克）在最终选择时再加，不写进快照。

---

## 4. 类型/属性池选择

### 4.1 类型池

类型：Physical / EN / Agility。

```text
pool_value[type] = sum( top N score of own+club characters with that type )
```

- `N` 可按池子实际人数配置（例如 4 或 8）；
- 选 `pool_value` 最高的类型；
- 如果数据不足，退化为固定优先级 / 轮换。

当前队伍类型（参考）：

```text
Physical: 純夏、支援純夏、生駒葵
Energy:   沙耶
Agility:  阿妮丝
```

但最终按快照里“想要的角色”算，不是按当前队伍。

### 4.2 属性池

属性：Cute / Smart / Shy / Aggressive / Comical / Clever。

```text
pool_value[attr] = sum( top N score of own+club characters with that attr )
                 + attribute_bonus_delta * ATTR_WEIGHT
```

- `attribute_bonus_delta` 用当前队伍属性档位算：
  - 3 同属性 +10%
  - 3+2 +15%
  - 4 同属性 攻+15%/HP+20%
  - 5 同属性 +25%
  - Comical 可当任意（除 Clever）；Clever 独立
- 当前队伍（支援后）是 **4 Cute + 1 Smart = 4 档**；
  - 换 Cute 替 Smart → 5 Cute = +25%，最优；
  - 换 Smart 替 Cute → 3 Cute+2 Smart = 3+2，下降；
  - 换 Shy → 4 Cute+1 Shy，仍是 4 档？需按实际公式算，通常不如 5 Cute。
- 属性池选择 = 候选质量 + 编成收益，两者加权。

### 4.3 决策时机

- 如果界面先让选**类型**：用类型池分数选；
- 如果先让选**属性**：用属性池分数 + 编成收益选；
- 如果两者都有：先选“质量更高”的那个维度，再在下一个维度用剩余信息选。

---

## 5. 支援自动化

```text
need_support = (#members < 5) or (min_hp < 20)
if not need_support:
    # 队伍健康：只有明显升级才换
    if best_candidate.score < weakest_member.score + replace_margin:
        skip
    else:
        replace weakest_member
else:
    # 减员/残血：优先补生存/职责缺口
    pick best candidate
```

编成约束：

```text
front_count = 2..3
tank_count  <= 1（第一场 Boss 后）
prefer DPS if tank_count >= 1
```

执行：

- 选类型/属性池；
- `helper_dump` 读候选 `MasterId`；
- 按快照分排序；
- 选目标卡 `Content/<n>`；
- `formation_click(slot, n)` 编入/替换；
- 不点「离开」，除非明确 `helper_auto_leave=true`。

---

## 6. 需要加的 C# 接口

| 接口 | 作用 |
|---|---|
| `own_dump()` | 读 `IMemoryDB.Characters`，输出 MasterId/Level/Rarity/Power/Role/Attr/Pos |
| `club_dump()` | 扫 `CircleMemberList/.../SupportIcons` 的 IconBase，输出每个成员 3 个支援角色 |
| `helper_dump()` | 扫 `MazeHelperDecision/.../Content/<n>/IconBase`，输出候选 MasterId/Level/Rarity/Power |
| `party_dump()` | 读当前队伍/加成角色（可选，用于最弱成员/坦克数量） |

全部只读，不包含玩家名/Rank/总战力。

---

## 7. 实施顺序

1. C# 加 `own_dump`，在关卡准备界面验证数量/字段；
2. 如果不完整，加 `organizationListButton`/点角色兜底；
3. C# 加 `club_dump`，在社团成员列表验证 3 个支援角色；
4. C# 加 `helper_dump`，替代 `helper_cards` 的文本/快照读取；
5. Lua 快照 + 预评分 + 类型/属性池选择；
6. `HELPER_PROBE=false`，接自动化选人/编入；
7. 样本验证，再调权重。

---

## 8. 待确认/风险

- `IMemoryDB.Characters` 在关卡准备界面是否包含全部自己角色，需要 `own_dump` 验证；
- 社团成员列表是否只给 3 个支援角色（当前 capture 看是 3 个）；
- 类型/属性池实际给 4 社团 + 4 自己，还是 6 张卡，需要再抓一次支援界面确认；
- 属性池的标签/顺序需要 capture 确认（当前只看到 CharacterTypeContainer）；
- 等级同步会让借用角色战力变化，预评分要用实际卡片值。
