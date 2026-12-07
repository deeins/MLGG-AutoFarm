# 配置器（Qt 版）架构

## 技术栈

| 项 | 值 |
|---|---|
| Qt | 6.12.1（msvc2022_64；路径由 `AF_QT` / `QTDIR` 指定，`ui\QtConfigurator\env.bat` 会自动探测） |
| 编译器 | MSVC 2022（VS Community 已装，`vcvars64.bat`） |
| UI 技术 | Qt Widgets + QSS 深色主题 |
| 内存占用 | 约 30–40 MB |
| 语言 | C++17（`/std:c++17 /Zc:__cplusplus /utf-8`） |

## 目录

```
tool/ui/QtConfigurator/
├─ CMakeLists.txt          常规构建入口（Qt6 Widgets）
├─ build.bat               直接调用 moc/rcc/cl 的构建脚本（沙箱内可用）
├─ run.bat                 正常启动：start 拉起 GUI 后立即退出，不留控制台
├─ run_debug.bat           调试启动：保留控制台，Qt 插件日志写 run.log
├─ theme.qrc               资源：res/theme.qss
├─ res/theme.qss           深色主题
└─ src/
   ├─ main.cpp             入口（支持 --shot <路径> 截图）
   ├─ Config.h/.cpp        配置模型 + JSON 读写 + status.json 读取
   └─ MainWindow.h/.cpp    界面
```

## 界面结构

```
标题栏：AutoFarm 配置器 · 状态 ● 未连接/运行中/已暂停 · — □ ✕
左侧：副本列表（数据驱动，可扩展）
右侧：
  刷取设置   循环次数 / 区域 / 强化倍率
  商店策略   大类页签（每日/类型装备/圣遗物/采掘）
            子类页签（技能报告I.. / 物理型.. 等）
            商品表：优先级 ▲▼ / 商品 / 等级·持有 / 价格 / 分配%
            大类优先级：◀ 每日→类型装备→圣遗物→采掘 ▶
底部：龙宫矿 · 今日剩余 · 轮次 · 当前界面 · [暂停/继续]
```

## 窗口行为（无边框窗口）

配置器是自绘标题栏 + `Qt::FramelessWindowHint`，缩放和最大化都自己实现：

- **缩放**：`nativeEvent` 回答 `WM_NCHITTEST`，四边/四角 6dp（按 DPI 缩放）内返回
  `HTLEFT` / `HTBOTTOMRIGHT` 等缩放命中区，拖动缩放交给 Windows 自己处理
  （无边框窗口没有 `WS_THICKFRAME` 也能用），光标会自动变成缩放箭头。
- **最大化**：用当前屏幕的 `availableGeometry()` 手动铺满。`WS_POPUP` 窗口用原生
  最大化会盖住任务栏，所以不走 `showMaximized()`；还原时回到最大化前的位置和大小。
- **双击标题栏**：最大化/还原。鼠标双击事件不会像按下/抬起那样冒泡到父窗口，
  所以用应用级事件过滤器接（排除日志窗口和标题栏按钮）。
- **最大化时拖标题栏**：移动超过 6dp 才还原并跟随鼠标；单击/双击不会误触发还原。

## 数据文件（与插件共用）

| 文件 | 方向 | 说明 |
|---|---|---|
| `bot/dist/config.json` | 配置器写 / 插件读 | 所有设置，改动即保存 |
| `bot/dist/status.json` | 插件写 / 配置器读 | 运行状态（每秒刷新） |
| `bot/dist/pause.txt` | 配置器写 / 插件读 | 存在即暂停 |

路径解析：从 exe 所在目录向上找到含 `bot/dist` 的目录。

## 多副本扩展

`config.json` 的 `dungeons` 是数组，每个副本自带 `params`（界面按类型自动渲染）和可选 `shop`。
新增副本 = 加一项 JSON + 插件侧加 `rules.<id>.txt`，**界面代码不用改**。

## 构建

正常环境（有 CMake/Ninja）：

```bat
cmake -S . -B build -G Ninja -DCMAKE_PREFIX_PATH=D:/QT/6.12.1/msvc2022_64 -DCMAKE_BUILD_TYPE=Release
cmake --build build
```

在受限沙箱里（CMake 的子进程输出管道被禁）：

```bat
build.bat
```

`build.bat` 直接调用 `moc.exe` / `rcc.exe` / `cl.exe`，产物在 `build\AutoFarmConfigurator.exe`。

## 已知待办

- [ ] 商品重命名 / 新增 / 删除（当前只能改 config.json）
- [ ] 每日百分比 → 预计购买次数 的实时换算显示
- [ ] 插件侧：读 config.json 驱动购买、写 status.json
- [ ] 打包：windeployqt 拷 Qt DLL（沙箱里 windeployqt 因管道被禁失败，需在正常环境执行）
