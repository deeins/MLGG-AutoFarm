# 从 Better-Muv 借鉴什么（2026-12-05）

> 分析对象：[Kotagan/Better-Muv](https://github.com/Kotagan/Better-Muv) v2.0.1（master，本地克隆在 `.tmp/Better-Muv`，可随时删）
> 对比对象：本项目 `tool/`（BepInEx 进程内插件 + `logic.lua` + `rules.txt` + Qt 配置器）
> 结论只针对"逻辑与工程"，不涉及它的界面/美术/安装器。

---

## 0. 一句话结论

**它是"外挂式截图点击器"，我们是"进程内 UI 直读器"。**

- 识别层：我们全面领先。它靠模板匹配 + 数字 OCR + 1080p 坐标表（约 300 个 ROI 配置）；我们直接读 TMP 文本、`Image.fillAmount`、节点路径，没有坐标漂移。
- 决策层：我们领先。它有迷宫**路线评分吗？没有**——`MazeAutomation` 只点右下"ルート選択"按钮，分支交给游戏；遗物选择也只是"优先级数组 + 分数竞争窗口"（`Core/MazeAutomation.cs:2279-2320`），没有阶段/血量/协同修正。我们的 `RELIC_TABLE` + 阶段×血量×难度连乘 + 预算/必要件（`bot/scripts/logic.lua`）比它完整。
- 工程层：它领先。任务串行编排、失败后"回主页"阶梯、配置校验、诊断批次、离线截图重放、CLI 无人值守，这些我们基本没有。

所以：**借它的骨架（编排/恢复/校验/观测），保留我们的脑子（评分/决策）。** 下面按优先级给 8 条。

### 能力对照

| 维度 | Better-Muv | 本项目 | 结论 |
|---|---|---|---|
| 界面识别 | 截图模板匹配 + OCR，阈值经验值 | 直读 Unity UI 文本/路径/fill | 不必学 |
| 迷宫决策 | 固定优先级数组，不选路线 | 路线/遗物/事件/商店四套评分 + 安全阀 | 不必学 |
| 任务编排 | 串行 pipeline + 开关 + 失败重试 1 次 | 规则轮询 + Lua 事件接管 | **学** |
| 失败恢复 | 有界阶梯回主页 + 二次确认 | 超时交回规则；兜底靠杀进程重启 | **重点学** |
| 配置 | Validate + 幂等迁移，但直写无原子 | 解析失败返回 null，规则集体失效 | 学一半（补原子写） |
| 观测 | run/task 目录、错误截图、日志包 | 大日志无轮转、status 失真 | **学** |
| 离线测试 | `--shot` 重放 + 45 个纯函数测试 | mazesim 只覆盖 11 条断言 | **学** |

---

## 1. P0：规则文件不能"静默为 0"

**现场事实（已修）**：`bot/dist/rules.txt` 被截成 1 字节，`status.txt` 显示 `rules=0 actions=0`，引擎照常 armed 却一条规则都不点。根目录 `rules.txt` 是完整的 273 行 / 28 条，但 `bot/tools/sync_scripts.ps1` **只同步 `*.lua`，不同步规则**——规则根本没有单一真源。

**为什么没人发现**：

| 位置 | 行为 |
|---|---|
| `bot/AutoFarm/src/Rules.cs:43` | 文件不存在 → 返回空表 |
| `Rules.cs:46-49` | 只有空行/注释 → 0 条规则，不报错 |
| `Rules.cs:68-96` | 未知字段静默忽略；`wait/cooldown/delay` 用 `TryParse` 失败就保留默认 |
| `bot/AutoFarm/src/Runner.cs:509` | 只打一行 `Rules loaded: 0` |
| `Runner.cs:284-285` | `Count == 0` 直接 return，不写状态、不暂停 |

**它做对的地方**：配置加载即校验，非法就抛异常、不进主循环（`Core/AutomationConfig.cs:625-727`、`Core/ConfigStore.cs:45-55`）。我们照这个思路，但对象换成 `rules.txt`。

**移植方案**（C# 骨架，配合已经在用的 lint 脚本）：

```csharp
public sealed class RuleLoadResult
{
    public readonly List<Rule> Rules = new List<Rule>();
    public readonly List<string> Errors = new List<string>();
    public bool Ok => Errors.Count == 0 && Rules.Count > 0;
}

// RuleFile.LoadChecked：空表/缺 id/id 重复/click 无目标/dungeon 非白名单/数字非法 → Errors
// ReloadRules 里：
var res = RuleFile.LoadChecked(path);
if (!res.Ok)
{
    _rules = res.Rules;                 // 保留能用的部分，但绝不静默
    WriteStatus("rules_invalid", string.Join("; ", res.Errors));
    Hint("规则文件异常，已暂停自动操作：" + res.Errors[0]);
    StopAll("rules.txt 校验失败（" + res.Errors.Count + " 处）");   // 或写 pause.txt
    return;
}
```

**已落地**：

- `bot/tools/sync_rules.ps1`（新增）：UTF-8 读取 → 校验 28 条（id 唯一、click 必有目标、dungeon ∈ {maze,battle}、数字非负、has/not 冲突、未知字段告警）→ 时间戳备份（保留 10 份）→ 临时文件原子替换 → 哈希比对。
  - 它也顺手验证了 Windows PowerShell 5.1 的坑：**BOM-less UTF-8 规则文件被按 GBK 解码时，中文行尾的 LF 会被吞掉**，`not=` 被并进上一条 `has=`（我第一版脚本就误报了 2 条"永远不会触发"）。脚本里已显式 `-Encoding UTF8`。所有读写规则文件的脚本都必须这样写。
- `bot/tools/capture_screen.ps1`（加固）：原来"固定备份名 + 无条件覆盖回写 + 只看长度 >100"，会把捕获期间的新编辑冲掉、也可能把旧备份当恢复源。现在：捕获前记录 SHA256 + 时间戳备份；恢复前比对当前文件是否仍是"捕获占位"或已回到原哈希，**用户改过就不覆盖**，并打印时间戳备份路径。
- `bot/dist/rules.txt`（已恢复）：1 字节 → 6087 字节 / 28 条，哈希与根目录一致；原空文件留档 `bot/dist/rules.txt.empty-20261205-1341.bak`。

**成本/收益**：小 / 高。这条直接消灭"跑了一小时发现没动"这一类事故。

---

## 2. P0：`ensure_home()` —— 把"重启游戏 4~6 分钟"降级为最后手段

**我们的现状**：Lua 每个 handler 设 `block_rules(true)`，超时后 `release()` 把控制权交回 `rules.txt`（`bot/scripts/logic.lua:1561-1568`、各 handler 的 8/12/40 秒超时）。规则若不可用（见上一条）就是死锁；兜底只有 `bot/tools/watchdog.ps1` 的"loop 4 分钟不增长 → 杀进程重启"，而 `_loops` 只在规则 `result_next` 触发时 +1（`bot/AutoFarm/src/Runner.cs:453`）——规则不跑，轮数不动，看门狗就会**每 4 分钟重启一次游戏**。

**它的做法**：`TaskFailureHandler.RecoverToHomeAsync` 是一条有界阶梯，每步之后都重新确认"是否已在主页"，确认即返回（`Core/TaskFailureHandler.cs:44-159`）：

```
已在主页 → 过标题页 → 结算页点「ホームへ」/连点「次へ」 → 清弹窗(≤2轮) → Esc(≤3轮) → 右上主页钮 → 4s 兜底轮询
```

判"主页"用**双证据**：底栏「クエスト」可见 **且** 右上「ホームへ」不可见（`Core/TaskFailureHandler.cs:161-174`、`Core/HomePresence.cs:33-44`）。注释写得很准：子页也可能有底栏，只看正证据会误判。

**移植方案**：在 C# 引擎加一个原语，Lua 和规则都能调。

```csharp
// 返回 true 表示已确认回到主页
internal bool EnsureHome(float maxSeconds = 12f)
{
    float t0 = Time.realtimeSinceStartup;
    if (IsHome()) return true;

    for (int i = 0; i < 3 && Time.realtimeSinceStartup - t0 < maxSeconds; i++)
    {
        if (ClickIfPresent("Result Navigation", "ホームへ")) { Wait(0.6f); if (IsHome()) return true; }
        if (DismissPopups() > 0)             { if (IsHome()) return true; }
        SendEscape(); Wait(0.35f);
        if (IsHome()) return true;
    }
    ClickIfPresent("HeaderUi", "ホーム");     // 右上主页钮，路径以实测为准
    return PollUntil(IsHome, 4f);
}

internal bool IsHome()
    => HasPath("HeaderUi/LeftTop/Quest")          // 正证据：底栏任务入口
    && !HasPath("HeaderUi/RightTop/Home");        // 反证据：右上「ホームへ」不存在
```

Lua 侧暴露 `ensure_home()`，并在 `run()` 的 catch 分支、规则 stall 达到阈值、看门狗介入前调用；规则新增 `action=recover`（替代 `action=pause` 用于"网络错误/空洞界面"）。

**成本/收益**：中 / 高。典型故障从"4~6 分钟杀进程 + 重进 + 补 armed"变成"10 秒内回主页继续"。

---

## 3. P0：进度心跳要独立于"规则点下去"

**我们的现状**：`_stallCount` 只在某条规则连续 4 次点同一界面无变化时才 +1（`Runner.cs:462-487`）；`RulesBlocked` 为 true 时 `RunRules` 直接 return（`Runner.cs:285`），Lua 接管期间 stall 永远不增长。于是"Lua 卡住"这种情况，引擎自己永远发现不了。

**它的做法**：两条独立时钟，阈值 20 秒（`Core/MazeAutomation.cs:1211-1212, 1373-1385`）：

- `missClock`：连续多久**认不出任何界面**；
- `noProgressClock`：认出了界面但**没有推进**（同一界面停留）。

**移植方案**：

```csharp
float _lastProgressAt;
string _lastScreen = "";
int _lastLoopSeen;

void MarkProgress(string why) { _lastProgressAt = Time.unscaledTime; _lastWhy = why; }

// 刷新点：规则成功点击(Runner.cs Fire)、ScreenName 变化、_loops++、Lua click 成功
// Tick 末尾：
float idle = Time.unscaledTime - _lastProgressAt;
if (idle > 90f)               // 最后手段：交回进程级看门狗
    StopAll($"{idle:F0} 秒无任何进展（最后进度：{_lastWhy}）");
else if (idle > 20f && !_recovering)
{
    _recovering = true;
    Hint("20 秒无进展，尝试回主页");
    if (!EnsureHome()) StopAll("回主页失败");
    MarkProgress("ensure_home");
    _recovering = false;
}
```

**成本/收益**：小 / 高。这是让看门狗从"第一手段"退回"最后手段"的前提；同时给 `status.json` 加 `idle` 字段后，人为判断也有了依据。

---

## 4. P1：Lua 任务化 + `block_rules` 租约

**我们的现状**：`block_rules(true)` 在 5 处被调用（`logic.lua:1585/1665/1786/2005/2168`），释放完全依赖"界面已离开"时调 `release()`（`logic.lua:1561-1568`）；异常路径靠 `run()` 外层的 `pcall` 兜底释放（`logic.lua:2474-2484`）。**没有超时租约**——Lua 协程一旦卡住（嵌套 `area()` 曾在实测中卡死，见 `logic.lua:2448` 注释），规则就永久停摆。

**它的做法**：任务只返回 `TaskRunResult(bool Ok, string? Detail)`（`Core/TaskRunResult.cs:4-8`），编排器失败后"截图 → 回主页 → 整任务重跑 1 次 → 仍失败则停链"（`MainWindow.xaml.cs:1691-1729`）。语义简单，但**没有任务级断点**，重跑可能重复消耗次数——这点我们别学。

**移植方案**：先加租约（改动最小、收益最大），再谈任务表。

```csharp
// Runner
float _rulesBlockedUntil = -1f;
public bool RulesBlocked { get; set; }

// Tick 开头
if (RulesBlocked && Time.unscaledTime > _rulesBlockedUntil)
{
    RulesBlocked = false;
    Trace("block_rules 租约到期，强制释放");
}
// LuaHost
s.Globals["block_rules"] = (Action<bool, float>)((v, sec) => {
    _r.RulesBlocked = v;
    _r.RulesBlockedUntil = v ? Time.unscaledTime + Mathf.Clamp(sec, 1f, 60f) : -1f;
});
```

Lua 侧再收敛成任务表（识别、动作、超时、重试一处声明，避免 5 个 handler 各写一套超时）：

```lua
local TASKS = {
  { id="relic", match=function() return screen()=="选遗物" end, act=handle_relic, timeout=8 },
  { id="route", match=function() return screen()=="路线选择" end, act=handle_route, timeout=12 },
  { id="event", match=is_event_screen, act=handle_event, timeout=12 },
  { id="shop",  match=function() return screen()=="迷宫内商店" end, act=handle_maze_shop, timeout=40 },
}
function run()
  while true do
    for _, t in ipairs(TASKS) do
      if t.match() then
        block_rules(true, t.timeout + 5)          -- 引擎侧租约兜底
        local ok, err = pcall(t.act)
        if handling then release(screen()) end
        if not ok then logf("task %s 失败: %s", t.id, tostring(err)) end
        break
      end
    end
    wait(0.35)
  end
end
```

**成本/收益**：中 / 高。消除"Lua 一卡，整条链停"的耦合；顺带把超时参数集中成一张表。

---

## 5. P1：状态判定用"正证据 + 反证据"

**我们的现状**：`ScreenName` 按 `s.Items` 顺序返回**第一个**路径命中的界面（`Runner.cs:641-662`），而 `Items` 来自 `Resources.FindObjectsOfTypeAll`（Unity 不保证顺序）。叠层界面（结算层还在、剧情同屏）会随机归类，所以才在 `rules.txt` 里堆 `not=GameUi/Scenario`、`not=Result Navigation` 这类补丁（如 `rules.txt:213-226`）；事件"结果页 vs 选项页"的顺序坑也是同一个根因（`bot/docs/60-MAZE-DECISION.md:134-150`）。

**它的做法**：每个状态判定都成对出现正/反证据（`Core/HomePresence.cs:33-44`、`Core/MazeAutomation.cs:155-179` 用"能读出层数"当反证）。

**移植方案**（渐进，不动大结构）：

1. 在 C# 里加一张 `ScreenDefs` 表：`{ name, has[], absent[] }`，`ScreenName` 改为"收集全部命中 → 按 `absent` 过滤 → 取最高优先级"，优先级写进表而不是依赖扫描顺序。
2. `rules.txt` 增加可选字段 `screen=<name>`（等价于一组 has + absent），高频歧义屏先用：`结算`、`剧情`、`事件结果`。
3. 保留 `has/not` 兼容，迁移期两者并存。

**成本/收益**：中 / 中高。减少"偶发点错下一步"和规则顺序回归。

---

## 6. P1：配置 last-good + 原子写 + 版本迁移

**我们的现状**：`CfgLoader.Load` 解析异常返回 `null`（`bot/AutoFarm/src/Config.cs:100-113`）→ `ActiveDungeonId()` 返回 `""`（`Runner.cs:602-606`）→ `RunRules` 里 `!r.Dungeons.Contains("")` 让**所有带 `dungeon=` 的规则被跳过**（`Runner.cs:299`），商店分支也进不去。配置里的 `version: 2` 没有任何代码读。

**它的做法**：`Validate()` 覆盖阈值/ROI/热键/数量（`Core/AutomationConfig.cs:625-727`），迁移用幂等"精确等于旧默认值才改"（`Core/ConfigStore.cs:45-55`，并用**非短路 `|`** 串联，保证一次跑完所有迁移）。它做错的地方：`File.WriteAllText` 直写、无 `.tmp`/`.bak`、损坏即抛（`AutomationConfig.cs:614-623`）——我们不要学这半截。

**移植方案**：

```csharp
// CfgLoader：失败不返回 null，返回上一份 good 配置 + 错误
static CfgRoot _lastGood;
public static CfgRoot Load(string path, out string error) {
    try { var c = JsonSerializer.Deserialize<CfgRoot>(File.ReadAllText(path), Opt);
          _lastGood = c; error = null; return c; }
    catch (Exception e) {
        error = e.Message;
        if (_lastGood != null) { AutoFarmPlugin.Log2?.LogWarning("配置回退到上一份可用值: " + e.Message); return _lastGood; }
        throw;                      // 首次就没有可用配置：停下，不要带着空副本空转
    }
}
```

- Qt 侧写配置：`QSaveFile`（或 tmp + rename），并保留 `.bak`；插件侧同样。
- 加 `schemaVersion` 与 `Migrate(cfg, from)`；把 `MAZE` 常量表（`logic.lua:823-874`）搬进 `config.json`，让"权重/阈值"可调、可回归。

**成本/收益**：小 / 中高。直接消除"改配置手滑 → 全部规则失效"。

---

## 7. P2：用已有的 `capture_*.txt` 做离线回放（给 `rules.txt` 写单测）

**我们的现状**：`bot/dist` 里已经有 **1174 个 `capture_*.txt`、15.8MB**，是完整的界面结构快照（按钮/文本/路径）。但离线回归只有 `research/mazesim` 的 11 条断言，覆盖路线/遗物/事件，`rules.txt` **完全没有测试**——而它恰恰是靠"文件顺序 = 优先级""id 名字带语义"（`Runner.cs:453` 的 `if (r.Id == "result_next") _loops++`）这类隐式约定运行的。

**它的做法**：`--shot` 模式完全不碰游戏，把一张历史截图垫成生产视口后走**同一套** probe 函数（`tools/BmCli/CliContext.cs:98-147`、`Commands.cs:469-498`）。一份 PNG 就能复现线上判定。

**移植方案**：写 `research/replay/replay.py`（不需要 Unity）：

1. 解析 `capture_<screen>_<n>.txt` → 构造 `items[{path,label,interactable}]`；
2. 用与 C# `ScreenName` 相同的判定表（从 `ScreenDefs` 导出一份 JSON，避免双写）算出 screen；
3. 用与 `Rules.cs` 相同的解析器跑规则匹配，断言"该界面命中的第一条规则 = 期望 id、点击目标 = 期望 label"；
4. 再加一组"决策"断言：给定 `text_items()` 里的 HP/深度/遗物文本，`choose_route` 应选哪个。

这样：规则顺序调整、加 `not=` 补丁、改评分权重，都能在**不开游戏**的情况下回归。mazesim 已有 stub 骨架，直接扩场景即可。

**成本/收益**：中 / 高（对规则这种"改一个字段就可能挡住后面十条"的文件，收益尤其大）。

---

## 8. P2：诊断批次与可观测性

**我们的现状**：`maze.log` 4200+ 行 / 0.59MB、"交回 rules.txt"出现 1000+ 次（正常交接与异常退化混在一起）；`actions.log` 1.53MB；`capture_*` 1174 个且永久保留；`status.json` 的 `running` 只反映旧 C# Executor（`Runner.cs:1680`），Lua 跑得再欢也是 false。

**它的做法**：每次运行建 `run-<ts>-<guid>/task-<key>/` 目录，失败写 `error-stop-*.png`，启动清 3 天前，导出日志包先写 `.tmp` 再 `File.Move`（`Core/DiagnosticTaskSession.cs:14-50`、`Services/AutoStopCapture.cs:15-52`、`Services/LogBundleExporter.cs:12-71`）。

**移植方案**（最小集）：

- `status.json` 增 `current_task`、`decision`、`retries`、`idle`（配合第 3 条心跳）、`rules_errors`；
- `maze.log` 每行加 `run=<id>`，区分"正常交接/超时/异常"三类（现在是同一句"交回 rules.txt"）；
- `capture()` 默认只在异常与决策点触发（`MAZE.capture` 现为 true，见 `logic.lua:825`），或按 run 目录 + 上限 200 张；
- 加 `tools/export_logs.ps1`：日志 + 最近截图 + `config.json` + `status.json` 打 zip（先 tmp 再 rename）。

**成本/收益**：小 / 中。排障从"翻三份大日志"变成"看一个目录"。

---

## 9. 明确不要照搬的 5 件事

1. **模板匹配 / ROI / OCR 全套**：我们直读文本，精度更高，且没有分辨率漂移问题。它的 300 个坐标属性是它的成本，不是它的优势。
2. **阈值经验值**（0.58/0.78/0.86）：与它的模板图绑定，换游戏版本就漂。
3. **NMS + 分数竞争窗口**（`MazeAutomation.cs:2292-2309`）：那是为了压制图像假阳性；我们读的是遗物名字文本，不存在这类误检。
4. **配置直写 `File.WriteAllText`**：它自己已经出现配置漂移（仓库 `config.json` 与代码默认值不一致，靠迁移函数硬修）。
5. **"事件恒选下"**（`MazeAutomation.cs:1597`）：无注释、无依据；我们的事件关键词评分 + 残血休息加权更合理（`bot/docs/60-MAZE-DECISION.md:152-155`）。

---

## 10. 商店购买：可补的 3 条硬规则（改动小）

我们已有 ×1/×10/MAX 与"连续 2 次矿不减少就停"（`logic.lua:345/392`），比它的"倍率 3 态循环"更贴合直读文本。可补的是它踩过的坑对应的规则：

1. **倍率未确认，绝不点购买**：切倍率后必须读回按钮文字/状态确认到位（它 `SettlementShopRunner.cs:681-685, 880-923` 明确"未确认倍率就绝不点购买"）。我们读文本更容易做到。
2. **MAX 只点一次**：不要写 `MAX→×10→×1` 逐档扫（它 `:677-740` 的修正）。
3. **买后三层校验 + 不信本地完成标记**：等级/次数/余额任一未复核，就不写"今日完成"。它明确记录了事故："次数 OCR 把 N/N 误当成买完，导致整天清零跳过"（`SettlementShopRunner.cs:344-355`）。我们的"目标完成"模式已经用"连续 3 轮等级和不变"兜底（`60-MAZE-DECISION.md:187-192`），再加一个 `verified` 位即可。

---

## 11. 落地顺序（建议两周）

| 顺序 | 事项 | 改动文件 | 验收指标 |
|---|---|---|---|
| 1（已完成） | 规则恢复 + 同步校验脚本 + 捕获脚本加固 | `bot/tools/sync_rules.ps1`、`capture_screen.ps1`、`bot/dist/rules.txt` | `status.txt` 的 `rules` 恒等于源文件条数；空/坏规则必定暂停并报错 |
| 2（1~2 天） | 心跳 + `ensure_home()` | `Runner.cs`、`LuaHost.cs`、`logic.lua` | 人为制造"未知界面"：≤20s 回主页继续；不再触发看门狗重启 |
| 3（2~3 天） | 规则加载校验 + `block_rules` 租约 | `Rules.cs`、`Runner.cs`、`LuaHost.cs` | 故意写坏一条规则 → 启动即暂停并指出行号；Lua 抛错后规则 30s 内恢复 |
| 4（2~3 天） | 配置 last-good + 原子写 + `schemaVersion` | `Config.cs`、`QtConfigurator/src/Config.cpp` | 写入过程中杀进程，配置仍可解析；坏配置回退 last-good 并报警 |
| 5（3~5 天） | 离线回放（规则 + 决策） | 新增 `research/replay/` | 至少 30 个 capture 场景通过；改规则顺序能被测试发现 |
| 6（按需） | `ScreenDefs` 双证据、诊断目录、任务队列/一条龙 | `Runner.cs`、`rules.txt`、`bot/tools/` | `not=` 补丁数量下降；单次排障只需一个目录 |

> 说明：第 4 条里 Qt 配置器的原子写要单独验证（`QSaveFile` 在 Windows 上的替换语义），插件侧可以先做 last-good，两侧不必同批上线。

---

## 12. 本次改动清单

| 文件 | 改动 |
|---|---|
| `bot/dist/rules.txt` | 从 1 字节恢复为 6087 字节 / 28 条（与根 `rules.txt` 哈希一致）；空文件留档 `rules.txt.empty-20261205-1341.bak` |
| `bot/tools/sync_rules.ps1` | 新增：UTF-8 读取、28 项语义校验、时间戳备份（保留 10 份）、原子替换、哈希校验、`-CheckOnly` |
| `bot/tools/capture_screen.ps1` | 加固：捕获前哈希 + 时间戳备份；恢复前比对当前文件，用户改过则不覆盖；修正"只看长度 >100"的假成功判定 |

**风险与回滚**：两个脚本都不改游戏/插件行为，只影响规则文件部署；`capture_screen.ps1` 的恢复逻辑变严后，若捕获期间有人改规则，会保留新版本并提示备份路径（不再静默覆盖）。回滚只需还原脚本文件，`rules.txt` 有 `*.bak-*` 可查。

---

## 13. 证据索引（便于复核）

**本项目**

- `bot/AutoFarm/src/Rules.cs:43, 46-49, 68-96, 81-84` — 无校验的加载
- `bot/AutoFarm/src/Runner.cs:284-285`（空规则 return）、`453`（`result_next` 记轮次）、`462-487`（stall 仅在规则点击时累计）、`499-511`（`Rules loaded: 0`）、`602-606`（配置为 null 时的空副本）、`641-662`（首个命中定界面）
- `bot/AutoFarm/src/Config.cs:100-113` — 解析失败返回 null
- `bot/scripts/logic.lua:823-874`（MAZE 常量）、`1561-1568`（release）、`1585/1665/1786/2005/2168`（block_rules(true)）、`2400-2488`（run 与 pcall 兜底）
- `rules.txt`（273 行 / 28 条，`not=` 补丁见 95-113、183-226）

**Better-Muv**（路径相对 `.tmp/Better-Muv`）

- `Core/TaskFailureHandler.cs:44-159, 161-174` — 回主页阶梯 + 双证据
- `Core/TaskRunResult.cs:4-8`、`MainWindow.xaml.cs:1683-1729` — 三态结果与单次重试
- `Core/MazeAutomation.cs:1211-1212, 1373-1385`（双时钟）、`2279-2320`（遗物选择）、`1597`（事件恒选下）
- `Core/AutomationConfig.cs:625-727`、`Core/ConfigStore.cs:45-55, 614-623` — 校验/迁移与直写
- `Core/SettlementShopRunner.cs:344-355, 677-740, 880-923` — 购买校验与倍率确认
- `tools/BmCli/CliContext.cs:98-147`、`Core/DiagnosticTaskSession.cs:14-50`、`Services/LogBundleExporter.cs:12-71` — 离线重放与诊断包
