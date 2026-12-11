# v0.4.1 发布文案

## GitHub Release 标题

**v0.4.1 — 多版本 / 汉化适配，遗物评分不再怕翻译**

---

## GitHub Release 正文

这个版本主要解决三件事：

- 换了日文原版或汉化补丁的 UI 后，规则仍然能正常识别；
- 遗物评分不再依赖翻译名，改按 `masterId`；
- 安装器与汉化补丁的 BepInEx 共存，Steam / DMM / e 服免安装目录统一用一个完整包。

### 更新内容

#### 1. 多版本 / 汉化适配

新增 `TextMap` 文本归一化层：扫描到 UI 文字后，先按 `bot/dist/textmap/*.json`
转成官方中文，再交给 `rules.txt`、`logic.lua` 和商店解析。

- 支持 `official-cn` / `jp` / `fan-cn` / `custom` 四套文本表；
- 配置器底部「文本」保持 `auto` 即可同时识别；
- `クエスト開始`、`ボイスなし`、`敗北`、`所持数`、`本日の購入回数`、`エリア`
  等日文会映射到官方中文；
- 结算失败同时识别 `DEFEAT / 战斗失败 / 敗北 / 击败 / 战败`；
- 商店「持有数」「今日购买次数」「强化/购买」兼容日文和常见汉化写法；
- 没覆盖到的原文会列在 `bot/dist/textmap/textmap_miss.txt`，补
  `custom.json` 后约 1 秒生效。

换汉化、换语言不用再改规则。

#### 2. 遗物评分按 ID，不再依赖翻译名

- 角色评分确认按 `masterId`；
- 遗物新增按 `MazeRelicMaster.Id` 评分和打标签：
  - `relic_apply.py` 从评分表 ID 列生成 `maze/46_relic_mid.lua`；
  - C# 新增 `relic_cards_dump()`，从三选一卡片的 `AssetId` 反查遗物 ID；
  - Lua 先按 ID 查分/标签，拿不到 ID 才退回名字/描述关键词；
- 旧评分表没有 ID 列时，导入脚本会按 `relics_list.txt` 的名字兜底补 ID。

汉化把遗物名翻成什么，都不影响评分。

#### 3. 安装器：与汉化补丁共存，e 服统一包

- 已有 BepInEx 6（包括 MuvluvMod 自带的那份）会保留，不覆盖
  `winhttp.dll` / `BepInEx\core` / `dotnet`，只新增 `BepInEx\plugins\AutoFarm` 联接；
- 安装时写 `.bepinex-installed.json` 逐文件清单（路径 + sha256），
  卸载只删「清单里 + 内容没被改过」的文件；
- 检测到 MuvluvMod / MuvluvUiTranslate 等插件时保留 BepInEx；
- 不完整的 BepInEx 残留默认停止，确认覆盖时加 `-Force`；
- 目录识别改为 `muv_luv_girlsgarden*_Data`，同时支持 Steam、DMM 和 e 服免安装版；
- **统一发布一个完整包**：干净目录自动安装 BepInEx 6.0.0-be.793，
  已有 BepInEx 则复用；e 服免安装目录也用同一个包，不再单独发 e 服包。

e 服免安装目录没有注册表记录，需要显式指定游戏目录：

```bat
install.bat -GameDir "E:\Game\1208_3_1_MuvLuvGirlsGardenX"
```

#### 4. 修复

- 修复遗物选择约 8-10 秒才动作：`relic_cards_dump` 解析用了 Lua 的 `(.-)\t`，
  长遗物描述会触发 MoonSharp `pattern too complex`，`handle_relic` 每轮报错，
  直到 8 秒超时才交回 `rules.txt`。
- 改为普通 `string.find` 分割，并给解析加 `pcall` 兜底；解析失败时继续用文本扫描，
  不再卡 8 秒。

### 下载

- `MLGG-AutoFarm-v0.4.1-win-x64.zip`（49.7 MB）
- SHA256：`45782073824800BFF8506860B00147F2EF2FC96D9D7187A3CC9A3ADA6CD2CB3B`

### 安装 / 升级

**新用户：**

1. 完全退出游戏；
2. 解压 `AutoFarm` 到游戏根目录或任意位置；
3. 双击 `AutoFarm\install.bat`；
4. 启动游戏。第一次启动要等 BepInEx 生成 interop，约 1-5 分钟；
5. 打开 `AutoFarmConfigurator.exe`，选副本 → 开始。

已有 BepInEx / 汉化补丁不需要先卸载，安装器会识别并保留。

**从 v0.4.0 升级：**

1. 退出游戏；
2. 备份 `AutoFarm\bot\dist\config.json`、自定义的 `rules.txt` 和 `textmap\custom.json`；
3. 解压新包到新目录，把备份文件放回对应位置；
4. 运行新目录的 `install.bat`，重新指向联接即可。

### 已知限制

- 当前仍是**一个 AutoFarm 文件夹对应一个游戏目录**；
  Steam 和 e 服同时装时，请各用一份 AutoFarm，不要共用 `bot\dist`；
- 单 UI 多实例 / tab 切换在 0.5.0 开发中，本版本不包含；
- 自动化工具可能违反游戏用户协议，存在账号被警告或封禁的风险，请自行判断。

### 免责声明

本项目与游戏官方无关，仅供学习与个人研究使用。
使用本工具产生的任何后果由使用者自行承担。

---

## 群 / 动态短版

【MLGG AutoFarm v0.4.1】

- 日文 / 汉化 UI 统一适配，换文本不再点不到按钮
- 遗物评分改按 `masterId`，翻译名不影响选择
- 安装器与 MuvluvMod / BepInEx 共存，不会覆盖你的汉化底座
- Steam / DMM / e 服免安装统一一个完整包
- 修复遗物选择卡 8-10 秒的问题

下载：`MLGG-AutoFarm-v0.4.1-win-x64.zip`（49.7 MB）
SHA256：`45782073824800BFF8506860B00147F2EF2FC96D9D7187A3CC9A3ADA6CD2CB3B`

第一次启动会慢 1-5 分钟（生成 interop），之后正常。
Steam 和 e 服同时装的话，先各用一份 AutoFarm；单 UI 多实例在 0.5.0。
