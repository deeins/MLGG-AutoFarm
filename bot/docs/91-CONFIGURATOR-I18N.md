# 91 · 配置器界面多语言（日本語 / English）

> 状态：**方案稿 v2（已按 2026-12-12 的决定更新），未实现。**
> 范围：`ui/QtConfigurator` 自身窗口 / 菜单 / 日志 / 弹窗 / 运行状态提示。
> 不含：游戏内 textmap（见 [89-I18N-PLAN.md](89-I18N-PLAN.md)）、评分表页（本轮明确不做）。

---

## 0. 已拍板的决定

| # | 问题 | 决定 | 影响 |
|---|---|---|---|
| 1 | 切语言是否要立即生效 | **重启生效** | 不需要 retranslate 基建，改 `buildUi` 一次即可 |
| 2 | 商品/子类/选项名字 | **加内置 ID**，名字按语言显示；允许自定义；可回读游戏真实 ID | 需要 config v3 + 名称目录 + Lua 契约调整（§4.5） |
| 3 | 评分表页 | **本轮不做** | 列头/sheet 名/校验信息都是后端中文，且角色/遗物名多语言与"源表单库"另有议题 |
| 4 | 默认语言 | **跟随系统**；`ja→日本語`、`zh*→中文`，其它回落中文 | 老用户零变化 |
| 5 | `status.json` 中文状态文本 | 待定（见 §3.3、§4.4） | 不处理则日英界面里停止原因仍是中文 |

---

## 1. 结论

1. 配置器**没有 i18n 基础**：`tr()` 出现 0 次，约 220 条界面中文硬编码。
2. 构建链路没有 lupdate / lrelease，`windeployqt --no-translations` 还扔掉了 Qt 自带翻译；
   而 `release.ps1` 不复制 `translations/`，所以 `.qm` **必须 qrc 内嵌**。
3. 走 Qt 标准方案（`tr()` → `.ts` → `.qm` → 内嵌 → `QTranslator`），不自研字典。
4. 界面文案与"游戏实体名"分开治理：
   - **界面文案**（按钮、提示、tooltip）→ `.ts`，随 exe 编译；
   - **游戏实体名**（商品/子类/模式/副本）→ **ID + 名称目录 JSON**，热加载，配置器与 Lua 共用。
5. 评分表页不做，省掉约 65 条文案和列头映射。
6. 工程量：**4.5～5.5 人天**（不含 ID 方案之外的 Lua 重构与翻译润色）。

---

## 2. 现状盘点（证据）

（统计口径：单行内含汉字的字符串字面量条数。）

| 文件 | 含中文的字面量 | 面向用户 | 处理 |
|---|---|---|---|
| `src/MainWindow.cpp` | 123 | 是（主界面全在这里） | `tr()` |
| `src/ScoringClient.cpp` | 20 | 是（缺 Python 的诊断） | `tr()` |
| `src/ScoringModel.cpp` | 18 | 评分表页，本轮不动 | 跳过 |
| `src/ScoringDelegate.cpp` | 2 | 评分表页，本轮不动 | 跳过 |
| `src/ScoringPage.cpp` | 55 | 评分表页，本轮不动 | 跳过 |
| `src/Config.cpp` | 49 | **否**（默认配置数据） | 不翻，改 ID 方案（§4.5） |
| `src/main.cpp` | 22 | 否（`--selftest` 自测） | 不动 |
| **合计** | **289** | 本轮实际要翻约 **145** 条 | 其余是数据/自测/评分表 |

构建与打包：

- 真实入口 `ui/QtConfigurator/build.bat`（`tools/release.ps1:367` 调它），`CMakeLists.txt` 是旁路。
- `build.bat:60` `windeployqt --no-translations`；`release.ps1:394-409` 只拷 exe/dll/`platforms`/`styles`。
- `res/theme.qss:4` 写死 `font-family: "Microsoft YaHei UI", "Segoe UI"`，覆盖 app 字体。

---

## 3. 字符串分三类，分别处理

### 3.1 界面文案（翻译）

按钮、标题、tooltip、弹窗、日志窗口、状态提示 —— 全部 `tr()`，进 `.ts`。

### 3.2 游戏实体名（ID + 目录，不硬编码翻译）

当前 `config.json` 里的名字**同时是文案和键**，被 Lua 直接使用：

| 字段 | 用途 | 证据 |
|---|---|---|
| `items[].name` | 与游戏内商店名做规范化 + 包含匹配 | `bot/scripts/maze/20_shop.lua:121-133` |
| 同上 | `status.json.itemMeta` 的 key（配置器"当前持有"列） | `MainWindow.cpp:1187`、`:1210`；`Runner.cs:2219-2224` |
| `daily[].name`（子类） | `SHOP_TRACK` 的 key | `20_shop.lua:888` |
| `params[loops_mode].value` | Lua 用 `mode:find("目标")` 判模式 | `20_shop.lua:875-878` |

这些**不能靠翻译**。按决定 #2 改为 `id` 作键、名字只作显示（§4.5）。

顺带修掉一个老 bug：用户双击重命名商品后，Lua 按名字匹配就会失效；
改成 ID 匹配后重命名不再影响刷取。

### 3.3 运行期状态文本（待定）

`bot/dist/status.json` 的 `stop` / `notice` / `hint` 由 Lua/C# 直接写中文
（如 `60_scout.lua:114`「首战连续失败达到上限…」），配置器只负责显示。
底部状态栏、"自动化已停止"弹窗里的**原因**都属于这一类。

三种选择：

1. **不管**（推荐首版）：界面翻好，但停止原因仍是中文。日/英用户能看懂按钮，看不懂原因。
2. **加 code**：bot 追加 `stopCode` / `stopCodeArgs`，配置器按 code 出本地化文案，
   旧字段作为兜底原文；改动在 Lua + C# + 配置器三处，约 1 人天。
3. **只翻固定提示**：`hint` 里的固定句式走 `tr()`，`stop` 保持原样。

---

## 4. 方案

### 4.1 技术选型

| 方案 | 结论 |
|---|---|
| **Qt 标准 `tr()` + `.ts` + `.qm` + `QTranslator`** | **采用**。`lupdate` / `lrelease` 在 `D:\QT\6.12.1\msvc2022_64\bin\` |
| 自研 JSON 字典 | 否（复数/占位符/缺键全要自己实现） |
| 运行时读 `translations/*.qm` | 否（发布包不复制该目录） |

### 4.2 产物

```
ui/QtConfigurator/
  i18n/af_ja.ts  af_en.ts        # 入库
  i18n/af_ja.qm  af_en.qm        # 建议入库，构建不依赖 Linguist
  i18n/qtbase_ja.qm              # 从 Qt 安装目录拷入（130 KB），本地化 QMessageBox 按钮
  res/i18n.qrc                   # 全部内嵌
bot/dist/catalog/shop_catalog.json   # 实体名目录（配置器 + Lua 共用，热加载）
```

### 4.3 语言选择

- 首启：`QLocale::system()` → `ja` → 日本語；`zh*` → 中文；其它 → 中文。
- 记住选择：`QSettings`（**不要写进 `config.json`**：`ConfigStore::save()` 整份重写会丢未知键，
  且那是随包分发的运行数据）。`main.cpp` 里先设 `setOrganizationName()`。
- 入口放**标题栏右侧**一个「日本語 / 中文 / English」下拉或菜单按钮
  （底部栏已经塞了 7 个控件，再放会挤）。
- 切换后写设置并提示「重启后生效」，不动运行时状态。
- 顺带解决命名混淆：底部现有「文本」下拉是**游戏文本版本**，改名「游戏文本」；
  新增的界面语言叫「界面语言」。

### 4.4 文案改造规则

- `QStringLiteral("开始")` → `tr("开始")`。
- 文件作用域函数（`MainWindow.cpp:97` `catName()`）用
  `QCoreApplication::translate("MainWindow", "每日")`。
- 已用 `.arg()` 的模板整条包 `tr()`，不要拼半句。
- 富文本弹窗（`MainWindow.cpp:1377-1412`）整段 HTML 作为一个条目，翻译里保留标签。
- 英文复数用 `%n`。
- 约 20 条 tooltip 也要翻。

### 4.5 ID 方案（决定 #2 的落地）

**分层**：`id`（稳定键） → `name`（可自定义显示名） → 名称目录（多语言 + 游戏 mid）。

`config.json` v3（只加字段，不改类型）：

```json
{
  "version": 3,
  "dungeons": [{
    "id": "maze", "name": "迷宫探索",
    "params": [
      { "key": "loops_mode", "label": "刷取模式", "type": "cycle",
        "value": "目标完成",
        "options":   ["固定次数", "目标完成"],
        "optionIds": ["fixed", "until_done"] }
    ],
    "shop": {
      "daily": [{
        "id": "daily.report_1", "name": "技能报告I",
        "items": [
          { "id": "daily.report_1.clever", "name": "机敏技能报告Ⅰ", "enabled": true, "percent": 34 }
        ]
      }]
    }
  }]
}
```

- `id` 是稳定键，`name` / `value` 仍是中文 canonical（Lua 现在的匹配继续有效）。
- **显示**按 `id` 查目录，`name` 只用于"用户改过的自定义名"和兜底。
- 若某个配置项没有 `id`（老配置），按 (分类, 子类名, 商品名) 三元组迁移补上。
- `shop_catalog.json`：

```json
{
  "version": 1,
  "items": {
    "daily.report_1.clever": {
      "zh": "机敏技能报告Ⅰ", "ja": "機敏技能報告Ⅰ", "en": "Clever Skill Report I", "mid": 0
    }
  },
  "subs":  { "daily.report_1": { "zh": "技能报告I", "ja": "スキルレポートI", "en": "Skill Report I" } },
  "modes": { "fixed": { "zh": "固定次数", "ja": "回数指定", "en": "Fixed count" },
             "until_done": { "zh": "目标完成", "ja": "目標達成まで", "en": "Until goals met" } }
}
```

- **显示优先级**：用户改过 `name` → 显示 `name`；否则 `catalog[lang]`；再否则 `name`/`id`。
- **匹配优先级（Lua）**：`catalog id → mid`（有就用，完全语言无关）→
  规范化中文名 → TextMap 归一后的名字（兜底）。
- **迁移**：`load()` 时若 `version < 3`，按 (分类, 子类名, 商品名) 三元组查目录补 `id`；
  查不到就保留 name、`id` 留空（当作自定义项）。不要按名字单独匹配 ——
  「圣遗物【暴击率】」在物理/EN/敏捷三个子类下同名。
- **`itemMeta` 不用改 C#**：键仍是 `ShopRow.Name`（已过 `TextMap.Canon`），
  配置器用目录的 `zh/ja/en → id` 反查后再显示。
- 目录热加载：配置器启动读一次；Lua 侧按现有热加载机制读。

未知项：调装商店的 daily/equipment 卡片**目前拿不到 mid**
（`ShopRelicsDump()` 只覆盖迷宫内遗物图标，`Runner.cs:1252-1319`）。
需要单独探测 `TuneUpStoreCard` 组件字段，拿不到就退化为名字匹配。

#### 4.5.1 兼容性：不能直接把 `options` 改成对象

插件侧 `Config.cs` 是强类型反序列化：

- `CfgItem` 没有 `id` 字段（未知字段会忽略，**加字段是安全的**）；
- 但 `CfgParam.options` 是 `List<string>`（`Config.cs:48`），
  若改成 `[{ "id": …, "value": … }]`，**旧 DLL 读新配置会整体反序列化失败**
  （`CfgLoader.Load` 捕获后返回 null，`Config.cs:103-116`），bot 直接不工作。

所以分两步走：

| 步骤 | 配置 | 兼容性 |
|---|---|---|
| **v3（先做，推荐）** | 只**新增**字段：`items[].id`、`subs[].id`、`params[].optionIds`（与 `options` 平行的数组），`value` 仍是中文 | 旧 DLL 完全能读（未知字段忽略），旧配置也能读 |
| **v4（收口）** | `options` 改对象、`value` 存 id | 必须插件 + 配置器 + Lua 同步升级，升级顺序敏感 |

v3 已经能实现"名字换语言"：显示层用 `id`（没有则 `value`）查目录，
Lua 侧逐步改成 `id → mid/中文名`。等全链路稳定后再考虑 v4。

#### 4.5.2 v3 / v4 的形态与匹配链

v4 之后 config 里**只剩 id**（`name` 只在用户改过名时作为可选覆盖保留）：

```json
{ "id": "daily.report_1.clever", "enabled": true, "percent": 34 }
```

目录里一条记录不止"一组本地化字符串"，还有真实 ID 和别名：

```json
"daily.report_1.clever": {
  "zh": "机敏技能报告Ⅰ",
  "ja": "機敏技能報告Ⅰ",
  "en": "Clever Skill Report I",
  "mid": 4002,
  "aliases": ["机敏技能报告I"]
}
```

| | v3 | v4 |
|---|---|---|
| 商品条目 | `id` + `name`（中文） | 只有 `id`（+ 可选自定义 `name`） |
| cycle 选项 | `options`（中文）+ 平行 `optionIds` | `options` 对象 / `value` 存 id |
| 显示 | `id`→目录，`name` 兜底 | `id`→目录，自定义 `name` 覆盖 |
| 匹配 | id→mid → 中文名 → 自定义 name | id→mid → 当前语言名/别名 |
| 旧 DLL 读新配置 | 能（忽略未知字段） | **不能**（`options` 类型变了，整体解析失败） |

**匹配不是"两种方式二选一"，是一条降级链**（v3 / v4 顺序相同，v3 多一级）：

1. `id` 有 `mid` → 按 mid 匹配（语言无关，最稳）；
2. `id` 无 `mid` → 用目录里**当前游戏语言**的名字，经 TextMap 归一后匹配；
3. 都不行 → 用 config 里的自定义 `name`（v3），v4 直接报"未匹配"。

边界规则：**mid 可用但没匹配上时，不要静默回落名字**。这通常意味着目录里的 mid 错了
或游戏版本变了；静默回落会把问题藏起来。应记一条 warning 到日志/未映射清单。

### 4.6 字体

- `theme.qss` 的 `QWidget` 规则里删掉 `font-family`（保留 `font-size`），
  改在 `main.cpp` 用 `QFont::setFamilies()` 按语言设首选。
- 首选链：zh `Microsoft YaHei UI` / ja `Yu Gothic UI`+`Meiryo UI` / en `Segoe UI`；
  **三种都要带 CJK 兜底**（商品名、评分表内容仍是中文）。
- 日志窗口的等宽字体单独保留。

### 4.7 布局（英文会长 30–50%）

| 位置 | 现值 | 风险 |
|---|---|---|
| 左侧导航 | 固定 210 | 英文副本名挤 |
| 底部「文本」下拉 | 固定 124 | `Auto (recommended)` 放不下 |
| 开始 / 暂停 / 日志 | 96 / 96 / 72 | 日文「一時停止」偏紧 |
| 参数标签 | 固定 80 | `Loop count / limit` 截断 |
| 商品表头 | 62 / 120 / 84 / 56 | `Current level / owned` 截断 |
| 底部栏高 | 46 | 日文字形更高 |
| 最小窗口 | 940×620 | 英文建议 1000×640 |

统一改 `setMinimumWidth()` + `QFontMetrics` 计算，或参数区改 `QFormLayout`。
改完用 `--shot` 出三语言 × 两尺寸截图。

---

## 5. 术语表（已按真实英文 UI 校正）

> 2026-12-12 抓到的英文调装商店界面（`textmap_unmapped.txt`）给出了官方英文名，
> 之前的猜测（Holy Relic / Dragon Palace Ore）是错的，以此表为准。

| 概念 | 中文 | English（游戏内实际） | 日本語 |
|---|---|---|---|
| 遗物 | 遗物 | Relic | 遺物 |
| 圣遗物 | 圣遗物 | **Artifacts** | 聖遺物（待 DMM 确认） |
| 龙宫矿 | 龙宫矿 | **Tatsumiya Ore** | 龍宮鉱 |
| 调装商店 | 调装商店 | **Tune-up** | 調装（待 DMM 确认） |
| 强化 | 强化 | Power-up | 強化 |
| 完成 | 完成 | Done | 完了 |
| 倍率 | 倍率 | Multiplier | 倍率 |
| 每日 / 类型装备 / 采掘 | 每日 / 类型装备 / 采掘 | Daily / Type Gear / Mining | デイリー / タイプ装備 / 採掘 |
| 助战 | 助战 | Helper | 助っ人 |
| 评分表 | 评分表 | Score Tables | スコア表 |
| 副本 | 副本 | Quest | クエスト |
| 开始 / 暂停 / 停止 | 开始/暂停/停止 | Start / Pause / Stop | 開始 / 一時停止 / 停止 |

日文请优先复用 `bot/dist/textmap/jp.json` 已有用词，避免配置器和游戏里两个词指一件事。

---

## 6. 附：调装界面新增未映射文本（80 条）分析

`bot/dist/textmap/textmap_unmapped.txt` 在 12-12 04:10 更新到 80 条：

| 界面 | 条数 |
|---|---|
| `Maze/TuneUpStore` | **49** |
| `MazeSearchResult` | 24 |
| `Battle Component` | 6 |
| 其它 | 1 |

**顺带确认了 89 文档的待确认项**：英文客户端的 UI 路径与简中完全一致
（`GameUi/Maze/TuneUpStore/...`），所以组件路径匹配不受语言影响，只有文本变。

49 条里真正该进 `en.json` 的只有约 20 条分类/子类/商品名，其余是动态串或装饰文本：

### 6.1 需要补进 `en.json`（exact）

| English | 归一目标（简中 canonical） |
|---|---|
| Daily | 每日 |
| Type Gear | 类型装备 |
| Artifacts | 圣遗物 |
| Mining | 采掘 |
| Skill Report I / II | 技能报告I / 技能报告II |
| Disk / Unit | 磁盘 / 单元 |
| Physical / EN / Agile | 物理型 / EN型 / 敏捷型 |
| Clever Skill Report I | 机敏技能报告Ⅰ |
| Comical Skill Report I | 逗趣技能报告I |
| Cute Skill Report I | 可爱技能报告I |
| Shy Skill Report I | 害羞技能报告I |
| Smart Skill Report I | 聪慧技能报告Ⅰ |
| Aggressive Skill Report I | 勇猛技能报告I |
| Phys. Type Jet Engine / Battery / Actuator / Sensor | 物理型装备：喷气发动机 / 物理型专用电池 / 物理型装备驱动器 / 物理型装备传感器 |
| EN Type Jet Engine / Battery / Actuator / Sensor | EN型装备：喷气发动机 / EN型专用电池 / EN型装备驱动器 / EN型装备传感器 |
| Tune-up | 调装商店 |
| Power-up | 强化 |
| Done | 完成 |
| Multiplier | 倍率 |
| Info | 详情 |

还缺（未抓到，需要再开对应页面）：`敏捷型` 四件装备、`圣遗物【…】` 五项、
技能报告 II 六项。

### 6.2 不要塞进 textmap 的部分

- `Lv159/160`、`LvMAX`、`MAX`：`ShopScreen.cs:29,107` 已有正则，直接支持。
- `Power-up x0/x1`、`Max`：路径在 `UpgradeButtonContainer/` 下，
  `ShopScreen.cs:131` 已经按路径忽略，不需要映射。
- `ATK＋7200` / `HP＋3680`：路径 `StatusAnimationUi`，**不是**按钮也不是名字，
  但 `ShopScreen.cs:133` 的 `if (row.Name.Length == 0) row.Name = s;` 可能把它当商品名 ——
  这是既有隐患，建议加路径过滤，比补表干净。
- `Powers up skills.\nA tablet…`（`ItemInfo/Description`）、`MazeSearchResult` 的
  `Lost Rewards` / `CLEAR BEST RECORD` / `Threat Level` 等：纯展示，规则不依赖。
- `x3` / `NONE` / `Enemy` / `Player` / `Boss` / `01/<size=28>10</size>`：噪声。

### 6.3 两处 C# 逻辑的英文缺口（textmap 解决不了）

1. `ShopScreen.cs:31` `HoldRe` 只认中文 `持有数|所持数|…`。
   英文 `Stock: 145` 不匹配 → `row.Held = -1`、`row.Detail` 为空 →
   **配置器"当前持有"列显示 `—`**，每日购买成功判定也会退化。
   **注意**：`Stock` 到底是"持有数"还是"剩余库存"要先跟中文界面对照确认，
   语义搞错会把每日购买判成成功/失败。
2. `ShopScreen.cs:161-188` `DailyRemaining()` 只认
   `今日购买次数 / 本日の購入回数`；英文是 `Today's Limit: 24/24` 和
   `Purchase Limit - Normal Area: 24`。前者分子是"剩余"还是"已用"需要确认
   （中文格式里分子是"可购买次数"，代码却算 `limit - used`，两边口径要一起对）。

建议直接改 C# 正则（加 `stock:\s*([\d,]+)`、`today'?s limit:\s*(\d+)\s*/\s*(\d+)`），
不要靠 textmap 硬替换，因为语义判断在代码里。

---

## 7. 阶段与工作量

| 阶段 | 内容 | 估时 |
|---|---|---|
| P0 | `I18n` 模块、`i18n.qrc`、`build.bat` 加 `lrelease`、标题栏语言入口、QSettings、系统语言检测 | 0.5–1 d |
| P1 | `MainWindow.cpp` 123 条 + tooltip + 两个弹窗 + 日志窗口 + `ScoringClient` 诊断 | 1 d |
| P2 | 布局固定宽度改造 + 字体链 + 三语言截图回归 | 0.5 d |
| P3 | ja / en 翻译与校对（按 §5 术语表） | 0.5 d |
| P4 | ID 方案（配置器侧）：config v3、目录、迁移、显示 | 1 d |
| P5 | ID 方案（Lua 侧）：按 id/mid 匹配、`SHOP_TRACK`、`loops_mode` | 1–1.5 d |
| P6 | textmap 补 en.json + C# 的 `Stock` / `Today's Limit` 正则 | 0.5 d |
| P7 | （可选）`status.json` 加 code，本地化停止原因 | 1 d |
| P8 | 发布：README / release notes / 截图 | 0.5 d |

P0–P3 可独立先发（界面日英），P4–P6 是数据层。

---

## 8. 验收

- [ ] `lupdate` 后 `.ts` 无 `<unfinished>`（本轮范围）。
- [ ] 日/英下主界面、日志窗口、QMessageBox、停止弹窗无残留中文（游戏数据除外）。
- [ ] `QMessageBox` 的 OK / 取消跟界面语言（`qtbase_ja.qm`）。
- [ ] 切语言前后 `config.json` 内容不被文案污染（只允许 version 升级带来的 id 写入）。
- [ ] 旧 v2 配置升级到 v3 后，启用状态 / 占比 / 目标等级全部保留。
- [ ] 改名后的商品仍能正常购买（ID 匹配）。
- [ ] 1120×740 与 1000×620 下三语言无截断。
- [ ] `--selftest` 全 PASS。

---

## 9. 待确认

1. `status.json` 的中文停止原因，这轮做不做（P7）？
2. `Stock:` 在英文调装界面的语义（持有数 / 剩余库存）与 `Today's Limit` 的分子口径。
3. 名称目录放在 `bot/dist/catalog/` 还是 `bot/data/`？（前者随包分发，后者像源表）
4. 日文实体名（商品/子类）没有真实样本，是否需要等 DMM 抓取后再翻；
   否则先用"机敏技能报告Ⅰ"这类中文 + 少量直译，后续再替换。

---

## 10. 实现进度（2026-12-12）

### 已完成（已编译 + 三语言截图验证）

- **P0 基建**：`src/I18n.h/.cpp`（语言列表、系统检测、`.qm` 安装、字体链）；
  `--lang zh|ja|en` 逃生参数；`build.bat` 增加 `lrelease` + `qtbase_*.qm` 拷贝，
  `mkres.ps1` 生成 `i18n.qrc` 并打进 exe（`.qm` 不进源码树）。
- **P1 文案**：`MainWindow.cpp` 全部界面文案 `tr()`（`.ts` 108 条，日/英 108/108）；
  标题栏语言按钮（中/日/EN）+ 重启提示；`QMessageBox` 按钮随语言。
- **P2 布局**：参数标签改最小宽度；游戏文本下拉按内容自适应；
  最小窗口 1000×620；三种语言 × 1120×740 / 1000×620 截图无截断。
- **P4（配置器侧，config v3）**：`items[].id` / `subs[].id` / `params[].optionIds`；
  `bot/dist/catalog/shop_catalog.json`（商品/子类/模式/分类的名称目录）；
  旧 v2 配置在 `load()` 时按 (分类, 子类名, 商品名) 自动补 id（幂等）；
  显示按 id 查目录、改过名的商品仍显示自定义名；存回 config 的 name/value 不变，
  Lua 侧现有按中文名的匹配不受影响。
- 发布链路：`release.ps1` 新增 `Sync-Catalog` 与必需文件校验；
  `tools/common.ps1` 的源码范围加入 `bot/dist/catalog/*.json`。
- **英文每日商品无法购买（2026-12-12 修复）**：英文界面写的是
  `Today's Limit: 24/24`，`daily_available()` 只认 `今日购买次数`，读不到次数
  （返回 -1）就整类跳过。已补 `en.json`：`Today's Limit` / `Stock:` 的 replace，
  以及每日/装备商品名的 exact；配置器「当前持有」改为按目录里的中/日/英名
  逐个匹配 `itemMeta`，不再只认中文键。
  用 `.tmp/textmap-test`（真实 `TextMap.cs` 编译）验证过归一结果。
  另：英文把「更新盘」写作 **`Update Disc`**（Disc 不是 Disk），漏映射会导致
  Disk 子类整项买不到；`Update Disk` / `Update Disc` 两条都保留。
- **繁中每日商品（2026-12-12 修复）**：繁中把磁盘/单元写作「更新磁碟」「更新單元」，
  而 Lua 的繁体 gsub 表只有 報告/機敏/聰慧/可愛/專用/電池…，没有 磁碟→磁盘、單元→单元，
  所以这两项分配了次数却买不到。`zh-tw.json` 已补 exact（更新磁碟/更新盤/更新單元）
  与 replace（磁碟/單元/持有數/報告/機敏/聰慧/可愛/專用/電池/驅動器/傳感器/噴氣/發動機）。

### 两个坑

1. `mkres.ps1` 必须保持**纯 ASCII**：PS 5.1 按 ANSI 解码，中文注释会吃掉换行，
   导致 `i18n.qrc` 没生成、翻译静默不生效。
2. 语言设置最早用 `QSettings` 写注册表，在受限令牌/沙箱里 `setValue` 返回
   `AccessError`，表现为「选中文 → 重启 → 还是英文」。已改为
   `ui-language.txt`（exe 同目录，失败退 `AppConfigLocation`），读取顺序：
   文件 → 注册表 → 系统语言。排查看 `QSettings::status()` 是否为 1。

### 仍未做

- **Lua 侧按 id/mid 匹配**（P5）：现在仍按中文名，改名后刷取会失效；
  `SHOP_TRACK` / `loops_mode` 也还没换成 id。
- 评分表页全部文案（决定 #3 暂缓）。
- `status.json` 的中文停止原因（§3.3，未决定 P7）。
- 英文客户端 `Stock:` / `Today's Limit` 的 C# 正则（§6.3）。
- 日文商品名是暂定直译（目录里 `_provisional: ["ja"]`），等 DMM 抓取校正。
