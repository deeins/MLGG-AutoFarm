# 调装商店（迷宫结算商店）UI 结构

> 数据来源：BepInEx 插件实时扫描（2026-12-02），路径均相对于
> `Root Lifetime Scope/Layout Manager/Foreground Canvas/SafeArea/GameUi/Maze/TuneUpStore`

## 1. 大类页签

`Container/CategoryNavigation/CategoryBar/`

| 节点名 | 显示文字 |
|---|---|
| `Tab Variant Daily` | 每日 |
| `Tab Variant Equipement` | 类型装备 |
| `Tab Variant Artifact` | 圣遗物 |
| `Tab Variant Activity` | 采掘 |

## 2. 子分类按钮

`Container/ViewContainer/Container/CategoryButton ScrollView/Content/N`

| 大类 | 子分类（按 Content 序号） |
|---|---|
| 每日 | 0 技能报告I、1 技能报告II、2 磁盘、3 单元 |
| 类型装备 | 0 物理型、1 EN型、2 敏捷型 |
| 圣遗物 | 0 物理型、1 EN型、2 敏捷型 |
| 采掘 | 无子分类 |

## 3. 商品列表

`Container/ViewContainer/Container/ScrollView Variant <Daily|TypeEquipment|Artifact|Activity>/Content/N/...`

每一行（`Content/N`）包含：

| 元素 | 说明 |
|---|---|
| 行容器 label | 每日：`持有数 82`；装备/圣遗物/采掘：`Lv80/100` |
| 价格 | 纯数字文本（如 `300`、`231`） |
| 购买按钮 | `Container/UpgradeButtonContainer/Button Variant Purchase`，label 形似 `购买×0` / `强化×10`（= 当前倍率下将强化的级数） |
| NEXT | 下一档预览 |
| 图标按钮 | `Container/Button`、`Container/IconContainer/.../Button`（只弹详情，不要点） |

## 4. 其它控件

| 控件 | 路径 | 说明 |
|---|---|---|
| 强化倍率开关 | `Container/ViewContainer/Container/MagnificationSwitchButtonContainer/Button Variant Switch` | 循环切换：无倍率 → ×10 → 极限 |
| 当前倍率显示 | 开关附近文本 `×10` | 切换后 label 会变 |
| 龙宫矿余额 | `Container/ViewContainer/OreAmount/Icon` 附近 | 货币名：龙宫矿 |
| 完成 | `Container/ViewContainer/ButtonContainer/Button Variant Leave` | label = 完成，退出商店 |
| 中断探索 | `Container/ViewContainer/ButtonContainer/Button Variant Cancel` | ⚠️ 会终止本次迷宫，禁止自动点击 |
| 类型装备详情 | `.../ScrollView Variant TypeEquipment/DetailButtonContainer/Button Variant Detail` | 只看详情 |

## 5. 每日购买次数（关键）

切换子分类后，界面底部出现两段文本：

```
购买次数上限详情 普通区域:20
今日购买次数:0/20
```

- `今日购买次数:X/Y` 每切换一个子分类刷新一次，**只能读到当前子分类的**。
- 想拿到四个子类的剩余次数，需要依次点 4 个页签并各读一次。
- 显示 `无法购买更多` 时表示该商品或该子类已到上限。

## 6. 已验证 / 待验证

- ✅ 四个大类页签可切换，商品行、价格、等级、购买按钮可稳定读取
- ⚠️ 点「购买」后是否弹确认框尚未验证（下次进商店时测一次）
- ⚠️ 「极限」倍率的确切行为（买到上限？用完龙宫矿？）需实测
- ⚠️ 每日上限的「普通区域/困难区域」是否随难度变化，需确认
