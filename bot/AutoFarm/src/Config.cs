using System;
using System.Collections.Generic;
using System.IO;
using System.Text.Json;

namespace MLGG.AutoFarm
{
    public class CfgItem
    {
        public string name { get; set; } = "";
        public bool enabled { get; set; } = true;
        public int percent { get; set; }
        public int targetLevel { get; set; }
        public bool maxLevel { get; set; }
    }

    public class CfgSub
    {
        public string name { get; set; } = "";
        public bool enabled { get; set; } = true;
        public List<CfgItem> items { get; set; } = new List<CfgItem>();
    }

    public class CfgDaily
    {
        public string mode { get; set; } = "percent";
        public List<CfgSub> subcategories { get; set; } = new List<CfgSub>();
    }

    public class CfgShop
    {
        public string type { get; set; } = "tuneup";
        public List<string> categoryOrder { get; set; } = new List<string>();
        public List<string> disabledCategories { get; set; } = new List<string>();
        public CfgDaily daily { get; set; } = new CfgDaily();
        public List<CfgSub> equipment { get; set; } = new List<CfgSub>();
        public List<CfgSub> artifact { get; set; } = new List<CfgSub>();
        public List<CfgItem> mining { get; set; } = new List<CfgItem>();
    }

    public class CfgParam
    {
        public string key { get; set; } = "";
        public string label { get; set; } = "";
        public string type { get; set; } = "int";
        public int min { get; set; } = 1;
        public int max { get; set; } = 99;
        public List<string> options { get; set; } = new List<string>();
        public string value { get; set; } = "";
    }

    public class CfgDungeon
    {
        public string id { get; set; } = "";
        public string name { get; set; } = "";
        public bool enabled { get; set; } = true;
        // 自动过剧情（默认关闭；剧情有选项，开启后自动选第一个 + Skip + OK）
        public bool storyAuto { get; set; } = false;
        public List<CfgParam> @params { get; set; } = new List<CfgParam>();
        public CfgShop shop { get; set; }

        public int ParamInt(string key, int def)
        {
            foreach (var p in @params)
                if (p.key == key && int.TryParse(p.value, out var v)) return v;
            return def;
        }

        public string ParamStr(string key, string def)
        {
            foreach (var p in @params)
                if (p.key == key) return p.value ?? def;
            return def;
        }
    }

    public class CfgRoot
    {
        public string activeDungeon { get; set; } = "";
        // 文本适配表：auto / official-cn / jp / fan-cn / custom
        // 旧配置没有这个字段时按 auto 处理（同时识别所有版本）
        public string textProfile { get; set; } = "auto";
        public List<CfgDungeon> dungeons { get; set; } = new List<CfgDungeon>();

        public CfgDungeon Active()
        {
            foreach (var d in dungeons)
                if (d.id == activeDungeon) return d;
            return dungeons.Count > 0 ? dungeons[0] : null;
        }
    }

    public static class CfgLoader
    {
        static readonly JsonSerializerOptions Opt = new JsonSerializerOptions
        {
            PropertyNameCaseInsensitive = true,
            ReadCommentHandling = JsonCommentHandling.Skip,
            AllowTrailingCommas = true,
            Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
        };

        public static CfgRoot Load(string path)
        {
            try
            {
                if (!File.Exists(path)) return null;
                var json = File.ReadAllText(path);
                return JsonSerializer.Deserialize<CfgRoot>(json, Opt);
            }
            catch (Exception e)
            {
                AutoFarmPlugin.Log2?.LogWarning("config parse: " + e.Message);
                return null;
            }
        }

        public static DateTime WriteTime(string path)
        {
            try { return File.GetLastWriteTimeUtc(path); } catch { return DateTime.MinValue; }
        }
    }
}


