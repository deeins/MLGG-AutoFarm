using BepInEx;
using BepInEx.Logging;
using BepInEx.Unity.IL2CPP;
using UnityEngine;

namespace MLGG.AutoFarm
{
    [BepInPlugin("mlgg.autofarm", "MLGG AutoFarm", "0.1.0")]
    public class AutoFarmPlugin : BasePlugin
    {
        internal static string PluginDir;
        internal static ManualLogSource Log2;

        public override void Load()
        {
            PluginDir = System.IO.Path.GetDirectoryName(System.Reflection.Assembly.GetExecutingAssembly().Location);
            Log2 = Log;
            Log.LogInfo("AutoFarm v0.1.0 loaded, dir=" + PluginDir);
            AddComponent<AutoFarmRunner>();
        }
    }
}
