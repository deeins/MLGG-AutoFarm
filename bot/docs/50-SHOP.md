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
- 配置目标全部完成后仍有余额 → `spend_all_rest`：扫**所有**页签（含配置里没勾的商品），
  把还能升的等级商品买掉。本次商店已确认全部页满级时直接跳过，不再逐页翻。
- 余额真的花不掉（全部满级 / 单价 > 余额）→ 才点「完成」离开；
  有余额时游戏会弹确认窗，脚本自动点「结束」确认（见第 6 节）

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

---

## 6. 离开商店与「还有货币没花完」确认弹窗

点「完成」时如果龙宫矿还有剩余，游戏会弹 `TextModalWindow`：

```
Root .../Overlay Canvas/SafeArea/GameUi/TextModalWindow/TextModalFrame Variant/Frame/UnderCenter/Buttons/
├── Ok Button Variant       「结束」/「暂时离开」/「OK」  ← 确认离开
└── Cancel Button Variant   「取消」                     ← 回到商店
```

旧逻辑点完「完成」就当作已经离开，弹窗一直挂着；`shop()` 协程结束后
C# 侧 `ShopTick` 也不会再动作（`_shopHandled` 已置位），表现为**整个脚本卡死**。

现在的处理（`maze/20_shop.lua` 的 `leave_shop_checked`）：

1. **离开前先花光余额**：`spend_rest`（配置内）→ `spend_all_rest`（所有页签，含未勾选商品）。
   只要还有能升的等级商品，就不会带着余额离开。
2. 点「完成」后轮询界面：
   - 确认窗出现 → 点 `Ok Button Variant`（按文字「结束 / 暂时离开 / OK」或按钮路径识别）；
   - 界面离开 → 完成；
   - 一直没反应 → 点左上返回兜底，仍不行则把原因写进停止信息，不再静默卡死。
3. 脚本被停止/重载、或进店时挂着弹窗：
   - 带「取消」的是「还有货币没花完」离开确认 → 点「取消」回商店继续买；
   - 只有 OK 的是「每日兑换奖励量已更新」这类通知 → 点掉后**继续购买**，
     不能当成离开确认（否则本轮直接返回，协程结束但还在商店 → 卡住）。
4. 只有弹窗、没有商店时（例如只剩确认键），点掉确认键后本轮直接返回。
5. **停止原因必须和「点结束」在同一帧写入**：商店一消失 C# 就会
   `ShopLeave()` 清掉 `shop()` 协程，离开之后再 `stop_all()` 不会执行
   （实测目标 30/30 却没停、也没弹提醒）。所以 `leave_shop_checked` 接受
   `on_left` 回调，在 `click(Ok)` 后立刻调用。
6. **缓存页计入目标完成**：整页缓存为满级时 `buy_sub` 不会执行，
   `SHOP_TRACK` 里没有这些商品；目标汇总会把「缓存满级页」直接算达标，
   否则第二次进店会误判「目标未完成」，永远不会停。

离线回归：`research/mazesim/run_shop.ps1`（覆盖全满余额、等级读不到、其它分类可买、
残留弹窗、无配置目标、确认键点不动、二次进店缓存页、进店通知弹窗 8 种场景；
并模拟「离开瞬间协程被 C# 清掉」的时序）。

