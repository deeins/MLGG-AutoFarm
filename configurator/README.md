# 配置器（Qt）

图形界面，用来编辑 `config.json`、查看 `status.json`、控制自动化启停。

## 依赖

- Qt 6.5+（MSVC 2022 64bit 套件）
- Visual Studio 2022（C++ 桌面开发工作负载）

## 编译

### 方式一：build.bat（最简单）

编辑 `build.bat` 顶部的 `QT` 变量指向你的 Qt 安装路径：

```bat
set QT=D:\Qt\6.5.3\msvc2019_64
```

然后双击或在命令行运行：

```bat
build.bat
```

产物：`build\AutoFarmConfigurator.exe`

### 方式二：CMake

```powershell
cmake -S . -B build-cmake -G "Visual Studio 17 2022" -A x64 -DCMAKE_PREFIX_PATH="D:/Qt/6.5.3/msvc2019_64"
cmake --build build-cmake --config Release
```

## 运行

```powershell
$env:PATH = "D:\Qt\6.5.3\msvc2019_64\bin;$env:PATH"
.\build\AutoFarmConfigurator.exe
```

如果没做 `windeployqt`，必须把 Qt 的 `bin` 目录加进 `PATH`，否则会提示缺少 DLL。

## 配置文件位置

配置器会自动向上查找 `BepInEx/plugins/AutoFarm/` 目录，读写其中的：

| 文件 | 方向 |
|---|---|
| `config.json` | 写 |
| `armed.txt` / `pause.txt` | 写（开始/停止/暂停按钮） |
| `status.json` | 读（每秒刷新） |

如果找不到该目录，会在界面顶部显示「未连接」。

## 命令行参数

| 参数 | 说明 |
|---|---|
| `--shot <路径>` | 截图模式：启动后保存窗口截图并退出（用于文档） |
| `--cat <序号>` | 截图时切换到指定大类（0=每日 1=类型装备 2=圣遗物 3=采掘） |

## 界面说明

![配置器界面](../docs/screenshot-configurator.png)

- **左侧**：副本列表（当前只有「迷宫探索」）
- **刷取设置**：循环次数、区域
- **商店策略**：
  - 大类页签（带启用勾选、拖动柄）
  - 子类页签（带启用勾选、拖动柄）
  - 商品列表（启用勾选、拖动排序、目标等级 / 满级 / 占比）
- **底部**：矿余额、每日剩余、轮次、当前界面、开始/停止、暂停/继续
