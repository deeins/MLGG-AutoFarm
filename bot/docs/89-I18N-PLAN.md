# 89 · 多语言 UI 适配方案（繁體中文 / English / 日本語）

> 状态：**方案稿，未实现**。当前只做设计，避免和另一个 AI 的实现改动冲突。
>
> 目标：在**不依赖角色名/遗物名**的前提下，把 UI 文字归一成规则认识的官方简体中文；
> 新增繁體中文、English 两套 profile，并补齐日文遗漏。
>
> 角色、遗物、路线、支援的**唯一键**继续用 `masterId` / 路径 / 枚举 ID；
> `textmap` 只处理 UI 文本，不处理 MasterData 实体名。

---

## 1. 结论先行

当前架构已经具备多语言基础：

- 角色/遗物：按 `masterId` 查表，名字随语言变不影响评分；
- 路线卡：按 `BATTLE / REST / EVENT / HELP / BOSS` 等英文枚举识别，不是 UI 文案；
- 界面识别：按组件路径，不按文字；
- 规则/Lua/商店：写死的是**官方简体中文**，由 `TextMap.Canon()` 在扫描后、匹配前归一化。

所以新增语言的主要工作是：

1. 补 `textmap` 表（UI 按钮、标题、toast、商店/结算/事件/外援等）；
2. 扩展 `TextMap` 的归一化能力（大小写、全半角、空白、漏词检测）；
3. 清理少数**仍按名字/中文硬编码**的逻辑；
4. 给配置器加语言选项；
5. 做逐界面覆盖测试。

**不需要**为角色/遗物名做三套翻译表。

---

## 2. 语言矩阵

| Profile | 状态 | 用途 | 主要来源 |
|---|---|---|---|
| `official-cn` | 已有 | 官方简体中文，基准 canonical | 现有 |
| `jp` | 已有，需补漏 | 日文原版 / DMM | DMM 客户端抓取 |
| `fan-cn` | 已有 | 第三方汉化 UI | MuvluvMod 等 |
| `zh-tw` | **新增** | 繁體中文 UI | 繁中客户端/补丁抓取 |
| `en` | **新增** | English UI | 英文客户端抓取 |
| `custom` | 已有 | 用户补词，最后应用 | 用户 |

`auto` 继续合并所有表；但英文/繁中需要防止把路线枚举（`BATTLE` 等）误映射成中文。

### 2.1 已确认的支持范围

| 客户端 | 官方语言 | 说明 |
|---|---|---|
| Steam | 简体中文 / 繁體中文 / English | 三种 UI 都可以直接用 Steam 客户端抓取 |
| DMM | 日本語 | 需要 DMM 版才能拿到日文 UI 样本 |
| e 服免安装 | 日本語 | 可作为日文对照，但不作为主要来源 |

日文不再要求 Steam 提供；繁中/英文不需要 DMM。

### 2.2 其他语言

其他语言（韩文、法文等）不纳入本轮实现，由其他开发者按同一 schema 增加：

```text
bot/dist/textmap/<id>.json
```

只要 `auto` 能加载、`exact/replace` 能归一成官方简体中文即可；不需要改 C#。
配置器后续可以动态列出 `textmap/*.json` 的 `name`，而不是写死下拉项。

---

## 3. TextMap 引擎需要补的能力

当前 `TextMap.cs` 只有：

- `exact` 整串匹配；
- `replace` 子串替换；
- `anchors` 预留但未参与匹配；
- `NoteMiss` 只检测日文假名，英文/繁中漏词不会进 `textmap_miss.txt`；
- `replace` 区分大小写；
- 没有全半角/空白归一化。

### 3.1 Profile 结构扩展

建议每个 JSON 增加可选字段：

```json
{
  "id": "en",
  "name": "English",
  "priority": 40,
  "anchors": ["Quest Start", "Defeat", "Owned"],
  "ignoreCase": true,
  "normalizeWidth": true,
  "normalizeWhitespace": true,
  "passthrough": ["BATTLE", "REST", "EVENT", "HELP", "BOSS", "SHOP", "QUEST", "TURN", "HP", "EX", "PP", "AP"],
  "exact": {
    "Quest Start": "开始关卡",
    "Defeat": "战斗失败"
  },
  "replace": [
    { "from": "Owned", "to": "持有数" }
  ]
}
```

字段含义：

- `ignoreCase`：英文查表/替换前统一小写；
- `normalizeWidth`：全角字母数字转半角；
- `normalizeWhitespace`：连续空白/换行归一；
- `passthrough`：这些词原样返回，不参与 exact/replace；
- `anchors`：用于 `auto` 识别、覆盖检查、排障；不直接参与替换。

### 3.2 匹配顺序

```text
raw
 -> StripRichText / Trim / NormalizeWidth / NormalizeWhitespace
 -> passthrough? 直接返回
 -> exact（整串）
 -> replace（长串优先）
 -> 返回 canonical
```

注意：

- `replace` 必须按 `from.Length` 降序，避免 `購入` 抢先拆 `購入回数`；
- `exact` 命中后不再跑 `replace`，避免二次破坏；
- `passthrough` 要在 exact/replace 之前判断；
- 英文 `ignoreCase` 只影响查表键，不影响输出 canonical。

### 3.3 漏词检测

当前 `NoteMiss` 只看假名，English/繁中不会产生遗漏报告。建议增加**覆盖模式**：

```text
当 textmap_coverage=1（或配置器勾选“文本覆盖检查”）：
  对每个 raw UI 文本：
    - 若 exact 未命中且 replace 后仍等于原文（或仍含该语言特征）
    - 记录 raw + path + profile
  写入 textmap_unmapped_<profile>.txt
```

比“只查假名”更可靠：

- 日文：仍可用假名/汉字混合判断；
- 繁中：用“繁中特征字 + 未命中 exact”判断；
- 英文：用“含拉丁字母 + 不在 passthrough + 未命中 exact”判断，但会产生 `HP/EX` 等噪声，需 allowlist。

更简单的工程做法：

- 在 `TextMap.Canon(raw, path)` 里记录所有 `exact` 未命中的 raw；
- 由离线脚本按语言过滤；
- `textmap_miss.txt` 只作为辅助，不作为唯一覆盖依据。

### 3.4 `anchors` 的用途

当前 `anchors` 未用。建议用于：

- `auto` 时判断当前 UI 更可能是哪种语言（只做日志/诊断，不强制切换）；
- 覆盖检查：某个语言的关键锚点从没命中，说明抓取不完整；
- 启动日志打印 `detected=jp,en,...`，方便排障。

不要用 anchors 自动切换 profile 并影响实际匹配；`auto` 仍然合并所有表，避免误判。

### 3.5 字体与“自动匹配”

**字体不参与解析，也不需要解析。**

- 插件读的是 `TMP_Text.text` / `Button.Label` 的字符串，不是字形或字体文件；
- `auto` 不是“识别字体后自动选表”，而是**同时加载所有 profile**；
- 日语之前能用，是因为 `jp.json` 里有假名/日文按钮的 `exact/replace`，不是因为字体；
- 英文/繁中只要 Unicode 文本正确，游戏字体由游戏自己处理，插件不用换字体；
- 如果想做语言诊断，优先用 `anchors` 文本（如 `開始關卡` / `Quest Start` / `クエスト開始`），不要依赖 `TMP_FontAsset.name`；
- 字体资产名在不同平台/版本可能共用或回退，作为匹配依据不稳定。

可选的诊断字段（只记录，不参与决策）：

```text
text_items() 里附带 font=当前 TMP_FontAsset.name
```

用于排查“字体缺字/fallback”，不要用它判断语言。

---

## 4. 日文适配（先补漏，不重做）

### 4.1 现有覆盖

`jp.json` 当前 84 条 `exact` + 8 条 `replace`，覆盖：

- 开始关卡、剧情、无语音、胜利/败北；
- 所持数、购买次数、强化/购买；
- 返回/确认/取消/下一步/跳过/关闭；
- 挑战次数、休息、恢复、攻击/防御/速度/技能；
- 遗物、龙宫矿、装备、圣遗物、技能报告；
- 部分采掘效率商品。

### 4.2 已知遗漏

DMM 的 `textmap_miss.txt` 已记录：

```text
最大HPアップ
こねこねこねこねこねこねこ
メインクエストクリアやバトルシミュレートを...LVアップ！
<sprite=5>指揮官ランク
ホームへ
戦闘レポート
クリア報酬
2-23クリアで獲得！
メインクエスト
クリア編成確認
お任せ編成
助っ人編成可能
助っ人
メインクエスト【NORMAL】 2-22
```

需要补：

- 结算页：`ホームへ`、`戦闘レポート`、`クリア報酬`、`2-23クリアで獲得！`、`指揮官ランク`、`最大HPアップ`；
- 主线：`メインクエスト`、`メインクエスト【NORMAL】 2-22`；
- 编队：`クリア編成確認`、`お任せ編成`、`助っ人編成可能`、`助っ人`；
- 通用按钮：`はい`、`いいえ`、`決定`、`OK`、`ホーム`、`離開`、`リタイア`；
- 商店/事件/遗物/外援界面还需要单独抓取，不能只靠战斗结算的 miss 文件。

### 4.3 日文测试范围

- 标题/首页；
- 主线关卡/关卡准备；
- 战斗/结算/失败；
- 迷宫主页/区域选择/路线/遗物/事件/休息；
- 迷宫内商店/调装商店；
- 外援决策/编成；
- 弹窗/确认/取消/中断探索。

DMM 客户端是日文来源；e 服 UI 也是日文，可用于对照。

### 4.4 注意

- **不要把路线枚举 `BATTLE/REST/EVENT/HELP` 映射成中文**；
- `敗北` 已有，但 `DEFEAT` 由 `TextMap.IsDefeat` 处理；
- `textmap_miss.txt` 只覆盖“含假名”的文本，日文汉字词（如 `所持数`）不会自动列出，仍需逐界面抓取。

---

## 5. 繁體中文适配

### 5.1 目标

把繁體 UI 归一成**官方简体中文** canonical，规则/Lua 不改。

### 5.2 表结构

新增 `bot/dist/textmap/zh-tw.json`：

```json
{
  "id": "zh-tw",
  "name": "繁體中文",
  "priority": 30,
  "anchors": ["開始關卡", "戰鬥失敗", "持有數"],
  "exact": {
    "開始關卡": "开始关卡",
    "戰鬥失敗": "战斗失败",
    "持有數": "持有数"
  },
  "replace": [
    { "from": "龍宮礦", "to": "龙宫矿" }
  ]
}
```

### 5.3 生成方式

1. 抓取繁中 UI 的 raw 文本 + path；
2. 用 OpenCC `t2s` 生成候选简体；
3. **只对 UI 文案**做候选，不处理 MasterData 实体名；
4. 用 `official-cn.json` 的 canonical 值校对；
5. 人工复核游戏术语：`遺物/聖遺物/龍宮礦/調裝/外援/助戰/編成/出擊/撤退` 等；
6. 不能只做字符转换：`選項/選項卡`、`確定/確認`、`購買/購入` 等词在不同界面可能不同。

### 5.4 繁中特有风险

- 繁中/简中可能共用汉字，漏词检测不能只看“是否含繁体字”；
- 建议用**逐界面 raw 清单**，不要只依赖自动转换；
- 全角标点、`「」`、`，`、`！` 需要 exact 或 replace；
- 繁中按钮可能是 `確定`，简中 canonical 是 `确认`，必须显式映射。

---

## 6. English 适配

### 6.1 目标

把英文 UI 归一成官方简体中文 canonical；路线枚举保持英文。

### 6.2 表结构

新增 `bot/dist/textmap/en.json`：

```json
{
  "id": "en",
  "name": "English",
  "priority": 40,
  "anchors": ["Quest Start", "Defeat", "Owned"],
  "ignoreCase": true,
  "normalizeWidth": true,
  "normalizeWhitespace": true,
  "passthrough": ["BATTLE", "REST", "EVENT", "HELP", "BOSS", "SHOP", "QUEST", "TURN", "HP", "EX", "PP", "AP"],
  "exact": {
    "Quest Start": "开始关卡",
    "Defeat": "战斗失败",
    "Owned": "持有数"
  },
  "replace": [
    { "from": "Challenge Count", "to": "挑战次数" }
  ]
}
```

### 6.3 英文特有风险

- **大小写**：`Quest Start` / `QUEST START`，需要 `ignoreCase`；
- **全角/半角**：`ＨＰ`、`％`、`ｘ３`，需要 width 归一；
- **动态文本**：`2-23 Clear Reward`、`Lv.107`、`x3`、`3 times`，用 replace；
- **单复数**：`1 time` / `2 times`，用 replace 或只匹配稳定部分；
- **标点/撇号**：`’` `'`、`…`、`！`；
- **路线枚举**：`BATTLE/REST/EVENT/HELP` 必须 passthrough，否则 `read_route_cards` 会失效；
- **英文按钮可能是全大写**，case-insensitive 后统一；
- **不要把 `DEFEAT` 映射掉**，`IsDefeat` 需要它。

### 6.4 英文测试范围

和日文相同，但重点：

- 主线/关卡准备/结算；
- 迷宫路线/遗物/事件/休息；
- 商店（购买/强化/持有数/今日次数）；
- 外援/编成；
- 弹窗/确认/取消/返回。

---

## 7. 非 UI 文本依赖审计

这些不是 `textmap` 能完全解决的，需要单独改：

### 7.1 商店商品名（重点）

`ShopRow.Name` 来自 UI 文本，`70_shop_floor.lua` / `score_relic` 会用名字和关键词：

```lua
t:find("恢复") / "回复" / "治疗" / "生命核心" / "完全恢复" / "活力核心"
```

在日文/繁中/英文下会失效。已确认商店/遗物/角色都能从组件或内存拿到 ID，所以：

- **优先**：C# `ShopRow` 增加 `MasterId`，用 ID 查 `RELIC_SCORE_BY_MID` / `RELIC_TAGS_BY_MID`；
- 角色、遗物、商店商品都不做 per-language 名字表；
- 只有确实读不到 ID 的旧组件，才保留少量名字兜底。

实现时优先验证 `TuneUpStoreCardComponent` / `MazeShop` 的 `IconRelicArgs.AssetId` 或 item master ID，能拿到就直接按 ID 评分/打标签。

### 7.2 遗物点击

`50_decision.lua` 当前先 `click_label(pick.name)`，失败再 `click(pick.btn)`。  
多语言下名字不可靠，建议改为：

```text
优先 click(pick.btn)
  -> 失败再 click_label(pick.name)
```

`pick.btn` 来自组件路径，语言无关。

`is_life_core = card.name:find("生命核心")` 也应改为按 `mid` / tag 判断，不要按名字。

### 7.3 外援/编成

- `helper_dump` 有 `mid`，主路径不依赖名字；
- `80_helper.lua` 的 `helper_formation_title()` 仍找 `"选择外援"`，目前未使用，但应改成路径/多语言 canonical；
- `helper_leave_any` 用 `"离开" / "戻" / "Leave"`，需补繁中/英文；
- `helper_meta` 名字兜底是中文；mid 优先，保持；可选加 `m.name` 匹配和日文 aliases。

### 7.4 中断/确认弹窗

`90_tick.lua` 硬编码：

```text
中断探索 / 结束探索 / 确定 / はい / OK / 撤退 / 放弃 / リタイア / 退出
```

`TextMap` 会把按钮 label 归一，但需要确保这些词在 `jp/zh-tw/en` 表里有映射；否则弹窗处理会失效。

### 7.5 规则文件

`rules.txt` 里仍有：

```text
hastext=挑战次数已用
hastext=DEFEAT
hastext=战斗失败
hastext=敗北
```

建议：

- 统一依赖 canonical：`挑战次数已用`、`战斗失败`；
- `DEFEAT` 作为英文 passthrough 保留；
- `敗北` 删除或保留都行，避免重复匹配；
- 繁中 `戰敗`、英文 `Defeat` 由 `TextMap` 归一。

### 7.6 `TextMap.IsDefeat`

当前 keys：

```text
战斗失败 / 敗北 / 击败 / 战败 / 全灭 / 全滅
```

需要补：

```text
戰敗 / 戰鬥失敗 / Defeat / DEFEAT（已有 case-insensitive）
```

### 7.7 通用按钮/Toast

- `ホームへ`、`戦闘レポート`、`クリア報酬`；
- `Home`、`Battle Report`、`Clear Reward`；
- `首頁`、`戰鬥報告`、`通關獎勵`；
- 动态 `2-23クリアで獲得！`、`2-23 Clear Reward`；
- `最大HPアップ`、`Max HP Up`、`最大HP提升`；
- 带 `<color>`/`<sprite>` 的富文本：先 strip 再匹配。

---

## 8. 配置器改动

`MainWindow.cpp` 当前只有：

```text
官方中文 / 日文原版 / 其它汉化 / 自动
```

新增：

```text
繁體中文 -> zh-tw
English -> en
```

`auto` 放最前；保存到 `config.json` 的 `textProfile`。

如果后续支持其他开发者自定义语言，配置器应改为**扫描 `textmap/*.json` 动态生成下拉项**，而不是写死 `official-cn/jp/fan-cn/zh-tw/en`。本轮至少把 `zh-tw` / `en` 加进去，并保留 `custom`。

`TextMap` 的日志要打印：

```text
textmap: profile=auto use=official-cn,zh-tw,jp,en,fan-cn,custom
```

方便确认加载了哪些表。

---

## 9. 覆盖与测试

### 9.1 抓取

每个语言、每个界面：

- 标题/首页；
- 主线/关卡准备；
- 战斗/结算；
- 迷宫主页/区域/路线/遗物/事件/休息；
- 迷宫内商店/调装商店；
- 外援/编成；
- 弹窗/确认/取消。

使用现有 `capture` / `current_texts_raw.txt` / `ui_dump.txt`，导出 raw + path，不要只手抄按钮。

### 9.2 覆盖检查

- 每条 raw 要么命中 `exact`，要么命中 `replace`，要么在 `passthrough`；
- 关键界面“未映射 raw”必须为 0；
- 英文允许 `HP/EX/PP/AP/QUEST/TURN` 等 passthrough，但必须有 allowlist；
- 繁中不能只靠 OpenCC，必须逐条确认 canonical。

### 9.3 动作回归

每种语言至少跑：

- 一次主线关卡；
- 一次迷宫（路线/遗物/事件/休息/商店）；
- 一次外援编成；
- 一次失败结算；
- 一次中断探索弹窗。

检查：

- 不超时、不选默认；
- 日志出现正确的 `选遗物 #` / `选路线` / `外援决策`；
- 没有 `textmap_miss` 里的关键按钮。

---

## 10. 实施顺序（建议）

1. **Phase 0：TextMap 引擎 + 覆盖工具**
   - `ignoreCase` / normalize / passthrough / 漏词报告；
   - 配置器增加 `zh-tw` / `en` 选项；
   - 不改变现有中文/日文行为。

2. **Phase 1：日文补漏**
   - 用 DMM 抓结算/主线/编队/商店/外援；
   - 补 `textmap_miss` 和通用按钮；
   - 回归现有日文流程。

3. **Phase 2：繁體中文**
   - 抓繁中 UI；
   - OpenCC 候选 + 人工校对；
   - 加 `zh-tw.json`；
   - 跑动作回归。

4. **Phase 3：English**
   - 抓英文 UI；
   - 大小写/动态/复数处理；
   - 加 `en.json`；
   - 跑动作回归。

5. **Phase 4：非 UI 依赖**
   - `ShopRow.MasterId` + 按 ID 评分/标签；
   - 遗物 path-first；
   - `90_tick` / `80_helper` 文案；
   - `rules.txt` 去重。

6. **Phase 5：发布**
   - 配置器/README 更新；
   - 新 textmap 随 release 打包；
   - 三语言 smoke test。

---

## 11. 已确认 / 待确认

**已确认：**

1. Steam 官方支持简体中文、繁體中文、English；日文需要 DMM 版。
2. 路线标签理论上仍是 `BATTLE/REST/EVENT/HELP` 英文枚举，用 `passthrough` 保持原样。
3. 商店、遗物、角色都能从组件/内存拿到 ID，不需要名字映射。

**仍需实际抓取验证：**

1. 繁中/英文客户端是否与简中同一套 UI 路径（大概率是）。
2. 英文 UI 的全大写/单复数/动态文本样本。
3. 英文/繁中下路线标签是否真的没有被本地化；如果被本地化，需要额外 route 映射。
4. `auto` 合并多语言时是否有 exact 冲突（例如英文 `Rest` 和日文 `Rest`）；需要冲突日志。
5. `textmap` 覆盖检查是否做成配置器可见功能，还是仅本地调试。

---

## 11.1 实现状态（2026-12-12）

已落地：

- `TextMap` 引擎：`ignoreCase` / `normalizeWidth` / `normalizeWhitespace` / `passthrough`；
- 路线卡 path 保护（`MazeRouteSelection` 下的 `BATTLE/REST/...` 不翻译）；
- `textmap_unmapped.txt`：记录所有没命中 exact/replace 的 UI 文本；
- `zh-tw.json`、`en.json` 初版；`jp.json` 补结算/主线/编成常见缺口；
- 配置器新增「繁體中文」「English」；
- 遗物点击改为 path-first；生命核心按 `mid=4002` 识别；
- 迷宫内商店新增 `shop_relics_dump()`，按图标 AssetId 反查 `mid`；
- 英文遗物 `mid` 实测：`AssetId` 为空，最终靠 `MazeRelicMaster.Names`
  名字字典兜底；详见 `75-SCORING-TABLES.md` 的「遗物 mid 获取顺序」。

仍需：

- 用 Steam 繁中/英文、DMM 日文逐界面抓样本，补齐 `textmap_unmapped.txt`；
- `ShopScreen`（调装商店）的 `MasterId`；
- `90_tick` / `80_helper` 剩余文案；
- 三语言实际动作回归；
- 发布包/README/Release notes 更新。

---

## 12. 不建议做的事

- 不要为角色/遗物名做三套大表；继续用 `masterId`；
- 不要把路线枚举翻成中文；
- 不要用“名字匹配”代替组件路径/ID；
- 不要只靠 OpenCC 自动转换繁中，游戏术语必须人工校对；
- 不要把 `textmap_miss` 当唯一覆盖依据，它只记录部分语言特征。
