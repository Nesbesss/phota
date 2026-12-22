using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Automation;

namespace Nassimdive
{
    internal static partial class Desktop
    {
        // A hint for scheduling a scan, never a source of control IDs. The
        // native top-level window and its first few single-child panes are
        // expensive to enumerate in applications embedding another renderer.
        // Re-read their properties and prove each edge concurrently with the
        // ordinary walk below them. Never retain the document or its children.
        static NativeShell lastShell;
        sealed class NativeShell
        {
            readonly IntPtr host;
            readonly int owner;
            readonly long learned;
            readonly IntPtr[] handles;
            public readonly AutomationElement[] Nodes;
            // A stalled provider may outlive the scan. Allow only one set of
            // hint queries across scans until all of its COM calls have drained.
            static int busy;
            const int MaxWaitMs=175;
            Stopwatch clock;
            Task<bool[]> checks;
            public bool Valid {get;private set;}

            NativeShell(IntPtr window,int pid,long at,IntPtr[] ids,AutomationElement[] nodes)
            {
                host=window; owner=pid; learned=at; handles=ids; Nodes=nodes;
            }

            public static NativeShell Remember(IntPtr host,int owner,List<AutomationElement> chain)
            {
                if(Volatile.Read(ref busy)!=0 || chain.Count<2 || Foreground()!=host) return null;
                var ids=new List<IntPtr>();
                try
                {
                    foreach(var node in chain)
                    {
                        Session.Check();
                        var h=(IntPtr)node.Cached.NativeWindowHandle;
                        if(h==IntPtr.Zero || ids.Contains(h) || GetAncestor(h,2)!=host ||
                           (ids.Count==0 ? h!=host : !IsChild(ids[ids.Count-1],h))) break;
                        ids.Add(h);
                    }
                }
                catch(OperationCanceledException) { throw; }
                catch(Exception) { return null; }
                if(ids.Count<2) return null;
                return new NativeShell(host,owner,Stopwatch.GetTimestamp(),ids.ToArray(),chain.GetRange(0,ids.Count).ToArray());
            }

            [System.Runtime.InteropServices.DllImport("user32.dll")]
            static extern bool IsChild(IntPtr parent,IntPtr child);

            public NativeShell Start(IntPtr window,int pid)
            {
                if(window!=host || owner!=pid || Foreground()!=host ||
                   Stopwatch.GetTimestamp()-learned>5*Stopwatch.Frequency ||
                   Interlocked.CompareExchange(ref busy,1,0)!=0) return null;
                Task pending=null;
                try
                {
                    Session.Check();
                    var read=new NativeShell(host,owner,learned,handles,new AutomationElement[Nodes.Length]);
                    read.clock=Stopwatch.StartNew();
                    var refresh=Task.Run(()=>read.Refresh(Nodes));
                    pending=refresh;
                    bool ready=refresh.Wait(read.Remaining()) && refresh.Result;
                    Session.Check();
                    if(!ready || read.Remaining()==0) return null;

                    // Prove both edges of each single-child pane concurrently
                    // with the walk below it. Never wait once per edge.
                    var tasks=new Task<bool>[2*Nodes.Length-1];
                    for(int i=0;i<tasks.Length;i++)
                    {
                        int index=i;
                        tasks[i]=Task.Run(()=>read.Verify(index));
                    }
                    pending=read.checks=Task.WhenAll(tasks);
                    return read;
                }
                finally
                {
                    if(pending==null || pending.IsCompleted) Volatile.Write(ref busy,0);
                    else pending.ContinueWith(t=>Volatile.Write(ref busy,0),CancellationToken.None,
                        TaskContinuationOptions.ExecuteSynchronously,TaskScheduler.Default);
                }
            }

            int Remaining()
            {
                return (int)Math.Max(0,Math.Min(MaxWaitMs-clock.ElapsedMilliseconds,Session.BatchRemaining()));
            }

            bool Refresh(AutomationElement[] previous)
            {
                try
                {
                    var cache=ScanCache();
                    cache.Add(AutomationElement.NativeWindowHandleProperty);
                    for(int i=0;i<Nodes.Length;i++)
                    {
                        if(Remaining()==0) return false;
                        Session.Check();
                        var h=handles[i];
                        if(GetAncestor(h,2)!=host || !IsWindowVisible(h) ||
                            (i>0 && !IsChild(handles[i-1],h))) return false;
                        Nodes[i]=previous[i].GetUpdatedCache(cache);
                        var cur=Nodes[i].Cached;
                        if(cur.IsPassword || cur.IsOffscreen || cur.NativeWindowHandle!=h.ToInt32() ||
                            cur.ControlType!=(i==0?ControlType.Window:ControlType.Pane)) return false;
                    }
                    return true;
                }
                catch(Exception) { return false; }
            }

            bool Verify(int index)
            {
                try
                {
                    if(Remaining()==0) return false;
                    Session.Check();
                    if(index==0) return Automation.Compare(AutomationElement.FromHandle(host),Nodes[0]) && Remaining()>0;
                    var tree=TreeWalker.ControlViewWalker;
                    bool last=index>=Nodes.Length;
                    int i=last?index-Nodes.Length+1:index;
                    var parent=Nodes[i-1];
                    var child=last?tree.GetLastChild(parent):tree.GetFirstChild(parent);
                    return child!=null && Remaining()>0 && Automation.Compare(child,Nodes[i]) &&
                        child.Current.NativeWindowHandle==handles[i].ToInt32() && Remaining()>0;
                }
                catch(Exception) { return false; }
            }

            public void Join()
            {
                if(checks==null) return;
                // A second Join in the caller's finally must never accept a
                // result that arrived after the first wait timed out.
                var pending=checks;
                checks=null;
                Session.Check();
                bool ok=pending.Wait(Remaining()) && Array.TrueForAll(pending.Result,v=>v);
                Session.Check();
                Valid=ok;
            }
        }
    }
}
