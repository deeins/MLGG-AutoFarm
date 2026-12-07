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
        // 只在这些副本 id 下生效；空 = 所有副本通用
        public readonly List<string> Dungeons = new List<string>();
        public readonly List<string> Click = new List<string>();
        public readonly List<string> ClickPath = new List<string>();
        public string ClickLabel = "";
        public bool LabeledOnly = false;
        public float Wait = 0.8f;
        public float Cooldown = 1.5f;
        // 条件第一次满足后再等 N 秒才执行（用于结算页先确认 DEFEAT 再点下一步）
        public float Delay = 0f;
        public float DelaySince = -1f;
        public int Index = 0;
        public string Action = "click";
        public float PosX = -1f;
        public float PosY = -1f;
        public float Backoff = 1f;
        // 上次执行时的「界面签名代数」。只有代数没变（同一屏反复点）才累积退避；
        // 流程走完一圈又回到同一屏时，代国会变，退避必须清零，否则每圈越点越慢。
        public long LastFireGen = -1;
        // 条件 + 可点目标首次就绪的时间，用于统计「组件出现 → 点击」的响应延迟
        public float CondSince = -1f;
        public int SameCount;
        public int Escalate;        // 0=指针链 1=onClick 2=真实鼠标注入
        public bool LoggedDup;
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
                    case "dungeon": AddList(cur.Dungeons, val); break;
                    case "click": AddList(cur.Click, val); break;
                    case "clickpath": AddList(cur.ClickPath, val); break;
                    case "clicklabel": cur.ClickLabel = val; break;
                    case "labeled": cur.LabeledOnly = !(val == "0" || val.ToLowerInvariant() == "false"); break;
                    case "wait": float.TryParse(val, out cur.Wait); break;
                    case "cooldown": float.TryParse(val, out cur.Cooldown); break;
                    case "delay": float.TryParse(val, out cur.Delay); break;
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




