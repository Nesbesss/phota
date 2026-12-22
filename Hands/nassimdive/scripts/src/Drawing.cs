using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Text.RegularExpressions;
using Map = System.Collections.Generic.Dictionary<string,object>;

namespace Nassimdive
{
    internal sealed partial class Live
    {
        // Only this fixed gesture set can advance through its own redraws.
        // All ordinary live actions still require the original exact revision.
        sealed class Drawing
        {
            sealed class Shape
            {
                public Point[] Points;
                public string Color;
                public Rectangle Extent;
            }
            readonly Live stream;
            readonly Func<int,int,bool> stopPoint;
            readonly List<Shape> shapes=new List<Shape>();
            readonly Rectangle canvas,client;
            readonly Point field;
            readonly bool brush,normalized;
            readonly Map report=new Map{{"completedShapes",0},{"inputs",0}};
            int inputs;

            Point MapPixel(Map p)
            {
                if(normalized)
                {
                    var r=stream.area.Box;
                    return new Point(r.X+(int)((Opt.Num(p,"x",0,4096)*(long)(r.Width-1)+2048)/4096),
                        r.Y+(int)((Opt.Num(p,"y",0,4096)*(long)(r.Height-1)+2048)/4096));
                }
                var copy=new Map(p);
                stream.Pair(copy,"x","y");
                return new Point((int)copy["x"],(int)copy["y"]);
            }

            void Hit(Point p)
            {
                if(stopPoint(p.X,p.Y)) throw new Exception("Drawing intersects a Stop control.");
                Desktop.CheckPoint(new Map{{"x",p.X},{"y",p.Y}},stream.area.Target);
            }

            public Drawing(Live s,Map a,Func<int,int,bool> stop)
            {
                string coords=Opt.Str(a,"coords","");
                if(coords!="" && coords!="norm4096") throw new Exception("Unknown drawing coordinate system.");
                normalized=Opt.Num(a,"scale",4096,4096,0)==4096 || coords=="norm4096";
                stream=s;
                stopPoint=stop;
                string tool=Opt.Str(a,"tool");
                brush=tool=="brush";
                if(!brush && tool!="lasso") throw new Exception("Unknown drawing tool.");
                var box=(Map)a["canvas"];
                int sw=normalized?4096:s.width, sh=normalized?4096:s.height;
                int x=Opt.Num(box,"x",0,sw-1),y=Opt.Num(box,"y",0,sh-1);
                int w=Opt.Num(box,"w",4,sw-x),h=Opt.Num(box,"h",4,sh-y);
                var size=s.area.Box;
                canvas=Rectangle.FromLTRB(size.Left+(int)((long)x*size.Width/sw),size.Top+(int)((long)y*size.Height/sh),
                    size.Left+(int)Math.Ceiling((x+w)*(double)size.Width/sw),
                    size.Top+(int)Math.Ceiling((y+h)*(double)size.Height/sh));
                client=canvas;
                if(canvas.Width<1 || canvas.Height<1) throw new Exception("Empty drawing canvas.");
                client.Offset(-size.X,-size.Y);
                if(a.ContainsKey("field"))
                {
                    field=MapPixel((Map)a["field"]);
                    if(canvas.Contains(field)) throw new Exception("Color field overlaps artwork.");
                    Hit(field);
                }
                int total=0;
                foreach(Map item in (IEnumerable)a["paths"])
                {
                    var shape=new Shape();
                    if(item.ContainsKey("color"))
                    {
                        shape.Color=Opt.Str(item,"color");
                        if(!a.ContainsKey("field") || !Regex.IsMatch(shape.Color,@"\A[0-9A-F]{6}\z"))
                            throw new Exception("Invalid inline RGB value.");
                    }
                    var points=new List<Point>();
                    int vertices=0;
                    foreach(Map point in (IEnumerable)item["points"])
                    {
                        Session.Check();
                        Point to=MapPixel(point);
                        if(!canvas.Contains(to) || (normalized &&
                           ((int)point["x"]<x || (int)point["x"]>x+w || (int)point["y"]<y || (int)point["y"]>y+h)))
                            throw new Exception("Point outside canvas.");
                        if(brush && vertices>0)
                        {
                            Point from=points[points.Count-1];
                            int dx=to.X-from.X,dy=to.Y-from.Y;
                            int count=Math.Max(1,(int)Math.Ceiling(Math.Sqrt((double)dx*dx+(double)dy*dy)/
                                (6.0*size.Width/s.width)));
                            for(int i=1;i<count;i++)
                                points.Add(new Point(from.X+(int)Math.Round(dx*(double)i/count),
                                    from.Y+(int)Math.Round(dy*(double)i/count)));
                        }
                        points.Add(to);
                        vertices++;
                        if(vertices>128 || points.Count>2000) throw new Exception("Path too long.");
                    }
                    total+=points.Count;
                    if(vertices<(brush?2:3) || shapes.Count>=32 || total>(brush?2100:512)) throw new Exception("Invalid drawing size.");
                    foreach(var p in points)
                    {
                        Session.Check();
                        Hit(p);
                        var pixel=new Rectangle(p.X-size.Left,p.Y-size.Top,1,1);
                        shape.Extent=shape.Extent.IsEmpty?pixel:Rectangle.Union(shape.Extent,pixel);
                    }
                    shape.Points=points.ToArray();
                    shapes.Add(shape);
                }
                if(shapes.Count==0) throw new Exception("Empty drawing.");
            }

            void Check()
            {
                Session.CheckDesktop();
                if(Session.BatchElapsed()>=22500) throw new Exception("Drawing budget reached. Inspect partial work.");
                Capture.VerifyLive(stream.area);
            }
            void Send(Map action,int delay)
            {
                Check();
                bool click=(string)action["op"]=="click";
                Action before=click ? (Action)delegate {
                    Check();
                    Hit(new Point((int)action["x"],(int)action["y"]));
                } : null;
                Input.Run(action,Check,stopPoint,before);
                report["inputs"]=++inputs;
                if(delay>0) Session.Pause(delay);
            }
            void Click(Point p,int delay) { Send(new Map{{"op","click"},{"x",p.X},{"y",p.Y}},delay); }
            void Key(string key,int delay) { Send(new Map{{"op","key"},{"keys",key}},delay); }

            Changes Grid()
            {
                Check();
                lock(stream.gate)
                {
                    Refresh();
                    return stream.previous.Freeze();
                }
            }
            Rectangle Difference(Changes start,Changes now)
            {
                return Rectangle.Intersect(client,start.Diff(now,client));
            }
            static void RequireLocal(Rectangle diff,Rectangle extent,int margin)
            {
                extent.Inflate(margin,margin);
                if(!diff.IsEmpty && !extent.Contains(diff))
                    throw new Exception("Unexpected canvas change outside the shape. Inspect before continuing.");
            }

            void Paint(Shape shape,Changes baseline)
            {
                if(shape.Color!=null)
                {
                    Click(field,30);
                    Key("ctrl+a",16);
                    Send(new Map{{"op","text"},{"text",shape.Color}},16);
                    Key("enter",32);
                    if(!Difference(baseline,Grid()).IsEmpty)
                        throw new Exception("Canvas changed while switching colors.");
                }
                if(brush)
                {
                    Check();
                    Input.Stroke(shape.Points,Check,stopPoint);
                    report["inputs"]=++inputs;
                }
                else
                {
                    foreach(Point p in shape.Points) Click(p,16);
                    Key("enter",22);
                    // Never send Fill on an unchanged canvas. Require a local
                    // selection redraw, and stop on a whole-canvas transition.
                    var timer=Stopwatch.StartNew();
                    while(true)
                    {
                        var selection=Difference(baseline,Grid());
                        RequireLocal(selection,shape.Extent,36);
                        if(!selection.IsEmpty) break;
                        if(timer.ElapsedMilliseconds>230) throw new Exception("No visible selection. Fill withheld.");
                        Session.Pause(16);
                    }
                    Key("alt+backspace",32);
                    Key("ctrl+d",16);
                }
                Session.Pause(18);
            }

            public void Execute(Map a,Map response)
            {
                response["drawing"]=report;
                report["shapes"]=shapes.Count;
                Guard(a,true);
                Changes start;
                lock(stream.gate)
                {
                    Guard(a,false);
                    start=stream.previous.Freeze();
                }
                Changes last=start;
                for(int i=0;i<shapes.Count;i++)
                {
                    report["attempting"]=i+1;
                    var shape=shapes[i];
                    Paint(shape,last);
                    var now=Grid();
                    var diff=Difference(last,now);
                    RequireLocal(diff,shape.Extent,brush?88:36);
                    if(diff.IsEmpty)
                    {
                        Session.Pause(60);
                        now=Grid();
                        diff=Difference(last,now);
                        RequireLocal(diff,shape.Extent,brush?88:36);
                        if(diff.IsEmpty) throw new Exception("No visible change after gesture. Inspect before continuing.");
                    }
                    report["completedShapes"]=i+1;
                    report.Remove("attempting");
                    last=now;
                }
                // Recheck after a short quiet period. This is also the baseline
                // for review-only previews and the next explicitly requested pass.
                Session.Pause(48);
                lock(stream.gate)
                {
                    var end=Grid();
                    if(!Difference(last,end).IsEmpty)
                        throw new Exception("Canvas still changing. Inspect the latest view.");
                    var diff=Difference(start,end);
                    if(diff.IsEmpty) throw new Exception("No net change to the canvas.");
                    report["frame"]=stream.revision;
                    report["ms"]=Session.BatchElapsed();
                    report["changed"]=stream.ViewBounds(diff);
                    if((bool)a["crop"]) response["preview"]=stream.CropPreview(diff,client);
                }
            }
        }
        internal static void Draw(Map action,Map response,Func<int,int,bool> stopPoint)
        {
            if(!Active) throw new Exception("Attach a live view before drawing.");
            Guard(action,true);
            new Drawing(current,action,stopPoint).Execute(action,response);
        }
    }
}
