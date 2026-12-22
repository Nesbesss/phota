using System;
using System.Collections;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Windows.Automation;
using Map = System.Collections.Generic.Dictionary<string,object>;

namespace Nassimdive
{
    internal static partial class Desktop
    {
        internal static string RoutineTitle(IntPtr host)
        {
            var text=new StringBuilder(1024);
            int n=GetWindowText(host,text,text.Capacity);
            if(n<=0 || n>=text.Capacity-1) throw new Exception("Cannot verify the full routine window title.");
            return text.ToString();
        }

        static bool AttachmentCountMatches(Map scan,int count)
        {
            var rows=(List<object>)scan["controls"];
            return !(bool)scan["partial"] && rows.Count==count &&
                rows.Cast<Map>().All(row=>(bool)row["enabled"] && !row.ContainsKey("truncated"));
        }

        internal static AutomationElement FocusedEditor(IntPtr host,string name)
        {
            var edits=controls.Values.Where(c=>c.Window==host && c.Type==ControlType.Edit && c.Name==name).ToArray();
            var focus=AutomationElement.FocusedElement;
            if(edits.Length!=1 || focus==null || !Automation.Compare(edits[0].Element,focus) ||
               !focus.Current.HasKeyboardFocus || focus.Current.IsOffscreen || focus.Current.IsPassword ||
               !focus.Current.IsEnabled || focus.Current.Name!=name)
                throw new Exception("Cannot verify the focused destination editor.");
            return edits[0].Element;
        }

        internal static void CheckComposer(Map a,IntPtr host,AutomationElement editor)
        {
            var item=GetObserved(a,host);
            if(item.Type!=ControlType.Edit || !Automation.Compare(editor,item.Element) ||
               !editor.Current.HasKeyboardFocus || !editor.Current.IsEnabled)
                throw new Exception("The focused destination editor changed.");
        }

        static IEnumerable<AutomationElement> Parents(AutomationElement node,int limit)
        {
            for(int i=0;i<limit;i++) {
                node=TreeWalker.ControlViewWalker.GetParent(node);
                if(node==null) break;
                var kind=node.Current.ControlType;
                if(kind==ControlType.Window || kind==ControlType.Document) break;
                yield return node;
            }
        }
        static bool ComposerGroup(AutomationElement node)
        {
            var kind=node.Current.ControlType;
            return kind==ControlType.Group || kind==ControlType.Pane || kind==ControlType.Custom;
        }
        internal static void CheckRecipient(Map a,IntPtr host)
        {
            // The preceding check can bind the next button in the same scan.
            // A new scan lacking the original editor cannot prove a recipient.
            var editor=FocusedEditor(host,Opt.Str(a,"recipient"));
            if(Opt.Str(a,"op")=="key") {
                CheckComposer(a,host,editor);
                return;
            }
            var target=GetObserved(a,host);
            var group=Parents(editor,4).FirstOrDefault(ComposerGroup);
            var buttonGroup=Parents(target.Element,4).TakeWhile(p=>p.Current.ControlType!=ControlType.ListItem &&
                p.Current.ControlType!=ControlType.DataItem && p.Current.ControlType!=ControlType.Hyperlink)
                .FirstOrDefault(ComposerGroup);
            if(target.Type!=ControlType.Button || group==null || buttonGroup==null || !Automation.Compare(group,buttonGroup))
                throw new Exception("Cannot tie the Send button to the focused destination.");
        }

        // A matching name elsewhere in the conversation is not an upload.
        // Require a distinct upload item below a shared local composer group.
        internal sealed class PendingUpload
        {
            readonly AutomationElement button,label,row;
            readonly string filename,remove;
            static AutomationElement UploadRow(AutomationElement button,AutomationElement editor)
            {
                var group=Parents(editor,4).FirstOrDefault(ComposerGroup);
                if(group==null) return null;
                AutomationElement item=null;
                foreach(var parent in Parents(button,7)) {
                    var kind=parent.Current.ControlType;
                    if(Automation.Compare(group,parent)) return item;
                    if(kind==ControlType.ListItem || kind==ControlType.DataItem) {
                        if(item!=null && item.Current.ControlType!=ControlType.Group) return null;
                        item=parent;
                    } else if(kind==ControlType.Group && item==null) item=parent;
                }
                return null;
            }
            bool InRow(AutomationElement node)
            {
                if(Automation.Compare(node,row)) return true;
                foreach(var parent in Parents(node,5)) {
                    if(Automation.Compare(parent,row)) return true;
                    var kind=parent.Current.ControlType;
                    if(kind==ControlType.ListItem || kind==ControlType.DataItem || kind==ControlType.Button ||
                       kind==ControlType.Edit || kind==ControlType.Hyperlink) break;
                }
                return false;
            }
            internal PendingUpload(Map scan,AutomationElement editor,string name,string action)
            {
                if(!AttachmentCountMatches(scan,1)) throw new Exception("Missing or ambiguous attachment.");
                var hit=(Map)((List<object>)scan["controls"])[0];
                button=controls[(int)hit["control"]].Element;
                row=UploadRow(button,editor);
                if(row==null) throw new Exception("Cannot tie the attachment to this composer.");
                filename=name;
                remove=action;
                var labels=controls.Values.Where(c=>c.Name==name && (c.Type==ControlType.Text ||
                    Automation.Compare(c.Element,row)) && InRow(c.Element)).ToArray();
                // Discord exposes no filename for a pending upload. Its row holds
                // only the Spoiler, Modify and Remove buttons and their captions.
                // With no other text in the row, the count checks (no upload
                // before the paste, exactly one after) and the clipboard sequence
                // guard identify the file. Any other text must be the filename.
                if(labels.Length==0 && !OtherText(row)) label=null;
                else if(labels.Length!=1) throw new Exception("Cannot verify the pending attachment filename.");
                else label=labels[0].Element;
                Check(editor);
            }
            // True when the row shows anything besides its buttons and their
            // captions. A row too large to read counts as showing other text.
            static bool OtherText(AutomationElement row)
            {
                var buttons=new HashSet<string>();
                var names=new List<string>();
                var walker=TreeWalker.ControlViewWalker;
                var pending=new Queue<KeyValuePair<AutomationElement,int>>();
                pending.Enqueue(new KeyValuePair<AutomationElement,int>(row,0));
                int seen=0;
                while(pending.Count>0) {
                    var next=pending.Dequeue();
                    for(var child=walker.GetFirstChild(next.Key);child!=null;child=walker.GetNextSibling(child)) {
                        if(++seen>200 || next.Value>=8) return true;
                        var kind=child.Current.ControlType;
                        var text=child.Current.Name??"";
                        if(kind==ControlType.Button) buttons.Add(text);
                        else if(text.Length>0 && kind!=ControlType.Group && kind!=ControlType.Pane && kind!=ControlType.Custom)
                            names.Add(text);
                        pending.Enqueue(new KeyValuePair<AutomationElement,int>(child,next.Value+1));
                    }
                }
                return names.Any(text=>!buttons.Contains(text));
            }
            internal void Check(AutomationElement editor)
            {
                var parent=UploadRow(button,editor);
                if(!button.Current.IsEnabled || button.Current.IsOffscreen || button.Current.Name!=remove ||
                   button.Current.ControlType!=ControlType.Button || row.Current.IsOffscreen || !row.Current.IsEnabled ||
                   (label==null ? OtherText(row) : label.Current.IsOffscreen || label.Current.IsPassword ||
                    label.Current.Name!=filename ||
                    (label.Current.ControlType!=ControlType.Text && !Automation.Compare(label,row)) || !InRow(label)) ||
                   parent==null || !Automation.Compare(row,parent))
                    throw new Exception("The pending attachment changed. No message sent.");
            }
            internal bool Same(PendingUpload other)
            {
                return Automation.Compare(button,other.button) &&
                       (label==null ? other.label==null : other.label!=null && Automation.Compare(label,other.label)) &&
                       Automation.Compare(row,other.row);
            }
        }

        // Preserve the independently observed Edit for the guarded Enter.
        internal static void CheckAttachments(IntPtr host,string button,AutomationElement editor,
                                             string filename=null,PendingUpload original=null)
        {
            var saved=new Dictionary<int,Observed>(controls);
            try {
                var scan=ObjectiveScan(new Map{{"title",button},{"role","Button"}},host,filename);
                if(!AttachmentCountMatches(scan,filename==null?0:1) || (filename!=null &&
                   (original==null || !original.Same(new PendingUpload(scan,editor,filename,button)))))
                    throw new Exception("Unexpected or unverifiable pending attachments. No message sent.");
            } finally {
                controls.Clear();
                foreach(var pair in saved) controls.Add(pair.Key,pair.Value);
            }
        }

        // The composer, old messages, and an echo elsewhere in the app must
        // not count as a new message. Never return text or UIA identities.
        internal static HashSet<string> MessageIds(IntPtr host,string text)
        {
            var saved=new Dictionary<int,Observed>(controls);
            try {
                var scan=(Map)UI(new Map{{"op","ui"},{"window",host.ToInt32()},{"title",text},{"limit",200}});
                if((bool)scan["partial"]) throw new Exception("Cannot verify messages in an incomplete UI tree.");
                var ids=new HashSet<string>();
                foreach(var row in controls.Values)
                {
                    if(row.Type!=ControlType.ListItem || !row.Element.Current.IsEnabled ||
                       row.Name.IndexOf(text,StringComparison.Ordinal)<0) continue;
                    var id=row.Element.GetRuntimeId();
                    if(id==null || id.Length==0 || !ids.Add(String.Join(".",id)))
                        throw new Exception("Cannot distinguish message identities.");
                }
                return ids;
            } finally {
                controls.Clear();
                foreach(var pair in saved) controls.Add(pair.Key,pair.Value);
            }
        }

        // Diagnostic names can be a partial sample. Never mint a frame,
        // control IDs or permission to act on this sample.
        internal static object RoutineNames(IntPtr host)
        {
            int window=host.ToInt32();
            try {
                var scan=(Map)UI(new Map{{"op","ui"},{"window",window},{"limit",80}});
                var names=((List<object>)scan["controls"]).Cast<Map>().Where(row=>
                    (string)row["type"]!="Window" && (string)row["name"]!="" && !row.ContainsKey("truncated"))
                    .Select(row=>new {type=row["type"],name=row["name"]}).ToArray();
                return new {window,partial=scan["partial"],controls=names};
            } finally {controls.Clear();}
        }
    }

    internal sealed partial class Objective
    {
        string routineTitle,destination,emptyFile,message,attachment,filename;
        AutomationElement composer;
        Desktop.PendingUpload upload;
        bool exactTitle;
        HashSet<string> previous;

        // Recheck the title on input as well as on initial inspection. An
        // in-app destination may change without a different HWND or PID.
        void CheckRoutine(bool checkFile,Map input=null)
        {
            if(input!=null && input.ContainsKey("recipient")) Desktop.CheckRecipient(input,host);
            if(input!=null && attachment!=null) {
                string op=Opt.Str(input,"op");
                if(op=="clipfiles") {
                    var files=input["files"] as IList;
                    if(filename==null || files==null || files.Count!=1 ||
                       Path.GetFileName((string)files[0])!=filename)
                        throw new Exception("Unexpected attachment on the file clipboard.");
                }
                if(op=="clipfiles" || op=="key" || op=="click" || (op=="text" && checkFile)) {
                    Desktop.CheckComposer(input,host,composer);
                    if(op=="key" && Opt.Str(input,"keys")=="enter") {
                        if(previous==null || (filename!=null && upload==null))
                            throw new Exception("Missing message or attachment verification.");
                        if(checkFile) Desktop.CheckAttachments(host,attachment,composer,filename,upload);
                        else if(upload!=null) upload.Check(composer);
                    }
                }
            }
            if(emptyFile!=null && input!=null) {
                bool save=Opt.Str(input,"op")=="key" && Opt.Str(input,"keys")=="ctrl+s";
                if(document==null || (save && !editing))
                    throw new Exception("Cannot confirm the active Notepad document.");
                document.Check(input,host,editing);
                if(save) {
                    FileDrop.Paths(new[]{emptyFile});
                    checkFile=true;
                }
            }
            string caption=Desktop.RoutineTitle(host);
            if((exactTitle ? !caption.Equals(routineTitle,StringComparison.OrdinalIgnoreCase) :
                   caption.IndexOf(routineTitle,StringComparison.OrdinalIgnoreCase)<0) ||
                (destination!=null && !caption.Equals(destination,StringComparison.Ordinal)))
                throw new Exception("The routine window or destination title did not match.");
            if(emptyFile!=null)
            {
                string expected=Path.GetFileName(emptyFile)+" - Notepad";
                if(caption!=expected && !(editing && caption=="*"+expected))
                    throw new Exception("Notepad must start on the requested clean file.");
                if(checkFile && new FileInfo(emptyFile).Length!=0)
                    throw new Exception("Notepad requires an existing empty text file.");
            }
        }

        static bool OneNewMessage(HashSet<string> before,HashSet<string> after)
        {
            return after.Count==before.Count+1 && before.IsSubsetOf(after);
        }

        Map ObserveAttachment(Map a)
        {
            var scan=Desktop.ObjectiveScan(a,host,filename);
            if(filename!=null && !(bool)scan["partial"] && ((List<object>)scan["controls"]).Count>0) {
                var shown=new Desktop.PendingUpload(scan,composer,filename,attachment);
                if(upload!=null && !upload.Same(shown)) throw new Exception("The attachment was replaced.");
                upload=shown;
            }
            return scan;
        }

        object RoutineProbe(Map a,string mode)
        {
            if(Live.Active || inspectionFrame!=0) throw new Exception("Routines require a client snapshot.");
            int window=host.ToInt32();
            if(mode=="names") {
                Visible(client);
                var names=Desktop.RoutineNames(host);
                Visible(client);
                return names;
            }
            if(mode=="routine") {
                if(routineTitle!=null || pid!=Opt.Num(a,"pid",1,int.MaxValue))
                    throw new Exception("Routine app identity changed.");
                routineTitle=Opt.Str(a,"title");
                exactTitle=a.ContainsKey("exact") && (bool)a["exact"];
                if(a.ContainsKey("file")) emptyFile=FileDrop.Paths(new[]{Opt.Str(a,"file")})[0];
                CheckRoutine(true);
                return new {window,verified=true};
            }
            if(routineTitle==null) throw new Exception("Missing routine binding.");
            if(mode=="destination") {
                if(destination!=null) throw new Exception("The routine is already bound to a destination.");
                destination=Opt.Str(a,"title");
                CheckRoutine(false);
                if(a.ContainsKey("attachment")) {
                    attachment=Opt.Str(a,"attachment");
                    composer=Desktop.FocusedEditor(host,Opt.Str(a,"editor"));
                    if(Opt.Num(a,"files",0,1)==1) filename=Opt.Str(a,"filename");
                    Desktop.CheckAttachments(host,attachment,composer);
                }
                return new {window,verified=true};
            }
            CheckRoutine(false);
            if(mode=="baseline") {
                if(previous!=null) throw new Exception("Message check already started.");
                message=Opt.Str(a,"text");
                previous=Desktop.MessageIds(host,message);
                return new {window,verified=true};
            }
            if(previous==null) throw new Exception("Missing message baseline.");
            return new {window,verified=OneNewMessage(previous,Desktop.MessageIds(host,message))};
        }
    }
}
