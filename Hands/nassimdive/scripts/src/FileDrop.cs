using System;
using System.Collections;
using System.Collections.Generic;
using System.Collections.Specialized;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Windows.Automation;
using System.Windows.Forms;
using Map = System.Collections.Generic.Dictionary<string,object>;

namespace Nassimdive
{
    internal static partial class Desktop
    {
        internal static void CheckDropTarget(Map a)
        {
            var item=GetObserved(a,Window(a));
            object value;
            if(item.Type!=ControlType.Edit || !item.Element.Current.IsEnabled ||
               !item.Element.TryGetCurrentPattern(ValuePattern.Pattern,out value) ||
               ((ValuePattern)value).Current.IsReadOnly)
                throw new Exception("File paste requires an enabled, writable Edit.");
            CheckFocus(a,false);
        }
    }

    // One guarded publication, followed by at most one guarded Ctrl+V. Only
    // path metadata is needed. No file stream or previous clipboard is read.
    internal static class FileDrop
    {
        [DllImport("user32.dll")] static extern uint GetClipboardSequenceNumber();
        static uint sequence;
        static int token,control;

        internal static void PasteText(Map a, Action guard, Func<int,int,bool> stop, Action onDispatch)
        {
            string text=Opt.Str(a,"text");
            if(text.Length>65536) throw new ArgumentException("Paste accepts up to 65536 UTF-16 code units.");
            for(int i=0;i<text.Length;i++)
            {
                char c=text[i];
                if(Char.IsControl(c) && c!='\r' && c!='\n' && c!='\t')
                    throw new ArgumentException("Invalid control character in paste text.");
                if(!Char.IsSurrogate(c)) continue;
                if(!Char.IsSurrogatePair(text,i)) throw new ArgumentException("Invalid UTF-16 text.");
                i++;
            }
            string normalized=text.Replace("\r\n","\n").Replace('\r','\n').Replace("\n","\r\n");
            guard();
            Session.CheckDisplay();
            Session.Check();
            uint observed=0;
            ClipboardWriter.Write(delegate {
                var data=new DataObject();
                data.SetText(normalized,TextDataFormat.UnicodeText);
                return data;
            },guard,delegate {
                observed=GetClipboardSequenceNumber();
                if(observed==0 || Clipboard.GetText(TextDataFormat.UnicodeText)!=normalized ||
                   observed!=GetClipboardSequenceNumber())
                    throw new Exception("Text clipboard changed. No paste sent.");
            },onDispatch);
            // Recheck after modifier checks, immediately before the single key packet.
            Input.Run(new Map { {"op","key"}, {"keys","ctrl+v"} },guard,stop,null,delegate {
                if(observed!=GetClipboardSequenceNumber())
                    throw new Exception("Text clipboard changed. No paste sent.");
                Session.Check();
                onDispatch();
            });
        }

        internal static string[] Paths(IList files)
        {
            if(files==null || files.Count<1 || files.Count>10) throw new Exception("Provide 1–10 existing local files.");
            var paths=new List<string>();
            foreach(object raw in files)
            {
                var file=raw as string;
                if(file==null || file.Length>1000 || !Regex.IsMatch(file,@"\A[A-Za-z]:[\\/]") ||
                   file.Substring(2).IndexOfAny(new[]{':','"','*','?','<','>','|'})>=0 || file.Any(Char.IsControl))
                    throw new Exception("Expected an absolute local file path.");
                var parts=file.Substring(3).Split('\\','/');
                if(parts.Any(p=>p.Length==0 || p.EndsWith(".") || p.EndsWith(" ") ||
                    Regex.IsMatch(p,@"\A(con|prn|aux|nul|com[0-9]|lpt[0-9])(\.|$)",RegexOptions.IgnoreCase)))
                    throw new Exception("Invalid local file name.");
                var path=Path.GetFullPath(file);
                var root=Path.GetPathRoot(path);
                var drive=new DriveInfo(root).DriveType;
                if(drive!=DriveType.Fixed && drive!=DriveType.Removable && drive!=DriveType.Ram && drive!=DriveType.CDRom)
                    throw new Exception("Expected a local drive.");
                string current=root;
                foreach(var part in parts) {
                    current=Path.Combine(current,part);
                    if((File.GetAttributes(current)&FileAttributes.ReparsePoint)!=0)
                        throw new Exception("File paths cannot traverse links.");
                }
                if(!File.Exists(path) || paths.Contains(path,StringComparer.OrdinalIgnoreCase))
                    throw new Exception("Expected distinct existing local files.");
                paths.Add(path);
            }
            return paths.ToArray();
        }

        internal static object Publish(Map a, Action onDispatch=null)
        {
            sequence=0;
            Objective.InputGuard(a,true);
            string[] paths;
            try { paths=Paths(a["files"] as IList); }
            catch(Exception) { throw new Exception("File drop requires distinct existing files on a local drive."); }
            var names=new StringCollection();
            names.AddRange(paths);
            uint observed=0;
            ClipboardWriter.Write(delegate {
                var drop=new DataObject();
                drop.SetFileDropList(names);
                return drop;
            }, delegate {
                Desktop.CheckDropTarget(a);
                Objective.InputGuard(a,true);
            }, delegate {
                observed=GetClipboardSequenceNumber();
                if(observed==0 || !Clipboard.GetFileDropList().Cast<string>().SequenceEqual(paths,StringComparer.OrdinalIgnoreCase)
                    || observed!=GetClipboardSequenceNumber())
                    throw new Exception("File clipboard changed. No paste was requested.");
            }, onDispatch);
            // Only the request worker can authorize a subsequent paste.
            Objective.InputGuard(a,true);
            Session.CheckDisplay();
            token=Opt.Num(a,"token",1,int.MaxValue);
            control=Opt.Num(a,"control",1,int.MaxValue);
            sequence=observed;
            return new {window=Desktop.Window(a).ToInt32(),files=paths.Length};
        }

        // Called after the usual identity, focus, deadline and modifier
        // checks, immediately before the key packet. Never retry this key.
        internal static void Consume(Map a)
        {
            CheckSequence(a,GetClipboardSequenceNumber());
            Session.Check();
        }
        static void CheckSequence(Map a,uint observed)
        {
            uint expected=sequence;
            sequence=0;
            if(expected==0 || Opt.Str(a,"op")!="key" || Opt.Str(a,"keys")!="ctrl+v" ||
               Opt.Num(a,"token",1,int.MaxValue)!=token || Opt.Num(a,"control",1,int.MaxValue)!=control ||
               observed!=expected)
                throw new Exception("File clipboard or focused target changed. No paste sent.");
        }
    }
}
