using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Windows.Automation;
using Map = System.Collections.Generic.Dictionary<string,object>;

namespace Nassimdive
{
    internal static partial class Desktop
    {
        [StructLayout(LayoutKind.Sequential)] struct ComboInfo
        {
            public int size;
            public Rect item,button;
            public uint state;
            public IntPtr combo,edit,list;
        }
        [DllImport("user32.dll")] static extern bool GetComboBoxInfo(IntPtr h,ref ComboInfo info);

        static bool IsNativeChild(IntPtr control,IntPtr host,int pid)
        {
            int owner;
            return control!=IntPtr.Zero && control!=host && GetAncestor(control,2)==host &&
                IsWindowVisible(control) && IsWindowEnabled(control) &&
                GetWindowThreadProcessId(control,out owner)!=0 && owner==pid;
        }

        internal static bool NativeMenuOpen(IntPtr host,bool full=false)
        {
            var info=new ThreadInfo{size=ThreadInfoSize};
            if(!GetGUIThreadInfo(0,ref info) || info.active!=host || info.menuOwner!=IntPtr.Zero ||
                (info.flags & (4|16))!=0) return true;
            if(info.capture!=IntPtr.Zero) {
                string cls=WClass(info.capture);
                if(cls=="ComboLBox" || cls=="#32768") return true;
            }
            return full && Popups(ProcessOf(host)).Count!=0;
        }

        // A named choice has two separate pointer presses. Neither uses
        // coordinates from the planner. Only the original native control can
        // open a list, and only its own popup can receive the second press.
        internal static object ObjectiveChoice(Map a,Map response,Func<int,int,bool> stopPoint)
        {
            Objective.InputGuard(a,true);
            var host=Window(a);
            int pid=ProcessOf(host),window=host.ToInt32();
            var entry=GetObserved(a,host);
            var label=Opt.Str(a,"title");
            bool combo=Opt.Str(a,"role")=="ComboBox";
            if(entry.Type!=(combo?ControlType.ComboBox:ControlType.Button) ||
                !entry.Element.Current.IsEnabled || Popups(pid).Count!=0)
                throw new Exception("Expected an enabled native choice control with no open menu.");
            var handle=new IntPtr(entry.Element.Current.NativeWindowHandle);
            if(!IsNativeChild(handle,host,pid))
                throw new Exception("Cannot prove the native control belongs to this window.");
            response["choiceInputs"]=0;
            if(combo) {
                object pattern;
                if(!entry.Element.TryGetCurrentPattern(SelectionPattern.Pattern,out pattern))
                    throw new Exception("The combo box does not report its selection.");
                var items=((SelectionPattern)pattern).Current.GetSelection();
                if(items.Length==1 && !items[0].Current.IsPassword && items[0].Current.Name==label) {
                    GetObserved(a,host);
                    Objective.InputGuard(a,true);
                    return new {window,chosen=true,already=true};
                }
            }

            var trigger=entry.Element;
            if(combo) {
                var arrows=trigger.FindAll(TreeScope.Children,
                    new PropertyCondition(AutomationElement.ControlTypeProperty,ControlType.Button));
                if(arrows.Count!=1) throw new Exception("No unique native combo button.");
                trigger=arrows[0];
            }
            var start=NativeChoicePoint(trigger);
            var open=ChoiceClick(start);
            Action opener=delegate {
                Objective.InputGuard(a,true);
                var now=GetObserved(a,host).Element.Current;
                if(!now.IsEnabled || new IntPtr(now.NativeWindowHandle)!=handle ||
                    !IsNativeChild(handle,host,pid) || Popups(pid).Count!=0 ||
                    !now.BoundingRectangle.Contains(start) || NativeChoicePoint(trigger)!=start)
                    throw new Exception("Native choice control changed. Inspect before continuing.");
                CheckPoint(open,host);
            };
            Input.Run(open,opener,stopPoint,opener,delegate {Objective.BeforeDispatch(a);});
            response["choiceInputs"]=1;

            IntPtr popup=IntPtr.Zero;
            while(popup==IntPtr.Zero) {
                Objective.InputGuard(a,false,true);
                var visible=Popups(pid);
                if(visible.Count>1) throw new Exception("Multiple native menus appeared. Inspect the window.");
                if(visible.Count==1) popup=visible[0];
                else Session.Pause(15);
            }
            Action owner=delegate {
                Objective.InputGuard(a,false,true);
                var visible=Popups(pid);
                if(visible.Count!=1 || visible[0]!=popup || !IsWindowVisible(popup) ||
                    ProcessOf(popup)!=pid || !IsNativeChild(handle,host,pid) ||
                    new IntPtr(GetObserved(a,host).Element.Current.NativeWindowHandle)!=handle)
                    throw new Exception("Native menu changed or lost its original owner.");
                if(combo) {
                    var bounds=new ComboInfo{size=Marshal.SizeOf(typeof(ComboInfo))};
                    if(WClass(popup)!="ComboLBox" || !GetComboBoxInfo(handle,ref bounds) ||
                        bounds.combo!=handle || bounds.list!=popup)
                        throw new Exception("Cannot bind the list to this combo box.");
                } else {
                    var info=new ThreadInfo{size=ThreadInfoSize};
                    if(WClass(popup)!="#32768" || !GetGUIThreadInfo(0,ref info) ||
                        info.active!=host || info.menuOwner!=handle)
                        throw new Exception("Cannot bind the menu to this button.");
                }
            };
            owner();
            var match=NativeChoiceItem(popup,combo,label);
            var point=NativeChoicePoint(match);
            var select=ChoiceClick(point);
            Action guard=delegate {
                owner();
                if(NativeChoicePoint(match)!=point || match.Current.Name!=label)
                    throw new Exception("Native menu item changed. Inspect the menu.");
                CheckPoint(select,popup);
                Objective.InputGuard(a,false,true);
            };
            Input.Run(select,guard,stopPoint,delegate {
                if(!Automation.Compare(match,NativeChoiceItem(popup,combo,label)))
                    throw new Exception("Native menu item identity changed before selection.");
                guard();
            });
            response["choiceInputs"]=2;
            while(IsWindowVisible(popup)) {
                Objective.InputGuard(a,false,true);
                Session.Pause(15);
            }
            while(NativeMenuOpen(host)) {
                Objective.InputGuard(a,false,true);
                Session.Pause(15);
            }
            Objective.InputGuard(a,false);
            if(Popups(pid).Count!=0) throw new Exception("Unexpected second native menu.");
            return new {window,chosen=true,already=false};
        }

        static AutomationElement NativeChoiceItem(IntPtr popup,bool combo,string label)
        {
            var root=AutomationElement.FromHandle(popup);
            // Fetch metadata in the existing direct-child query. Each call,
            // including the pre-press identity check, enumerates anew.
            var cache=new CacheRequest {TreeFilter=Automation.RawViewCondition};
            cache.Add(AutomationElement.IsPasswordProperty);
            cache.Add(AutomationElement.ControlTypeProperty);
            cache.Add(AutomationElement.NameProperty);
            AutomationElementCollection children;
            using(cache.Activate()) children=root.FindAll(TreeScope.Children,Condition.TrueCondition);
            if(children.Count>256) throw new Exception("Native menu too large to verify.");
            var role=combo?ControlType.ListItem:ControlType.MenuItem;
            AutomationElement found=null;
            foreach(AutomationElement child in children) {
                Session.Check();
                var c=child.Cached;
                if(!c.IsPassword && c.ControlType==role &&
                    String.Equals(c.Name,label,StringComparison.OrdinalIgnoreCase)) {
                    if(found!=null || c.Name!=label)
                        throw new Exception("Expected one native menu label with exact capitalization.");
                    var current=child.Current;
                    if(current.IsPassword || current.ControlType!=role || current.Name!=label)
                        throw new Exception("Native menu item changed. Inspect the menu.");
                    found=child;
                }
            }
            if(found==null) throw new Exception("Native option missing. Inspect the open menu.");
            return found;
        }

        static System.Windows.Point NativeChoicePoint(AutomationElement target)
        {
            var info=target.Current;
            var rect=info.BoundingRectangle;
            if(info.IsPassword || !info.IsEnabled || info.IsOffscreen || rect.IsEmpty ||
                rect.Width<=0 || rect.Height<=0)
                throw new Exception("Choice target is disabled or offscreen.");
            var point=new System.Windows.Point((int)Math.Floor(rect.Left+rect.Width/2.0),
                                               (int)Math.Floor(rect.Top+rect.Height/2.0));
            var hit=AutomationElement.FromPoint(point);
            if(hit==null || !Automation.Compare(target,hit))
                throw new Exception("Another element covers the choice target.");
            return point;
        }

        static Map ChoiceClick(System.Windows.Point point)
        {
            return new Map{{"op","click"},{"x",(int)point.X},{"y",(int)point.Y}};
        }
    }
}
