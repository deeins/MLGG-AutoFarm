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
| `Config.cs` | ~3.5 KB | `config.json` 模型与加载 |
| `LuaHost.cs` | ~15 KB | MoonSharp 宿主、API 注册、协程驱动 |
| `Executor.cs` | ~14 KB | **旧**商店执行器（保留作 Lua 缺失时的回退） |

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
| > 30 ms | 1.5 s |
| > 80 ms | 3 s |
| 按钮数 < 3（加载中） | 至少 1.5 s |

文本扫描另有独立节奏：**约 1.5 秒一次**。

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
| `Battle Component` | 战斗中 |
| `MazeTop` | 迷宫探索 |
| `QuestPreparation` | 关卡准备 |

屏幕名变化时回调 Lua 的 `on_screen(name)`。

---

## 6. 异常检测

| 检测 | 触发 | 行为 |
|---|---|---|
| `DEFEAT` / `战斗失败` / `敗北` 文本 | 战斗失败 | `notice(...)` 提醒，继续结算 |
| 同一规则连点 4 次界面无变化 | 游戏请求失败/卡死 | `stop_all(...)` 停止 |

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
