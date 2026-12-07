# 动态决策怎么做（2026-12-05）

> 场景：迷宫遗物/路线选择要随队伍状态动态变化——速度比敌人慢就先拿加速、前中期拿成长后期不拿、队伍续航差且血量持续走低就优先回复。
> 结论先说：**不需要"拿到所有状态再推理"，需要"一小组会改变排序的特征 + 一小段历史"**。你现在的 `logic.lua` 已经有 70~80% 的骨架。

---

## 1. 为什么"全量状态"是伪需求

决策只需要回答一个问题：**候选之间谁排在前面**。任何特征，只要它的取值变化不会改变排序，就不该进决策；改变排序的，才需要观测。

用这个标准筛一遍，遗物决策真正需要的只有十来个量：

| 特征 | 用途 | 现在有吗 | 来源 |
|---|---|---|---|
| `depth / max_depth / phase` | 前期/中期/后期 | ✅ `S.depth`、`phase_of()` | 进度文本 |
| `avg_hp / min_hp` | 残血加权 | ✅ `avg_hp()`、`min_hp()` | 角色 HP 文本 |
| **`hp_trend`** | 血量是否持续走低 | ❌ 新增 | 历史快照 |
| **`sustain`（净回血）** | 队伍回复是否够用 | ❌ 新增 | 历史快照 |
| **`first_strike`** | 是否抢到先手 | ⚠️ 可能可读 | 战斗 `Action Queue`（见 §4） |
| `turn_avg` | 回合数偏高 = 输出/速度不足 | ⚠️ 已有读取代码 | 战斗 `TURN x/10` |
| `owned tags` | 缺复活/缺回复 | ✅ `owns_any/owns_count` | 已选遗物名 |
| `boss_soon` | Boss 窗口 | ✅ `boss_soon()` | 深度 |
| `area` | 高难输出权重要抬 | ✅ `area_want()` | 配置/区域 |
| 候选 `tags` | 类别（回复/成长/加速…） | ✅ `relic_tags()` | 名字+描述关键词 |

加起来 10 个数字，不需要"全量状态"。

---

## 2. 趋势：环形缓冲 + 斜率（十几行）

趋势不是"读更多状态"，是"把同一个量按时间存几份"。

```lua
-- 只在"决策点"记一行，8 行足够；不参与逐帧循环
local HIST = { max = 8, rows = {} }

local function observe()
    local row = {
        d     = S.depth,
        hp    = avg_hp(),
        minhp = min_hp(),
        turn  = S.last_turn or 0,     -- 上一场战斗回合数（战斗诊断已有）
        t     = clock and clock() or 0,
    }
    HIST.rows[#HIST.rows + 1] = row
    if #HIST.rows > HIST.max then table.remove(HIST.rows, 1) end
    return row
end

-- 每层平均掉多少血（负值 = 持续走低）
local function hp_trend()
    local n = #HIST.rows
    if n < 3 then return 0 end
    local a, b = HIST.rows[n - 2], HIST.rows[n]
    local dd = b.d - a.d
    if dd <= 0 then return 0 end
    return (b.hp - a.hp) / dd
end

-- 最近 2~3 个决策点的平均净变化（负值 = 回血跟不上掉血）
local function sustain()
    local n, sum, cnt = #HIST.rows, 0, 0
    for i = math.max(2, n - 2), n do
        sum = sum + (HIST.rows[i].hp - HIST.rows[i - 1].hp)
        cnt = cnt + 1
    end
    return cnt > 0 and sum / cnt or 0
end
```

注意三点：

1. **只记决策点**（选遗物/选路线/战斗结束），不是每帧，成本可忽略；
2. **按深度归一化**（百分比/层），不同长度迷宫可比；
3. **样本不足返回 0**，不要用 1~2 个点硬算斜率——会把噪声当趋势。

---

## 3. 把"我会怎么想"翻译成乘子

你现有的 `score_relic` 已经是"基础分 × 阶段性 × 血量 × 区域 × Boss 窗口"的连乘结构（`logic.lua:1282-1360`），只差三个上下文乘子：

```lua
local trend, net, first = hp_trend(), sustain(), first_strike()

-- ① 先手：不确定就不加权
if tags.speed then
    if first == false then mult = mult * 1.35; hits[#hits+1] = "抢不到先手" end
    if first == true  then mult = mult * 0.85 end                    -- 已经先手，加速边际低
end

-- ② 成长：前期吃，后期砍（现有 1.25/0.3 已接近）
if tags.growth then
    mult = mult * (phase == "early" and 1.35 or phase == "late" and 0.25 or 1.0)
end

-- ③ 续航：血低 + 持续走低 + 净回血为负 → 回复/复活权重抬升
if tags.heal or tags.revive then
    local deficit = math.max(0, 65 - ahp) / 65          -- 0~1，越残越高
    local decay   = (trend < -2) and 0.30 or 0          -- 每层掉 2% 以上才算"在恶化"
    mult = mult * (1 + 0.6 * deficit + decay)
    if net < 0 then mult = mult * 1.25; hits[#hits+1] = "续航为负" end
end
```

这样"我的直觉"就变成了可调、可回归的系数，而不是藏在代码里的 if。

**关键差别**：不是"因为我血少所以拿回复"，而是"血少 ×1.4、还在掉 ×1.3、净回血为负 ×1.25，累计 ×2.3，压过了攻击遗物的 ×1.35"。乘子可以叠加，也可以被调回，不会互相打架。

---

## 4. 先手：先查可观测性，别假设

我在 `capture_战斗中_*.txt` 里找到：

```
Battle Component/.../Action Queue/Queue/Index: 0 - Actor: e114101/Actor Icon/Button
Battle Component/.../Action Queue/Queue/Index: 1 - Actor: e102203/...
```

- 队列带 **序号**，`Index: 0` 是第一个行动；
- 现有 120 份战斗截图里只出现 `e` 前缀（`e102203` 等），**没有玩家 actor**——可能是"只显示敌方行动预览"，也可能是抓取时机问题。**这一点必须先实测确认**。

所以设计成三态，拿不到就不加权：

```lua
local function first_strike()
    local q = {}
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        local i = p:match("Action Queue/Queue/Index:%s*(%d+)")
        if i then q[#q+1] = { i = tonumber(i), enemy = p:find("Actor: e", 1, true) ~= nil } end
    end
    if #q == 0 then return nil end                  -- 未知
    table.sort(q, function(x, y) return x.i < y.i end)
    return not q[1].enemy                           -- 第一个不是敌方 = 我们先手
end
```

如果最终确认队列只含敌方，就用**代理特征**：`turn_avg`（回合数高）+ `hp 掉得快` → 判定"输出/速度不足"，同样能推出"该拿加速/攻击"。**不要用一个读不到的特征去做决策**，那是把猜测当依据。

---

## 5. 复杂度怎么收口：observe / decide 分离

"对脚本来说复杂"的真正来源，是观测、判定、执行混在一个流程里。拆成两半就简单了：

```
observe()  —— 有 I/O、有历史（读文本、记 HIST、算 trend）
decide(obs, candidates) —— 纯函数：不读 UI、不点击、只排序
```

好处：

- `decide` 可以在 `research/mazesim` 里用**手写 obs** 直接测（你已有 11 条断言，加 6 条覆盖"掉血趋势/先手/成长阶段"）；
- 调权重不用进游戏；
- 出问题时能复盘：把当时的 obs 打出来，重放一遍就知道为什么选了它。

决策日志建议直接写一条 JSON（或 key=value）：

```
[03:50:12] relic depth=7/15 phase=mid hp=62 min=41 trend=-3.1 sustain=-4.0 first=nil
           cand=生命核心 score=110→253(残血×1.4, 续航为负×1.25) | 攻击×1.35=135
           pick=生命核心
```

这条日志就是后面"拟合权重"的数据源——它把"当时的状态、候选、分数、选择"全记下来了。

---

## 6. 从规则到"学出来的权重"（可选，不急）

1. 先按 §3 跑 30~50 局，`maze.log` 里积累 `obs → 选择 → 结果（深度/胜率）`；
2. 离线用最简单的模型拟合（逻辑回归 / 决策树 / 网格搜乘子），目标是解释 **胜率与平均深度**；
3. 在 `mazesim` 里用新旧两套权重跑同一批种子，比较平均深度/通关率；
4. 赢了就把系数写进 `MAZE` 表——**仍然是可读的 JSON，不是黑盒**。

这就是"蒸馏成脚本"的正确形态：不是把网络压小，而是把**决策依据固化成可解释的参数**。等数据量真的很大、非线性很强，再考虑模型。

---

## 7. 复杂度预算

| 项 | 成本 |
|---|---|
| 观测（每决策点一次） | 已有的文本扫描，新增 0 次读取 |
| 历史 | 8 行 × 5 字段，内存里 |
| 趋势/净回血 | 十几次浮点运算 |
| 决策 | 每层一次，候选 3~5 张，纯排序 |
| 离线测试 | 每条断言一个手写 obs |

**真正的工作量在"定义特征"，不在"计算"**。定义错了，读再多状态也没用；定义对了，十行代码就够。

---

## 8. 待验证

1. `Action Queue` 是否包含玩家 actor（决定"先手"能不能直接读）。
2. 战斗结算页能否读到"本场掉了多少血"（比相邻决策点差分更准）。
3. `turn_avg` 是否稳定可读（现有 `read_battle_turn` 只在不跳过战斗时有效，即 Boss 战）。
4. 回复能力是否有更直接的读数（角色技能/被动），否则用净回血代理。
5. 8 条历史是否够（若一局只有 6~7 个决策点，可缩到 4）。
