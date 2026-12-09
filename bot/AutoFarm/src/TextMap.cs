using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Text.Json;

namespace MLGG.AutoFarm
{
    // ------------------------------------------------------------------
    // 文本归一化表（“字符匹配表”）
    //
    // 游戏有多个版本/汉化：
    //   * 官方中文：UI 是「开始关卡 / 无语音 / 战斗失败」
    //   * 日文原版：UI 是「クエスト開始 / ボイスなし / 敗北」
    //   * 第三方汉化（MuvluvMod 只翻剧情+MasterData，UI 往往仍是日文）
    //
    // 规则、Lua、商店解析里写死的都是官方中文。这里在“扫描 UI 之后、
    // 规则匹配之前”做一次归一化：把当前版本看到的文字映射回官方中文，
    // 这样规则和脚本不用改，切换版本时只换一份 JSON。
    //
    // 目录：<插件目录>\textmap\*.json
    // 结构：
    // {
    //   "id": "jp",
    //   "name": "日文原版",
    //   "priority": 10,
    //   "anchors": ["クエスト開始"],          // 预留：版本识别锚点，目前不参与匹配
    //   "exact":   { "クエスト開始": "开始关卡" },   // 整串完全匹配
    //   "replace": [ { "from": "敗北", "to": "战斗失败" } ] // 子串替换
    // }
    //
    // auto 模式会合并所有表（custom 永远最后应用），所以一般不用切换；
    // 配置器里可以强制选某一套，方便排查冲突。
    // ------------------------------------------------------------------
    public class TextMapReplace
    {
        public string from { get; set; } = "";
        public string to { get; set; } = "";
    }

    public class TextMapFile
    {
        public string id { get; set; } = "";
        public string name { get; set; } = "";
        public int priority { get; set; }
        public List<string> anchors { get; set; } = new List<string>();
        public Dictionary<string, string> exact { get; set; } = new Dictionary<string, string>();
        public List<TextMapReplace> replace { get; set; } = new List<TextMapReplace>();
    }

    public static class TextMap
    {
        static readonly JsonSerializerOptions JsonOpt = new JsonSerializerOptions
        {
            PropertyNameCaseInsensitive = true,
            ReadCommentHandling = JsonCommentHandling.Skip,
            AllowTrailingCommas = true,
        };

        static readonly string[] DefeatKeys = { "战斗失败", "敗北", "击败", "战败", "全灭", "全滅" };

        static string _dir;
        static string _wanted = "auto";
        static string _resolved = "";
        static readonly List<TextMapFile> _profiles = new List<TextMapFile>();
        static Dictionary<string, string> _exact = new Dictionary<string, string>(StringComparer.Ordinal);
        static List<TextMapReplace> _replace = new List<TextMapReplace>();
        static readonly Dictionary<string, string> _cache = new Dictionary<string, string>(StringComparer.Ordinal);
        // 还没被映射掉的日文文本：写 textmap_miss.txt，方便补表
        static readonly Dictionary<string, string> _miss = new Dictionary<string, string>(StringComparer.Ordinal);
        static DateTime _filesStamp = DateTime.MinValue;
        static int _fileCount = -1;
        static DateTime _nextCheck = DateTime.MinValue;

        public static string ActiveProfile => _wanted;
        public static string Resolved => _resolved;
        public static string Dir => _dir;

        public static void Init(string dir, string profile)
        {
            _dir = dir;
            _wanted = string.IsNullOrEmpty(profile) ? "auto" : profile.Trim();
            try { Directory.CreateDirectory(_dir); } catch { }
            Reload(true);
        }

        public static void SetProfile(string profile)
        {
            var want = string.IsNullOrEmpty(profile) ? "auto" : profile.Trim();
            if (want == _wanted && _profiles.Count > 0) return;
            _wanted = want;
            Reload(true);
        }

        // 每 2 秒检查一次目录，改完 JSON 不用重启游戏
        public static void Tick()
        {
            var now = DateTime.UtcNow;
            if (now < _nextCheck) return;
            _nextCheck = now.AddSeconds(2);
            try
            {
                if (!Directory.Exists(_dir)) return;
                var files = Directory.GetFiles(_dir, "*.json");
                var stamp = DateTime.MinValue;
                foreach (var f in files)
                {
                    var wt = File.GetLastWriteTimeUtc(f);
                    if (wt > stamp) stamp = wt;
                }
                if (stamp != _filesStamp || files.Length != _fileCount) Reload(true);
            }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogWarning("textmap tick: " + e.Message); }
        }

        static void Reload(bool clearCache)
        {
            var profiles = new List<TextMapFile>();
            try
            {
                if (!string.IsNullOrEmpty(_dir) && Directory.Exists(_dir))
                {
                    foreach (var f in Directory.GetFiles(_dir, "*.json"))
                    {
                        try
                        {
                            var json = File.ReadAllText(f, Encoding.UTF8);
                            var p = JsonSerializer.Deserialize<TextMapFile>(json, JsonOpt);
                            if (p == null) continue;
                            if (string.IsNullOrEmpty(p.id)) p.id = Path.GetFileNameWithoutExtension(f);
                            if (string.IsNullOrEmpty(p.name)) p.name = p.id;
                            profiles.Add(p);
                        }
                        catch (Exception e)
                        {
                            AutoFarmPlugin.Log2?.LogWarning("textmap parse " + Path.GetFileName(f) + ": " + e.Message);
                        }
                    }
                }
            }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogWarning("textmap scan: " + e.Message); }

            if (profiles.Count == 0) profiles.AddRange(Builtin());

            profiles.Sort((a, b) =>
            {
                int c = a.priority.CompareTo(b.priority);
                return c != 0 ? c : string.CompareOrdinal(a.id, b.id);
            });

            _profiles.Clear();
            _profiles.AddRange(profiles);

            // 配置里选了一个不存在的 profile（用户删了文件/拼错）时退回 auto
            bool wantedFound = _wanted == "auto";
            foreach (var p in _profiles)
                if (p.id == _wanted) { wantedFound = true; break; }
            if (!wantedFound) _wanted = "auto";

            var use = new List<TextMapFile>();
            foreach (var p in _profiles)
            {
                if (_wanted == "auto" || p.id == _wanted || p.id == "custom") use.Add(p);
            }
            // 选择的配置不存在（用户删了文件）时退回 auto，至少还能工作
            if (use.Count == 0)
            {
                use.AddRange(_profiles);
                _wanted = "auto";
            }

            var exact = new Dictionary<string, string>(StringComparer.Ordinal);
            var rep = new Dictionary<string, string>(StringComparer.Ordinal);
            var ids = new List<string>();
            foreach (var p in use)
            {
                ids.Add(p.id);
                if (p.exact != null)
                {
                    foreach (var kv in p.exact)
                    {
                        if (string.IsNullOrEmpty(kv.Key)) continue;
                        exact[kv.Key.Trim()] = kv.Value ?? "";
                    }
                }
                if (p.replace != null)
                {
                    foreach (var r in p.replace)
                    {
                        if (r == null || string.IsNullOrEmpty(r.from)) continue;
                        rep[r.from] = r.to ?? "";
                    }
                }
            }

            var repList = new List<TextMapReplace>();
            foreach (var kv in rep)
                if (kv.Key != kv.Value) repList.Add(new TextMapReplace { from = kv.Key, to = kv.Value });
            // 长的先替换，避免「購入回数」被「購入」抢先拆开
            repList.Sort((a, b) =>
            {
                int c = b.from.Length.CompareTo(a.from.Length);
                return c != 0 ? c : string.CompareOrdinal(a.from, b.from);
            });

            _exact = exact;
            _replace = repList;
            _resolved = string.Join(",", ids.ToArray());
            _cache.Clear();
            _miss.Clear();
            // 记录实际文件的修改时间/数量，Tick 用 != 比较，避免时钟粒度导致漏掉
            _filesStamp = DateTime.MinValue;
            _fileCount = -1;
            try
            {
                if (!string.IsNullOrEmpty(_dir) && Directory.Exists(_dir))
                {
                    var files = Directory.GetFiles(_dir, "*.json");
                    _fileCount = files.Length;
                    foreach (var f in files)
                    {
                        var wt = File.GetLastWriteTimeUtc(f);
                        if (wt > _filesStamp) _filesStamp = wt;
                    }
                }
            }
            catch { }
            AutoFarmPlugin.Log2?.LogInfo("textmap: profile=" + _wanted + " use=" + _resolved
                + " exact=" + _exact.Count + " replace=" + _replace.Count);
        }

        // 把当前版本的一串文字归一成官方中文；path 只用于未命中日志
        public static string Canon(string raw, string path = null)
        {
            if (string.IsNullOrEmpty(raw)) return raw ?? "";
            if (_cache.TryGetValue(raw, out var cached))
            {
                if (path != null) NoteMiss(raw, path, cached);
                return cached;
            }

            var t = raw.Trim();
            if (_exact.Count > 0 && _exact.TryGetValue(t, out var hit))
            {
                t = hit ?? "";
            }
            else if (_replace.Count > 0)
            {
                for (int i = 0; i < _replace.Count; i++)
                {
                    var r = _replace[i];
                    if (t.IndexOf(r.from, StringComparison.Ordinal) >= 0)
                        t = t.Replace(r.from, r.to);
                }
            }

            if (_cache.Count > 8192) _cache.Clear();
            _cache[raw] = t;
            if (path != null) NoteMiss(raw, path, t);
            return t;
        }

        public static bool IsDefeat(string text)
        {
            if (string.IsNullOrEmpty(text)) return false;
            if (text.IndexOf("DEFEAT", StringComparison.OrdinalIgnoreCase) >= 0) return true;
            var t = Canon(text);
            foreach (var k in DefeatKeys)
                if (t.IndexOf(k, StringComparison.Ordinal) >= 0) return true;
            return false;
        }

        static void NoteMiss(string raw, string path, string canon)
        {
            if (_miss.Count >= 300) return;
            if (string.IsNullOrEmpty(raw) || raw.Length > 80) return;   // 长描述/剧情不补，噪声太大
            if (!HasKana(canon)) return;
            if (_miss.ContainsKey(raw)) return;
            _miss[raw] = path ?? "";
        }

        public static int MissCount => _miss.Count;

        public static void FlushMiss()
        {
            if (_miss.Count == 0 || string.IsNullOrEmpty(_dir)) return;
            try
            {
                var sb = new StringBuilder();
                sb.AppendLine("# 这些文本归一化后仍含日文假名，说明当前 textmap 没覆盖。");
                sb.AppendLine("# 照着下面 raw 补到 textmap\\custom.json 的 exact/replace 里即可（热加载）。");
                sb.AppendLine("# raw text | ui path");
                foreach (var kv in _miss)
                    sb.AppendLine(kv.Key + " | " + kv.Value);
                File.WriteAllText(Path.Combine(_dir, "textmap_miss.txt"), sb.ToString(), new UTF8Encoding(false));
                _miss.Clear();
            }
            catch (Exception) { }
        }

        public static bool HasKana(string s)
        {
            if (string.IsNullOrEmpty(s)) return false;
            foreach (var c in s)
            {
                if (c >= '\u3040' && c <= '\u30ff') return true;
                if (c >= '\u31f0' && c <= '\u31ff') return true;
            }
            return false;
        }

        // 没装 textmap 目录（老版本/精简包）时的兜底：只覆盖规则真正用到的几个词
        static List<TextMapFile> Builtin()
        {
            var jp = new TextMapFile { id = "jp-builtin", name = "内嵌日文兜底", priority = 50 };
            jp.exact["クエスト開始"] = "开始关卡";
            jp.exact["シナリオ再生"] = "播放剧情";
            jp.exact["ボイスなし"] = "无语音";
            jp.exact["敗北"] = "战斗失败";
            jp.exact["所持数"] = "持有数";
            jp.exact["探索を開始したいエリアを選択してください"] = "选择想要开始探索的区域";
            jp.replace.Add(new TextMapReplace { from = "敗北", to = "战斗失败" });
            jp.replace.Add(new TextMapReplace { from = "エリア", to = "区域" });
            jp.replace.Add(new TextMapReplace { from = "購入", to = "购买" });
            jp.replace.Add(new TextMapReplace { from = "強化", to = "强化" });
            jp.replace.Add(new TextMapReplace { from = "挑戦回数", to = "挑战次数" });

            var fan = new TextMapFile { id = "fan-cn-builtin", name = "内嵌汉化兜底", priority = 60 };
            fan.exact["没有声音"] = "无语音";
            fan.exact["击败"] = "战斗失败";
            fan.exact["拥有数量"] = "持有数";
            fan.replace.Add(new TextMapReplace { from = "没有声音", to = "无语音" });
            fan.replace.Add(new TextMapReplace { from = "击败", to = "战斗失败" });
            fan.replace.Add(new TextMapReplace { from = "拥有数量", to = "持有数" });
            return new List<TextMapFile> { jp, fan };
        }
    }
}
