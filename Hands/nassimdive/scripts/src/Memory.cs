using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Windows.Automation;
using Map = System.Collections.Generic.Dictionary<string,object>;

namespace Nassimdive
{
    internal static partial class Desktop
    {
        [DllImport("dwmapi.dll")] static extern int DwmFlush();

        // The controller process and all of its observations live for one armed session.
        // Keep the original UIA reference across ui scans. Never resolve by name alone.
        sealed class SavedTarget
        {
            public IntPtr Window;
            public int Pid;
            public Observed Control;
            public Capture.Region Look;
            public Rectangle Bounds, Patch;
            public Point Point;
            public byte[] Pixels;
            public IntPtr Hit;
            public int HitPid;

            // A different child can occupy the same position and paint identical
            // pixels (for example a newly opened tab with a similar toolbar).
            public void CheckHit(bool bind)
            {
                var hit=WindowFromPoint(Point);
                int pid;
                if (hit==IntPtr.Zero || GetAncestor(hit,2)!=Window || !IsWindowEnabled(hit) ||
                    GetWindowThreadProcessId(hit,out pid)==0 || (!bind && (hit!=Hit || pid!=HitPid)))
                    throw new Exception("Remembered point changed or is covered. Inspect a fresh shot.");
                if (bind) { Hit=hit; HitPid=pid; }
            }

            public void CheckWindow()
            {
                Session.CheckDesktop();
                if (Foreground()!=Window || !IsWindowEnabled(Window) || IsIconic(Window) || ProcessOf(Window)!=Pid ||
                    (Control==null && Desktop.Bounds(Window)!=Bounds))
                    throw new Exception("Remembered window changed, moved or lost focus. Inspect before using the target.");
                if(Look!=null) Look.CheckTitle();
                if (Control==null) CheckHit(false);
            }

            public Point Resolve()
            {
                CheckWindow();
                if (Control!=null)
                {
                    var el=Control.Element;
                    var cur=el.Current;
                    var box=cur.BoundingRectangle;
                    if (cur.IsPassword || cur.IsOffscreen || !cur.IsEnabled ||
                        cur.ControlType!=Control.Type || (cur.Name ?? "")!=Control.Name ||
                        box.IsEmpty || box.Width<=0 || box.Height<=0)
                        throw new Exception("Remembered control changed. Inspect ui and remember it again.");
                    int x=(int)Math.Floor(box.X+box.Width/2.0), y=(int)Math.Floor(box.Y+box.Height/2.0);
                    var hit=AutomationElement.FromPoint(new System.Windows.Point(x,y));
                    if (hit==null || !Automation.Compare(el,hit))
                        throw new Exception("Remembered control is covered or unavailable. Inspect ui.");
                    return new Point(x,y);
                }
                // Give a just-issued action or hover a chance to reach the compositor.
                // Also reject non-activating overlays that WindowFromPoint can skip.
                DwmFlush();
                CheckWindow();
                if (!OnDisplays(Patch) || CoveringWindow(Window,Patch)!=IntPtr.Zero)
                    throw new Exception("Remembered pixels are covered or offscreen. Inspect the window.");
                using (var live=new Bitmap(Patch.Width,Patch.Height,PixelFormat.Format24bppRgb))
                {
                    using (var g=Graphics.FromImage(live))
                        g.CopyFromScreen(Patch.Location,Point.Empty,Patch.Size,CopyPixelOperation.SourceCopy);
                    var bits=live.LockBits(new Rectangle(Point.Empty,Patch.Size),ImageLockMode.ReadOnly,live.PixelFormat);
                    try
                    {
                        if (!SamePatch(bits,0,0,Patch.Size,Pixels,new byte[3*Patch.Width]))
                            throw new Exception("Remembered pixels changed. Inspect a fresh shot and remember the target again.");
                    }
                    finally { live.UnlockBits(bits); }
                }
                return Point;
            }
        }

        static readonly Dictionary<string,SavedTarget> targets=new Dictionary<string,SavedTarget>(StringComparer.Ordinal);
        static string TargetName(Map a)
        {
            string name=Opt.Str(a,"target");
            if (!Regex.IsMatch(name,@"\A[A-Za-z][A-Za-z0-9_.-]{0,31}\z"))
                throw new Exception("Use 1 to 32 characters for the target. Start with a letter and use letters, digits, _ . -");
            return name;
        }

        sealed class WindowFrame
        {
            public int Id, Pid;
            public IntPtr Window;
            public Rectangle Bounds, Area;
            public Bitmap Image;
            public long Dispatch;
        }
        static WindowFrame lastWindowFrame;

        internal static void ForgetFrame()
        {
            if (lastWindowFrame!=null) lastWindowFrame.Image.Dispose();
            lastWindowFrame=null;
        }

        // GDI+ Clone shares immutable image storage. Retain at most one full-resolution
        // window frame, bounded to 30 MB of RGB pixels. Drop it even on a display shot.
        internal static void NoteFrame(int id,IntPtr window,int pid,Rectangle bounds,Rectangle area,Bitmap image)
        {
            ForgetFrame();
            if (window==IntPtr.Zero || Foreground()!=window || (long)image.Width*image.Height>10000000) return;
            lastWindowFrame=new WindowFrame {Id=id,Window=window,Pid=pid,Bounds=bounds,Area=area,Image=(Bitmap)image.Clone(),
                Dispatch=Session.Dispatches};
        }

        internal static bool HasFrame(int id)
        {
            return lastWindowFrame!=null && lastWindowFrame.Id==id;
        }

        // Any later input can have moved what the retained pixels show.
        internal static bool HasUntouchedFrame(int id)
        {
            return HasFrame(id) && lastWindowFrame.Dispatch==Session.Dispatches;
        }

        internal static Bitmap CopyFrame(int id,IntPtr window,Rectangle crop)
        {
            var f=lastWindowFrame;
            if(f==null || f.Id!=id || f.Window!=window || Foreground()!=window ||
                ProcessOf(window)!=f.Pid || Bounds(window)!=f.Bounds)
                throw new Exception("Need the latest foreground window frame (up to 10 megapixels).");
            if(crop.IsEmpty) crop=f.Area;
            if(!f.Area.Contains(crop)) throw new Exception("Crop outside retained frame.");
            crop.Offset(-f.Area.X,-f.Area.Y);
            return f.Image.Clone(crop,PixelFormat.Format24bppRgb);
        }

        static bool SamePatch(BitmapData bits,int x,int y,Size size,byte[] pixels,byte[] row)
        {
            int width=size.Width*3;
            for (int j=0;j<size.Height;j++)
            {
                Marshal.Copy(IntPtr.Add(bits.Scan0,(y+j)*bits.Stride+x*3),row,0,width);
                for (int i=0;i<width;i++) if (row[i]!=pixels[j*width+i]) return false;
            }
            return true;
        }

        // Reject flat areas and repeated patterns when binding. The strongest adjacent
        // channel change is a cheap candidate filter. Always compare every RGB byte
        // before calling two patches equal. No fuzzy matching or relocation on use.
        // Only FindPatch relocates. It reports a point and never clicks.
        static byte[] UniquePatch(Bitmap image,Rectangle patch)
        {
            var bits=image.LockBits(new Rectangle(Point.Empty,image.Size),ImageLockMode.ReadOnly,PixelFormat.Format24bppRgb);
            try
            {
                int width=patch.Width*3;
                byte[] pixels=new byte[width*patch.Height];
                int edge=0, contrast=0;
                for (int y=0;y<patch.Height;y++)
                {
                    int start=y*width;
                    Marshal.Copy(IntPtr.Add(bits.Scan0,(patch.Y+y)*bits.Stride+patch.X*3),pixels,start,width);
                    for (int i=start+3;i<start+width;i++)
                    {
                        int d=Math.Abs(pixels[i]-pixels[i-3]);
                        if (d>contrast) { contrast=d; edge=i; }
                    }
                }
                if (contrast<20) throw new Exception("Visual target has too little detail. Pick a distinctive control or use ui.");
                byte[] row=new byte[bits.Width*3], scratch=new byte[width];
                int offset=edge%width, checks=0;
                for (int y=0;y<=bits.Height-patch.Height;y++)
                {
                    if ((y&31)==0) Session.Check();
                    Marshal.Copy(IntPtr.Add(bits.Scan0,(y+edge/width)*bits.Stride),row,0,row.Length);
                    for (int x=0;x<=bits.Width-patch.Width;x++)
                    {
                        int i=x*3+offset;
                        if (row[i]!=pixels[edge] || row[i-3]!=pixels[edge-3] || (x==patch.X && y==patch.Y)) continue;
                        if (++checks>20000 || SamePatch(bits,x,y,patch.Size,pixels,scratch))
                            throw new Exception("Ambiguous visual target. Pick a more distinctive point or use ui.");
                    }
                }
                return pixels;
            }
            finally { image.UnlockBits(bits); }
        }

        // The animated display edge never repeats. Keep it out of a patch,
        // unless the point itself lies in it.
        static Rectangle BesideHalo(Rectangle area,Point point,Rectangle[] halo)
        {
            foreach (var edge in halo)
            {
                if (!edge.IntersectsWith(area)) continue;
                int left=area.Left, top=area.Top, right=area.Right, bottom=area.Bottom;
                if (edge.Width>edge.Height)
                {
                    if (point.Y>=edge.Bottom) top=Math.Max(top,edge.Bottom);
                    else if (point.Y<edge.Top) bottom=Math.Min(bottom,edge.Top);
                }
                else if (point.X>=edge.Right) left=Math.Max(left,edge.Right);
                else if (point.X<edge.Left) right=Math.Min(right,edge.Left);
                area=Rectangle.FromLTRB(left,top,right,bottom);
            }
            return area;
        }

        static void BindPatch(Map a,SavedTarget target)
        {
            var frame=lastWindowFrame;
            if (frame==null || frame.Id!=Opt.Num(a,"frame",1,int.MaxValue) ||
                frame.Window!=target.Window || frame.Pid!=target.Pid)
                throw new Exception("Remember requires the latest foreground window shot, up to 10 megapixels.");
            Capture.Translate(a);
            target.Look=Capture.GuardedLook;
            var point=new Point(Opt.Num(a,"x"),Opt.Num(a,"y"));
            Rectangle area=Rectangle.Intersect(frame.Area,frame.Bounds);
            if (Session.HaloBounds!=null) area=BesideHalo(area,point,Session.HaloBounds);
            if (!area.Contains(point) || area.Width<48 || area.Height<24)
                throw new Exception("Need more visual context. Take a larger window shot.");
            int w=Math.Min(65,area.Width), h=Math.Min(37,area.Height);
            int x=Math.Max(area.Left,Math.Min(point.X-w/2,area.Right-w));
            int y=Math.Max(area.Top,Math.Min(point.Y-h/2,area.Bottom-h));
            target.Bounds=frame.Bounds;
            target.Point=point;
            target.CheckHit(true);
            target.Patch=new Rectangle(x,y,w,h);
            target.Pixels=UniquePatch(frame.Image,new Rectangle(x-frame.Area.X,y-frame.Area.Y,w,h));
        }

        static SavedTarget Icon(string name,Capture.Region area)
        {
            SavedTarget target;
            if (!targets.TryGetValue(name,out target) || target.Window!=area.Target || target.Pid!=area.Pid)
                throw new Exception("Unknown icon for this window. Remember it from a frame point first.");
            if (target.Pixels==null)
                throw new Exception("This target is a control, not an icon. Use it, or remember a frame point.");
            return target;
        }
        internal static void RequireIcon(string name,Capture.Region area) { Icon(name,area); }

        // Find a remembered patch anywhere in one full-resolution view of its
        // window. The saved point must fall in scan and the whole patch in view.
        // Every channel of every pixel must agree within a faint tint, such as
        // a translucent toolbar gives. A changed digit or state never matches.
        internal static List<Capture.Spot> FindPatch(string name,Capture.Region area,Bitmap image,Rectangle view,Rectangle scan)
        {
            const int tint=8;
            var target=Icon(name,area);
            var pixels=target.Pixels;
            var size=target.Patch.Size;
            int width=size.Width*3,edge=3,contrast=0;
            for (int i=0;i<pixels.Length;i++)
            {
                if (i%width<3) continue;
                int d=Math.Abs(pixels[i]-pixels[i-3]);
                if (d>contrast) { contrast=d; edge=i; }
            }
            int dx=target.Point.X-target.Patch.X, dy=target.Point.Y-target.Patch.Y;
            int left=Math.Max(0,scan.Left-view.X-dx), right=Math.Min(view.Width-size.Width,scan.Right-1-view.X-dx);
            int top=Math.Max(0,scan.Top-view.Y-dy), bottom=Math.Min(view.Height-size.Height,scan.Bottom-1-view.Y-dy);
            var found=new List<KeyValuePair<int,Capture.Spot>>();
            if (left>right || top>bottom) return new List<Capture.Spot>();
            byte[] data;
            int stride;
            var bits=image.LockBits(new Rectangle(Point.Empty,image.Size),ImageLockMode.ReadOnly,PixelFormat.Format24bppRgb);
            try
            {
                stride=bits.Stride;
                data=new byte[checked((bottom-top+size.Height)*stride)];
                for (int y=0;y<bottom-top+size.Height;y++)
                    Marshal.Copy(IntPtr.Add(bits.Scan0,(top+y)*stride),data,y*stride,image.Width*3);
            }
            finally { image.UnlockBits(bits); }
            int near=pixels[edge],before=pixels[edge-3],row=edge/width;
            for (int y=top;y<=bottom;y++)
            {
                if (((y-top)&31)==0) Session.Check();
                int origin=(y-top)*stride+left*3, i=origin+row*stride+edge%width;
                for (int x=left;x<=right;x++,i+=3,origin+=3)
                {
                    if (Math.Abs(data[i]-near)>tint || Math.Abs(data[i-3]-before)>tint) continue;
                    int error=PatchError(data,origin,stride,pixels,size,row,tint);
                    if (error<0) continue;
                    if (found.Count==100)
                        throw new Exception("Icon matches too many places. Narrow the region or remember a more distinctive point.");
                    found.Add(new KeyValuePair<int,Capture.Spot>(error,new Capture.Spot {X=view.X+x+dx,Y=view.Y+y+dy,
                        Box=new Rectangle(view.X+x,view.Y+y,size.Width,size.Height)}));
                }
            }
            // Identical pixels first. The sort is stable, so ties keep raster order.
            return found.OrderBy(p=>p.Key).Select(p=>p.Value).ToList();
        }

        // Total difference, or -1 once a channel exceeds the tint. Start at the
        // distinctive row so that most wrong candidates fail at once.
        static int PatchError(byte[] data,int origin,int stride,byte[] pixels,Size size,int row,int tint)
        {
            int width=size.Width*3,total=0;
            for (int n=0;n<size.Height;n++)
            {
                int j=(row+n)%size.Height,at=origin+j*stride,k=j*width;
                for (int i=0;i<width;i++)
                {
                    int d=Math.Abs(data[at+i]-pixels[k+i]);
                    if (d>tint) return -1;
                    total+=d;
                }
            }
            return total;
        }

        internal static object Remember(Map a)
        {
            string name=TargetName(a);
            // Even a missing replacement window must invalidate the previous binding.
            targets.Remove(name);
            IntPtr window=Window(a);
            bool control=a.ContainsKey("control");
            if (control ? a.ContainsKey("frame") || a.ContainsKey("x") || a.ContainsKey("y")
                        : !a.ContainsKey("frame") || !a.ContainsKey("x") || !a.ContainsKey("y"))
                throw new Exception("Remember requires either control or frame, x and y.");
            if (targets.Count>=32) throw new Exception("32 targets already remembered. Reuse an existing name.");
            var target=new SavedTarget {Window=window,Pid=ProcessOf(window)};
            if (control) target.Control=GetObserved(a,window);
            else BindPatch(a,target);
            var pt=target.Resolve();
            target.CheckWindow();
            if (control) CheckPoint(new Map {{"x",pt.X},{"y",pt.Y}},window);
            targets.Add(name,target);
            return new {remembered=name};
        }

        internal static void Use(Map a,Func<int,int,bool> isStopPoint,Action onDispatch=null)
        {
            SavedTarget target;
            if (!targets.TryGetValue(TargetName(a),out target) || target.Window!=Window(a))
                throw new Exception("Unknown target for this window. Inspect and remember it first.");
            if (a.ContainsKey("control") || a.ContainsKey("frame") || a.ContainsKey("x") || a.ContainsKey("y") || a.ContainsKey("popup"))
                throw new Exception("Use takes one remembered target. Omit other click locations.");
            var pt=target.Resolve();
            var click=new Map(a);
            click["op"]="click";
            click["x"]=pt.X;
            click["y"]=pt.Y;
            Input.Run(click,delegate {
                target.CheckWindow();
                if (target.Control!=null) CheckPoint(click,target.Window);
                if(a.ContainsKey("sourceFrame")) Capture.RequireFrame(a);
            },isStopPoint,delegate {
                if (target.Resolve()!=pt)
                    throw new Exception("Remembered target moved before the click. Inspect before acting.");
            },onDispatch);
        }
    }
}
