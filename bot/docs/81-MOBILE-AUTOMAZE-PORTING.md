# 从手机端 auto-maze 借鉴什么（2026-12-05）

> 分析对象：[Gozuin/shonv-tingyuan-auto-maze](https://github.com/Gozuin/shonv-tingyuan-auto-maze)（Kotlin 原生 Android，MediaProjection 截图 + AccessibilityService 点击，本地克隆 `.tmp/shonv-tingyuan-auto-maze`）
> 对比对象：本项目 `tool/`（BepInEx 进程内插件 + `logic.lua` + `rules.txt`）
> 关联：上一份 [80-BETTER-MUV-PORTING.md](80-BETTER-MUV-PORTING.md) 讲的是"桌面端竞品"；这份讲"手机端同类"。

---

## 0. 一句话结论

**它的识别栈对我们毫无用处（截图 + OpenCV 模板 + OCR），但它的"编排表达方式"有两处比我们干净：点击意图的单写者模型、以及"观察 → 纯函数 → 单个动作"的决策形态。**

同时要看清一个事实：**它有一半的"漂亮架构"是死代码**。`AutomationPhase/TransitionPlanner`、`ClickGuard`、`LevelColumnMapper` 都写了实现和单测，但生产代码**零引用**（`AutomationPhase.kt:33-51`、`ClickGuard.kt:3-24`、`LevelColumnMapper.kt:3-10` 仅被各自 test 引用）。真正跑的是 `MainLoop` 里手写的 `guardedClick` 和几个布尔字段。

所以这份报告分两部分：**可借的表达方式**，和**不要重复的坑**。

---

## 1. 它怎么跑（结构）

```
MediaProjection ──▶ CaptureController（独立 HandlerThread，20fps，只留最新帧）
                          │
                          ▼
                     FrameStore（加锁复制）
                          │
        ┌─────────────────┴──────────────────┐
        ▼                                    ▼
  MainLoop（350~500ms 一轮）          SkipWatcher（80ms 一轮）
  全屏半分辨率扫描，if-else 短路链      只裁右上区域，2 个模板，3 档缩放
        │                                    │
        └──────────► ActionExecutor ◄────────┘
                  （无状态，直接调无障碍点击）
```

要点：

- **一轮只做一个动作**：`step()` 是一条短路 if-else，命中即 `return`（`MainLoop.kt:93-243`）。"优先级"就是代码顺序，不重排。
- **快慢双通道**：主循环 350~500ms + 全屏半分辨率；SkipWatcher 80ms + 小区域 + 2 个模板（`SkipWatcher.kt:24-46`）。高频不是靠调度优先级，而是靠"便宜"。
- **两个控制器的交接靠原子信号**：`BattleSignal` 两个 `AtomicBoolean`（`armed / skipClicked`），SKIP 点完后主循环优先找 `real_next`（`BattleSignal.kt:5-29`、`MainLoop.kt:93-105`）。
- **写操作没有串行化**：两条协程各自 `launch`，各自维护 `lastActionKey` 去重（1.2s），**跨控制器不生效**（`MainLoop.kt:251-259`、`MainlineLoop.kt:291-297`）。

---

## 2. 最值得借的 5 条

### P0-A 单写者点击仲裁器（用它换掉我们现在的"两套控制器 + 互相 block"）

**我们的病**：Lua 的 `click()` 直接调 `UiScan.Invoke`，完全绕过规则的 `_waiting/_gate/cooldown`（`bot/AutoFarm/src/LuaHost.cs:213`）；两边靠 `block_rules(true)` 互斥，而 `logic.lua:2167-2168` 的注释直接承认"不先 block 就会被 `leave_helper` 抢"。谁先抢到取决于 `Runner.Tick` 里的调用顺序（`Runner.cs:239` 先 Lua，`248` 后规则）。

**它的表达**：所有动作都是"意图"，由唯一执行者消费。它的实现不完整（没有队列/也没有全局锁），但形态是对的。

**移植方案**（约 120 行，收益最大）：

```csharp
sealed class ClickIntent
{
    public string Target;      // 规则 id 或 Lua 的 "relic:card0"
    public string Owner;       // "rule:battle_next" / "lua:handle_route"
    public int Epoch;          // 提交时的界面世代
    public float MinGap = 1.2f;
}

sealed class ClickArbiter
{
    readonly Dictionary<string, float> _lastAt = new();   // 全局去重，跨控制器
    int _epoch;                                            // 界面变化时 ++
    ClickIntent _pending;

    public bool Submit(ClickIntent it)
    {
        if (it.Epoch != _epoch) return false;              // 界面已变，意图作废
        if (_pending != null) return false;                // 一轮最多一个动作
        if (_lastAt.TryGetValue(it.Target, out var t) && Time.unscaledTime - t < it.MinGap)
            return false;                                  // 同目标节流
        _pending = it;
        return true;
    }

    public void OnScreenChanged() { _epoch++; _pending = null; }

    public bool Pump()                                     // Tick 末尾调一次
    {
        if (_pending == null) return false;
        var it = _pending; _pending = null;
        if (it.Epoch != _epoch) return false;
        _lastAt[it.Target] = Time.unscaledTime;
        return Click(it.Target);                           // 必须返回成败，别静默
    }
}
```

配套改动：

- `LuaHost` 的 `click/click_at/click_label` 改为 `bool` 返回（现在是 `Action<string>`，找不到目标静默不点，Lua 只能靠轮询反推）；
- `block_rules` 保留，但语义从"抢占"变成"声明接下来 N 秒由 Lua 提交意图"，配合上一份报告的租约；
- `Runner.Tick` 里 Lua 与规则都只**提交**，执行统一在 `Pump()`。这样"一轮一动作"从约定变成机制。

### P0-B 期望态 + TTL：点完应该看到什么

**我们的病**：规则点完只靠"界面签名变化"或固定 `wait` 判断，不校验"该出现的界面是否真的出现"。所以"点了没反应"和"点了进了别的界面"混为一谈，最终都落到 `_stallCount`。

**它的表达**：点 next 之后置 `expectedCardAfterNext = true`，下一轮优先找"选卡"；选中卡后置 `expectedRouteAfterCard = true`（`MainLoop.kt:40-42, 117-138, 204`）。问题它也踩了：**期望位不清除、没有 TTL**，找不到就掉到链尾继续扫，可能一直卡着。

**移植方案**（取它的形态，补上 TTL）：

```ini
[rule]
id=battle_result_next
has=Result Navigation/Next Button
click=Result Navigation/Next Button
expect=Relics/Container/RelicCard     # 点完 10s 内应出现选卡
expect_timeout=10
on_expect_timeout=recover             # 交 ensure_home，而不是干等
```

引擎侧：`Fire` 成功后写 `_expect = {token, deadline}`；Tick 每轮检查；命中 → 清空并 `MarkProgress`；超时 → 记一次失败、`EnsureHome()`、清空。这样"期望落空"从 60 秒的 stall 变成一个 10 秒内可诊断、可恢复的事件。

### P0-C 锚点门控：动作前先断言"我在哪一层"

**我们的病**：`ScreenName` 返回扫描顺序里**第一个**命中的界面（`Runner.cs:641-662`），叠层时随机；于是 `rules.txt` 里堆 `not=GameUi/Scenario`、`not=Result Navigation` 补丁（`rules.txt:213-226`），事件"结果页 vs 选项页"也是同一根因（`bot/docs/60-MAZE-DECISION.md:134-150`）。

**它的表达**（只做了一处，但方向对）：`pickCard` 先要求 `ui/relic_title` 命中，锚点不在就返回 `null`、不选卡（`MainLoop.kt:287-288`）。主流程其它分支并没有普遍做这件事——所以这条是把它的局部做法推广成规则，而不是照搬现成实现。

**移植方案**：给每个屏幕定一个**唯一锚点节点**（不是"包含某字样"），在 `ScreenDefs` 表里声明；`screen()` 改为"锚点命中才算该屏"，并把叠层处理从 `not=` 补丁变成"锚点优先级"。约 40 行，直接消掉一半补丁。

### P1-D 快慢双通道（要谨慎，先测成本）

它用 80ms + 小区域 + 2 模板换来了"战斗 Skip 几乎无延迟"（`SkipWatcher.kt:24-46`）。

我们这边瓶颈不是模板数，而是**扫描本身贵**（场景切换时对象数 19 万，`docs/00-INDEX.md:107`），所以不能照抄频率。可行版本是**分层扫描**：

- 快通道：每 100~150ms 只扫 Button/Toggle（不扫 TMP 文本），只看 `Skip Button` / `Result Navigation/Next Button` 两个路径；命中就 `Submit`；
- 慢通道：现有自适应扫描（0.5/1.5/3s）+ 文本，负责决策。

前提是先测"buttons-only 扫描"的实际耗时（`Ui.cs:105-192` 目前是三类一起扫）。如果 buttons-only 不比全量便宜，这条就不做。

### P1-E 观察 → 纯函数 → 单个动作（`MainlineFlow` 形态）

它把主线流程写成：一次性算出 11 个布尔（`MainlineObservation`），交给 `decide()` 按固定优先级返回**一个**动作（`MainlineFlow.kt:9-46`），再用 3 个单测锁死优先级关系，例如"闪购弹窗必须优先于底层 next""剧情选项必须优先于快进"（`MainlineFlowTest.kt:10-38`）。

这正是我们 `rules.txt` 战斗段在做的事（`rules.txt:15-228`），但我们的优先级是**文件顺序**，且没有任何测试。两种收敛方式：

1. **保守**：给规则加 `priority=`（数字小的先），文件顺序只作同优先级内的次序；再用 capture 回放生成"该界面应命中哪条规则"的断言（见报告 80 第 7 节）。
2. **激进**：战斗段整体搬进 Lua 的 `decide(obs)`，`rules.txt` 只留迷宫流程；`decide` 直接用 `mazesim` 的 stub 跑单测。

建议先做 1，因为改动小、可回滚。

### P1-F 选择器：同档随机 + 全空不点

- `CardPicker`：取最小优先级，**同档随机**（`CardPicker.kt:14-19`）；空输入返回 `null`，**不点**、等下一帧（`CardPickerTest.kt:22-24`）。
- `LevelPicker`：先过滤 `available`，再优先中列 `column==1`，再类型优先级，并列随机（`LevelPicker.kt:5-32`）。

我们的遗物评分更细（阶段×血量×难度连乘），不需要换；可借两点：

1. **同分随机**：现在同分取第一个，长期看会总是点同一张；
2. **识别失败时不点、等一帧**：我们是 `relic_fallback=3` 硬点第三张。它的取舍是"宁可空转一轮"，我们的取舍是"必须推进"。建议保留 fallback，但加"连续 N 次走 fallback 就记日志/降级"，别让它静默变成常态。

---

## 3. 不要重复它的坑（这部分比"可借"更值钱）

| 坑 | 证据 | 我们的对应风险 |
|---|---|---|
| **纯函数 + 单测写了却不接线** | `ClickGuard`、`TransitionPlanner`、`LevelColumnMapper` 仅 test 引用（全仓 grep） | 我们已经有 `mazesim` 和 `luacheck`，别再写"只有测试在用的规则/表"；先接线，再补测 |
| **多控制器无全局写锁** | 两条协程各自 1.2s 去重，跨控制器不生效（`MainLoop.kt:251-259`、`MainlineLoop.kt:291-297`） | 正是我们 `logic.lua` 与 `rules.txt` 抢点击的现状；用 P0-A 修 |
| **无帧时效** | `FrameStore` 只存位图不存时间戳（`FrameStore.kt:8, 25-29`）；截图停了仍拿旧帧决策 | 我们的文本快照 1.5s 才刷新；需要"快照年龄"参与判定，过期就当作未知 |
| **多步操作不检查 pause** | `EnhancementAssistant` 多步点击只在入口看一次暂停（`AutomationService.kt:40`） | 我们的 Lua handler 中途 `wait()` 也不看 `pause.txt`，暂停可能要等 40 秒才生效 |
| **阈值只比 max，不比较 margin** | `TemplateMatcher.kt:89` | 我们读文本不涉及；但"关键词命中"同理：`脉冲` 会命中 `脉冲风暴` |
| **坐标偏移公式写错** | `SkipWatcher.kt:50` 的 crop→全屏换算算术上越界 | 我们的 `click_at` 对离屏对象会返回离谱坐标（`ui_dump.txt` 里 `pos=-6065,1912`） |

关于"关键词子串"：它的 OCR 兜底是纯 `contains`（`OcrService.kt:22-42`），长名字互相污染。我们的 `RELIC_RULES` 也是关键词分类（`bot/docs/60-MAZE-DECISION.md:55-66`），建议改成**最长匹配优先 + 全名精确优先**，避免"回复"命中"回复量降低"这类反向词。

---

## 4. 视觉层：整体不适用，只有一条降级思路值得看一眼

它做的：`TM_CCOEFF_NORMED` 灰度模板匹配（0.5 降采样，阈值 0.72~0.90）、ML Kit OCR、MobileNetV3 的 576 维 embedding + cosine Top-1（阈值 0.995，30 类卡图，**零训练**，直接 ImageNet 预训练权重导出，`tools/export_card_embedder.py:32-59`）。

结论：**在没有截图的环境里，这套东西没有输入，不成立**。我们读得到 TMP 文本、节点路径、`Image.sprite`，精度和成本都优于它。

唯一可借的是它的**兜底分层**思路——遗物卡识别失败时依次退：图标 embedding → 颜色+缩略图 → 标题 OCR → 整卡模板 → 不点（`MainLoop.kt:287-321`）。映射到我们：

```
遗物名（TMP 文本）
  → 名字读空时：Image.sprite.name（如果 sprite 名可读，直接查表，O(1)，最划算）
  → 再空：Image.color / Outline.effectColor + 宽高比 + 位置序（三个特征最近邻，~60 行，零依赖）
  → 再空：走现有 fallback index，并记一次日志
```

**不要**引 TFLite/OpenCV：`sprite.name` 能读时准确率 100%，读不到时用颜色/位置也够用；模型训练/版本对齐的成本远高于收益。

---

## 5. 其他两个小点

- **区服/版本变体表**：它有 3 个已知包名 + 标签启发式（`GamePackageResolver.kt:8-28`）。对应我们的问题是"日服/国际服/国服 UI 路径不同"（现在用 `title_start_legacy` 这类补丁规则扛）。可以做一个 `variants.json`：启动时探测 2~3 个标记节点判定变体，选一套路径别名表，规则里写逻辑名而不是硬路径。
- **目标目录 + 关键词**：它的强化目标是一张固定 catalog（id/label/group/sub/keywords，`AppSettings.kt:12-70`），UI 只能从表里选，自动化按 keywords 匹配。我们的商店目标写在配置里，已经出现"敏捷型装备：喷气发动机"这种游戏里不存在的条目（docs/50-SHOP 里也承认）。加一个 catalog 校验就能在保存时拦住。

---

## 6. 与上一份报告的关系，以及落地顺序

- 报告 80 的 `block_rules` 租约是**止血**（Lua 卡住时规则能恢复）；
- 这份的 **单写者仲裁器是根治**（从机制上不允许两个控制器同时写）。

建议顺序：

| 顺序 | 事项 | 成本 | 验收 |
|---|---|---|---|
| 1 | `ClickArbiter` + `click()` 返回 bool + 全局 key 去重 | ~1 天 | 同一按钮 4 秒内不会被两个控制器各点一次；Lua 抢 `leave_helper` 需显式声明 |
| 2 | 锚点门控（`ScreenDefs` 唯一锚点） | ~1 天 | 叠层界面归类稳定；`not=` 补丁可开始删 |
| 3 | 期望态 + TTL（规则 `expect=` + Lua phase deadline） | ~1 天 | 点完没进预期界面 10s 内被识别并恢复，而不是等 60s |
| 4 | 快慢分层（先测 buttons-only 成本，再决定） | ~1 天 | 战斗 Skip 延迟下降，且 CPU 不升 |
| 5 | 同分随机 / 关键词最长匹配 / 商店目标 catalog | ~0.5 天 | 遗物选择有分布；无效商店目标保存即报错 |

---

## 7. 证据索引

**手机端**（相对 `.tmp/shonv-tingyuan-auto-maze`）

- `MainLoop.kt:40-42, 93-243, 251-259, 287-321` — 隐式期望态、短路链、局部去重、遗物兜底链
- `MainlineFlow.kt:9-46`、`MainlineLoop.kt:119-149` — Observation → 纯函数决定
- `ClickGuard.kt:3-24`、`AutomationPhase.kt:33-51`、`LevelColumnMapper.kt:3-10` — 死代码（仅测试引用）
- `BattleSignal.kt:5-29`、`SkipWatcher.kt:24-50`、`ActionExecutor.kt:8-28` — 快通道与无锁写
- `TemplateMatcher.kt:52-99, 110-166`、`CardEmbeddingModel.kt:66-129`、`tools/export_card_embedder.py:32-59` — 视觉层
- `AppSettings.kt:12-70`、`GamePackageResolver.kt:8-28` — 目标目录、包名变体

**本项目**

- `bot/AutoFarm/src/LuaHost.cs:213`（click 无返回）、`Runner.cs:239/248`（Lua 先于规则）、`Runner.cs:641-662`（首个命中定屏）
- `bot/scripts/logic.lua:2167-2168`（helper 与 leave_helper 抢点击的注释）
- `rules.txt:183-226`（not= 补丁）、`bot/docs/60-MAZE-DECISION.md:55-66, 134-150`
