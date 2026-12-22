using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows.Automation;
using Map = System.Collections.Generic.Dictionary<string,object>;

namespace Nassimdive
{
    internal static partial class Desktop
    {
        [DllImport("user32.dll")] static extern IntPtr GetDlgItem(IntPtr dialog,int id);

        static string PickPath(Map a)
        {
            try { return FileDrop.Paths(new[]{Opt.Str(a,"path")})[0]; }
            catch(Exception) { throw new ArgumentException("filePick requires one existing regular local file without links."); }
        }

        [DllImport("user32.dll")] static extern int GetDlgCtrlID(IntPtr h);

        // cmb13 can be the Edit, the ComboBox, or an enclosing ComboBoxEx32.
        // Walk upward from the actual edit, including nested dialog layouts.
        static bool UnderFileNameControl(IntPtr edit,IntPtr dlg,int pid)
        {
            for(var h=edit;h!=IntPtr.Zero && h!=dlg;h=GetAncestor(h,1)) // GA_PARENT
            {
                if(!IsNativeChild(h,dlg,pid)) return false;
                string cls=WClass(h);
                if(cls!="Edit" && cls!="ComboBox" && cls!="ComboBoxEx32") return false;
                if(GetDlgCtrlID(h)==1148) return true;
            }
            return false;
        }

        static bool IsVerifiedFileEdit(IntPtr handle,AutomationElement candidate,IntPtr dlg,int pid,bool focused)
        {
            if(!IsNativeChild(handle,dlg,pid) || WClass(handle)!="Edit" ||
               (WindowStyle(handle,-16)&0x820)!=0) return false;
            var cur=candidate.Current;
            return cur.ControlType==ControlType.Edit && (!focused || cur.HasKeyboardFocus) && cur.IsEnabled &&
                !cur.IsPassword && !cur.IsOffscreen && cur.ProcessId==pid &&
                cur.NativeWindowHandle==handle.ToInt32() &&
                (UnderFileNameControl(handle,dlg,pid) || IsFileField(candidate,dlg,focused));
        }

        static bool NativeFileDialog(IntPtr dlg,int pid)
        {
            if(WClass(dlg)!="#32770" || OpenButton(dlg,pid)==IntPtr.Zero) return false;
            var field=GetDlgItem(dlg,1148);
            if(field!=IntPtr.Zero && WClass(field)=="Edit" && UnderFileNameControl(field,dlg,pid)) return true;
            bool found=false;
            EnumChildWindows(dlg,delegate(IntPtr h,IntPtr unused) {
                found=WClass(h)=="Edit" && UnderFileNameControl(h,dlg,pid);
                return !found;
            },IntPtr.Zero);
            return found;
        }

        static IntPtr OpenButton(IntPtr dlg,int pid)
        {
            // ProcessOf accepts only top-level windows. IDOK is a child HWND
            // and may be disabled until a filename has been entered.
            var button=IntPtr.Zero;
            bool ambiguous=false;
            EnumChildWindows(dlg,delegate(IntPtr h,IntPtr unused) {
                int owner;
                if(GetDlgCtrlID(h)!=1 || WClass(h)!="Button" || !IsWindowVisible(h) ||
                   GetAncestor(h,2)!=dlg || GetWindowThreadProcessId(h,out owner)==0 || owner!=pid) return true;
                if(button!=IntPtr.Zero) { ambiguous=true; return false; }
                button=h;
                return true;
            },IntPtr.Zero);
            if(ambiguous) throw new Exception("Ambiguous native Open button.");
            return button;
        }

        // Save As has the same class, cmb13 and IDOK. Require a positive
        // Open verb as well. Ignore accelerator decorations on localized labels.
        static readonly HashSet<string> OpenVerbs=new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
            "Open","Ouvrir","Öffnen","Abrir","Apri","Openen","Åpne","Öppna","Åbn","Avaa",
            "Otwórz","Otevřít","Otvoriť","Megnyitás","Deschidere","Abrir arquivo","Aç","Άνοιγμα",
            "Открыть","Відкрити","Отвори","فتح","פתח","開く","打开","開啟","열기","เปิด","Buka"
        };
        static bool OpenVerb(string label)
        {
            string text=(label??"").Replace("&","").Trim();
            if(text.EndsWith("(O)",StringComparison.OrdinalIgnoreCase)) text=text.Substring(0,text.Length-3).TrimEnd();
            return OpenVerbs.Contains(text);
        }

        // A file list or address bar may have focus by the time the caller
        // observes the dialog. Search native edits only, never shell items.
        static AutomationElement PickField(IntPtr dlg,int pid,Action guard,Action pause,ref string diag)
        {
            while(true)
            {
                guard();
                var edits=new List<IntPtr>();
                EnumChildWindows(dlg,delegate(IntPtr h,IntPtr unused) {
                    if(IsNativeChild(h,dlg,pid) && WClass(h)=="Edit") edits.Add(h);
                    return edits.Count<16;
                },IntPtr.Zero);
                if(edits.Count>=16) throw new Exception("Too many native edits in the file dialog.");
                AutomationElement field=null;
                bool canonical=false,stale=false;
                foreach(var handle in edits)
                {
                    guard();
                    try
                    {
                        var candidate=AutomationElement.FromHandle(handle);
                        if(!IsVerifiedFileEdit(handle,candidate,dlg,pid,false)) continue;
                        if(field!=null) throw new Exception("Ambiguous File name edit.");
                        field=candidate;
                        canonical=UnderFileNameControl(handle,dlg,pid);
                    }
                    catch(ElementNotAvailableException) { stale=true; break; }
                }
                diag="edits="+edits.Count+"|1148="+canonical+"|stale="+stale;
                if(!stale && field!=null) return field;
                pause();
            }
        }

        // One snapshot request owns the entire transaction. Never open a new
        // picker, redirect input to a replacement dialog, or retry a press.
        internal static object FilePick(Map a,Map response,Func<int,int,bool> stopPoint,Action onDispatch=null)
        {
            string stage="request",diag="";
            bool attempted=false,openAttempted=false;
            Action dispatch=delegate {
                attempted=true;
                if(onDispatch!=null) onDispatch();
            };
            try
            {
                if(a.Keys.Any(k=>k!="op" && k!="window" && k!="pid" && k!="path" && k!="ms"))
                    throw new ArgumentException("Expected filePick with window, pid, path and optional ms.");
                int pid=Opt.Num(a,"pid",1,int.MaxValue),ms=Opt.Num(a,"ms",100,5000,4000);
                var clock=Stopwatch.StartNew();
                Action pause=delegate {
                    long left=Math.Min(ms-clock.ElapsedMilliseconds,Session.BatchRemaining());
                    if(left>0) Session.Pause((int)Math.Min(6,left));
                    else Session.Check();
                };
                stage="path";
                string path=PickPath(a);
                stage="dialog";
                var host=Window(a);
                IntPtr dlg=IntPtr.Zero;
                int dlgPid=0;
                bool native=false;
                while(true)
                {
                    Session.Check();
                    dlg=Foreground();
                    dlgPid=VisiblePid(dlg);
                    if(dlg!=IntPtr.Zero && dlg!=host && dlgPid>0 && ForegroundDialog(host,pid,dlg) && !IsIconic(dlg) &&
                       ((native=NativeFileDialog(dlg,dlgPid)) || CaptionIs(dlg,"Open") || CaptionIs(dlg,"Open File")) && !NativeMenuOpen(dlg))
                        break;
                    if(clock.ElapsedMilliseconds>=ms || Session.BatchRemaining()<=0)
                        throw new Exception("Expected the foreground Open dialog owned by the specified window and process.");
                    pause();
                }
                Action guard=delegate {
                    Session.CheckDesktop();
                    Session.CheckDisplay();
                    if(clock.ElapsedMilliseconds>=ms || Session.BatchRemaining()<=0)
                        throw new TimeoutException("filePick timed out at "+stage+(diag==""?"":" ("+diag+")")+". Inspect the current dialog.");
                    if(VisiblePid(dlg)!=dlgPid || !ForegroundDialog(host,pid,dlg) || IsIconic(dlg) ||
                       (native ? WClass(dlg)!="#32770" : !CaptionIs(dlg,"Open") && !CaptionIs(dlg,"Open File")) || NativeMenuOpen(dlg))
                        throw new Exception("Expected the foreground Open dialog owned by the specified window and process.");
                };
                guard();
                stage="field";
                var field=PickField(dlg,dlgPid,guard,pause,ref diag);
                var edit=(IntPtr)field.Current.NativeWindowHandle;
                object pattern;
                if(!IsNativeChild(edit,dlg,dlgPid) || WClass(edit)!="Edit" ||
                   !field.TryGetCurrentPattern(ValuePattern.Pattern,out pattern) || ((ValuePattern)pattern).Current.IsReadOnly)
                    throw new Exception("Cannot verify a writable native File name edit.");
                var value=(ValuePattern)pattern;
                Action check=delegate {
                    guard();
                    var focused=AutomationElement.FocusedElement;
                    if(focused==null || !Automation.Compare(field,focused) ||
                       !IsVerifiedFileEdit(edit,focused,dlg,dlgPid,true) || !FocusedEdit(dlg,dlgPid,edit) || value.Current.IsReadOnly)
                        throw new Exception("The File name edit changed. Inspect before continuing.");
                    guard();
                };

                // Verify the original IDOK before writing, even if disabled
                // until a valid name is present.
                stage="button";
                IntPtr button;
                while((button=OpenButton(dlg,dlgPid))==IntPtr.Zero)
                {
                    guard();
                    pause();
                }
                var open=AutomationElement.FromHandle(button);
                Action verifyButton=delegate {
                    var cur=open.Current;
                    if(OpenButton(dlg,dlgPid)!=button || cur.ControlType!=ControlType.Button ||
                       cur.NativeWindowHandle!=button.ToInt32() ||
                       !OpenVerb(cur.Name) || (native && !UnderFileNameControl(edit,dlg,dlgPid)))
                        throw new Exception("Cannot verify the native Open button.");
                };
                verifyButton();
                if(!field.Current.HasKeyboardFocus)
                {
                    stage="focus";
                    var start=NativeChoicePoint(field);
                    Action focus=delegate {
                        guard();
                        if(!IsNativeChild(edit,dlg,dlgPid) || field.Current.NativeWindowHandle!=edit.ToInt32() ||
                           !IsVerifiedFileEdit(edit,field,dlg,dlgPid,false) || value.Current.IsReadOnly || NativeChoicePoint(field)!=start)
                            throw new Exception("File name edit moved or changed.");
                        guard();
                    };
                    Input.Run(ChoiceClick(start),focus,stopPoint,focus,dispatch);
                    while(true)
                    {
                        guard();
                        var focused=AutomationElement.FocusedElement;
                        if(focused!=null && Automation.Compare(field,focused) && IsVerifiedFileEdit(edit,focused,dlg,dlgPid,true)) break;
                        pause();
                    }
                }
                stage="replace";
                check();
                // Keep these outside the provider fallback. A display reset must
                // abort the picker, never trigger Ctrl+A and keyboard entry.
                Session.Check();
                Session.CheckDisplay();
                dispatch();
                // SetValue replaces the complete selection. If the provider
                // refuses it, select all and type once under the same focus guard.
                try { Bounded(delegate { value.SetValue(path); },Math.Max(1,ms-(int)clock.ElapsedMilliseconds)); }
                catch(InvalidOperationException) { }
                catch(COMException) { }
                catch(NotSupportedException) { }
                check();
                if(PickerValue(field,value)!=path)
                {
                    Input.Run(new Map{{"op","key"},{"keys","ctrl+a"}},check,stopPoint,null,dispatch);
                    TypePath(dlg,dlgPid,field,value,path,check,guard);
                }
                stage="verify";
                while(PickerValue(field,value)!=path)
                {
                    check();
                    pause();
                }
                check();
                stage="button";
                while(!IsWindowEnabled(button))
                {
                    check();
                    verifyButton();
                    pause();
                }
                Func<System.Windows.Point> point=delegate {
                    verifyButton();
                    if(!IsNativeChild(button,dlg,dlgPid)) throw new Exception("Open button became unavailable.");
                    return NativeChoicePoint(open);
                };
                var center=point();
                var click=ChoiceClick(center);
                Action hit=delegate {
                    guard();
                    if(WindowFromPoint(new System.Drawing.Point((int)center.X,(int)center.Y))!=button)
                        throw new Exception("Open button moved or is covered.");
                };
                stage="open";
                Input.Run(click,hit,stopPoint,delegate {
                    if(PickPath(a)!=path || point()!=center)
                        throw new Exception("The file or Open button changed.");
                    check();
                    if(PickerValue(field,value)!=path) throw new Exception("File name mismatch. No confirmation sent.");
                    hit();
                },delegate { openAttempted=true; dispatch(); });
                stage="close";
                while(true)
                {
                    Session.CheckDesktop();
                    if(clock.ElapsedMilliseconds>=ms || Session.BatchRemaining()<=0)
                        throw new TimeoutException("Open was clicked but dialog closure and owner focus were not verified in time.");
                    if(ProcessOf(host)!=pid) throw new Exception("The file dialog owner changed after the click.");
                    if(!IsWindowVisible(dlg) && Foreground()==host && IsWindowEnabled(host) && ActivePopup(host)==IntPtr.Zero)
                        return new {window=host.ToInt64(),pid,dialog=dlg.ToInt64(),submitted=1,closed=true};

                    pause();
                }
            }
            catch(Exception ex)
            {
                response["filePick"]=new {stage,attempted,openAttempted,diag,detail=Session.Diagnostic(ex,"filePick "+stage)};
                if(attempted) response["attempted"]=true;
                throw;
            }
        }
    }
}
