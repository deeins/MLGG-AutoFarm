# 88 · 多游戏实例、单 UI 设计

> 状态：**设计稿，未实现**。
>
> 目标：一个 `AutoFarmConfigurator.exe` 窗口，用 tab（或目标切换）管理多个游戏实例；
> 每个实例有独立的 `config.json` / `armed` / `pause` / `status` / 日志，
> 共享只读的 `logic.lua` / `rules.txt` / `textmap`；
> 发布仍然是一个包，不按版本分两套安装器。

---

## 1. 结论先行

- **一个 UI 管多个游戏实例**是对的，UX 比多开窗口好。
- 但**不能把差异简单归结为“字符串不同”**：
  - 不同构建的 `GameAssembly.dll` / `build-guid` / interop 可能不同；
  - UI 节点路径、MasterData ID、流程也可能随构建变化；
  - 文本只是最容易抽出来的一层，不是唯一一层。
- 正确拆分是两层：
  - **Variant（构建变体）**：解决 DLL / BepInEx / interop 兼容；
  - **Instance（游戏实例）**：解决配置 / 状态 / 命令隔离。
- “一个开关”只有在**命令带目标实例**时才成立；否则只是视图切换，底层仍然广播。

---

## 2. 实测：Steam / DMM / e服 不是同一个构建

2026-12-09 实测：

| 目录 | 数据目录 | GameAssembly 大小 | build-guid | 结论 |
|---|---|---:|---|---|
| Steam 版 | `muv_luv_girlsgarden_cl_Data` | 142,157,824 | `505d3898185e4119904f413e5ec0e372` | 基准构建 |
| `E:\Game\dmm\muv_luv_girlsgardenx_cl` | `muv_luv_girlsgardenx_cl_Data` | 142,157,824 | `505d3898...` | **与 Steam 同一构建**，只是目录/发行渠道不同 |
| `E:\Game\1208_3_1_MuvLuvGirlsGardenX`（e服免安装） | `muv_luv_girlsgardenx_cl_Data` | 142,168,064 | `25c8343e662548909ded75e5dcd10b49` | **另一个构建**，GameAssembly 不同 |

补充：

- exe 版本三者都是 `6000.0.59.15673372 / 6000.0.59f2`；
- `UnityPlayer.dll`、`baselib.dll` 三者相同；
- e服免安装目录**没有 BepInEx / winhttp.dll / dotnet**，是干净客户端；
- Steam 与 e服的 `globalgamemanagers`、`resources.assets` 同大小但哈希不同，
  `boot.config` 的 `build-guid` 不同；
- 大部分资源文件相同，说明 UI 代际接近，但**不能假设完全一样**。

结论：

> **“Steam / DMM / e服”是发行渠道名，不是构建标识。**
> 判断变体必须用 `GameAssembly` 哈希 + `build-guid`（或等价指纹），不能看目录名，
> 也不能只看 exe 版本号（三者 exe 版本相同）。

> 2026-12-09 复测：分别用 Steam 与 e 服 interop 执行 `-t:Rebuild`，
> 产出的 `MLGG.AutoFarm.dll` **字节完全相同**（SHA256 `A5D1F6C5…`），
> 说明当前插件用到的类型在两套构建里兼容；运行时也验证了 Steam DLL 能在 e 服加载。
> 变体机制仍然保留：游戏更新后如果类型/字段变化，强制重编就可能产出不同 DLL，
> 届时需要按指纹分发变体，而不是继续共用。

---

## 3. 概念模型

### 3.1 Variant（构建变体）

对应一套二进制兼容环境：

- `GameAssembly.dll` 指纹；
- BepInEx / interop 生成来源；
- 编译 `MLGG.AutoFarm.dll` 时使用的 `GameDir`；
- 必要时还有 BepInEx 版本（例如 be.788 / be.793）。

一个 variant 可以被多个 instance 复用。

### 3.2 Instance（游戏实例）

对应一次具体安装：

- 游戏目录；
- exe / 数据目录；
- variant；
- 自己的配置、状态、日志、快捷方式。

同一个 variant 可以有两个 instance（例如两个 Steam 目录、两个账号、两份免安装客户端）。

### 3.3 UI Context（配置器上下文）

配置器里的一个 tab / 当前目标：

- 绑定一个 instance；
- 只读写该 instance 的 `config.json` / `status.json`；
- “开始 / 暂停”只发给该 instance。

---

## 4. 实例数据模型

### 4.1 目录布局

```text
AutoFarm/
  AutoFarmConfigurator.exe
  app/                          # 配置器自身运行库
  shared/                       # 只读、可共享
    logic.lua
    rules.txt
    textmap/
  runtime/
    <variant>/                  # 每个变体一份 BepInEx 插件载荷
      MLGG.AutoFarm.dll
      MoonSharp.Interpreter.dll
  instances/
    <instance-id>/
      instance.json
      config.json
      armed.json
      pause.json                # 或 pause.txt，按实例隔离
      status.json
      logs/
  variants.json                 # 指纹 -> variant 映射
```

每个游戏根目录：

```text
<game>/
  BepInEx/
    plugins/
      AutoFarm -> <AutoFarm>/runtime/<variant>
```

插件目录是 **variant runtime**，不是 instance；这样不同游戏可以加载不同 DLL。

### 4.2 instance.json

```json
{
  "id": "2f1c9a7e-...",
  "name": "Steam 主号",
  "variant": "steam-505d3898",
  "buildGuid": "505d3898185e4119904f413e5ec0e372",
  "gaSha256": "....",
  "gameDir": "E:\\SteamLibrary\\steamapps\\common\\マブラヴ ガールズガーデン",
  "exe": "muv_luv_girlsgarden_cl.exe",
  "dataDir": "muv_luv_girlsgarden_cl_Data",
  "createdAt": "2026-12-09 23:00:00",
  "lastSeenAt": "....",
  "notes": ""
}
```

- `id`：安装时生成 UUID，**不要用路径哈希当主键**；路径可移动。
- `gameDir`：归一化后的绝对路径，用于插件/UI 匹配。
- `variant`：由指纹映射得到，不由目录名推断。
- `name`：用户可改，作为 tab 标题。

### 4.3 variants.json

```json
{
  "variants": {
    "505d3898185e4119904f413e5ec0e372": {
      "id": "steam-505d3898",
      "displayName": "Steam / DMM 同构建",
      "dll": "runtime/steam-505d3898/MLGG.AutoFarm.dll"
    },
    "25c8343e662548909ded75e5dcd10b49": {
      "id": "efu-25c8343e",
      "displayName": "e服免安装构建",
      "dll": "runtime/efu-25c8343e/MLGG.AutoFarm.dll"
    }
  }
}
```

指纹可以组合：

```text
sha256(GameAssembly.dll)[:16] + ":" + build-guid
```

如果指纹没有对应 variant：

- 配置器显示“此构建尚未支持”；
- 不自动用别的 DLL 硬跑；
- 安装器/文档给出按该 `-GameDir` 重编的命令。

---

## 5. 插件运行时

### 5.1 当前问题

现在 `Runner.Dir = AutoFarmPlugin.PluginDir`，所有状态都在同一个目录：

```text
bot/dist/armed.txt
bot/dist/pause.txt
bot/dist/config.json
bot/dist/status.json
```

两个游戏同时运行时，会共享这些文件，形成全局广播。

### 5.2 目标

插件启动时：

1. 取当前进程 exe 路径 / 数据目录；
2. 在 `instances/*/instance.json` 中按 `gameDir`（或 exe 路径）匹配 instance；
3. 得到 `StateDir = AutoFarm/instances/<id>/`；
4. `SharedDir = AutoFarm/shared/`；
5. `PluginDir` 只用于加载 DLL 和定位 `AutoFarm` 根；
6. 只读写 `StateDir` 下的可变文件。

匹配不到时：

- 记录 warning，不自动创建实例（避免游戏进程写 UI 配置结构）；
- 或者由插件写一个 `pending-instance.json`，配置器下次启动时提示“发现未登记的游戏，是否添加”。

推荐后者：不阻塞游戏，但让 UI 能补登记。

### 5.3 路径分层

```text
SharedDir/rules.txt
SharedDir/logic.lua
SharedDir/textmap/*.json
StateDir/config.json
StateDir/armed.json
StateDir/pause.json
StateDir/status.json
StateDir/maze.log / actions.log ...
```

`textmap` 的 `custom.json` 如果希望按实例不同，可覆盖为：

```text
SharedDir/textmap/*.json          # 公共
StateDir/textmap-custom.json      # 实例覆盖
```

### 5.4 控制协议

`armed.json`：

```json
{
  "instanceId": "2f1c9a7e-...",
  "requestId": "20261209-2300-0001",
  "armedAt": "2026-12-09 23:00:00",
  "pid": 12345
}
```

- 配置器只写目标 instance 的 `armed.json`；
- 插件只处理 `instanceId` 等于自己的命令；
- 写入用临时文件 + 原子替换；
- 可选 `requestId` 作为 ack 依据，避免重复执行。

`pause.json` 同理，按实例隔离。

### 5.5 Owner lease（可选但推荐）

`StateDir/owner.json`：

```json
{
  "pid": 12345,
  "exe": "muv_luv_girlsgarden_cl.exe",
  "startedAt": "...."
}
```

- 插件启动时尝试获取 owner；
- 如果 owner PID 仍存活且不是自己，进入“只读/待机”，不处理 armed；
- PID 失效则接管；
- 防止同一个 instance 被两个进程同时控制（例如用户双击了两次游戏）。

两个不同 instance 可以各有 owner，互不影响。

---

## 6. 配置器 UI

### 6.1 单窗口、多 tab

```text
┌──────────────────────────────────────────────┐
│ AutoFarm 配置器                              │
│ [Steam 主号 ●] [e服小号 ○] [＋ 添加游戏]     │
├──────────────────────────────────────────────┤
│ 当前目标：Steam 主号（运行中）               │
│ 副本 / 参数 / 商店 / 状态 / 日志             │
│                         [开始] [暂停]        │
└──────────────────────────────────────────────┘
```

- 一个进程，tab 切换实例；
- 每个 tab 有自己的配置、状态、开始/暂停；
- 顶部常驻“当前目标”，避免误操作；
- “＋ 添加游戏”打开目录选择器。

### 6.2 添加游戏（重点：免安装、无注册表）

Steam 版：

- 通过注册表/Steam 库自动列出候选；
- 用户选中后登记。

DMM / e服免安装：

- **不依赖注册表**；
- 用户选择游戏根目录；
- 校验：
  - 存在 `muv_luv_girlsgarden*_cl.exe`；
  - 存在 `muv_luv_girlsgarden*_Data`；
  - 读取 `GameAssembly.dll` + `boot.config build-guid` 计算指纹；
- 登记为 instance，保存绝对路径；
- 可选“扫描某个目录”只扫一层/两层，避免全盘扫描。

### 6.3 运行状态

- 每个 tab 显示 `未启动 / 运行中 / 已暂停 / 路径失效 / 变体缺失`；
- 检测运行中：按 `instance.exe` 的进程路径匹配，而不是只看进程名；
- 两个游戏同时运行：两个 tab 都可显示运行中；
- 每个 tab 的“开始”只写自己的 `armed.json`；
- 全局“全部暂停”可以作为额外安全按钮，但不是默认操作。

### 6.4 实例管理

- 重命名；
- 重新定位（游戏目录移动后）；
- 删除实例（只删 AutoFarm 的 instance 数据，不动游戏）；
- 复制配置到另一个实例（可选）。

---

## 7. 变体与发布

### 7.1 一个包，多个 runtime

```text
AutoFarm/
  runtime/
    steam-505d3898/
    efu-25c8343e/
  variants.json
```

安装器：

```bat
install.bat -GameDir "E:\Game\1208_3_1_MuvLuvGirlsGardenX"
```

流程：

1. 计算游戏指纹；
2. 在 `variants.json` 找 variant；
3. 找不到 → 提示“需要先为该构建编译”，不硬用别的 DLL；
4. 找到 → 创建 `instances/<id>/`，把 `BepInEx\plugins\AutoFarm` 指向 `runtime/<variant>`；
5. 写 `instance.json`；
6. 配置器启动时扫描 `instances/*` 生成 tab。

### 7.2 构建矩阵

同一份 C# 源码，按不同 `GameDir` 编译：

```powershell
dotnet build bot\AutoFarm\AutoFarm.csproj -c Release -o runtime\steam -p:GameDir="<steam>"
dotnet build bot\AutoFarm\AutoFarm.csproj -c Release -o runtime\efu   -p:GameDir="<e服>"
```

e服免安装目录如果还没有 BepInEx/interop：

1. 先安装 BepInEx 6 IL2CPP（补丁自带或官方包）；
2. 启动一次生成 `BepInEx\interop`；
3. 再按该 `GameDir` 编译 variant。

**注意**：`E:\Game\dmm\...` 与 Steam 同 build-guid，`E:\Game\1208_3_1_MuvLuvGirlsGardenX`
是另一个构建。但当前实测两套 interop 编译出的 DLL 字节相同，所以**不要仅凭
GameAssembly 不同就拆两套 UI/安装器**；变体只在游戏更新导致类型/字段变化时才需要。

### 7.3 变体缺失时

- 配置器 tab 显示“此构建需要变体 DLL”；
- 提供复制好的构建命令；
- 不自动回退到 Steam DLL（可能类型加载失败）。

---

## 8. 旧数据迁移

当前所有状态都在 `bot/dist/`。新版本第一次启动：

1. 如果存在旧 `bot/dist/config.json`，复制到默认 instance（优先 Steam 实例）；
2. 旧 `armed.txt` / `pause.txt` 不迁移（一次性控制状态，迁移无意义）；
3. 旧 `status.json` 不迁移；
4. 旧 `rules.txt` / `logic.lua` / `textmap` 移到 `shared/`；
5. 配置器显示迁移结果，允许用户选择默认实例。

---

## 9. 实施分期

### Phase 1：状态隔离（最小闭环）

- 新增 `instances/` 与 `instance.json`；
- C#：`StateDir` 与 `SharedDir` 分离；
- `armed/pause/status/config` 改为按实例；
- 安装器登记 instance；
- 暂不做 UI tab，先让两个实例不互相污染。

### Phase 2：单 UI 多 tab

- 配置器扫描 `instances/*`；
- tab 切换、每 tab 配置/状态/开始/暂停；
- 添加游戏目录（免安装路径选择）；
- 运行中检测、路径失效处理。

### Phase 3：变体 runtime

- `runtime/<variant>/`；
- `variants.json` 指纹映射；
- 安装器按指纹选 DLL；
- 构建矩阵/文档。

### Phase 4：清理旧全局状态

- 移除 `bot/dist/armed.txt` / `pause.txt` / `config.json` 的旧路径；
- 更新文档、快捷方式、发布包；
- 回归测试。

---

## 10. 测试清单

- [ ] 两个 fake game 目录（不同路径、同 variant）各自独立配置；
- [ ] 两个 fake game 进程同时 armed，各自只执行自己的命令；
- [ ] 配置器 tab 切换后，开始/暂停只作用于当前 tab；
- [ ] 免安装目录（无注册表）能通过目录选择添加；
- [ ] 两个游戏目录同名 exe、不同路径，实例匹配不串；
- [ ] 游戏目录移动后，tab 显示路径失效并可重新定位；
- [ ] variant 指纹不匹配时，拒绝加载并给出提示；
- [ ] owner PID 失效后可以接管；
- [ ] 旧配置迁移只发生一次，可回滚；
- [ ] 两个游戏同时运行，status/log 不互相覆盖。

---

## 11. 开放问题

1. **UI 形态**：tab 还是“目标下拉 + 单页”？建议 tab，状态可见性更好。
2. **同一 variant 多实例**：ID 用 UUID；路径只作为定位信息。
3. **免安装版移动**：是“重新定位”还是按 exe 指纹自动找回？建议显式重新定位，避免误认。
4. **是否允许两个实例同时 armed**：建议允许（用户明确在各自 tab 点开始），但提供“全部暂停”。
5. **textmap/custom 是否按实例**：默认共享，实例可覆盖。
6. **变体缺失是否自动编译**：不建议在用户机器上自动跑 dotnet；给命令/预编译变体。
7. **BepInEx 版本**：变体记录 BepInEx 版本，插件加载失败时能给出明确提示。

---

## 12. 一句话总结

> **Variant 管“能不能在这个构建上跑”，Instance 管“这个游戏目录用哪份配置和状态”，
> UI 只是 Instance 的视图。**  
> 一个配置器窗口、多个 tab、每个 tab 独立命令，是可行且维护成本可控的方案；
> 前提是把 `armed/pause/config/status` 从共享目录迁到实例目录，并按二进制指纹选择 DLL，
> 而不是按“Steam / DMM / e服”这种渠道名分叉。
