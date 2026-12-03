# 调装商店（TuneUpStore）

进店后由 Lua `shop()` 接管；C# 的 `Executor.cs` 仅在脚本缺失时作为回退。

---

## 1. 界面结构

```
GameUi/Maze/TuneUpStore/Container/ViewContainer/
├── OreAmount/AmountText                      龙宫矿余额（"1,353" / "0"）
├── DailyLimitInfo/Text (TMP)                 "今日购买次数:X/Y"   ← X = 可购买次数
├── DailyLimitInfo/Text (TMP) (1)             "购买次数上限详情 普通区域:20"
├── ItemInfo/HeadText, Description            选中商品的说明
├── MagnificationSwitchButtonContainer/
│   └── Button Variant Switch/Container/MagnificationText   "×1" / "×10" / "×MAX"
├── ButtonContainer/
│   ├── Button Variant Cancel                 「中断探索」（禁止点）
│   └── Button Variant Leave                  「完成」（用户手动点）
├── CategoryButton ScrollView/Content/<n>     子类页签（物理型/EN型/敏捷型 …）
└── ScrollView Variant <类别>/Content/<n>/Container/
    ├── Name                                  商品名
    ├── Status/StatusText                     "Lv80/100" 或 "持有数 82"
    ├── Progress                             经验进度条（Image Filled）
    ├── Cover/CoverText                       "LvMAX"
    └── UpgradeButtonContainer/
        ├── Button Variant Purchase           购买按钮
        │   ├── Text (TMP)                    按钮文字（随倍率变化！）
        │   └── Cost/CostText                 单次花费
        └── ...
```

类别页签变体名：

| 大类 | 页签路径 | 变体名 |
|---|---|---|
| 每日 | `Tab Variant Daily` | `Daily` |
| 类型装备 | `Tab Variant Equipement`（游戏内拼错） | `TypeEquipment` |
| 圣遗物 | `Tab Variant Artifact` | `Artifact` |
| 采掘 | `Tab Variant Activity` | `Activity` |

---

## 2. 倍率 = 购买数量

| 倍率 | 购买按钮文字 | 强化按钮文字 |
|---|---|---|
| ×1 | 购买 | 强化 |
| ×10 | 购买×10 | 强化×10 |
| MAX | 最大购买 | 最大强化 |

**因为按钮文字会变，解析商品名只能读 `/Name` 节点。**

---

## 3. 购买策略

### 每日（每日类，按「组」限购）

- 组 = 子类页签（技能报告I / 技能报告II / 磁盘 / 单元…）
- 组内每个商品**自身没有上限**，共用组的可购买次数
- 分配：`floor(剩余 × 权重 / 权重和)`，余数按小数部分从大到小补（最大余数法），保证刚好用完
- 购买：逐个用 ×1，精确按分配数量

```
技能报告I 可购买 20，分配：机敏×4 / 逗趣×4 / 可爱×3 / 害羞×3 / 聪慧×3 / 勇猛×3
```

### 等级商品（类型装备 / 圣遗物 / 采掘）

- 目标：配置勾「满级」→ `cap`；否则 `targetLevel`
- 倍率：满级 → **MAX**；差 ≥10 级 → **×10**；否则 **×1**
- 循环买到达标，或连续 2 次矿没减少

### 余额处理

- 每买一次检查余额，**归零立刻停止**（不再遍历后续商品）
- 全部买完后仍有余额 → 灌入等级商品（MAX）
- 仍剩（例如单价 400 而余额 99）→ 停在商店等用户

---

## 4. 可靠性判断

| 判断依据 | 可靠性 | 用在哪 |
|---|---|---|
| 矿余额是否减少 | ★★★★★ | 购买是否成功 |
| 等级是否上涨 | ★★★☆ | 存经验时不涨，不能单独用 |
| 持有数是否增加 | ★★ | 字段常读不到（-1） |
| 按钮 `Interactable` | ★★ | 切页签瞬间是旧值，不可信 |
| 经验进度 `Image.fillAmount` | 待验证 | 已能读到，暂未用于决策 |

---

## 5. 已知限制

1. **看不到经验具体数值**：只有进度条比例，没有 `当前经验/升级所需`。
2. **余额小于单价时无法清空**：属于游戏机制，非 bug。
3. **敏捷型商品名与配置不一致**：
   游戏中只有 `敏捷型装备传感器 / 敏捷型装备：驱动器 / 敏捷型专用电池`（3 个），
   配置里有 `敏捷型装备：喷气发动机`（不存在）→ 需要改配置或用"从游戏同步商品名"功能。
4. **每日次数上限随层数变化**：服务器按 `(迷宫, 层号)` 下发，本地无表；
   但界面上 `今日购买次数:X/Y` 的 X 就是当前可购买数，直接读即可。
