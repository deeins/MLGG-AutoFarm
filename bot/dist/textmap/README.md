# 文本适配表（textmap）

游戏有多个版本，同一个按钮/状态可能写成不同文字：

| 版本 | 「开始关卡」 | 「无语音」 | 「战斗失败」 |
|---|---|---|---|
| 官方简体中文 | 开始关卡 | 无语音 | 战斗失败 |
| 繁體中文 | 開始關卡 | 無語音 | 戰鬥失敗 |
| English | Quest Start | No Voice | Defeat |
| 日文原版 | クエスト開始 | ボイスなし | 敗北 |
| 第三方汉化 | 可能译成别的词 | 可能译成「没有声音」 | 可能译成「击败」 |

规则 `rules.txt`、`logic.lua`、商店解析里写死的都是**官方简体中文**。
插件每次扫描完 UI，会先用本目录的 JSON 把文字归一成官方简体中文，再交给规则匹配，
所以不用为了一个版本改规则。

## 配置

- 配置器底部「文本」下拉框：`自动` / `官方中文` / `繁體中文` / `English` /
  `日文原版` / `其它汉化` / `自定义`。
- `自动`（默认）会同时套用所有表，通常不用切换；选中某一套时只套用它 + `自定义`。
- 游戏内改完 JSON 不用重启，约 1 秒热加载；配置器切换后也最多 1 秒生效。
- 其他开发者可以新增 `cc.json` 之类的 profile；`auto` 会自动加载。

## 文件结构

```json
{
  "id": "en",
  "name": "English",
  "priority": 40,
  "anchors": ["Quest Start", "Defeat"],
  "ignoreCase": true,
  "normalizeWidth": true,
  "normalizeWhitespace": true,
  "passthrough": ["HP", "EX", "BATTLE", "REST"],
  "exact": { "Quest Start": "开始关卡" },
  "replace": [ { "from": "Challenge Count", "to": "挑战次数" } ]
}
```

- `exact`：整串完全相等才替换（最安全）。
- `replace`：子串替换，按 `from` 长度从长到短执行。
- `ignoreCase`：英文查表/替换忽略大小写。
- `normalizeWidth`：全角字母数字转半角；`normalizeWhitespace`：连续空白归一。
- `passthrough`：这些词原样返回，不参与翻译（路线枚举、HP/EX 等）。
- `anchors`：诊断/覆盖检查用，不参与匹配；`priority`：合并顺序，`custom` 900 最后。
- 路线卡（`MazeRouteSelection` 下的 `BATTLE` / `REST` / ...）按 UI 路径保护，
  不会被英文表翻成中文。

## 名字类文本

MuvluvMod 的装备/道具/遗物名经常保持日文（它的静态翻译表里这些字段是原样返回）。
`jp.json` 已内置装备、圣遗物、技能报告、采掘效率的日文→官方中文别名；
遗物评分现在按 `MazeRelicMaster.Id`（`46_relic_mid.lua`），不依赖遗物名；
ID 拿不到时才退回名字/描述关键词。详见 `bot/docs/35-TEXTMAP.md` 第 7 节。

**角色/遗物/商店商品优先用 ID 匹配**，不要往 textmap 里堆三套实体名。

## 补表的最快方法

1. 在游戏里跑到出问题的那一屏；
2. 打开插件目录（`BepInEx\plugins\AutoFarm\textmap\`）；
3. 看 `textmap_miss.txt`：里面是「归一化后仍含日文假名」的原文 + UI 路径；
4. 看 `textmap_unmapped.txt`：没命中 exact/replace 的 UI 文本（繁中/英文补表用）；
5. 把原文填进 `custom.json` 的 `exact`（整串）或 `replace`（短语），例如：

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

保存后 1 秒生效。`textmap_miss.txt` / `textmap_unmapped.txt` 每次有新的未命中会覆盖写。

> 注意：`replace` 是全局子串替换，尽量写长一点、具体的短语；
> 单个汉字（如「败」）不要放进去，否则会把正常文本改坏。
> 英文尤其不要放 `Back` / `Home` / `Rest` 这类短词到 `replace`，
> 否则会误伤 `Background` / `Restore`；短词放 `exact`。
