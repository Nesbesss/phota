using System;
using System.Collections.Generic;
using System.Diagnostics;
using Map = System.Collections.Generic.Dictionary<string,object>;

namespace Nassimdive
{
    internal static partial class Capture
    {
        // The baseline belongs only to this input. It cannot consume a caller's
        // mark, advance the frame ID, or trigger a second action on timeout.
        internal sealed class Feedback
        {
            readonly Region area;
            readonly Changes before;
            internal Feedback(IntPtr host)
            {
                area=ClientRegion(host);
                using(var image=area.Buffer())
                {
                    CheckUncovered(area,true);
                    area.Copy(image);
                    before=new Changes(image,area.Box.Location);
                    CheckUncovered(area,true);
                }
            }
            internal object Result(Map a,List<object> results)
            {
                return FeedbackView(a,area,before,Opt.Num(a,"ms",150,5000,1200),90,results);
            }
        }
        static Region ClientRegion(IntPtr host)
        {
            return new Region(new Map{{"window",host.ToInt32()},{"crop","client"}},false);
        }
        internal static object FirstView(IntPtr host,int pid,bool launched,List<object> results)
        {
            var area=ClientRegion(host);
            if(area.Pid!=pid) throw new Exception("App window changed. Inspect before acting.");
            return FeedbackView(new Map(),area,null,launched ? 1250 : 500,launched ? 200 : 75,results);
        }

        // Poll coarse tiles locally. Treat a caret, hover or a few animated
        // pixels as weak evidence. Keep a bounded deadline even during video.
        static object FeedbackView(Map a,Region area,Changes before,int ms,int quiet,List<object> results)
        {
            var clock=Stopwatch.StartNew();
            DwmFlush();
            Changes previous=null;
            long since=0;
            using(var image=area.Buffer())
            {
                var poll=new Changes.Poll(image.Size,area.Box.Location);
                while(true)
                {
                    var foreground=Desktop.Foreground();
                    if(foreground!=area.Target || !Desktop.IsWindowEnabled(area.Target) ||
                       Desktop.ActivePopup(area.Target)!=IntPtr.Zero)
                    {
                        // A terminal see can follow a native child dialog, never an unrelated
                        // application. This is observation only, with no acceptance or replay.
                        if(before!=null && Desktop.ForegroundDialog(area.Target,area.Pid,foreground))
                        {
                            var dialog=ClientRegion(foreground);
                            CheckUncovered(dialog,true);
                            var shot=FeedbackView(a,dialog,null,Math.Max(1,ms-(int)clock.ElapsedMilliseconds),75,results);
                            if(!Desktop.ForegroundDialog(area.Target,area.Pid,foreground))
                                throw new Exception("Dialog changed. Inspect the current window. Do not repeat input.");
                            results.Add(new {parent=area.Target.ToInt32(),dialog=foreground.ToInt32()});
                            return shot;
                        }
                        throw new Exception("Window lost focus or a dialog opened. Inspect before continuing. Do not repeat input.");
                    }
                    area.Copy(image);
                    var next=poll.Sample(image);
                    int tiles=before==null ? 0 : before.ChangedTiles(next);
                    long now=clock.ElapsedMilliseconds;
                    // Ignore minor animation only after a much larger redraw.
                    if(previous==null || previous.ChangedTiles(next)>Math.Min(4,tiles/50)) since=now;
                    bool stable=now-since>=quiet;
                    // The first eligible sample must satisfy both the quiet
                    // interval and the redraw threshold, including single-tile widgets.
                    long threshold=before==null ? 0 : tiles>=24 ? 135 : tiles>=1 ? 410 : long.MaxValue;
                    long eligible=Math.Max(since+quiet,threshold);
                    bool ready=now>=eligible;
                    if(ready || now>=ms)
                    {
                        CheckUncovered(area,true);
                        string state=before==null ? (stable ? "quiet" : "changing") :
                            ready ? "changed" : tiles==0 ? "unchanged" : "uncertain";
                        var view=Encode(a,area,image,false,next);
                        area.Check();
                        CheckUncovered(area,true);
                        results.Add(new {feedback=state,waitedMs=clock.ElapsedMilliseconds,
                            hint=ready ? null : "Inspect this view or observe again. Do not repeat input."});
                        return view;
                    }
                    previous=next;
                    // Look a little sooner for the first response, then back
                    // off on idle clients. Wake for confirmation even between
                    // polls. Always re-sample and recheck the window.
                    int interval=before!=null && tiles<4 && now<200 ? 25 : 35;
                    Session.Pause((int)Math.Min(interval,Math.Min(ms,eligible)-now));
                }
            }
        }
    }
}
