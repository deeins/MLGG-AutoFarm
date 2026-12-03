using System;
using System.Collections.Generic;
using System.Text;
using TMPro;
using UnityEngine;
using UnityEngine.UI;

namespace MLGG.AutoFarm
{
    public class UiItem
    {
        public Component Comp;
        public Button Button;
        public Toggle Toggle;
        public GameObject Go;
        public string Label = "";
        public string Path = "";
        public bool Interactable;
    }

    public class UiText
    {
        public string Path = "";
        public string Text = "";
    }

    public class UiSnapshot
    {
        public readonly List<UiItem> Items = new List<UiItem>();
        public readonly List<UiText> Texts = new List<UiText>();

        public string Signature()
        {
            var parts = new List<string>();
            foreach (var it in Items) parts.Add(it.Label + "|" + it.Path);
            parts.Sort(StringComparer.Ordinal);
            return string.Join("\n", parts.ToArray());
        }

        public string Dump()
        {
            var sb = new StringBuilder();
            sb.AppendLine("===== " + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff") + " items=" + Items.Count + " texts=" + Texts.Count + " =====");
            foreach (var it in Items)
                sb.AppendLine(string.Format("[{0}] {1} | {2} | pos={3}", it.Interactable ? "x" : " ", it.Label, it.Path, PosOf(it)));
            return sb.ToString();
        }

        static string PosOf(UiItem it)
        {
            var p = UiScan.ScreenPointOf(it.Comp);
            return ((int)p.x) + "," + ((int)p.y);
        }
    }

    public static class UiScan
    {
        static string Clean(string s)
        {
            if (string.IsNullOrEmpty(s)) return "";
            s = s.Replace("\r", " ").Replace("\n", " ").Trim();
            if (s.Length > 60) s = s.Substring(0, 60);
            return s;
        }

        public static string LabelOf(GameObject go)
        {
            try
            {
                var tmp = go.GetComponentInChildren<TMP_Text>(true);
                if (tmp != null)
                {
                    var t = Clean(tmp.text);
                    if (t.Length > 0) return t;
                }
            }
            catch (Exception) { }
            try
            {
                var t2 = go.GetComponentInChildren<Text>(true);
                if (t2 != null)
                {
                    var t = Clean(t2.text);
                    if (t.Length > 0) return t;
                }
            }
            catch (Exception) { }
            return "";
        }

        public static string PathOf(Transform t)
        {
            var names = new List<string>();
            var cur = t;
            int guard = 0;
            while (cur != null && guard++ < 40)
            {
                names.Add(cur.name);
                cur = cur.parent;
            }
            names.Reverse();
            return string.Join("/", names.ToArray());
        }

        public static UiSnapshot Collect(bool withTexts)
        {
            var snap = new UiSnapshot();

            try
            {
                var buttons = Resources.FindObjectsOfTypeAll<Button>();
                if (buttons != null)
                {
                    foreach (var b in buttons)
                    {
                        try
                        {
                            if (b == null) continue;
                            var go = b.gameObject;
                            if (go == null || !go.activeInHierarchy) continue;
                            snap.Items.Add(new UiItem
                            {
                                Comp = b,
                                Button = b,
                                Go = go,
                                Label = LabelOf(go),
                                Path = PathOf(b.transform),
                                Interactable = b.interactable,
                            });
                        }
                        catch (Exception) { }
                    }
                }
            }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogWarning("scan buttons: " + e.Message); }

            try
            {
                var toggles = Resources.FindObjectsOfTypeAll<Toggle>();
                if (toggles != null)
                {
                    foreach (var t in toggles)
                    {
                        try
                        {
                            if (t == null) continue;
                            var go = t.gameObject;
                            if (go == null || !go.activeInHierarchy) continue;
                            snap.Items.Add(new UiItem
                            {
                                Comp = t,
                                Toggle = t,
                                Go = go,
                                Label = LabelOf(go),
                                Path = PathOf(t.transform),
                                Interactable = t.interactable,
                            });
                        }
                        catch (Exception) { }
                    }
                }
            }
            catch (Exception) { }

            if (withTexts)
            {
                try
                {
                    var texts = Resources.FindObjectsOfTypeAll<TMP_Text>();
                    if (texts != null)
                    {
                        int n = 0;
                        foreach (var t in texts)
                        {
                            try
                            {
                                if (t == null) continue;
                                if (!t.gameObject.activeInHierarchy) continue;
                                var s = Clean(t.text);
                                if (s.Length == 0) continue;
                                snap.Texts.Add(new UiText { Path = PathOf(t.transform), Text = s });
                                if (++n > 400) break;
                            }
                            catch (Exception) { }
                        }
                    }
                }
                catch (Exception) { }
            }

            return snap;
        }

        public static string ClassName(Component c)
        {
            try
            {
                var klass = Il2CppInterop.Runtime.IL2CPP.il2cpp_object_get_class(c.Pointer);
                var namePtr = Il2CppInterop.Runtime.IL2CPP.il2cpp_class_get_name(klass);
                var nsPtr = Il2CppInterop.Runtime.IL2CPP.il2cpp_class_get_namespace(klass);
                string name = System.Runtime.InteropServices.Marshal.PtrToStringAnsi(namePtr) ?? "";
                string ns = System.Runtime.InteropServices.Marshal.PtrToStringAnsi(nsPtr) ?? "";
                return string.IsNullOrEmpty(ns) ? name : ns + "." + name;
            }
            catch (Exception) { return "?"; }
        }

        public static string ComponentsOf(GameObject go)
        {
            try
            {
                var comps = go.GetComponents<Component>();
                if (comps == null) return "";
                var names = new List<string>();
                foreach (var c in comps)
                {
                    if (c == null) continue;
                    names.Add(ClassName(c));
                }
                return string.Join(", ", names.ToArray());
            }
            catch (Exception e) { return "ERR:" + e.GetType().Name; }
        }

        public static Vector2 ScreenPointOf(Component comp)
        {
            try
            {
                var rt = comp.gameObject.GetComponent<RectTransform>();
                if (rt == null) return new Vector2(Screen.width * 0.5f, Screen.height * 0.5f);
                var canvas = comp.GetComponentInParent<Canvas>();
                var cam = canvas != null ? canvas.worldCamera : null;
                return RectTransformUtility.WorldToScreenPoint(cam, rt.position);
            }
            catch (Exception) { return new Vector2(Screen.width * 0.5f, Screen.height * 0.5f); }
        }

        public static void Invoke(Button b)
        {
            if (b == null) return;
            Invoke(new UiItem { Comp = b, Button = b, Go = b.gameObject });
        }

        public static void Invoke(UiItem item)
        {
            try
            {
                var comp = item.Comp;
                if (comp == null) return;
                var tr = comp.transform;
                var es = UnityEngine.EventSystems.EventSystem.current;
                UnityEngine.EventSystems.PointerEventData ped = null;
                if (es != null)
                {
                    ped = new UnityEngine.EventSystems.PointerEventData(es);
                    ped.position = ScreenPointOf(comp);
                    ped.pressPosition = ped.position;
                    ped.button = UnityEngine.EventSystems.PointerEventData.InputButton.Left;
                    ped.pointerId = -1;
                }

                bool handled = false;
                if (ped != null)
                {
                    // 在自身及最多 3 层父节点上依次派发 down/up/click，覆盖 EventTrigger 与自定义 IPointerClickHandler
                    var cur = tr;
                    for (int level = 0; level < 4 && cur != null; level++)
                    {
                        var go = cur.gameObject;
                        bool d = UnityEngine.EventSystems.ExecuteEvents.Execute(go, ped, UnityEngine.EventSystems.ExecuteEvents.pointerDownHandler);
                        bool u = UnityEngine.EventSystems.ExecuteEvents.Execute(go, ped, UnityEngine.EventSystems.ExecuteEvents.pointerUpHandler);
                        bool c = UnityEngine.EventSystems.ExecuteEvents.Execute(go, ped, UnityEngine.EventSystems.ExecuteEvents.pointerClickHandler);
                        handled |= (d || u || c);
                        cur = cur.parent;
                    }
                }

                if (!handled)
                {
                    if (item.Button != null) item.Button.onClick.Invoke();
                    else if (item.Toggle != null) item.Toggle.isOn = !item.Toggle.isOn;
                }
            }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogWarning("invoke: " + e.Message); }
        }

        // 在归一化屏幕坐标 (0..1) 处做一次 UI 射线点击，用于没有 Button 组件的元素
        public static bool ClickAt(float nx, float ny)
        {
            try
            {
                var es = UnityEngine.EventSystems.EventSystem.current;
                if (es == null) return false;
                var ped = new UnityEngine.EventSystems.PointerEventData(es);
                ped.position = new Vector2(nx * Screen.width, ny * Screen.height);
                var results = new Il2CppSystem.Collections.Generic.List<UnityEngine.EventSystems.RaycastResult>();
                es.RaycastAll(ped, results);
                if (results.Count == 0) return false;
                var go = results[0].gameObject;
                UnityEngine.EventSystems.ExecuteEvents.Execute(go, ped, UnityEngine.EventSystems.ExecuteEvents.pointerClickHandler);
                return true;
            }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogWarning("clickAt: " + e.Message); return false; }
        }
    }
}



