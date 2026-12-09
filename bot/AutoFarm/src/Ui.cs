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
        // 归一化前的原始文字：只用于 textmap_miss.txt / 排障
        public string RawLabel = "";
        public string Path = "";
        public bool Interactable;
    }

    public class UiText
    {
        public string Path = "";
        public string Text = "";
        // 归一化前的原始文字：只用于 textmap_miss.txt / 排障
        public string RawText = "";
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
        static string Clean(string s, int max = 60)
        {
            if (string.IsNullOrEmpty(s)) return "";
            s = s.Replace("\r", " ").Replace("\n", " ").Trim();
            if (s.Length > max) s = s.Substring(0, max);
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
                // 只用场景里激活的对象：Resources.FindObjectsOfTypeAll 会连
                // 预制体/资源里的 Button 一起返回（商店界面动辄几千个），
                // 每 0.5~1.5 秒扫一次会卡在升级动画上。
                var buttons = UnityEngine.Object.FindObjectsOfType<Button>();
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
                var toggles = UnityEngine.Object.FindObjectsOfType<Toggle>();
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
                    var texts = UnityEngine.Object.FindObjectsOfType<TMP_Text>();
                    if (texts != null)
                    {
                        int n = 0;
                        foreach (var t in texts)
                        {
                            try
                            {
                                if (t == null) continue;
                                if (!t.gameObject.activeInHierarchy) continue;
                                var s = Clean(t.text, 240);   // 遗物描述较长，别在 60 字处截断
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

        // ---- 真实输入注入：模拟鼠标按下/抬起（跨帧），用于忽略合成事件的按钮 ----
        static bool _pendingRelease;
        static Vector2 _pendingPos;

        public static bool RealClick(Vector2 pos)
        {
            try
            {
                var mouse = UnityEngine.InputSystem.Mouse.current;
                if (mouse == null) return false;
                var st = new UnityEngine.InputSystem.LowLevel.MouseState
                {
                    position = pos,
                    buttons = 1,
                };
                UnityEngine.InputSystem.InputSystem.QueueStateEvent(mouse, st);
                UnityEngine.InputSystem.InputSystem.Update();
                _pendingPos = pos;
                _pendingRelease = true;
                return true;
            }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogWarning("realclick: " + e.Message); return false; }
        }

        public static void TickRealClick()
        {
            if (!_pendingRelease) return;
            _pendingRelease = false;
            try
            {
                var mouse = UnityEngine.InputSystem.Mouse.current;
                if (mouse == null) return;
                var st = new UnityEngine.InputSystem.LowLevel.MouseState
                {
                    position = _pendingPos,
                    buttons = 0,
                };
                UnityEngine.InputSystem.InputSystem.QueueStateEvent(mouse, st);
                UnityEngine.InputSystem.InputSystem.Update();
            }
            catch (Exception) { }
        }
        public static void Invoke(Button b)
        {
            if (b == null) return;
            Invoke(new UiItem { Comp = b, Button = b, Go = b.gameObject });
        }

        /// <summary>mode: 0=指针事件链 1=直接 onClick 2=真实鼠标注入</summary>
        public static void Invoke(UiItem item, int mode = 0)
        {
            try
            {
                var comp = item.Comp;
                if (comp == null) return;

                if (mode == 1)
                {
                    if (item.Button != null) item.Button.onClick.Invoke();
                    else if (item.Toggle != null) item.Toggle.isOn = !item.Toggle.isOn;
                    return;
                }
                if (mode == 2)
                {
                    var sp = ScreenPointOf(comp);
                    if (RealClick(sp)) return;
                }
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

        // 直接触发 onClick / Toggle，绕过指针事件与 CanvasGroup.IsInteractable 的拦截。
        // 事件结果页的「下一步」有 SoundEffectOnClick：指针点击会先播音效，但
        // Button.OnPointerClick 因为父 CanvasGroup.interactable=false 而拒绝调用 onClick。
        public static bool InvokeDirect(UiItem item)
        {
            try
            {
                if (item == null) return false;
                if (item.Button != null)
                {
                    item.Button.onClick.Invoke();
                    return true;
                }
                if (item.Toggle != null)
                {
                    item.Toggle.isOn = !item.Toggle.isOn;
                    return true;
                }
            }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogWarning("invokeDirect: " + e.Message); }
            return false;
        }

        // 诊断：按钮可交互状态、onClick 持久监听、父 CanvasGroup 状态
        public static string ClickState(UiItem item)
        {
            try
            {
                if (item == null) return "null";
                var sb = new StringBuilder();
                if (item.Button != null)
                {
                    var b = item.Button;
                    sb.Append("button interactable=").Append(b.interactable)
                      .Append(" IsInteractable=").Append(b.IsInteractable())
                      .Append(" onClick=").Append(b.onClick.GetPersistentEventCount());
                    for (int i = 0; i < b.onClick.GetPersistentEventCount(); i++)
                    {
                        try
                        {
                            sb.Append(" [").Append(b.onClick.GetPersistentTarget(i)).Append(".")
                              .Append(b.onClick.GetPersistentMethodName(i)).Append("]");
                        }
                        catch (Exception) { }
                    }
                }
                if (item.Toggle != null)
                {
                    var t = item.Toggle;
                    sb.Append(" toggle interactable=").Append(t.interactable)
                      .Append(" IsInteractable=").Append(t.IsInteractable())
                      .Append(" isOn=").Append(t.isOn);
                }
                var tr = item.Comp != null ? item.Comp.transform : null;
                int lvl = 0;
                while (tr != null && lvl < 8)
                {
                    var cg = tr.GetComponent<CanvasGroup>();
                    if (cg != null)
                    {
                        sb.Append(" cg[").Append(tr.name).Append("] interactable=").Append(cg.interactable)
                          .Append(" blocks=").Append(cg.blocksRaycasts)
                          .Append(" alpha=").Append(cg.alpha.ToString("F2"));
                    }
                    tr = tr.parent;
                    lvl++;
                }
                return sb.ToString();
            }
            catch (Exception e) { return "err:" + e.Message; }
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





