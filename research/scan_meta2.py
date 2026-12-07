import re, os, json, collections, sys

HERE = os.path.dirname(os.path.abspath(__file__))

# 游戏目录：优先环境变量 MLGG_GAME_DIR；仓库放在 <game>\tool 下时取上两级
G = os.environ.get("MLGG_GAME_DIR")
if not G:
    cand = os.path.abspath(os.path.join(HERE, "..", ".."))
    if os.path.isdir(os.path.join(cand, "muv_luv_girlsgarden_cl_Data")):
        G = cand
if G and not os.path.isdir(os.path.join(G, "muv_luv_girlsgarden_cl_Data")):
    sys.exit("MLGG_GAME_DIR 指向的不是游戏目录：" + G)
if not G:
    sys.exit("找不到游戏目录：请设置环境变量 MLGG_GAME_DIR 指向游戏根目录")
print("game dir:", G)

META = os.path.join(G, r"muv_luv_girlsgarden_cl_Data\il2cpp_data\Metadata\global-metadata.dat")
OUT = HERE
data = open(META, 'rb').read()

ascii_re = re.compile(rb"[\x20-\x7e]{4,}")
ascii_strs = [m.group().decode('ascii') for m in ascii_re.finditer(data)]

# UTF-16LE runs: printable ascii or CJK, min 3 chars
utf16_re = re.compile(rb"(?:[\x20-\x7e]\x00|[\x00-\xff][\x30-\x9f]){3,}")
utf16_strs = []
for m in utf16_re.finditer(data):
    try:
        s = m.group().decode('utf-16-le')
    except Exception:
        continue
    if any('\u3040' <= c <= '\u9fff' for c in s) or sum(1 for c in s if ' ' <= c <= '~') > len(s)*0.7:
        utf16_strs.append(s)

STRICT = ["purchaselimit","dailylimit","buylimit","shoplimit","dailybuy","purchasecount",
          "limitcount","tuneup","tune_up","purchaselimitcount","dailycount","limitmax",
          "maxpurchase","buynum","buylimitnum"]

def strict(strings):
    res = collections.OrderedDict()
    for s in strings:
        low = s.lower()
        for k in STRICT:
            if k in low:
                res.setdefault(s, 0)
                res[s] += 1
    return res

# 'Limit' containing identifiers in PascalCase style
limit_re = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*[Ll]imit[A-Za-z0-9_]*$")

with open(os.path.join(OUT, "meta_ascii_all.txt"), "w", encoding="utf-8") as f:
    for s in sorted(set(ascii_strs)):
        f.write(s + "\n")

with open(os.path.join(OUT, "meta_utf16_all.txt"), "w", encoding="utf-8") as f:
    for s in sorted(set(utf16_strs)):
        f.write(s + "\n")

report = []
report.append("=== STRICT keyword hits (ASCII) ===")
for s in strict(ascii_strs):
    report.append(s)
report.append("")
report.append("=== STRICT keyword hits (UTF16) ===")
for s in strict(utf16_strs):
    report.append(s)
report.append("")
report.append("=== identifier strings containing 'Limit' (ASCII) ===")
lim = sorted({s for s in ascii_strs if limit_re.match(s)})
for s in lim:
    report.append(s)
report.append("")
report.append("=== identifier strings containing 'Limit' (UTF16) ===")
lim2 = sorted({s for s in utf16_strs if limit_re.match(s)})
for s in lim2:
    report.append(s)

open(os.path.join(OUT, "meta_report1.txt"), "w", encoding="utf-8").write("\n".join(report))
print("ascii unique", len(set(ascii_strs)), "utf16 unique", len(set(utf16_strs)))
print("strict ascii", len(strict(ascii_strs)), "strict utf16", len(strict(utf16_strs)))
print("limit-ident ascii", len(lim), "limit-ident utf16", len(lim2))
