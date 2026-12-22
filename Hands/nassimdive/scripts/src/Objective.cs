using System;
using System.Collections;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.RegularExpressions;
using System.Windows.Automation;
using Map = System.Collections.Generic.Dictionary<string,object>;

namespace Nassimdive
{
    internal static partial class Capture
    {
        internal static Rectangle ObjectiveFrame(Map a, IntPtr host, out Size size)
        {
            RequireFrame(a);
            if(owner!=host) throw new Exception("Use the latest image of the intended window.");
            size=pixels;
            return source;
        }
    }

    internal sealed partial class Live
    {
        internal static Rectangle ObjectiveFrame(Map a, IntPtr host, out Size size)
        {
            var s=Refresh();
            if(s.area.Target!=host || s.revision!=Opt.Num(a,"frame",1,int.MaxValue))
                throw new Exception("Stale objective frame. Inspect the latest live view.");
            size=new Size(s.width,s.height);
            return s.area.Box;
        }
    }

    internal static partial class Desktop
    {
        // ValuePattern can contain sensitive data. Only compare a supplied
        // literal for a specific non-password control. No values leave here.
        internal static bool ValueMatches(Map a, IntPtr host, bool editable=false)
        {
            bool empty;
            return CompareValue(a,host,editable,out empty);
        }
        internal static bool CompareValue(Map a, IntPtr host, bool editable,out bool empty)
        {
            var item=GetObserved(a,host);
            if(RequiresNotepadProof(item))
            {
                if(!IsNotepadEditor(item)) throw new Exception("Cannot verify a comparable Notepad editor.");
                return CompareNotepadValue(a,item,editable,out empty);
            }
            object pattern;
            if((item.Type!=ControlType.Edit && item.Type!=ControlType.ComboBox) ||
               !item.Element.TryGetCurrentPattern(ValuePattern.Pattern,out pattern))
                throw new Exception("Control does not expose a comparable value.");
            if(editable && (!item.Element.Current.IsEnabled || ((ValuePattern)pattern).Current.IsReadOnly))
                throw new Exception("Field is no longer writable.");
            string expected=Opt.Str(a,"value","");
            if(expected.Length>4000) throw new Exception("Value is too long.");
            var actual=EditorValue(ReadField(item,item.Element,(ValuePattern)pattern,4000));
            empty=actual=="";
            bool match=String.Equals(actual,expected,StringComparison.Ordinal);
            GetObserved(a,host);
            return match;
        }

        static bool CompareNotepadValue(Map a,Observed item,bool editable,out bool empty)
        {
            string expected=Opt.Str(a,"value","");
            if(expected.Length>4000) throw new Exception("Value is too long.");
            if(editable) WritableEditor(item);
            var el=item.Element;
            string actual=ReadField(item,el,FieldPattern(el),4000);
            if(GetObserved(a,item.Window)!=item || !IsNotepadEditor(item))
                throw new Exception("Notepad editor changed during comparison.");
            // A CR/LF-only file has content, including when ValuePattern is absent.
            empty=actual.Length==0;
            return string.Equals(actual,expected,StringComparison.Ordinal);
        }

        // Rich-text editors (Discord's Slate composer) report an empty field as
        // a byte order mark or zero-width space plus a line break. Typed text
        // reads back exactly, so only an otherwise blank value counts as empty.
        static string EditorValue(string value)
        {
            if(value==null) return "";
            foreach(char c in value)
                if(c!='\uFEFF' && c!='\u200B' && c!='\n' && c!='\r') return value;
            return "";
        }

        internal static bool ToggleMatches(Map a,IntPtr host)
        {
            var item=GetObserved(a,host);
            object state=item.Element.GetCurrentPropertyValue(TogglePattern.ToggleStateProperty,true);
            return state is ToggleState && state.ToString()==Opt.Str(a,"toggleBefore");
        }

        // A compact control-only inspection conveys labels and states. The
        // result contains no field values, usable IDs or image coordinates.
        internal static List<object> InspectControls(IntPtr host)
        {
            try {
                var scan=(Map)UI(new Map{{"op","ui"},{"window",host.ToInt32()},{"limit",80}});
                if((bool)scan["partial"]) throw new Exception("The control tree is incomplete.");
                var names=new List<object>();
                foreach(Map row in (List<object>)scan["controls"]) {
                    if(row.ContainsKey("truncated")) throw new Exception("A control label was truncated.");
                    if((string)row["type"]=="Window" || (string)row["name"]=="") continue;
                    row.Remove("x"); row.Remove("y"); row.Remove("bounds"); row.Remove("control");
                    if((bool)row["enabled"]) row.Remove("enabled");
                    if(!(bool)row["focused"]) row.Remove("focused");
                    names.Add(row);
                }
                if(names.Count==0) throw new Exception("No named controls were reported.");
                return names;
            }
            finally {controls.Clear();}
        }

        // Match the JS whitespace contract. A required word filters UIA rows
        // before the result cap, but never shortens the bounded tree walk.
        // Compare full private names, not Describe's 180-character previews.
        static readonly Regex TextSpace=new Regex(@"[\t-\r \u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000\ufeff]+");
        internal static string NormalizeLabel(string name)
        {
            return TextSpace.Replace(name," ").Trim(' ');
        }
        internal static object TextCount(IntPtr host,Rectangle client,string phrase,int sequence)
        {
            int window=host.ToInt32(),pid=ProcessOf(host);
            if(phrase.Length==0 || phrase.Length>180 || NormalizeLabel(phrase)!=phrase)
                throw new Exception("Expected a normalized text phrase.");
            string word=phrase.Split(' ').OrderByDescending(s=>s.Length).First();
            try {
                var scan=(Map)UI(new Map{{"op","ui"},{"window",window},{"title",word},{"limit",200}});
                if((bool)scan["partial"])
                    return new {window,pid,sequence,partial=true,changed=scan.ContainsKey("changed") && (bool)scan["changed"]};
                int count=0;
                foreach(var pair in controls) {
                    Session.Check();
                    var item=pair.Value;
                    if(item.Type==ControlType.Window ||
                       NormalizeLabel(item.Name).IndexOf(phrase,StringComparison.OrdinalIgnoreCase)<0) continue;
                    // Re-read the same non-password name and current geometry.
                    // A label outside the inspected client is not evidence.
                    var box=ControlBounds(host,new Map{{"control",pair.Key},{"pad",0}});
                    if(box.Width<=0 || box.Height<=0 || !client.Contains(box))
                        throw new Exception("The matching label is outside the visible client.");
                    CheckPoint(new Map{{"x",box.Left+box.Width/2},{"y",box.Top+box.Height/2}},host);
                    if(++count==2) break;
                }
                return new {window,pid,sequence,partial=false,count};
            } finally {controls.Clear();}
        }

        static HashSet<string> TargetNames(IList fields)
        {
            if(fields==null || fields.Count<1 || fields.Count>16) throw new Exception("Invalid objective targets.");
            return new HashSet<string>(fields.Cast<Map>().Select(f=>Opt.Str(f,"ui")),StringComparer.OrdinalIgnoreCase);
        }

        // The caller receives only requested identities. Keep looking through
        // the full bounded tree even after finding the first matching label.
        static List<object> SelectTargets(List<object> rows,IList fields,HashSet<int> keep)
        {
            var selected=new List<object>();
            foreach(Map field in fields) {
                string name=Opt.Str(field,"ui"),role=Opt.Str(field,"type","");
                var matches=rows.Cast<Map>().Where(x=>
                    String.Equals(name,(string)x["name"],StringComparison.OrdinalIgnoreCase) &&
                    (role=="" || (string)x["type"]==role)).ToArray();
                if(matches.Length!=1 || !(bool)matches[0]["enabled"] || matches[0].ContainsKey("truncated")) return null;
                var found=matches[0];
                int id=(int)found["control"];
                if(keep!=null) keep.Add(id);
                selected.Add(new {control=id,name=found["name"],type=found["type"]});
            }
            return selected;
        }

        internal static object FormControls(Map a,IntPtr host)
        {
            int window=host.ToInt32();
            var fields=a["fields"] as IList;
            if(fields==null || fields.Count<2) throw new Exception("Invalid form targets.");
            var r=(Map)UI(new Map{{"op","ui"},{"window",window},{"limit",200}},null,TargetNames(fields));
            var keep=new HashSet<int>();
            var selected=(bool)r["partial"]?null:SelectTargets((List<object>)r["controls"],fields,keep);
            if(selected==null) {
                controls.Clear();
                return new {window,available=false};
            }
            foreach(int id in controls.Keys.Where(i=>!keep.Contains(i)).ToArray()) controls.Remove(id);
            return new {window,available=true,fields=selected};
        }

        // A short visible label such as "Open invoice 43" can explain why an
        // exact check for "invoice 43" timed out. Never include field text,
        // pointers, control IDs or partial words. A hint cannot pass a check.
        static void RelatedLabel(List<object> related,AutomationElement.AutomationElementInformation cur,
            string name,string match)
        {
            int from=name.IndexOf(match,StringComparison.OrdinalIgnoreCase);
            int end=from+match.Length;
            if(from<0 || (from!=0 && Char.IsLetterOrDigit(name[from-1])) ||
                (end<name.Length && Char.IsLetterOrDigit(name[end])) || name.Any(Char.IsControl)) return;
            var role=cur.ControlType;
            if(role!=ControlType.Button && role!=ControlType.Hyperlink && role!=ControlType.Text &&
                role!=ControlType.TreeItem && role!=ControlType.TabItem && role!=ControlType.ListItem) return;
            var rect=cur.BoundingRectangle;
            if(cur.IsOffscreen || rect.IsEmpty || rect.Width<=0 || rect.Height<=0) return;
            related.Add(new {name,type=role.ProgrammaticName.Substring("ControlType.".Length)});
        }

        internal static Map ObjectiveScan(Map a, IntPtr host,string additionalName=null,string alternateName=null)
        {
            var query=new Map{{"op","ui"},{"window",host.ToInt32()},{"exact",true},{"title",Opt.Str(a,"title")}};
            var related=Opt.Str(a,"title").Length>=3 && !a.ContainsKey("value") &&
                !a.ContainsKey("selection") ? new List<object>() : null;
            IList ahead=a.ContainsKey("ahead")?(IList)a["ahead"]:null;
            var names=ahead==null?null:TargetNames(ahead);
            if(additionalName!=null) {
                if(names==null) names=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                names.Add(additionalName);
                if(alternateName!=null) names.Add(alternateName);
            }
            if(names!=null) names.Add(Opt.Str(a,"title"));
            var scan=(Map)UI(query,related,names);
            if((bool)scan["partial"]) return scan;
            var hits=(List<object>)scan["controls"];
            if(ahead!=null) {
                // The next target is never evidence for the current predicate.
                var selected=SelectTargets(hits,ahead,null);
                if(selected!=null) scan["ahead"]=selected;
            }
            if(names!=null) {
                string title=Opt.Str(a,"title");
                hits.RemoveAll(x=>!String.Equals((string)((Map)x)["name"],title,StringComparison.OrdinalIgnoreCase));
            }
            if(hits.Count==0 && related!=null && related.Count>0 && related.Count<=3)
                scan["related"]=related;
            if(a.ContainsKey("role")) {
                string role=Opt.Str(a,"role");
                hits.RemoveAll(x=>(string)((Map)x)["type"]!=role);
            }
            if(hits.Count!=1) return scan;
            ComparePredicates(a,host,(Map)hits[0]);
            return scan;
        }

        // A choice must be proved on the original combo. A different
        // control that appears under the same name cannot satisfy it.
        static void ComparePredicates(Map a,IntPtr host,Map found)
        {
            var lookup=new Map{{"control",found["control"]}};
            if(a.ContainsKey("value")) {
                lookup["value"]=a["value"];
                found["valueMatches"]=ValueMatches(lookup,host);
            }
            if(a.ContainsKey("selection")) {
                var item=GetObserved(lookup,host);
                object pattern;
                if(!item.Element.TryGetCurrentPattern(SelectionPattern.Pattern,out pattern))
                    throw new Exception("Control does not expose a selection.");
                var chosen=((SelectionPattern)pattern).Current.GetSelection();
                found["selectionMatches"]=chosen.Length==1 && !chosen[0].Current.IsPassword &&
                    String.Equals(chosen[0].Current.Name,Opt.Str(a,"selection"),StringComparison.Ordinal);
                GetObserved(lookup,host);
            }
        }

        // A live hover can repaint a control before its very first press.
        // Resolve the entire name again and require the same UIA identity.
        // A fresh match with a different identity cannot inherit the action.
        internal static object Recheck(Map a,IntPtr host)
        {
            int id=Opt.Num(a,"control",1,int.MaxValue);
            var previous=GetObserved(a,host);
            var saved=new Dictionary<int,Observed>(controls);
            try {
                var query=new Map{{"title",previous.Name}};
                if(a.ContainsKey("role")) query["role"]=a["role"];
                var scan=ObjectiveScan(query,host);
                var hits=(List<object>)scan["controls"];
                if((bool)scan["partial"] || hits.Count!=1 ||
                    !Automation.Compare(previous.Element,controls[(int)((Map)hits[0])["control"]].Element))
                    throw new Exception("Live target changed or became ambiguous before input.");
            } finally {
                controls.Clear();
                foreach(var entry in saved) controls.Add(entry.Key,entry.Value);
            }
            return ResolveControl(new Map{{"op","ui"},{"control",id}},host);
        }
    }

    // Scoped to one private controller process. The JS executor never gets a
    // second input channel. Every real press still uses Session and Input.Run.
    internal sealed partial class Objective
    {
        [DllImport("dwmapi.dll")] static extern int DwmFlush();
        static Objective current,inspection;
        static int serial;
        readonly int token,pid,inspectionFrame;
        readonly IntPtr host;
        readonly Rectangle bounds,client,view;
        readonly Size pixels;
        Capture.Region look;
        int ticket,textSequence;
        Rectangle verified;
        byte[] digest;

        Objective(Map a,bool namesOnly=false)
        {
            token=checked(++serial);
            host=Desktop.Window(a);
            pid=Desktop.ProcessOf(host);
            bounds=Desktop.Bounds(host);
            client=Desktop.Client(host);
            if(namesOnly) {
                inspectionFrame=checked(1600000000+token);
                view=client;
                pixels=Size.Empty;
            } else if(Live.Active) view=Live.ObjectiveFrame(a,host,out pixels);
            else {
                view=Capture.ObjectiveFrame(a,host,out pixels);
                look=Capture.GuardedLook;
            }
            Guard(false,true);
        }
        internal static void ForgetInspection() {inspection=null;}
        static object ReadControls(Map a,Capture.Region look=null)
        {
            inspection=null;
            if(Live.Active) throw new Exception("Control inspections require a snapshot session.");
            var next=new Objective(a,true){look=look};
            next.NamesVisible();
            var names=Desktop.InspectControls(next.host);
            next.NamesVisible();
            next.Guard(false,true);
            inspection=next;
            return new {window=next.host.ToInt32(),pid=next.pid,frame=next.inspectionFrame,controls=names};
        }
        internal static void Inspect(Map a,Map response)
        {
            try {
                response["inspection"]=ReadControls(a);
            } catch(Exception) {
                Session.CheckDesktop();
                response["skipped"]="Need one unobstructed foreground window and a complete set of named controls. Inspect state or request a client shot.";
            }
        }
        void Guard(bool choosing=false,bool full=false)
        {
            Session.CheckDesktop();
            if(Desktop.Foreground()!=host || Desktop.ProcessOf(host)!=pid || !Desktop.IsWindowEnabled(host) ||
                Desktop.Bounds(host)!=bounds || Desktop.Client(host)!=client || Desktop.ActivePopup(host)!=IntPtr.Zero ||
                (!choosing && Desktop.NativeMenuOpen(host,full)))
                throw new Exception("Objective window changed, lost focus or has a popup. Inspect before continuing.");
            if(look!=null) look.CheckTitle();
            Session.Check();
        }
        static Objective Bound(Map a,bool choosing=false)
        {
            var target=current;
            if(target==null || target.token!=Opt.Num(a,"token",1,int.MaxValue) || target.host!=Desktop.Window(a))
                throw new Exception("Stale objective binding.");
            target.Guard(choosing);
            return target;
        }
        // Binding, scanning and hovering cannot spend a look title guard.
        // A real press can navigate, so release it at the first packet only.
        internal static void BeforeDispatch(Map a)
        {
            if(current!=null && current.look!=null) Bound(a).look=null;
            if(current!=null && current.emptyFile!=null && Opt.Str(a,"op")=="text") current.editing=true;
        }
        internal static void InputGuard(Map a,bool verify,bool choosing=false)
        {
            var target=Bound(a,choosing);
            if(verify && a.ContainsKey("ticket") && !target.Confirm(a))
                throw new Exception("Visual decision is stale. No dependent press was authorized.");
            if(verify && a.ContainsKey("toggleBefore") && !Desktop.ToggleMatches(a,target.host))
                throw new Exception("Toggle state changed before the press. Inspect before continuing.");
            if(a.ContainsKey("value") && !Desktop.ValueMatches(a,target.host,true))
                throw new Exception("Edit value changed before input. Inspect before continuing.");
            // An accessibility call can block. Recheck after reading back
            // state, including any cancellation delivered while it ran.
            if(target.routineTitle!=null) target.CheckRoutine(verify,a);
            if(a.ContainsKey("value") || a.ContainsKey("recipient") || target.emptyFile!=null ||
               target.attachment!=null || (verify && (a.ContainsKey("ticket") || a.ContainsKey("toggleBefore"))))
                target.Guard(choosing);
            if(Session.BatchElapsed()>=Opt.Num(a,"budget",1,20000))
                throw new Exception("Objective input deadline reached. Inspect partial results.");
            Session.Check();
        }
        internal static object Probe(Map a)
        {
            string mode=Opt.Str(a,"mode");
            if(mode=="bind") {
                current=null;
                var next=inspection;
                inspection=null;
                if(a.ContainsKey("namesOnly") && (bool)a["namesOnly"]) {
                    if(Live.Active || next==null || next.host!=Desktop.Window(a) ||
                        next.inspectionFrame!=Opt.Num(a,"frame",1,int.MaxValue))
                        throw new Exception("Stale control inspection. Inspect this window again.");
                    next.Guard(false,true);
                    next.NamesVisible();
                } else next=new Objective(a);
                if(a.ContainsKey("routine")) {
                    next.RoutineProbe((Map)a["routine"],"routine");
                    next.Guard(false,true);
                }
                current=next;
                return new {window=next.host.ToInt32(),pid=next.pid,token=next.token,forms=true,trackChoices=true,ahead=true,textCount=true};
            }
            var bound=Bound(a);
            if(bound.inspectionFrame!=0 && (mode=="ocr" || mode=="confirm" ||
               (mode=="crop" && (!a.ContainsKey("diagnostic") || !(bool)a["diagnostic"]))))
                throw new Exception("Visual decisions require an inspected client image.");
            var host=bound.host;
            int window=host.ToInt32();
            object result;
            switch(mode) {
                case "destination": case "baseline": case "receipt": case "names":
                    result=bound.RoutineProbe(a,mode);
                    break;
                case "inspect":
                    // Bound() already checked the original process and client.
                    // Check it again after the fresh independent inspection.
                    try {
                        result=ReadControls(a,bound.look);
                        bound.Guard(false,true);
                    } catch { inspection=null; throw; }
                    break;
                case "text":
                    if(Live.Active) throw new Exception("Text checks require a snapshot session.");
                    inspection=null;
                    bound.NamesVisible();
                    result=Desktop.TextCount(host,bound.client,Opt.Str(a,"title"),checked(++bound.textSequence));
                    bound.NamesVisible();
                    break;
                case "scan":
                    if(bound.emptyFile!=null && bound.document==null) result=bound.ObserveDocument(a);
                    else result=bound.attachment!=null && bound.attachment==Opt.Str(a,"title")
                        ? bound.ObserveAttachment(a) : Desktop.ObjectiveScan(a,host);
                    break;
                case "form": result=Desktop.FormControls(a,host); break;
                case "recheck": result=Desktop.Recheck(a,host); break;
                case "control":
                    result=Desktop.ResolveControl(new Map{{"op","ui"},{"control",a["control"]}},host,a);
                    break;
                case "initial":
                    bool empty;
                    bool same=Desktop.CompareValue(a,host,true,out empty);
                    result=new {window,empty,valueMatches=same};
                    break;
                case "field":
                    bool matches=Desktop.ValueMatches(a,host,true);
                    Desktop.CheckFocus(a,false);
                    result=new {window,focused=true,valueMatches=matches};
                    break;
                case "ocr": result=bound.Recognize(a); break;
                case "crop": result=bound.Crop(a); break;
                case "confirm": result=new {window,current=bound.Confirm(a)}; break;
                default: throw new Exception("Unknown objective probe.");
            }
            bound.Guard();
            return result;
        }

        Rectangle Region(Map a,bool diagnostic)
        {
            if(a.ContainsKey("region")) {
                var r=a["region"] as IList;
                if(r==null || r.Count!=4) throw new Exception("Invalid image crop.");
                int x=(int)r[0],y=(int)r[1],w=(int)r[2],h=(int)r[3];
                if(x<0 || y<0 || w<=0 || h<=0 || x>pixels.Width-w || y>pixels.Height-h)
                    throw new Exception("Crop exceeds the observed image.");
                return Rectangle.FromLTRB(view.Left+x*view.Width/pixels.Width,view.Top+y*view.Height/pixels.Height,
                    view.Left+(int)Math.Ceiling((x+w)*(double)view.Width/pixels.Width),
                    view.Top+(int)Math.Ceiling((y+h)*(double)view.Height/pixels.Height));
            }
            if(diagnostic && a.ContainsKey("control")) {
                try {
                    var rect=Desktop.ControlBounds(host,new Map{{"control",a["control"]},{"pad",56}});
                    rect.Intersect(client);
                    if(rect.Width>0 && rect.Height>0) return rect;
                }
                catch(Exception) { Session.CheckDesktop(); } // A transition may have replaced the control.
            }
            return client;
        }

        // Names are read from UIA, never from pixels. Use the same passive
        // coverage policy as a client look for screen-sized click-through
        // overlays. Keep ordinary occluders, native popups and focus guarded.
        // OCR, pixel tickets, decisions and diagnostics retain strict Visible.
        void NamesVisible()
        {
            Guard(false,true);
            if(client.Width<=0 || client.Height<=0 || !Desktop.OnDisplays(client) ||
               Desktop.CoveringWindow(host,client,true)!=IntPtr.Zero)
                throw new Exception("The objective client must be fully visible and unobstructed to read labels.");
        }
        void Visible(Rectangle area)
        {
            Guard();
            if(area.Width<=0 || area.Height<=0 || (long)area.Width*area.Height>10000000 ||
               !client.Contains(area) || !Desktop.OnDisplays(area) || Desktop.CoveringWindow(host,area)!=IntPtr.Zero)
                throw new Exception("Objective crop must be visible, unobstructed and inside the original client.");
        }
        void Copy(Rectangle area,Bitmap image)
        {
            DwmFlush();
            Visible(area);
            using(var g=Graphics.FromImage(image))
                g.CopyFromScreen(area.Location,Point.Empty,area.Size,CopyPixelOperation.SourceCopy);
            Visible(area);
        }
        // Hash every RGB byte in the source crop. A compressed JPEG or sparse
        // sample can miss the difference between two small digits.
        static byte[] Digest(Bitmap image)
        {
            var bits=image.LockBits(new Rectangle(Point.Empty,image.Size),ImageLockMode.ReadOnly,image.PixelFormat);
            try {
                using(var hash=SHA256.Create()) {
                    var row=new byte[image.Width*3];
                    for(int y=0;y<image.Height;y++) {
                        if((y&63)==0) Session.Check();
                        Marshal.Copy(IntPtr.Add(bits.Scan0,bits.Stride*y),row,0,row.Length);
                        hash.TransformBlock(row,0,row.Length,row,0);
                    }
                    hash.TransformFinalBlock(row,0,0);
                    return hash.Hash;
                }
            }
            finally { image.UnlockBits(bits); }
        }
        bool Confirm(Map a)
        {
            if(digest==null || Opt.Num(a,"ticket",1,int.MaxValue)!=ticket) return false;
            using(var image=new Bitmap(verified.Width,verified.Height,PixelFormat.Format24bppRgb)) {
                Copy(verified,image);
                return digest.SequenceEqual(Digest(image));
            }
        }
        object Recognize(Map a)
        {
            var area=Region(a,false);
            Visible(area);
            using(var image=new Bitmap(area.Width,area.Height,PixelFormat.Format24bppRgb)) {
                Copy(area,image);
                var reading=ReadText.Read(image,area,new Map{{"title",Opt.Str(a,"title")},{"limit",2}},true);
                Visible(area);
                if(!reading.partial && reading.lines.Count==1) {
                    verified=area;
                    digest=Digest(image);
                    ticket=checked(ticket+1);
                }
                return new {window=host.ToInt32(),partial=reading.partial,count=reading.lines.Count,ticket};
            }
        }
        object Crop(Map a)
        {
            bool diagnostic=a.ContainsKey("diagnostic") && (bool)a["diagnostic"];
            var area=Region(a,diagnostic);
            Visible(area);
            int window=host.ToInt32();
            using(var image=new Bitmap(area.Width,area.Height,PixelFormat.Format24bppRgb)) {
                Copy(area,image);
                if(!diagnostic) {
                    var next=Digest(image);
                    if(a.ContainsKey("after") && Opt.Num(a,"after",1,int.MaxValue)==ticket &&
                        area==verified && digest!=null && digest.SequenceEqual(next))
                        return new {window,unchanged=true};
                    verified=area;
                    digest=next;
                    ticket=checked(ticket+1);
                }
                double scale=diagnostic ? Math.Min(1.0,560.0/Math.Max(area.Width,area.Height)) :
                    Math.Min(1.0,Math.Min(Math.Min(1250.0/area.Width,540.0/area.Height),
                        Math.Sqrt(360000.0/(area.Width*area.Height))));
                int width=Math.Max(1,(int)(area.Width*scale)),height=Math.Max(1,(int)(area.Height*scale));
                using(var small=new Bitmap(width,height,PixelFormat.Format24bppRgb))
                using(var bytes=new MemoryStream()) {
                    using(var g=Graphics.FromImage(small)) {
                        g.InterpolationMode=InterpolationMode.HighQualityBilinear;
                        g.DrawImage(image,new Rectangle(0,0,width,height));
                    }
                    small.Save(bytes,ImageFormat.Jpeg);
                    Visible(area);
                    var region=new {x=area.X-client.X,y=area.Y-client.Y,w=area.Width,h=area.Height};
                    return new {window,ticket,region,width,height,readOnly=true,
                        data=Convert.ToBase64String(bytes.GetBuffer(),0,(int)bytes.Length)};
                }
            }
        }
    }
}
