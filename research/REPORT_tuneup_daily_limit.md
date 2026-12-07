# 调装商店 (Tune-Up Shop) Daily Purchase Limit — Investigation Report

READ-ONLY. Nothing in the game dir was modified.

## 1. Where the names live
| File | Size | Contains |
|---|---|---|
| `global-metadata.dat` | 31,683,916 B | ALL IL2CPP type/field/method names (240,764 unique ASCII strings). **Zero UTF-16LE strings** — no JP/CN literals here. |
| `GameAssembly.dll` | 142,139,392 B | Streamed in full: **0** ASCII hits for `Tuneup`/`TuneUp`/`DailyLimit`. Names are NOT in the binary. No config values. |
| `BepInEx\interop\Api.dll` / `GameUi.dll` | 6.9 MB / 23.8 MB | Real C# types+fields (via Mono.Cecil) — **primary source**. |

## 2. The data model (decisive)

`Assets.Api.Client.MazeTuneupDailyLimitGroupMaster`  (per-maze group)
```
Int64  Id
Int64  MazeMasterId        <-- keyed by MAZE, not by area
String Name
MazeTuneupDailyLimitMaster[] Limits
```

`Assets.Api.Client.MazeTuneupDailyLimitMaster`  (the actual limit entry)
```
Int32  LevelNumber         <-- the key
Int32  DailyLimit          <-- the value
```

`Assets.Api.Client.MazeLevelMaster`  (per-floor table)
```
Int64  Id                 Int64 MazeMasterId
Int32  LevelNumber        <-- SAME field name / same key
Int32  EquipmentMaxLevel  <-- this IS the "类型装备上限 LV"
Int64? RewardPackageId    Int64? TrialPartyMasterId
```

**Conclusion: the daily purchase limit is NOT computed by a formula.** It is a server master
table lookup keyed by `(MazeMasterId, LevelNumber)`:
```
group  = MazeTuneupDailyLimitGroupsMaster.First(g => g.MazeMasterId == currentMaze.MazeMasterId)
limit  = group.Limits.First(l => l.LevelNumber == currentMazeLevel.LevelNumber).DailyLimit
```
Because `MazeLevelMaster.EquipmentMaxLevel` and `MazeTuneupDailyLimitMaster.DailyLimit` are both
keyed on the **same `MazeLevelMaster.LevelNumber`**, the tune-up daily limit and the
"类型装备上限 LV" scale together with maze area/floor — which is exactly the correlation you observed.
(High confidence: identical field name + per-maze grouping + `Maze.Level2..Level5RequiredThreatLevel`.
The selection lambda itself is IL2CPP-native, so the predicate is not readable from IL.)

## 3. Runtime plumbing / UI (in `GameUi.dll`)

`Assets.GameUi.Maze.TuneUpStore.MazeTuneUpStoreController`
- `Refresh(TuneupPhaseData, Int32)`  ← the Int32 is the maze LevelNumber
- `GetCategoryButtonArgs(TuneupExchangeLimit[])`
  - `_GetCategoryButtonArgs_b__141_2(MazeTuneupDailyLimitMaster) -> Boolean`  (predicate)
  - `_GetCategoryButtonArgs_b__141_3(MazeTuneupDailyLimitMaster) -> Int32`    (selector)
- `RefreshDailyCards(IEnumerable<ITuneUpOption>, Int32 oreAmount, TuneupExchangeLimit[])`
- `SelectCategoryOrCharacterTypeOrLimitGroupId(CategoryTypes?, CharacterTypes?, Int64?)`
- `OpenLimitWasIncreasedWindow()`   ← "limit was increased" popup
- `GUIDE_SelectDaily(...)`, `GetLevelUpDisableButtonReason`, `GetBuyDisableButtonReason`

`MazeTuneUpStoreComponent/DailyLimitInfo`
- `Apply(Int32? remainingLimit, Int32? maxLimit, String info)`  ← remaining / max
- fields `countText`, `infoText`, `container`

Server-side per-player counters (`Api.dll`):
- `TuneupExchangeLimit { Int64 DailyLimitGroupId; String GroupName; Int32 RemainingLimit; }`
- `TuneupPhaseData { ITuneUpOption[] Options; TuneupExchangeLimit[] ExchangeLimits; Boolean LimitWasIncreased; }`
- `ItemPurchaseTuneupOption { ..., Int64? DailyLimitGroupId }`
- `ClearRewardDailyLimitBonus { Int64 MazeTuneupDailyLimitGroupMasterId; Int32 BonusAmount; ... }` → `AcquireDailyLimitBonuses()`

So: **max = master table; remaining = server response.** Bonuses (`ClearRewardDailyLimitBonus`,
`AcquireDailyLimitBonuses`, `dailyLimitBonuses`) can raise it.

## 4. Cross-check: "类型装备上限 LV"
`TypeEquipmentTuneUpOption { OptionId, Category, CurrentLevel, MaxLevel, LevelProgress, Costs[], TypeEquipmentMasterId }`
with `IHasLevelTuneupOption { CurrentLevel, MaxLevel, LevelProgress }`.
`MaxLevel` is gated by `MazeLevelMaster.EquipmentMaxLevel` for the current `LevelNumber` — i.e. a
per-floor table value, not an inline formula. Your formula `10+(area/10)*10 / 110+((area-100)/10)*5`
is consistent with how that table is authored, but the table itself is remote (see §5), so it
cannot be verified from disk.

## 5. Values are NOT on disk
- `StreamingAssets\aa\catalog.bin` (403,718 B): only prefabs/sprites/audio + localization bundles. No master tables.
- `resources.assets` (53,196,328 B): 0 maze-master strings. `sharedassets0.assets` 608 B: none.
- `globalgamemanagers.assets` (1,853,180 B): 2 hits for `MazeLevelMasterMemoryTable` — type/script registration only, no data.
- `StreamingAssets\aa\StandaloneWindows64\` largest bundles: 51,761,504 / 22,849,755 / 6,775,692 / 6,760,806 B — asset/UI bundles.
- Localization bundles `localization-string-tables-*` (zh-hans 70,944 B; zh-hant 71,062 B; en/ja similar)
  are LZ4-compressed UI string tables only — no limit numbers, no CJK plaintext.
- Metadata contains `x-masterdata-version` / `x-masterdata-source` HTTP headers ⇒ master data is
  delivered by the API at runtime.

## 6. Most promising follow-up leads
1. Read at runtime: `MemoryDB.MazeTuneupDailyLimitGroupsMaster` (`MemoryTable<MazeTuneupDailyLimitGroupMaster>`,
   ctor takes `Func<MazeTuneupDailyLimitGroupMaster, Int64>` = `g => g.Id`) → dump every group's `Limits`.
2. Hook `MazeTuneUpStoreController.Refresh` / `GetCategoryButtonArgs` / `RefreshDailyCards` to print
   `LevelNumber` + `DailyLimit` + `RemainingLimit` per floor.
3. Walk `User.Maze.MaxClearedLevelMasterId` → `MazeLevelMaster.LevelNumber` / `.EquipmentMaxLevel` to
   build the full floor→(equipMaxLV, dailyLimit) table empirically.
4. Prefab labels confirm the UI: `Prefab_TuneUpStore_Todays_limit_0_*`,
   `Prefab_TuneUpStore_Purchases_Today_0_Purchase_Limit_*`, `txt_maze_tuneup_lvup.png`.
