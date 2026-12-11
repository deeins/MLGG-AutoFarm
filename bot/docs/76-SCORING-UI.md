# 评分表 UI（配置器 ↔ 表格）技术方案

> 状态：**P0 已实现**（`scoring_api.py` + 11 个用例全过）、**P1 已实现**（配置器只读页），P2（编辑/保存）待做。
> 实现前先看 [75-SCORING-TABLES.md](75-SCORING-TABLES.md) 了解三张表本身。
> 面向：给 Qt 配置器加「评分表」页——查看 / 编辑 / 排序 / 筛选 / 搜索，写回 xlsx，并一键应用到 Lua。

---

## 1. 背景与目标

### 现状

- 三张评分表是 xlsx（`bot/data/scoring/`），由 `bot/tools/scoring/*.py` 导入成 Lua，双击 `bot/tools/*.cmd` 触发。
- Qt 配置器是 C++/Qt6，无边框窗口 + 左侧导航 + 右侧页面（`m_content->setWidget(page)`），**目前没有任何 QProcess 调用**。
- 配置器已经能定位仓库根：从 exe 目录向上找 `bot/dist`（`MainWindow::resolvePaths`）。

### 目标

1. UI 里能看三张表（含描述、说明等只读列）；
2. 能编辑可编辑列（评级 / 分数 / 备注 / 参数 / 权重…），带类型与枚举校验；
3. 能排序（按分数等数值列）、筛选（评级/定位/启用…）、搜索（全列关键字）；
4. 保存时**写回 xlsx**，并把改动 diff 给用户确认；
5. 一键「应用到脚本」：跑对应导入脚本，重建 `dist/logic.lua`，把日志回显在 UI。

### 非目标（本期不做）

- 不做「Lua 运行时直接读表」（需要改 C# 沙箱，见 75 文档第 11 节）；
- 不在 C++ 里重写 xlsx 读写与校验（方案 B，见第 2 节）；
- 不支持新增/删除行（遗物需要有抓包描述，角色需要 masterId，容易出错；后续再议）；
- 不改发布包的 Python 依赖策略（本期只保证开发版可用，见 11.2）。

---

## 2. 选型结论

| 方案 | 结论 |
|---|---|
| **A. UI 调 Python（选定）** | 配置器用 `QProcess` 调一个新增的 `scoring_api.py`，读写/校验/生成 Lua 全在 Python |
| B. C++ 直接读写 xlsx（QXlsx） | 否。校验逻辑会变成两份，且 xlsx 下拉框/样式难保真 |
| C. 真源换成 JSON | 否（本期）。收益是 UI 零依赖，但要迁移现有 xlsx、Excel 用户多一步 |

选 A 的核心理由：**校验只存在一份**。现有三个 `*_apply.py` 已经写好了「未知参数/缺行/非数字/重名」等检查，
UI 只要把用户编辑后的整表 JSON 交给 Python，Python 写进临时 xlsx 后用**同一套 reader 校验**，通过才替换真文件。

---

## 3. 总体架构

```
┌──────────────────────────── Qt 配置器（C++）────────────────────────────┐
│ ScoringPage（新）                                                        │
│  ├─ 表选择（遗物/路线/角色）  ├─ 搜索框  ├─ 筛选下拉                    │
│  ├─ QTableView + ScoringModel(QAbstractTableModel, schema 驱动)          │
│  ├─ 右侧「改动预览」面板（old → new）                                    │
│  └─ 按钮：重新加载 / 预览 / 保存到 Excel / 保存并应用到脚本              │
│                     │                                                    │
│              ScoringClient（QProcess 封装，异步 + 超时）                 │
└─────────────────────┼────────────────────────────────────────────────────┘
                      │ stdin/stdout：UTF-8 JSON（stdout 只有 JSON，日志走 stderr）
┌─────────────────────▼────────────────────────────────────────────────────┐
│ bot/tools/scoring/scoring_api.py（新）                                    │
│   dump    → 读 xlsx + schema → JSON                                      │
│   preview → 校验编辑后的整表 JSON → 返回 diff/errors（不落盘）           │
│   apply   → 写临时 xlsx → 用现有 reader 校验 → 备份 → 原子替换           │
│              └─ --sync 时再调 relic_apply/route_apply/char_apply --write │
└─────────────────────┬────────────────────────────────────────────────────┘
                      │
      bot/data/scoring/*.xlsx  ──(导入脚本)──►  Lua + dist/logic.lua
```

---

## 4. 进程接口契约（最重要，先定这个）

### 4.1 通用约定

- 编码：UTF-8。启动进程时设 `PYTHONIOENCODING=utf-8`。
- **stdout 只输出一个 JSON 对象**；所有进度/警告/脚本日志写 stderr（避免污染 JSON）。
- 工作目录：仓库根（`tool/`）。
- 退出码：`0` 成功；`2` 参数错；`3` 文件缺失；`5` sync 失败；`6` 校验失败；`7` 写回失败；`8` 文件已过期（mtime 不一致）；`9` 文件被占用。
- 调用方式：`python bot/tools/scoring/scoring_api.py <子命令> --table relics --json -`，JSON 从 stdin 读入（大表也不用临时文件）。
- 所有子命令都支持 `--xlsx <path>` 覆盖默认路径（给测试用）。

### 4.2 `dump`：取 schema + 数据

请求：`dump --table relics`（无 stdin）

响应：

```json
{
  "ok": true,
  "table": "relics",
  "title": "遗物评分",
  "xlsx": "bot/data/scoring/relics.xlsx",
  "mtime_ns": 1765000000123000000,
  "writable": true,
  "sheets": [
    {
      "name": "遗物评级",
      "key": "name",
      "columns": [
        {"key": "name",  "title": "名称",     "type": "text", "width": 18, "readonly": true},
        {"key": "desc",  "title": "描述",     "type": "text", "width": 60, "readonly": true},
        {"key": "mech",  "title": "机制标签", "type": "text", "width": 20, "readonly": true},
        {"key": "auto",  "title": "自动分类", "type": "text", "width": 14, "readonly": true},
        {"key": "seen",  "title": "被选择次数", "type": "int",  "width": 10, "readonly": true},
        {"key": "grade", "title": "评级",     "type": "enum", "width": 8,  "readonly": false,
         "enum": ["S", "A", "B", "C", "D", "E", "F"],
         "rank": {"S": 0, "A": 1, "B": 2, "C": 3, "D": 4, "E": 5, "F": 6}},
        {"key": "note",  "title": "备注",     "type": "text", "width": 28, "readonly": false},
        {"key": "x8",    "title": "ID",       "type": "text", "width": 16, "readonly": true}
      ],
      "rows": [
        {"__row": 2, "name": "复苏", "desc": "…", "grade": "A", "note": "防暴毙效果一流", "x8": 2010}
      ]
    }
  ]
}
```

字段说明：

| 字段 | 用途 |
|---|---|
| `key`（顶层） | 行身份列的列 key（遗物=`name`、路线=`kind`/`param`/`key`、角色=`mid`）。**该列只读** |
| `columns[].key` | 稳定的英文标识（不是表头！），UI 用它当字段名 |
| `columns[].title` | 显示名，来自 Excel 表头；表头改名不影响协议 |
| `type` | `text` / `int` / `number` / `bool` / `enum` |
| `readonly` | UI 不可编辑，且 apply 不回写 |
| `enum` / `rank` | 下拉选项；`rank` 用于按语义排序（S 在 A 前），缺省按 enum 顺序 |
| `width` | 初始列宽（像素或字符，UI 自行换算） |
| `x8` 等 | Excel 里多出来的列（ID/稀有度/总分…），自动作为只读列透传 |
| `__row` | 原始 Excel 行号，行身份由它确定；UI 不显示 |

### 4.3 `preview`：校验 + 出 diff（不落盘）

请求（stdin）：

```json
{
  "table": "relics",
  "mtime_ns": 1765000000123000000,
  "sheets": {
    "遗物评级": [
      {"__row": 2, "name": "复苏", "grade": "B", "note": "防暴毙效果一流"}
    ]
  }
}
```

响应：

```json
{
  "ok": true,
  "changes": [
    {"sheet": "遗物评级", "row": 2, "key": "复苏", "column": "grade",
     "title": "评级", "old": "A", "new": "B"}
  ],
  "errors": []
}
```

校验失败时：`{"ok": false, "error": "「遗物评级」的评级 'X' 不认识（只能是 S/A/B/C/D/E/F）", "errors": []}`，退出码 6。
行对不上时返回 `{"ok": false, "error": "第 2 行的名称变了…"}`，退出码 8。

### 4.4 `apply`：写回 xlsx（+ 可选生成 Lua）

请求体与 `preview` 相同，`--sync` 是命令行开关（不是 JSON 字段）：

```text
scoring_api.py apply --table relics --json - --sync
```

响应：

```json
{
  "ok": true,
  "written": "bot/data/scoring/relics.xlsx",
  "backup": "bot/data/scoring/.backup/relics-20261211-231500.xlsx",
  "changes": [ ... ],
  "sync": {"ran": true, "code": 0, "log": "语法检查通过（16 个模块）\n已部署 dist/logic.lua ..."}
}
```

不带 `--sync` 时只写 xlsx，`sync` 字段返回 `{"ran": false}`。
没有实际改动时不写文件、不建备份，直接返回 `changes: []`。

---

## 5. 数据模型（schema 驱动）

三张表共用一套 UI 组件，差异全部来自 `dump` 返回的 `columns`。三张表的 schema：

### 5.1 遗物 `relics`

| 列 | 类型 | 只读 | 说明 |
|---|---|---|---|
| 名称 | text | ✅ | key |
| 描述… | text | ✅ | 长文本，列内省略 + tooltip |
| 机制标签 / 自动分类 / 被选中次数 | text/int | ✅ | 参考信息 |
| 评级 | enum | | S/A/B/C/D/E/F |
| 备注 | text | | 写入 Lua 的 note |

> 只回写「评级 / 备注」两列；其它列（含用户自己加的 ID/稀有度）原样保留。

### 5.2 路线 `routes`（3 个 sheet）

| sheet | 列 | 可编辑 |
|---|---|---|
| 路线基础分 | 路线类型(text,只读) / 名称(只读) / 基础分(int) / 说明(只读) | 基础分 |
| 路线加权 | 分组(只读) / 参数(只读) / 数值(int/float) / 作用(只读) | 数值 |
| 开关 | 开关(只读) / 值(bool) / 作用(只读) | 值 |

按 sheet 分别展示（UI 用下拉或 `QTabBar` 切换）。

### 5.3 角色 `characters`（2 个 sheet）

| sheet | 列 | 可编辑 |
|---|---|---|
| 角色评分 | 角色ID(只读) / 称号(只读) / 名字 / 别名 / 主定位(enum) / 四种权重(float) / 评级(enum) / 评分(int) / 特殊加成(int) / 备注 / 启用(bool) | 除 ID/称号 外 |
| 评分规则 | 分组(只读) / 名称(只读) / 分值(int) / 说明(只读) | 分值 |

---

## 6. Python 侧设计

### 6.1 新增文件

`bot/tools/scoring/scoring_api.py`（约 400~500 行），复用：

- `common.py`：路径、`read_text` / `write_text`、`lua_str`
- `route_spec.py`：路线字段清单与解析
- 三个 `*_apply.py` 里的 `read_xlsx()`（只读取值函数，不触发写）

### 6.2 表适配层

三张表各有一对函数（没有引入类，直接分派）：

```python
DUMPERS = {'relics': dump_relics, 'routes': dump_routes, 'chars': dump_chars}
APPLIERS = {'relics': apply_relics, 'routes': apply_route_sheets, 'chars': apply_char_sheets}
```

- **遗物**：按表头名定位「名称 / 描述 / 机制标签 / 自动分类 / 被选择次数 / 评级 / 备注」，
  多余列（ID/稀有度）自动变成只读的 `x8…` 列；回写只动「评级 / 备注」。
- **路线**：三个 sheet 分别按列位置读写（路线类型 / 参数 / 开关），数值列是 `number`，
  整数约束交给现有的 `route_apply.read_xlsx` 兜底。
- **角色**：**按表头名定位**（用户在半路插过「总分」列，写死列号会错位）；
  四个权重列合成 `w_dps/w_tank/w_support/w_control`；「评分规则」页单独一个 sheet。

> 表头改名/插列不会破坏协议：`columns[].key` 是稳定英文名，`title` 只影响显示。
> 这条是在实现时被真实数据坑出来的——你自己的 `characters.xlsx` 就是中途加了「总分」列。

### 6.3 `apply` 的核心算法（复用校验，不重写）

```
1. 校验 mtime：请求里的 mtime_ns != 当前 xlsx 的 st_mtime_ns → 退出码 8（文件已被改过，请刷新）
2. 检测锁：存在 ~$<name>.xlsx → 退出码 9（Excel 正在使用）
3. 用 openpyxl 打开原文件，按 __row 定位行、用 key 列核对（对不上 → 退出码 8）
4. 只把「变了」的可写单元格写进内存；没有变化就直接返回（不写文件、不建备份）
5. 存到同目录的临时文件 .scoring-xxxx.xlsx
6. 调对应脚本的 read_xlsx(tmp) —— 它跑的就是生产校验
   └─ 有错：删 tmp，返回 errors，退出码 6（原文件一个字节没动）
7. 备份原文件 → 同目录 .backup/<表名>-<时间戳>.xlsx（保留最近 30 份）
8. os.replace(tmp, 原文件)   ← 同一分区，原子替换
9. 若 --sync：subprocess 跑 `python <import_script> --write`，收集 stdout+stderr
10. 返回 JSON
```

两个细节：

- **行身份用 `__row`（Excel 行号），再用 key 列核对**，而不是拿名称当主键——这样重名、
  改名都不会串行；代价是文件被外部改动后行号可能错位，所以有 mtime 校验兜底。
- **dump 用 `data_only=True` 读**，公式列（比如「总分」）返回缓存值，不会把 `=K2+L2` 吐给 UI；
  apply 时用普通模式打开，公式原样保留。

这样做的关键收益：**UI 校验与命令行校验永远一致**，不会出现「UI 说能存、脚本说不行」。

### 6.4 备份与清理

- 备份目录是**表格同目录**下的 `.backup/`（即 `bot/data/scoring/.backup/`，建议加进 `.gitignore`）。
- 每次 apply 生成一个；保留最近 30 份，自动删更早的。

### 6.5 测试（P0 验收，已实现）

`bot/tools/scoring/tests/test_scoring_api.py`（标准库 `unittest`，子进程调真实 API，全部在 xlsx 副本上操作）：

```powershell
python bot/tools/scoring/tests/test_scoring_api.py
```

另外还有一个**数据健康检查**（不是单测，导完数据手动跑）：

```powershell
python bot/tools/scoring/tests/check_char_data.py
```

它独立解析 `characters.xlsx` / `45_helper_meta.lua` / `dist/character_masters.tsv`，
交叉核对角色集合、称号、名字、评级、评分、特殊加成、别名规则和评分规则；有问题退出码 1。
（第一次跑就抓到 `116302` 的称号把 `♪` 写成了 `?`，导致按称号匹配会失败。）

覆盖 11 个用例：

1. 三张表 `dump` 的行数与 xlsx 一致（204 / 8+36+5 / 97+30）；
2. `preview` 不改文件；
3. `preview` 无改动返回空 diff；
4. `apply` 改一条评级：单元格变化、备份生成、old/new 正确；
5. `apply` 幂等：同样内容再提交 → `changes: []`；
6. `apply` 路线数值；
7. `apply` 角色评分；
8. 非法枚举 → 退出码 6、文件未变、无备份；
9. mtime 过期 → 退出码 8；
10. `~$` 锁文件 → 退出码 9；
11. 文件缺失 → 退出码 3；key 对不上 → 退出码 8。

> 测试里**不要用 `tempfile.mkdtemp`**：它创建的目录带着受限 DACL，在 DSH 沙箱下连写都写不进去。
> 改成在 `.tmp/` 下 `os.makedirs` + uuid 目录。

---

## 7. Qt 侧设计

### 7.1 新增文件（`ui/QtConfigurator/src/`）

| 文件 | 职责 | 估计 |
|---|---|---|
| `ScoringClient.h/.cpp` | 找 Python、起 QProcess、超时、JSON 解析、stderr 回传 | ~250 行 |
| `ScoringModel.h/.cpp` | schema 驱动的 `QAbstractTableModel` | ~250 行 |
| `ScoringDelegates.h/.cpp` | `EnumDelegate`（下拉）、`NumberDelegate`（范围校验） | ~100 行 |
| `ScoringPage.h/.cpp` | 工具栏 + 表格 + diff 面板 + 按钮 + 状态 | ~400 行 |

`CMakeLists.txt` 的 `qt_add_executable` 里追加这四个源文件即可，无新增 Qt 模块（Widgets 够用）。

### 7.2 导航改造

现有 `buildNav()` 只列副本；`showDungeon()` 每次重建页面。改法：

- 导航底部加一组「工具」：一个「评分表」按钮（表内再用下拉切三张表）；
- `ScoringPage` **只创建一次**（`MainWindow` 成员），点导航时 `m_content->setWidget(m_scoringPage)`；
- 切走前若有未保存修改，弹确认（`QMessageBox`）；
- 其它页面仍按原逻辑重建（不动）。

### 7.3 模型细节

```cpp
// 列定义来自 dump 的 columns
enum Roles { RawRole = Qt::UserRole, SortRole, DirtyRole, ReadOnlyRole };

QVariant ScoringModel::data(const QModelIndex &i, int role) const {
    const Column &c = m_cols[i.column()];
    const Row &r = m_rows[i.row()];
    if (role == Qt::DisplayRole) return displayText(r, c);      // 只读列的截断/枚举名
    if (role == Qt::EditRole)   return r.value(c.key);
    if (role == SortRole)       return sortValue(r, c);          // int/float→double, enum→rank
    if (role == RawRole)        return r.value(c.key);
    if (role == DirtyRole)      return m_dirty.contains(key(r, c));
    return {};
}

Qt::ItemFlags ScoringModel::flags(const QModelIndex &i) const {
    auto f = Qt::ItemIsSelectable | Qt::ItemIsEnabled;
    if (!m_schema.col(i).readonly) f |= Qt::ItemIsEditable;
    return f;
}
```

要点：

- `SortRole` 数值返回 `double`、枚举返回 `rank`，否则会按字符串排（`"100" < "80"`）。
- `QSortFilterProxyModel::setSortRole(SortRole)`；`setDynamicSortFilter(false)`，只在点表头时排，避免编辑行跳动。
- 筛选：`filterAcceptsRow()` 里组合条件（表/评级/定位/启用），布尔用 `Qt::CheckStateRole` 或 `QComboBox`。
- 搜索：`QLineEdit` → `setFilterFixedString`（默认全列）；中文无需正则。
- `setData()`：先按 `type` 校验（int/float 范围、enum 必须在枚举里），通过才改内存并 `m_dirty.insert(key)`，`dataChanged` 带 `DirtyRole` 让该格显示高亮。
- 三个表共用一个 model：切换表 = 换 schema + rows 后 `beginResetModel/endResetModel`。

### 7.4 交互流程

```
打开「评分表」→ dump(relics) → 填 model
   ├─ 搜索 / 筛选 / 排序：纯 UI，proxy 处理，不起进程
   ├─ 编辑：只改内存（标题栏/状态栏显示「N 处未保存」）
   ├─ 预览：preview(payload) → 右侧面板列出 old→new；有 errors 则只显示错误
   ├─ 保存到 Excel：apply(sync=false) → 成功后重新 dump（刷新 mtime + 清脏）
   └─ 保存并应用：apply(sync=true) → 追加显示导入脚本日志 → 提示「到游戏里点停止→开始」
```

### 7.5 进程封装要点（已实现）

```cpp
QProcess p;
p.setWorkingDirectory(m_root);
p.setStandardInputFile(QProcess::nullDevice());   // 不让 Qt 建 stdout/stderr 管道
p.setStandardOutputFile(outPath);                  // 输出重定向到临时文件
p.setStandardErrorFile(errPath);
QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
env.insert("PYTHONIOENCODING", "utf-8");
p.setProcessEnvironment(env);
p.start(m_python, {script, "dump", "--table", table});
```

- **不用管道**：受限环境里 `CreatePipe` 会被拒绝（`QProcess` 报 `pipe: 系统找不到指定的文件`），
  而且大输出用管道还要小心死锁。统一「stdin 走 NUL、stdout/stderr 走临时文件、payload 走
  `--json <临时文件>`」。
- **临时目录必须实测可写**：`%TEMP%` 可能没设、被策略限制或指向不存在的路径，直接重定向会报
  `Could not open output redirection for writing`（所有候选都会「启动失败」）。所以先按
  `TempLocation → tempPath → exe 目录 → 用户目录` 逐个试写一个小文件，选第一个真正能写的；
  万一文件重定向仍然起不来，`QProcess` 会退回管道再试一次。
- 超时 20 秒；超时 `kill()` 并提示。
- `finished` 里读临时文件再解析 JSON；退出码非 0 时优先显示 JSON 里的 `error`，否则显示 stderr。
- Python 探测顺序（逐个跑 `-c "import openpyxl"` 验证，缓存第一个成功的）：
  1. 环境变量 `AF_PYTHON`（显式指定）
  2. `bot/tools/python/python.exe`（随包运行时）
  3. `tools/python`、`.venv/Scripts/python.exe`
  4. 用户自己装的 Python：`%LOCALAPPDATA%\Programs\Python\Python3*`、`%ProgramFiles%\Python\Python3*`、
     `%ProgramFiles(x86)%\Python\Python3*`、`C:\Python3*`
  5. `py` 启动器（`py -3 -c "import sys;print(sys.executable)"` 解析出真实解释器）
  6. DSH 运行时 `%USERPROFILE%\.dsh\dsh-runtimes\*\dependencies\python`
  7. PATH 里的 `python` / `python3`
- **探测失败不缓存**：用户装好 Python 后点「刷新」就会重新探测；失败时状态栏提示可在 tooltip 里看到
  每个候选的失败原因（启动失败 / 超时 / 退出码），并给出三种修法。
- **探测过程落盘**：每次探测都会写 `<exe 同目录>\scoring.log`，包含算出来的仓库根、`scoring_api.py`
  是否存在、实际使用的临时目录、每个候选的结果、失败时的 `TEMP`/`TMP`/`PATH`。
  排查「为什么找不到 Python」先看这个文件——例如 `Could not open output redirection for writing`
  说明是临时目录不可写，不是缺 Python。
- 仓库根：`MainWindow` 的 `m_distDir`（`bot/dist`）往上两级。

### 7.6 只读页的自动化验证

配置器支持三个命令行参数（也是开发和截图用的）：

```powershell
# 无界面自测：真调 Python、真解析 JSON、跑排序/筛选，把结果写文件（PASS/FAIL）
build\AutoFarmConfigurator.exe --selftest selftest_report.txt

# 直接打开评分表页（可选 --table relics|routes|chars，--sheet 0/1/2 选页）
build\AutoFarmConfigurator.exe --page scoring --table routes

# 截图后自动退出（配合 --page 用）
build\AutoFarmConfigurator.exe --page scoring --shot shot.png
```

`--selftest` 覆盖：找 Python、三张表 dump 与行数（204 / 8+36+5 / 97+30）、
角色评分按数值降序、评级按语义排序（S 在前）、`评级=A` 筛选、关键字搜索命中。

### 7.6 样式

`res/theme.qss` 需要补：`QTableView`、`QHeaderView::section`、`QTableView::item:selected`、
`QLineEdit#Search`、`QLabel#DirtyHint`、`QWidget#DiffPanel`。配色沿用现有深色主题（`#0f1420` 系）。

---

## 8. 关键流程（伪代码）

### 8.1 保存并应用

```cpp
QJsonObject payload = m_model->toJson(m_schema.mtimeNs);
auto *r = m_client->run("apply", payload);          // 异步
onFinished(r):
    if (!r.ok) { showErrors(r.errors); return; }     // 校验失败：什么都没写
    m_model->clearDirty(); refresh();                // 重新 dump
    appendLog(r.sync.log);                           // 导入脚本输出
    toast("已写入 xlsx" + (r.sync.ran ? " 并重建 dist" : ""));
```

### 8.2 外部修改检测

- `dump` 返回 `mtime_ns`（整数纳秒，别用浮点 mtime，跨进程比较会有精度问题）存到 model；
- `apply` 带上它；后端不一致直接返回 8 → UI 提示「表被其它程序改过，已重新加载」并自动 `dump`。

---

## 9. 失败与边界

| 场景 | 处理 |
|---|---|
| 找不到 Python / openpyxl | 页面显示提示 + 安装命令；不影响配置器其它功能 |
| xlsx 被 Excel 打开 | 后端检测 `~$*.xlsx` → 退出 9；UI 提示「先关闭 Excel」 |
| 外部改动（mtime 变化） | 退出 8 → UI 重新加载，丢弃未保存修改前先确认 |
| 校验失败 | 退出 6，右侧面板逐条列错误，**原文件未动** |
| sync 失败（luacheck） | 退出 5，但 xlsx 已写入；UI 显示脚本日志并提示「表已保存，dist 未更新」 |
| 进程超时 / 崩溃 | kill + 显示 stderr；不清脏标记 |
| 大表卡顿 | 204 行无需虚拟化；搜索/排序都在内存，实测应 < 50ms |
| 中文乱码 | 统一 UTF-8 + `PYTHONIOENCODING`；QProcess 按 UTF-8 解码 |

---

## 10. 分阶段实施与验收

### P0：`scoring_api.py` ✅ 已完成

- `dump / preview / apply` 覆盖三张表，`--sync` 可重建 dist；
- 11 个用例全过（见 6.5）；
- **已验收**：真实表上 dump → preview 无改动 → 0 变化；副本上改评级 → 单元格变化 + 备份生成；
  非法枚举/过期 mtime/锁文件/key 不匹配都按约定退出码拒绝。

### P1：只读页 ✅ 已完成

- `ScoringPage` + `ScoringModel` + `ScoringFilterProxy` + `ScoringClient`；
- 顶部：表 / 页 / 筛选列=值 / 搜索 / 刷新；中间表格；底部状态（页名 · 行数 · 耗时）；
- 导航底部新增「工具 → 评分表」；评分页懒创建、切走保留（`takeWidget` 不销毁）；
- 三张表共用一个 schema 驱动的 model，列宽按内容自适应（描述列上限 160，其余 220）；
- **内部列默认隐藏**：schema 里的 `hidden: true`（遗物的 `ID`/`稀有度`/`最高稀有度`、角色的 `角色ID`），
  UI 不渲染、搜索也跳过；想临时显示改后端那个标记即可，行身份/写回用的是 `__row`，不受影响；
- 滚动条统一加宽到 15px、灰色手柄（`theme.qss`），不再用系统默认的细条；
- 表级可配 `note`（页面顶部提示，例如「权重暂未实装」）和 `default_sort`（默认排序）；
  角色页默认按 `总分` 降序（`总分` 保持在「特殊加成」之后，与 xlsx 列顺序一致）；
  遗物页默认按「评级」降序（S → E；rank 越大越强），其余表保持 Excel 顺序；
- 公式列（`总分`）没有缓存值时由后端按 `=SUM(K2:L2)` 现算，`data_only=True` 读到的空值不会漏给 UI；
- **已验收**：`--selftest` 全 PASS；截图确认 204/97 行正常显示、评级与备注可见、
  默认排序生效、点表头可改排序、搜索/筛选生效；默认副本页无回归。

### P2：可编辑 + 保存 + 应用 ✅ 已完成

**字段权限（已定，2026-12-12）**

| 表 | 可写 | 只读（开发者维护） |
|---|---|---|
| 遗物 | 评级、备注 | 名称/描述/机制标签/自动分类/被选择次数/ID/稀有度 |
| 路线 | 基础分、数值、开关、备注 | 路线类型/名称/说明、参数名/作用 |
| 角色 | 评级、特殊加成、备注、启用 | 角色ID、称号、名字、别名、主定位、四个权重、评分（派生）、总分 |
| 评分规则 | — | 全部 |

- 只读列是键/说明/派生值，UI 里不可编辑；**新增行或改只读数据请改源表 xlsx 再导入**；
- 「评分」= 该行评级查「评分规则」的评级分（`derived: "tier"`），改评级后分数/总分立刻跟着变；
- 微调只走「特殊加成」，不再提供手改评分的入口；
- 数字列带 `min/max`：特殊加成 -50~50、评分 0~100、权重 0~1、路线基础分 0~100、
  路线参数按语义（血量 0~100、比率 0~1、区域 1~999、增减分 ±100）；
- 表头用 `✎` 标可写列，页面顶部有图例；只读单元格悬停有说明。

**已就绪的配套（本轮已完成）**

- dump schema 已按上表打 `readonly`/`derived`/`min`/`max`；
- 路线三页新增「备注」列（可写，导出时保留）；
- `scoring_api.py check` + 页面右上角「校验」按钮（结构/重复键/范围/评分一致性）。

**已实现**

- 编辑方式：**枚举/布尔列单击就弹出下拉**；数字列双击进入（带 min/max 的数字框）；文本列双击进入；
  编辑器统一深色（创建时显式设样式，不依赖全局 QSS）；
- 改「评级」→「评分」「总分」自动重算；改「特殊加成」→「总分」自动重算；
- 工具栏「保存」：先 `preview` 列出改动 → 确认 → `apply --sync`（写回 xlsx + `.backup` 备份 + 重建 dist）；
- 切换表时立刻清空表格并显示转圈遮罩（自绘 Spinner，不依赖图片资源），状态栏同步显示「加载中…」；
- 有未保存改动时切换表/刷新会先确认，取消则回到原来的表；
- 保存失败（退出码 5 = 重建失败）时会弹详情对话框：写回 xlsx 已成功，只是导入脚本失败；
  如果是「Excel 删了行」导致的，可直接点「允许删除并重建」（`sync --allow-drop`），无需手动跑脚本；
- 「撤销」丢弃本次会话改动；状态栏显示「未保存 N 处」，有改动才能点保存/撤销；
- 只读列双击无反应，悬停有说明；表头 `✎` 标可写列；
- `mtime_ns` 在协议里用字符串传输（Qt 的 double 存不下 1.7e18，会误判 stale）；
- **验收**：self-test 覆盖 setData → payload → preview → revert；另用 UI 形状的 payload 在副本上
  跑通 apply（changes=1、写回值正确、生成备份）。

### P3：随包 Python 运行时 ✅ 已完成

- 生成脚本：`bot/tools/scoring/make_python_runtime.ps1`，产物在 `bot/tools/python/`（约 **13.5 MB**）；
- 组成：`python.exe` + `python312.dll` + 标准库 `python312.zip`（已剔除 test/idlelib/tkinter/ensurepip 等）
  + `DLLs/`（已剔除 tcl/tk、sqlite、openssl、`_test*`）+ `Lib/site-packages/{openpyxl,et_xmlfile}`；
- 用 `python312._pth` 固定搜索路径；**注意 `._pth` 模式下脚本目录不会自动进 `sys.path`**，
  所以 `bot/tools/scoring/*.py` 入口都加了 `sys.path.insert(0, dirname(__file__))` 自举；
- 配置器、4 个 `.cmd` 启动器都优先用它；`bot/tools/python/` 已加进 `.gitignore`（可重新生成）。

### P4：批量编辑、撤销/重做、行内高亮（可选）

---

## 11. 风险与备选

1. **Python 依赖**：发布版已定用**嵌入式 Python**（embeddable zip），不依赖用户环境；见 10.P3。
2. **xlsx 写坏**：靠「临时文件 + 现有 reader 校验 + 备份 + 原子替换」四重保护；真坏了还有 `.backup/`。
3. **schema 漂移**：`dump` 从表头推导，新增列自动出现在 UI（只读）；已经踩过一次（`characters.xlsx` 加了「总分」）。
4. **列位置变化**：遗物/角色都按表头名定位，插列不会错位；路线三页目前按列序，改动页面结构要同步改。
5. **进程调用阻塞 UI**：必须异步 + 超时；P1 只读阶段可以先同步，P2 再异步化（建议一开始就异步）。

---

## 12. 附录

### 12.1 现有可复用资产

| 资产 | 用途 |
|---|---|
| `common.py` | 路径、Lua 转义、sync 调用、确认 |
| `route_spec.py` | 路线字段清单/解析（含 set_scalar 原地改数值） |
| `char_spec.py` | 角色列定义、四张评分规则表 |
| `*_apply.py` 的 `read_xlsx` | 生产校验（apply 时用来验临时文件） |
| `sync_scripts.ps1` | 合成 dist + luacheck（导入脚本内部已调用） |

### 12.2 错误码速查

| 码 | 含义 |
|---|---|
| 0 | 成功 |
| 2 | 参数错误 |
| 3 | 文件缺失 |
| 5 | sync 失败（xlsx 已写） |
| 6 | 校验失败（未写文件） |
| 7 | 写回失败 |
| 8 | mtime 过期（请刷新） |
| 9 | 文件被占用 |
