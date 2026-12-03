# 第三方依赖

本目录用于放置插件编译所需的第三方 DLL。**这些文件不纳入版本管理**（见根目录 `.gitignore`）。

## MoonSharp（必需）

插件用 [MoonSharp](https://www.nuget.org/packages/MoonSharp/2.0.0) 2.0.0 执行 `logic.lua` 热更新脚本。

需要放入本目录的文件：

```
plugin/libs/MoonSharp.Interpreter.dll     (≈ 350 KB, netstandard1.6 版本)
```

### 获取方式

```powershell
Invoke-WebRequest 'https://www.nuget.org/api/v2/package/MoonSharp/2.0.0' -OutFile moonsharp.zip
Expand-Archive moonsharp.zip -DestinationPath moonsharp
Copy-Item 'moonsharp/lib/netstandard1.6/MoonSharp.Interpreter.dll' 'plugin/libs/'
```

### 为什么不用 PackageReference

BepInEx 插件在游戏进程内加载，额外依赖必须以 DLL 形式放在插件目录旁边。
`AutoFarm.csproj` 里用的是直接引用：

```xml
<Reference Include="MoonSharp.Interpreter">
  <HintPath>libs\MoonSharp.Interpreter.dll</HintPath>
  <Private>true</Private>
</Reference>
```

构建时该 DLL 会自动复制到输出目录。

## 许可证

MoonSharp 使用 MIT 许可证，可自由分发。此处不直接提交其二进制仅为保持仓库轻量。
