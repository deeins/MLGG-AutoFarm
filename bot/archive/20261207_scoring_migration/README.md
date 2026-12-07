# 2026-12-07 评分表脚本迁移（归档）

这些文件已被 `bot/tools/scoring/` 下的版本取代，**不要再运行**，留作历史参考。

## 为什么归档

三张评分表统一成「Excel（xlsx）+ 一个导入脚本」的结构：

| 评分 | 旧 | 新 |
|---|---|---|
| 遗物 | `research/relics/apply_ratings.py`、`build_table.py` | `bot/tools/scoring/relic_apply.py`、`relic_build.py` |
| 路线 | `research/routes/export_routes.py`、`apply_routes.py`、`route_spec.py` | `bot/tools/scoring/route_export.py`、`route_apply.py`、`route_spec.py` |
| 角色 | `bot/tools/gen_helper_meta.py` + `data/helper_meta.csv` | `bot/tools/scoring/char_apply.py` + `data/scoring/characters.xlsx` |

数据文件也从 `bot/data/*.xlsx` 统一到 `bot/data/scoring/*.xlsx`。

## 关于 helper_meta.csv

这是角色评分表的**旧数据源**（97 条，GBK 编码，不是 UTF-8 BOM）。
`characters.xlsx` 就是由它迁移来的，迁移后逐字段校验过（97 条的角色ID/评级/评分/特殊加成/定位权重全部一致）。
如果以后需要从 CSV 重建 xlsx，可以参考 `gen_helper_meta.py` 的读取逻辑（它带了 UTF-8 BOM / UTF-16 / GBK 的兜底解码）。

## 注意

- `gen_helper_meta.py` 会按旧 CSV 重写 `bot/scripts/maze/45_helper_meta.lua`，**会丢掉 `HELPER_SCORE_CFG`**（评分规则表）。虽然 `80_helper.lua` 有默认值兜底、不会崩，但 Excel 里改的规则会被忽略。不要运行它。
