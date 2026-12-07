param(
    [string]$GameDir
)

$ErrorActionPreference = "Stop"

$repo = Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'tools\common.ps1')
if (-not $GameDir) { $GameDir = Resolve-GameDir -RepoRoot $repo }
if (-not $GameDir) {
    throw "找不到游戏目录：请用 -GameDir 指定，或设置环境变量 MLGG_GAME_DIR 指向游戏根目录"
}

Add-Type -Path "$GameDir\BepInEx\core\Mono.Cecil.dll"
$asm = [Mono.Cecil.AssemblyDefinition]::ReadAssembly("$GameDir\BepInEx\interop\Api.dll")
Write-Output ("Api.dll types: " + $asm.MainModule.Types.Count)

function Dump-Type($t) {
    Write-Output ("=== " + $t.FullName)
    foreach ($f in $t.Fields) { Write-Output ("   FIELD " + $f.FieldType.Name + " " + $f.Name) }
    foreach ($p in $t.Properties) { Write-Output ("   PROP  " + $p.PropertyType.Name + " " + $p.Name) }
    foreach ($m in $t.Methods) {
        if ($m.Name -notlike "get_*" -and $m.Name -notlike "set_*" -and $m.Name -notlike "*.ctor" -and $m.Name -ne ".ctor") {
            Write-Output ("   METH  " + $m.ReturnType.Name + " " + $m.Name + "(" + (($m.Parameters | ForEach-Object { $_.ParameterType.Name }) -join ", ") + ")")
        }
    }
}

$targets = @("MazeTuneupDailyLimitMaster","MazeTuneupDailyLimitGroupMaster","MazeTuneUpOptionCategories","TypeEquipmentTuneUpOption","MazeBonusTuneUpOption","ItemPurchaseTuneupOption","MiningBonusTuneUpOption","TuneupExchangeLimit","TuneupPhaseData","ITuneUpOption","IHasLevelTuneupOption","IFixedCostTuneUpOption","MazeMaster","MazeTuneupDailyLimitGroupMasterMemoryTable","TypeEquipmentMaster","ClearRewardDailyLimitBonus")

function Walk($types) {
    foreach ($t in $types) {
        if ($targets -contains $t.Name) { Dump-Type $t }
        if ($t.HasNestedTypes) { Walk $t.NestedTypes }
    }
}
Walk $asm.MainModule.Types
