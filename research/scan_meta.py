import re, json, sys, os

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

data = open(META, 'rb').read()
print("metadata size", len(data))

# ASCII printable runs of len>=4
ascii_re = re.compile(rb"[\x20-\x7e]{4,}")
utf16_re = re.compile(rb"(?:[\x20-\x7e]\x00){4,}")

ascii_strs = [m.group().decode('ascii') for m in ascii_re.finditer(data)]
print("ascii runs", len(ascii_strs))

utf16_strs = []
for m in utf16_re.finditer(data):
    try:
        utf16_strs.append(m.group().decode('utf-16-le'))
    except Exception:
        pass
print("utf16 runs", len(utf16_strs))

# CJK UTF-16LE: CJK range 0x4E00-0x9FFF, 0x3000-0x30FF
cjk = re.compile(rb"(?:[\x00-\xff][\x30-\x9f]){2,}")
cjk_strs = []
for m in cjk.finditer(data):
    try:
        s = m.group().decode('utf-16-le')
    except Exception:
        continue
    if any('\u4e00' <= c <= '\u9fff' for c in s):
        cjk_strs.append(s)
print("cjk utf16 runs", len(cjk_strs))

KEY_EN = ["purchaselimit","dailylimit","buylimit","shoplimit","dailybuy","purchasecount",
          "limitcount","tuneup","shop","limit","count","daily","area","floor"]
KEY_JP = ["購入","上限","回数","毎日","調装","ショップ","階","エリア","制限"]

def hits(strings, keys):
    out = []
    seen = set()
    for s in strings:
        low = s.lower()
        for k in keys:
            if k in low:
                if s not in seen:
                    seen.add(s)
                    out.append(s)
                break
    return out

json.dump({"ascii": sorted(set(ascii_strs)), "utf16": sorted(set(utf16_strs)), "cjk": sorted(set(cjk_strs))},
          open(os.path.join(HERE, "meta_strings.json"), "w", encoding="utf-8"),
          ensure_ascii=False)

for label, strs, keys in [("ASCII-EN", ascii_strs, KEY_EN), ("UTF16-EN", utf16_strs, KEY_EN), ("UTF16-JP", cjk_strs, KEY_JP)]:
    h = hits(strs, keys)
    print("\n=== %s hits: %d ===" % (label, len(h)))
    for s in h[:300]:
        print(repr(s))
