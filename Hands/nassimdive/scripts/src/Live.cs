using System;
using System.Diagnostics;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Threading;
using Map = System.Collections.Generic.Dictionary<string,object>;

namespace Nassimdive
{
    internal static partial class Capture
    {
        internal static void VerifyLive(Region area)
        {
            area.Check();
            CheckUncovered(area,true);
        }
    }

    // A single foreground client for the lifetime of this private session.
    // The sampler and the input gate share a revision, never a mutable bitmap.
    internal sealed partial class Live
    {
        static volatile Live current;
        internal static bool Active { get { return current!=null; } }
        readonly Capture.Region area;
        readonly int fps, width, height;
        readonly object gate=new object();
        readonly Stopwatch clock=Stopwatch.StartNew();
        readonly Changes.Poll poll;
        readonly Bitmap pixels;
        Changes previous;
        readonly Queue<KeyValuePair<int,Changes>> history=new Queue<KeyValuePair<int,Changes>>();
        static int serial=1000000000;
        Thread worker;
        int revision, samples, ticks;
        long lastSent=-1000, changed;
        volatile bool closed;

        Live(IntPtr host,int pid,int rate)
        {
            area=new Capture.Region(new Map{{"window",host.ToInt32()},{"crop","client"}},false);
            if(area.Target!=host || area.Pid!=pid) throw new Exception("Live target changed.");
            Capture.VerifyLive(area);
            fps=rate;
            var scale=Math.Min(1.0,960.0/Math.Max(area.Box.Width,area.Box.Height));
            width=Math.Max(1,(int)Math.Round(area.Box.Width*scale));
            height=Math.Max(1,(int)Math.Round(area.Box.Height*scale));
            poll=new Changes.Poll(area.Box.Size);
            pixels=area.Buffer();
        }

        internal static void Start(IntPtr host,int pid,Map options)
        {
            if(Active) throw new Exception("This session already has a live window.");
            var stream=new Live(host,pid,Opt.Num(options,"fps",10,30,15));
            try
            {
                stream.Sample();
                current=stream;
                stream.worker=new Thread(stream.Pump){IsBackground=true,Name="Nassimdive live view"};
                stream.worker.Start();
            }
            catch
            {
                current=null;
                stream.pixels.Dispose();
                throw;
            }
        }

        internal static void Stop()
        {
            var stream=current;
            if(stream!=null) stream.closed=true;
        }

        internal static void ClearForDisplayReset()
        {
            var stream=current;
            if(stream==null) return;
            lock(stream.gate)
            {
                // No client can bind to zero. The next sample always emits a
                // full view with a new serial, even for identical pixels.
                Volatile.Write(ref stream.revision,0);
                stream.history.Clear();
                stream.previous=null;
            }
        }

        internal static void Detach()
        {
            var stream=current;
            if(stream==null) throw new Exception("No live view.");
            stream.closed=true;
            if(!stream.worker.Join(1000))
            {
                Session.Stop("live_detach_timeout");
                throw new OperationCanceledException();
            }
            current=null;
        }

        void Pump()
        {
            try
            {
                double period=1000.0/fps, next=period;
                while(!closed)
                {
                    int wait=(int)Math.Ceiling(next-clock.Elapsed.TotalMilliseconds);
                    if(wait>0) Session.Pause(wait);
                    if(closed) break;
                    Interlocked.Increment(ref ticks);
                    Sample();
                    // Missed frame slots are dropped, not replayed.
                    next=Math.Max(next+period,clock.Elapsed.TotalMilliseconds+1);
                }
            }
            catch(Exception) { if(!closed) Session.Stop("live_view_lost"); }
            finally { lock(gate) pixels.Dispose(); }
        }

        string Jpeg(int w,int h)
        {
            using(var small=new Bitmap(w,h,PixelFormat.Format24bppRgb))
            using(var data=new MemoryStream())
            {
                using(var g=Graphics.FromImage(small))
                    g.DrawImage(pixels,0,0,w,h);
                small.Save(data,ImageFormat.Jpeg);
                return Convert.ToBase64String(data.GetBuffer(),0,(int)data.Length);
            }
        }

        void Sample()
        {
            lock(gate)
            {
                Session.CheckDesktop();
                if(closed) throw new OperationCanceledException();
                Capture.VerifyLive(area);
                area.Copy(pixels);
                Capture.VerifyLive(area);
                var grid=poll.Sample(pixels);
                int tiles=previous==null ? -1 : previous.ChangedTiles(grid);
                previous=grid;
                samples++;
                long at=clock.ElapsedMilliseconds;
                if(tiles==0 && at-lastSent<400) return;
                string data=null,vision=null;
                if(tiles!=0)
                {
                    if(serial==int.MaxValue) throw new Exception("Live frame limit reached.");
                    Volatile.Write(ref revision,Interlocked.Increment(ref serial));
                    history.Enqueue(new KeyValuePair<int,Changes>(revision,grid.Freeze()));
                    while(history.Count>45 || history.Count*grid.Bytes>4194304) history.Dequeue();
                    data=Jpeg(width,height);
                    double ratio=560.0/Math.Max(width,height);
                    if(ratio<1.0) vision=Jpeg(Math.Max(1,(int)(width*ratio)),Math.Max(1,(int)(height*ratio)));
                    changed=at;
                }
                Capture.VerifyLive(area);
                lastSent=at;
                var box=area.Box;
                Session.Send(new {live=new {frame=revision,window=area.Target.ToInt32(),width,height,
                    bounds=new {x=box.Left,y=box.Top,w=box.Width,h=box.Height},
                    samples,ticks,at,tiles,fps,data,vision}});
            }
        }

        static Live Refresh()
        {
            var stream=current;
            if(stream==null) throw new Exception("No live view.");
            try { stream.Sample(); }
            catch { Session.Stop("live_view_lost"); throw; }
            return stream;
        }

        internal sealed class RevisionChanged : Exception
        {
            internal RevisionChanged() : base("Live view changed. Remaining input skipped. Inspect the latest frame.") {}
        }
        // Check the current pixels synchronously even between timer ticks.
        // Never allow A -> B -> A to reuse the first A's decision.
        internal static void Guard(Map action,bool fresh)
        {
            if(!Active) return;
            var stream=fresh ? Refresh() : current;
            if(action.ContainsKey("liveBudget") && Session.BatchElapsed()>=Opt.Num(action,"liveBudget",0,20000))
                throw new Exception("Live deadline expired. Remaining input skipped.");
            if(Opt.Num(action,"window",1,int.MaxValue)!=stream.area.Target.ToInt32())
                throw new Exception("Live window changed. Inspect before continuing.");
            if(Opt.Num(action,"liveFrame",1,int.MaxValue)!=Volatile.Read(ref stream.revision))
                throw new RevisionChanged();
        }

        internal static void Bind(Map action)
        {
            if(!Active) return;
            Guard(action,true);
            if(!action.ContainsKey("frame")) return;
            if(Opt.Num(action,"frame",1,int.MaxValue)!=(int)action["liveFrame"])
                throw new Exception("Stale live frame.");
            current.Pair(action,"x","y");
            if(action.ContainsKey("toX")) current.Pair(action,"toX","toY");
            action.Remove("frame");
        }
        internal static void CheckEditor(Map action)
        {
            if(current==null || current.area.Target.ToInt32()!=Opt.Num(action,"window",1,int.MaxValue))
                throw new Exception("Live editor changed.");
            Capture.VerifyLive(current.area);
            if(action.ContainsKey("liveBudget") && Session.BatchElapsed()>=Opt.Num(action,"liveBudget",0,20000))
                throw new Exception("Edit deadline expired. Inspect any partial text.");
        }
        void Pair(Map a,string x,string y)
        {
            var box=area.Box;
            a[x]=box.X+(int)((Opt.Num(a,x,0,width-1)+0.5)*box.Width/width);
            a[y]=box.Y+(int)((Opt.Num(a,y,0,height-1)+0.5)*box.Height/height);
        }

        internal static object Sync(Map action)
        {
            var timer=Stopwatch.StartNew();
            int ms=Opt.Num(action,"ms",0,5000,0), after=Opt.Num(action,"after",1,int.MaxValue);
            var stream=Refresh();
            while(true)
            {
                Session.CheckDesktop();
                lock(stream.gate)
                {
                    bool updated=stream.revision!=after;
                    bool quiet=stream.clock.ElapsedMilliseconds-stream.changed>=90;
                    if(ms==0 || timer.ElapsedMilliseconds>=ms || (updated && quiet))
                    {
                        if(ms>0)
                        {
                            Refresh();
                            updated=stream.revision!=after;
                            quiet=stream.clock.ElapsedMilliseconds-stream.changed>=90;
                            if(timer.ElapsedMilliseconds<ms && !quiet) continue;
                        }
                        return new {feedback=updated ? (quiet ? "changed" : "uncertain") : "unchanged",
                            waitedMs=timer.ElapsedMilliseconds,frame=stream.revision};
                    }
                }
                Session.Pause(12);
            }
        }

        // Local change history contains only hash grids. A missing baseline
        // falls back to the full view instead of guessing what the client saw.
        internal static void Delta(Map action,Map response)
        {
            var s=current;
            if(s==null) throw new Exception("Live capture required.");
            int after=Opt.Num(action,"after",1,int.MaxValue);
            lock(s.gate)
            {
                Refresh();
                var result=new Map{{"frame",s.revision},{"width",s.width},{"height",s.height},{"window",s.area.Target.ToInt32()}};
                response["delta"]=result;
                Changes before=null;
                foreach(var entry in s.history) if(entry.Key==after) {before=entry.Value;break;}
                if(before==null) {result["full"]=true;return;}
                var diff=before.Diff(s.previous);
                result["changed"]=!diff.IsEmpty;
                if(diff.IsEmpty) return;
                var client=new Rectangle(Point.Empty,s.area.Box.Size);
                result["region"]=s.ViewBounds(diff);
                if((bool)action["auto"] && (long)diff.Width*diff.Height>0.55*client.Width*client.Height)
                    result["full"]=true;
                else if((bool)action["crop"]) response["preview"]=s.CropPreview(diff,client);
            }
        }
        object ViewBounds(Rectangle r)
        {
            var size=area.Box;
            int x=r.X*width/size.Width,y=r.Y*height/size.Height;
            return new {x,y,w=(int)Math.Ceiling(r.Right*(double)width/size.Width)-x,
                          h=(int)Math.Ceiling(r.Bottom*(double)height/size.Height)-y};
        }
        object CropPreview(Rectangle diff,Rectangle client)
        {
            diff.Inflate(30,30);
            var crop=Rectangle.Intersect(client,diff);
            double scale=Math.Min(1,560.0/Math.Max(crop.Width,crop.Height));
            int w=Math.Max(1,(int)Math.Round(crop.Width*scale)),h=Math.Max(1,(int)Math.Round(crop.Height*scale));
            using(var image=new Bitmap(w,h,PixelFormat.Format24bppRgb))
            using(var bytes=new MemoryStream())
            {
                using(var g=Graphics.FromImage(image)) g.DrawImage(pixels,new Rectangle(0,0,w,h),crop,GraphicsUnit.Pixel);
                image.Save(bytes,ImageFormat.Jpeg);
                return new {width=w,height=h,region=ViewBounds(crop),readOnly=true,data=Convert.ToBase64String(bytes.ToArray())};
            }
        }
    }
}
