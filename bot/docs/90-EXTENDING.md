# 扩展指南

按"改动影响哪一层"选择做法，尽量只改上层（不需要重启游戏）。

---

## 决策表

| 想做的事 | 改哪里 | 要不要重启游戏 |
|---|---|---|
| 调购买优先级 / 目标等级 / 权重 | 配置器 UI | 否 |
| 改购买算法（分配、倍率、停止条件） | `scripts/maze/20_shop.lua` | 否 |
| 调遗物 / 路线 / 角色评分 | `data/scoring/*.xlsx` → 双击 `导入*.cmd`（见 [75](75-SCORING-TABLES.md)） | 否 |
| 改迷宫决策逻辑（评分公式、判定顺序） | `scripts/maze/50_decision.lua`、`80_helper.lua` | 否 |
| 改战斗副本 Lua（跳过/恢复） | `scripts/battle/*.lua`、`scripts/shared/20_recover.lua` | 否 |
| 改公共工具 | `scripts/shared/10_util.lua` | 否 |
| 加新界面流程（点某个新按钮） | `dist/rules.txt` | 否 |
| 读取界面上的新数据 | `AutoFarm/src/*.cs` + `LuaHost.cs` 导出 | **是** |
| 支持新的 UI 组件类型（如 Toggle/Dropdown） | `Ui.cs` 扫描逻辑 | **是** |

---

## 1. 改购买策略（最常用）

编辑 `bot/scripts/maze/20_shop.lua`（或按 `scripts/README.md` 找到对应模块），然后：

```powershell
powershell -ExecutionPolicy Bypass -File bot\tools\sync_scripts.ps1
```

`sync_scripts.ps1` 会按 `scripts/build_order.txt` 把模块拼成 `dist/logic.lua`；
配置器点「停止」→「开始」让脚本重载。**不要直接改 `dist/logic.lua`**（下次同步会覆盖）。
改完先自检语法：

```powershell
research\luacheck\out\luacheck.exe bot\dist\logic.lua
# 输出 "ERROR: ScriptRuntimeException: attempt to call a nil value" = 语法通过
# 输出 "SYNTAX: ...(行,列)" = 语法错误
```

### 示例：持有少的优先

在 `buy_daily` 里把 pool 排序改成按持有数升序：

```lua
table.sort(pool, function(a, b)
    return (a.held or 0) < (b.held or 0)
end)
```

### 示例：余额不足单价时提前停

`ore_now() < cost` 时直接 `break`（现在已实现）。

---

## 2. 加迷宫流程规则

1. 在游戏里走到那个界面
2. 读 `bot/dist/current_buttons.txt`，找到目标按钮的路径
3. 在 `dist/rules.txt` 追加：

```
[rule]
id=my_rule
has=界面标识路径片段
click=按钮路径片段
wait=1.5
cooldown=2.5
```

4. 看 `actions.log` 确认命中与 `lat=`（组件可点→实际点击的延迟，战斗类规则应 ≤5 秒）

---

## 3. 加一个新的"脚本入口"

现有入口：`area()`、`shop()`、`on_screen(name)`。
如果要加新的（例如 `battle()`），需要两步：

1. **C#**：在 `LuaHost.cs` 加协程驱动（照抄 `AreaEnter/AreaTick/AreaLeave`）
2. **C#**：在 `Runner.cs` 的对应位置调用（例如 `if (InBattle) { _lua.BattleEnter(); _lua.BattleTick(now); }`）

> 这类改动属于引擎层，必须重编译 + 重启游戏。

---

## 4. 读界面上的新数据（导出给 Lua）

以"读经验数值"为例：

1. **`AutoFarm/src/Runner.cs`** 加读取方法：

```csharp
internal float RowProgress(string variant, int index) { ... }   // 已有
internal string RowExp(string variant, int index) { ... }       // 新增
```

2. **`AutoFarm/src/LuaHost.cs`** 注册：

```csharp
s.Globals["row_exp"] = (Func<string, int, string>)((v, i) => _r.RowExp(v, i));
```

3. **`scripts/maze/20_shop.lua`**（或对应模块）使用：

```lua
local exp = row_exp("Artifact", row.index)
```

4. 构建 + 部署（需关游戏）：

```powershell
cd bot/AutoFarm
dotnet build -c Release -o ..\stage2
# 关游戏后
powershell -File bot\tools\swap_plugin.ps1
```

---

## 5. 加商品

商品数据在 `config.json` 的 `shop` 下：

```json
{
  "name": "圣遗物【HP】",
  "enabled": true,
  "percent": 100,
  "targetLevel": 90,
  "maxLevel": false
}
```

- 新商品直接加进对应 `items` 数组
- **名字必须和游戏里 `/Name` 节点完全一致**
- 每日类用 `percent`（权重），等级类用 `targetLevel` / `maxLevel`

> 计划中的功能：「从游戏同步商品名」——跑一次商店后把实际读到的名字写回配置。

---

## 6. 调试手段

| 文件 | 内容 |
|---|---|
| `BepInEx/LogOutput.log` | `[lua]` 前缀是脚本日志，`NOTICE:` 是提醒，`STOP:` 是停止 |
| `dist/actions.log` | 每次规则点击（含路径、耗时） |
| `dist/current_buttons.txt` | 当前界面所有按钮 + 完整路径 |
| `dist/current_texts.txt` | 当前界面所有文本 + 路径 |
| `dist/ui_dump.txt` | 界面切换时的快照 |
| `dist/status.json` | 实时状态（UI 读这个） |
| `dist/controller_dump.txt` | 商店控制器字段（排查剩余次数用） |

**请求失败排查**：游戏目录下
`%USERPROFILE%\AppData\LocalLow\KMS\マブラヴ・ガールズガーデン\Player.log`
搜索 `PostApiMazeCommand` / `Exception`。
