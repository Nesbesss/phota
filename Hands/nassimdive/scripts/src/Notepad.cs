using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Windows.Automation;
using Map = System.Collections.Generic.Dictionary<string,object>;

namespace Nassimdive
{
    internal static partial class Desktop
    {
        // A basename, even on an empty editor, cannot identify a document.
        // Keep both live UIA references from the first verified editor scan.
        internal sealed class NotepadDocument
        {
            readonly AutomationElement tab,editor;
            readonly int[] tabId,editorId;
            readonly string path;

            static bool Selected(AutomationElement el)
            {
                return Object.Equals(el.GetCurrentPropertyValue(SelectionItemPattern.IsSelectedProperty,true),true);
            }
            static int[] Identity(AutomationElement el)
            {
                var id=el.GetRuntimeId();
                if(id==null || id.Length==0) throw new Exception("Missing Notepad document identity.");
                return id;
            }
            internal NotepadDocument(IntPtr host,string file,Map field)
            {
                path=file;
                var selected=controls.Values.Where(c=>c.Window==host && c.Type==ControlType.TabItem &&
                    Selected(c.Element)).ToArray();
                if(selected.Length!=1) throw new Exception("Cannot identify one selected Notepad tab.");
                tab=selected[0].Element;
                editor=GetObserved(field,host).Element;
                tabId=Identity(tab);
                editorId=Identity(editor);
                Check(field,host);
            }
            internal void Check(Map input,IntPtr host,bool editing=false)
            {
                var active=GetObserved(input,host);
                var t=tab.Current;
                string name=t.Name,help=t.HelpText;
                if(active.Type!=ControlType.Edit || !Automation.Compare(active.Element,editor) ||
                   !editor.Current.HasKeyboardFocus || !editor.Current.IsEnabled ||
                   !editorId.SequenceEqual(Identity(editor)) || !tabId.SequenceEqual(Identity(tab)) ||
                   t.ControlType!=ControlType.TabItem || t.IsPassword || t.IsOffscreen || !t.IsEnabled ||
                   !Selected(tab) || (name!=path && help!=path) ||
                   (name!=path && name!=Path.GetFileName(path) && !(editing && name=="*"+Path.GetFileName(path))) ||
                   (name==path && !String.IsNullOrEmpty(help) && Path.IsPathRooted(help) && help!=path))
                    throw new Exception("Notepad tab, full path or focused editor changed or cannot be verified.");
            }
        }
    }

    internal sealed partial class Objective
    {
        Desktop.NotepadDocument document;
        bool editing;

        Map ObserveDocument(Map a)
        {
            // Fold the tab candidates into the existing empty-editor scan.
            // No path, tab label or runtime ID is returned to the controller.
            var scan=Desktop.ObjectiveScan(a,host,Path.GetFileName(emptyFile),emptyFile);
            var rows=(List<object>)scan["controls"];
            if(!(bool)scan["partial"] && rows.Count==1) {
                var field=(Map)rows[0];
                if((string)field["type"]=="Edit" && (bool)field["focused"] && (bool)field["enabled"] &&
                    a.ContainsKey("value") && (string)a["value"]=="" && (bool)field["valueMatches"]) {
                    CheckRoutine(true);
                    document=new Desktop.NotepadDocument(host,emptyFile,field);
                }
            }
            return scan;
        }
    }
}
