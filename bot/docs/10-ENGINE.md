# 引擎层（C# 插件）

插件入口：`BepInPlugin("mlgg.autofarm")`，在游戏启动时 `AddComponent<AutoFarmRunner>()`。
所有能力都通过 **进程内直接操作 Unity 对象** 实现，不依赖 OCR 或屏幕截图。

---

## 1. 文件职责

| 文件 | 大小 | 职责 |
|---|---|---|
| `Plugin.cs` | ~0.6 KB | BepInEx 入口，挂载 Runner |
| `Runner.cs` | ~49 KB | 主循环、门控、规则执行、状态回传、异常检测 |
| `Ui.cs` | ~11 KB | 扫描 Unity 组件、点击原语、路径拼接 |
| `ShopScreen.cs` | ~8 KB | 商店行解析（名称/等级/持有/单价/经验进度） |
| `Rules.cs` | ~4 KB | `rules.txt` 解析与规则匹配 |
| `TextMap.cs` | ~9 KB | 多版本文本归一化（日文/汉化 → 官方中文），热加载 |
| `Config.cs` | ~3.5 KB | `config.json` 模型与加载 |
| `LuaHost.cs` | ~15 KB | MoonSharp 宿主、API 注册、协程驱动 |
| `Executor.cs` | ~14 KB | **旧**商店执行器（保留作 Lua 缺失时的回退） |

> `LuaHost` 只加载 `bot/dist/logic.lua`。这个文件是**生成的 bundle**：
> `bot/scripts/` 下的模块按 `build_order.txt` 拼接而成（见
> [`scripts/README.md`](../scripts/README.md)）。引擎不感知模块拆分，
> 仍按 `dist/logic.lua` 的 mtime 热加载。

---

## 2. 扫描机制（Ui.cs）

```csharp
Resources.FindObjectsOfTypeAll<Button>()      // 按钮
Resources.FindObjectsOfTypeAll<TMP_Text>()    // 文本
Resources.FindObjectsOfTypeAll<ScrollRect>()  // 普通滚动
Resources.FindObjectsOfTypeAll<Scrollbar>()   // 滚动条（区域弹窗用）
Resources.FindObjectsOfTypeAll<Image>()       // 经验进度条（Filled）
```

**注意**：这些调用要遍历场景全部对象，场景切换时对象数可达 19 万。
`Runner` 会测量每次扫描耗时并自动降频：

| 实测耗时 | 扫描间隔 |
|---|---|
| < 30 ms | 0.5 s |
| > 30 ms | 1.0 s |
| > 80 ms | 1.5 s |
| 按钮数 < 3（加载中） | 至少 1.5 s |
| 刚点过按钮（等待界面切换） | 固定 0.5 s |

文本扫描另有独立节奏：**约 1.5 秒一次**；但**界面签名一变就立刻重扫一次文本**，
保证 `hastext` / `nottext`（尤其是结算页的 `DEFEAT`）读到的不是上一屏的旧文本。

### 2.0 文本归一化（TextMap.cs）

扫描到的 `Button.Label` / `TMP_Text.text` 在交给规则和 Lua 之前，会先过一遍
`TextMap.Canon()`：

- `bot/dist/textmap/*.json` 里是「exact 整串」+「replace 子串」映射；
- 默认 `auto` 合并全部表，把日文 / 第三方汉化统一成官方中文；
- 配置器「文本」下拉框写 `config.json.textProfile`，可强制某一套；
- 每 2 秒检查一次目录，改完约 1 秒生效；
- 归一化后仍含假名的文本会写 `textmap_miss.txt`，方便补 `custom.json`。

因此规则 / Lua / 商店解析只需要认官方中文，不用为每个版本复制一份。
详见 [`35-TEXTMAP.md`](35-TEXTMAP.md)。

> 2026-12 调整：原来扫描最慢会降到 3 秒一次，组件刷新后要等 3 秒才评估规则，
> 已经逼近 5 秒预算。现在最慢 1.5 秒，并且点击后固定 0.5 秒复查。

---

## 2.1 响应延迟预算（5 秒）

引擎按「**组件出现且可点 → 实际点击 ≤ 5 秒**」设计，具体拆解：

| 环节 | 上限 | 说明 |
|---|---|---|
| 等待下一次扫描 | 1.5 s | 界面刚变化/刚点过时更快（0.5 s） |
| 规则冷却 | 4 s | 只在**同一屏**重试时按 `cooldown × backoff` 放大，且封顶 4 s |
| `delay=`（结算页确认） | 1.5 s | 先确认不是 DEFEAT |
| 点击后等待 `wait=` | 1.5 s | 只是上限，界面一变立即继续 |

每条动作都会在 `actions.log` 里写 `lat=秒数`（从「目标可点」到「实际点击」）；
超过 5 秒会写一条 `latency > 5s` 的 warning，并累加到 `status.json.slowActions`。

**同一屏反复点不生效**时（真正的网络/服务器卡住），退避最多 4 秒一次，连续 4 次后
进入 5 秒重试；仍无响应则 30 秒一次共 4 次，最后停止。这样正常流程不会被拖慢，
网络问题又会自动拉长等待。

---

## 2.2 网络错误弹窗（EmergencyModal）

「网络连接错误 / 返回标题界面」弹窗会盖在任何界面之上（战斗中 / 路线选择 / 商店），
底下的按钮仍然能被扫描到。**必须先处理弹窗，否则规则会点到底层按钮，流程会乱。**

引擎在扫描后、执行任何规则/Lua 之前先检查 `EmergencyModal`：

1. 找到 `.../EmergencyModal/.../Ok Button Variant` 并点击（第 2 次起升级为真实鼠标注入）
2. 第 1~2 次重试间隔 **5 秒**，第 3~4 次 **15 秒**，第 5 次起 **30 秒**
3. 连续 9 次仍在 → `stop_all`，并在配置器显示停止原因
4. 弹窗消失 3 秒以上才重置重试计数

弹窗存在期间不跑 `rules.txt` / Lua，避免误点底层按钮。Lua 里也保留了一个兜底实现
（`net_ok` 规则 + `recover_network_error`），供旧 DLL 使用。


---

## 3. 点击方式（Ui.cs）

`UiScan.Invoke(item)` 依次尝试：

1. 构造 `PointerEventData`，在自身及最多 3 层父节点上派发
   `pointerDown` → `pointerUp` → `pointerClick`
2. 若全部未处理，回退 `Button.onClick.Invoke()`

这样可以覆盖：
- 普通 `Button`
- `EventTrigger` / 自定义 `IPointerClickHandler`
- UniRx `ObservablePointerDownTrigger`（遗物卡片就是这种）

---

## 4. 门控与状态（Runner.cs）

| 文件标记 | 含义 |
|---|---|
| `armed.txt` | 存在 = 用户点了「开始」 |
| `pause.txt` | 存在 = 暂停 |

```
未 armed 或 paused  → 只写心跳 status（不扫描任何东西）
armed 上升沿        → 重置区域校验/商店标记 + 重载并重启 logic.lua
运行中              → 扫描 → 区域校验 → 商店 → 规则
```

`status.json` 字段：

```json
{
  "running": false, "armed": true, "paused": false,
  "screen": "迷宫探索",
  "loop": 1, "loops": 2,
  "ore": 1353,
  "lastAction": "...",
  "itemMeta": { "商品名": "持有数 82" },
  "dailyRemaining": {},
  "dailyRaw": "今日购买次数:20/20",
  "stop": "停止原因", "stopAt": "16:48:43",
  "notice": "提醒内容", "noticeAt": "16:52:03"
}
```

- `stop`：自动化**已停止**（UI 弹模态窗）
- `notice`：只是**提醒**，自动化继续（UI 弹非模态窗）

---

## 5. 屏幕识别（Runner.ScreenName）

按组件路径关键字判定：

| 关键字 | 屏幕名 |
|---|---|
| `Maze/TuneUpStore` | 调装商店 |
| `MazeSearchResult` | 迷宫结算 |
| `MazeRouteSelection` | 路线选择 |
| `MazeRelicSelection` | 选遗物 |
| `MazeHelperSelection` | 外援 |
| `Maze/MazeShop` | 迷宫内商店 |
| `SimulateStageSelection` | 模拟战斗准备 |
| `GameUi/Simulate` | 模拟战斗 |
| `MainQuest` | 主线关卡 |
| `MemoryOrganization` | 编队 |
| `GameUi/Scenario` | 剧情 |
| `Battle Component` + `Result Navigation` | 战斗结算 |
| `Battle Component` | 战斗中 |
| `MazeTop` | 迷宫探索 |
| `QuestPreparation` | 关卡准备 |

屏幕名变化时回调 Lua 的 `on_screen(name)`。

---

## 6. 异常检测

| 检测 | 触发 | 行为 |
|---|---|---|
| `DEFEAT` / `战斗失败` / `敗北` 文本或结算背景图 | 战斗失败 | 迷宫：提醒并继续结算；战斗副本：写 `pause.txt` 并 `notice(...)` |
| 同一规则连点 4 次且**界面签名代数没变** | 游戏请求失败/卡死 | 前 6 次每 5 秒重试，之后每 30 秒一次共 4 次，仍无响应则 `stop_all(...)` 停止 |
| `EmergencyModal` 网络错误弹窗 | 网络断开 / 请求失败 | 先点「确认」，按 5s → 15s → 30s 递增重试（见 2.2） |

> 「界面签名代数」是每次按钮集合变化时 +1 的计数。流程走完一圈回到同一个界面时，
> 签名字符串相同但代数不同，因此**不会**被当成「同一屏连点」而累积退避。
> 这正是之前战斗副本越刷越慢（8→16→32→64 秒）的根因。

---

## 7. 商店数据解析（ShopScreen.cs）

每行的标准结构（`ScrollView Variant <X>/Content/<n>/Container/...`）：

| 节点 | 用途 | 字段 |
|---|---|---|
| `.../Name` | 商品名（**唯一可信来源**） | `ShopRow.Name` |
| `.../Status/StatusText` | `Lv80/100` 或 `持有数 82` | `Level` / `Cap` / `Held` |
| `.../UpgradeButtonContainer/Button Variant Purchase` | 购买按钮 | `ShopRow.Buy` |
| `.../UpgradeButtonContainer/.../Cost/CostText` | 单次花费 | `Cost` |
| `.../Cover/CoverText` | `LvMAX` 角标 | `Maxed` |
| `.../Progress` | 经验进度条（`Image` Filled / `Slider`） | `Progress` |

> 购买按钮上的文字会随倍率变化（购买 / 购买×10 / 最大购买 / 强化 / 最大强化），**绝不可当商品名**。

---

## 8. 构建与部署

```powershell
# 构建（输出到 stage2）
cd bot/AutoFarm
dotnet build -c Release -o ..\stage2

# 部署（等游戏关闭后自动拷贝到 dist）
powershell -File bot/tools/swap_plugin.ps1
```

构建需要设置（沙箱环境）：

```powershell
$env:DOTNET_CLI_HOME="$ws\.dotnet_home"
$env:NUGET_PACKAGES="$ws\.nuget"
$env:TMP="$ws\.tmp"
```
