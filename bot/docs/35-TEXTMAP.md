# 35 · 多版本文本适配（textmap）

> 目标：同一套 `rules.txt` / `logic.lua`，在官方简体中文、繁體中文、English、
> 日文原版、第三方汉化客户端上都能工作。

## 1. 问题从哪来

工具里写死的文本选择器是**官方中文**：

```ini
has=开始关卡
click=无语音
hastext=挑战次数已用
```

其它版本的同一按钮/状态可能是：

| 含义 | 官方简体中文 | 繁體中文 | English | 日文原版 | 第三方汉化 |
|---|---|---|---|---|---|
| 开始关卡 | 开始关卡 | 開始關卡 | Quest Start | クエスト開始 | 可能译成「开始战斗」 |
| 无语音 | 无语音 | 無語音 | No Voice | ボイスなし | 可能译成「没有声音」 |
| 战斗失败 | 战斗失败 | 戰鬥失敗 | Defeat | 敗北 | 可能译成「击败」 |
| 持有数 | 持有数 | 持有數 | Owned | 所持数 | 可能译成「拥有数量」 |
| 今日购买次数 | 今日购买次数 | 今日購買次數 | Today's Purchases | 本日の購入回数 | 可能译成「今天购买次数」 |

另外，`MuvluvMod` 这类剧情汉化只翻译 **Server MasterData + 剧情**，
不一定会翻译 UI 按钮；所以「装了汉化 = UI 也变中文」这个假设是不成立的。

## 2. 处理链路

```
UiScan.Collect()
   ↓ 得到 Label / Text（当前版本原文）
TextMap.Canon(raw, path)
   ↓ 按 textmap/*.json 归一成官方中文
Runner.RuleMatches / LuaHost.text_items / ShopScreen
   ↓ 规则、Lua、商店解析看到的都是同一套词
```

因此业务层不需要知道当前是哪个版本，也不需要给每条规则写多语言。

## 3. 文件与格式

目录：`bot/dist/textmap/*.json`（发布包 → `AutoFarm/bot/dist/textmap/`）。

```json
{
  "id": "en",
  "name": "English",
  "priority": 40,
  "anchors": ["Quest Start"],
  "ignoreCase": true,
  "normalizeWidth": true,
  "normalizeWhitespace": true,
  "passthrough": ["HP", "EX", "BATTLE", "REST"],
  "exact":   { "Quest Start": "开始关卡" },
  "replace": [ { "from": "Challenge Count", "to": "挑战次数" } ]
}
```

| 字段 | 说明 |
|---|---|
| `id` | 配置器下拉框里保存的值 |
| `name` | 显示名 |
| `priority` | 合并顺序；大的后应用。`custom` = 900，永远最后 |
| `anchors` | 诊断/覆盖检查锚点；不参与匹配（auto 直接合并全部表） |
| `ignoreCase` | 英文查表/替换忽略大小写 |
| `normalizeWidth` | 全角字母数字转半角 |
| `normalizeWhitespace` | 连续空白归一 |
| `passthrough` | 原样返回，不参与翻译（路线枚举、HP/EX 等） |
| `exact` | 整串完全匹配；最安全，优先建议 |
| `replace` | 子串替换；按 `from` 长度从长到短执行。**不要写单个汉字/英文短词** |

内置文件：

| 文件 | 作用 |
|---|---|
| `official-cn.json` | 官方简体中文；保留为空表，方便强制选它 |
| `zh-tw.json` | 繁體中文 UI → 简体 canonical |
| `en.json` | English UI → 简体 canonical；大小写/全半角/空白已处理 |
| `jp.json` | 日文 UI + 常见日文状态词 → 简体 canonical |
| `fan-cn.json` | 其它汉化的常见译法（击败 / 没有声音 / 拥有数量…） |
| `custom.json` | 用户/其他语言补充；任何模式下都会应用 |

其他开发者新增 `xx.json` 即可，`auto` 会自动加载；不需要改 C#。

## 4. 切换 / 热加载

- 配置器底部「文本」下拉框：`自动 / 官方中文 / 繁體中文 / English / 日文原版 / 其它汉化 / 自定义`。
- 写进 `config.json` 顶层 `textProfile`；旧配置没有这个字段时按 `auto`。
- `auto` 合并全部表；选某一套时只合并它 + `custom`。
- `TextMap.Tick()` 每 2 秒检查目录，JSON 改完约 1 秒生效；切换配置约 1 秒生效。
- 当前状态写在 `status.txt`：

```
textmap=auto [official-cn,zh-tw,jp,en,fan-cn,custom] miss=3
```

> 路线卡（`MazeRouteSelection` 下的 `BATTLE` / `REST` / ...）按 UI 路径保护，
> 不会被英文/繁中表翻成中文。英文短词（`Back` / `Home` / `Rest`）只放 `exact`，
> 不要放 `replace`，避免误伤 `Background` / `Restore`。

## 5. 补词流程（遇到没匹配上的界面）

1. 跑到出问题的那一屏；
2. 打开 `bot/dist/textmap/textmap_miss.txt`（日文假名）和
   `textmap_unmapped.txt`（所有没命中 exact/replace 的 UI 文本）；
3. 每行是「原文 + UI 路径」；
4. 把原文补进 `custom.json`：

```json
{
  "id": "custom",
  "name": "自定义",
  "priority": 900,
  "anchors": [],
  "exact": { "クエスト開始": "开始关卡" },
  "replace": [ { "from": "敗北", "to": "战斗失败" } ]
}
```

5. 保存，约 1 秒生效，不需要重启游戏。

`textmap_miss.txt` 是有新的未命中才会覆盖写，最多 300 条；
如果某条其实是正常的日文描述（不需要匹配），可以忽略。

## 6. 为什么不用「按按钮路径硬编码」

按钮路径（`Scale Button Variant MainQuestStandby` 等）是跨语言稳定的，
已经优先用路径；但同一按钮会随状态改文字（`开始关卡` ↔ `播放剧情`），
以及 toast / 结算文字 / 商店计数没有稳定路径，所以仍然需要一层文本归一化。
两者是互补关系，不是二选一。

## 7. 名字类文本（装备 / 道具 / 遗物）

`MuvluvMod` 只翻译剧情 + 部分 MasterData；实测它的
`TypeEquipmentMaster` / `ItemMaster` / `MazeBonusMaster` 翻译是**原样返回**，
也就是这些名字在日文版里仍然是日文：

| 商店项 | 日文（未翻译） | 官方中文 |
|---|---|---|
| 装备 | `ENタイプ装備ジェットエンジン` | `EN型装备：喷气发动机` |
| 圣遗物 | `アーティファクト【会心率】` | `圣遗物【暴击率】` |
| 技能报告 | `アグレッシブスキルレポートⅠ` | `勇猛技能报告I` |
| 采掘效率 | `資金（1時間）` | `采掘效率 (资金)` |

这些已经写进 `jp.json` 的 `exact`，所以商店的 `row_by_name` 能看到官方中文名。
如果游戏里还有别的写法，`textmap_miss.txt` 会列出含假名的原文。

**遗物名（200+）**：现在也不靠名字了。

- `relics.xlsx` 有 `ID` 列，`relic_apply.py` 会同时生成
  `maze/46_relic_mid.lua` 的 `RELIC_SCORE_BY_MID` 和 `RELIC_TAGS_BY_MID`
  （分数、标签都从官方中文描述算好，和当前客户端语言无关）；
- 游戏里三选一时，C# `relic_cards_dump()` 从 `RelicCardComponent` 的
  `IconRelicArgs.AssetId` 反查 `MazeRelicMaster.Id`，Lua 先按 ID 查分/标签；
- 只有 ID 拿不到时才退回 `RELIC_TABLE[card.name]` 和 `RELIC_TAGS` 描述关键词。

所以遗物评分同样不受名字翻译影响；如果游戏更新加了新遗物，重跑
`python bot/tools/scoring/relic_apply.py --write` 即可补 ID 表。
选过的遗物也同时记录 `masterId`（`S.relic_mids`），风险战/复活联动按 ID + 标签判断，
不再靠日文/中文名字碰运气。

## 8. 与汉化补丁共存（安装器）

汉化补丁通常自带完整 BepInEx（`winhttp.dll` / `BepInEx\core` / `dotnet\`），
和本工具随包的 BepInEx 是**共享底座**：

- 安装：已有 BepInEx 6 就完全不动；检测到 `MuvluvMod` / `MuvluvUiTranslate`
  只提示，不覆盖、不删除；
- 卸载：按 `.bepinex-installed.json` 的逐文件 sha256 精确删除；
  发现别的插件、或共享文件被补丁覆盖（hash 变了）时，整个 BepInEx 保留；
- 补丁以后卸了，再运行一次 `uninstall.bat` 可以继续清理。

这样不会出现「卸 AutoFarm 把汉化补丁连锅端」的情况。
