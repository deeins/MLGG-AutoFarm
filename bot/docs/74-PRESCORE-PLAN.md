# 支援预评分与类型/属性池选择（规划）

> 目标：进迷宫前给自己的角色和社团可借角色做一次快照，按 `MasterId` 预评分；
> 支援界面选类型/属性时，选“想要的角色最多/质量最高”的池子。

---

## 1. 唯一键与数据原则

- 角色统一用 `MasterId` 作为唯一键；
- 称号/角色名只用于显示和旧数据兜底，不作为主匹配依据；
- 日文原版、官方中文、第三方汉化的名字可能不同，但 `MasterId` 不变；
- 只读角色数据，不读取玩家个人信息（成员名、Rank、总战力等）。

## 2. 自己的角色

在关卡准备/组织界面读取角色列表，字段：

```text
MasterId / Level / Rarity / Power / Role / Attr / Pos
```

如果界面还没渲染完整，等待下一次扫描或切到编队/组织界面再读；只在进迷宫前做一次。

结果保存为：

```text
S.own_chars: masterId -> { level, rarity, power, role, attr, pos, name, score }
```

## 3. 社团可借角色

社团成员列表每个成员有 3 个支援位，读取：

```text
MasterId / Level / Rarity / Power
```

不读成员名、Rank、总战力等玩家信息。同一个 `MasterId` 可能出现多个成员/多个版本，取 `power/level/rarity` 最高的那条。

结果保存为：

```text
S.club_chars: masterId -> { level, rarity, power, role, attr, pos, name, score }
```

## 4. 支援候选

`MazeHelperDecision` 的候选卡按 `MasterId / Level / Rarity / Power` 读取，不用 `nameText` 猜角色。

候选行格式：

```text
card / masterId / name / type / attr / pos / role / rarity / level / power
```

`helper_dump()` 负责输出候选，`helper_click(card)` 负责按卡序号点击，后续编入按 `MasterId` 查找实例。

## 5. 评分

- `role` 来自游戏内官方职介；
- `tier` 来自评分表，按 `MasterId` 映射；
- 评分公式与权重见 `75-SCORING-TABLES.md` / `45_helper_meta.lua`；
- 同一个 `MasterId` 多版本时取最高 `power/level/rarity`；
- 支援选择优先保证类型/属性池质量，再按候选分数替换最弱成员。

## 6. 实施顺序

1. `own_dump`：验证自己角色数量与仓库一致；
2. `club_all_dump`：验证社团 21 人 × 3 支援位；
3. `helper_dump` + `helper_click`：候选读取与按卡点击；
4. `place_support`：按 `MasterId` 编入/替换；
5. 预评分接入类型/属性池选择。

## 7. 风险与边界

- 角色名会随语言/汉化变化，必须优先用 `MasterId`；
- 界面未就绪时 dump 可能为空，需要等待/重试，不能把空结果当“没有角色”；
- 不把角色表导出作为公开功能，避免分发游戏数据；
- 自动化工具本身存在账号风险，使用前阅读游戏用户协议。
