using System;
using System.Collections.Generic;
using System.IO;

namespace MLGG.AutoFarm
{
    public class Rule
    {
        public string Id = "";
        public bool Enabled = true;
        public readonly List<string> Has = new List<string>();
        public readonly List<string> Not = new List<string>();
        public readonly List<string> HasText = new List<string>();
        public readonly List<string> NotText = new List<string>();
        public readonly List<string> Click = new List<string>();
        public readonly List<string> ClickPath = new List<string>();
        public string ClickLabel = "";
        public bool LabeledOnly = false;
        public float Wait = 0.8f;
        public float Cooldown = 1.5f;
        public int Index = 0;
        public string Action = "click";
        public float PosX = -1f;
        public float PosY = -1f;
        public float Backoff = 1f;
        public string LastSig = "";
        public int SameCount;
        public float LastFired = -9999f;
    }

    public static class RuleFile
    {
        public static List<Rule> Load(string path)
        {
            var rules = new List<Rule>();
            if (!File.Exists(path)) return rules;

            Rule cur = null;
            foreach (var raw in File.ReadAllLines(path))
            {
                var line = raw.Trim();
                if (line.Length == 0 || line.StartsWith("#") || line.StartsWith("//")) continue;
                if (line.StartsWith("[") && line.EndsWith("]"))
                {
                    var section = line.Trim('[', ']').Trim().ToLowerInvariant();
                    cur = null;
                    if (section == "rule" || section == "规则")
                    {
                        cur = new Rule();
                        rules.Add(cur);
                    }
                    continue;
                }
                if (cur == null) continue;

                int eq = line.IndexOf('=');
                if (eq <= 0) continue;
                var key = line.Substring(0, eq).Trim().ToLowerInvariant();
                var val = line.Substring(eq + 1).Trim();

                switch (key)
                {
                    case "id": cur.Id = val; break;
                    case "enabled": cur.Enabled = !(val == "0" || val.ToLowerInvariant() == "false"); break;
                    case "has": AddList(cur.Has, val); break;
                    case "not": AddList(cur.Not, val); break;
                    case "hastext": AddList(cur.HasText, val); break;
                    case "nottext": AddList(cur.NotText, val); break;
                    case "click": AddList(cur.Click, val); break;
                    case "clickpath": AddList(cur.ClickPath, val); break;
                    case "clicklabel": cur.ClickLabel = val; break;
                    case "labeled": cur.LabeledOnly = !(val == "0" || val.ToLowerInvariant() == "false"); break;
                    case "wait": float.TryParse(val, out cur.Wait); break;
                    case "cooldown": float.TryParse(val, out cur.Cooldown); break;
                    case "index": int.TryParse(val, out cur.Index); break;
                    case "action": cur.Action = val.Trim().ToLowerInvariant(); break;
                    case "pos":
                        {
                            var parts = val.Split(',');
                            if (parts.Length == 2)
                            {
                                float.TryParse(parts[0].Trim(), out cur.PosX);
                                float.TryParse(parts[1].Trim(), out cur.PosY);
                            }
                            break;
                        }
                }
            }
            return rules;
        }

        static void AddList(List<string> dst, string csv)
        {
            foreach (var part in csv.Split(new[] { ',' }, StringSplitOptions.RemoveEmptyEntries))
            {
                var p = part.Trim();
                if (p.Length > 0) dst.Add(p);
            }
        }
    }
}


