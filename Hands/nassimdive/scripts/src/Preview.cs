using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using Map = System.Collections.Generic.Dictionary<string,object>;

namespace Nassimdive
{
    // Copy on the input thread so the screenshot precedes the next gesture.
    // Only the immutable copy reaches the encoder. It has no input path and
    // cannot mutate Capture's frame, watch baseline or remembered targets.
    internal static class Preview
    {
        [DllImport("dwmapi.dll")] static extern int DwmFlush();

        static void Guard(IntPtr host,int pid,Rectangle bounds)
        {
            Session.CheckDesktop();
            if(Desktop.Foreground()!=host || Desktop.ProcessOf(host)!=pid ||
               !Desktop.IsWindowEnabled(host) || Desktop.Client(host)!=bounds ||
               Desktop.ActivePopup(host)!=IntPtr.Zero || Desktop.CoveringWindow(host,bounds,true)!=IntPtr.Zero)
                throw new Exception("Peek requires an unchanged, unobstructed foreground window.");
        }

        public static Task<object> Begin(Map a,bool changed)
        {
            int max=Opt.Num(a,"max",128,1440,1200);
            IntPtr host=Desktop.Window(a);
            int pid=Desktop.ProcessOf(host);
            if(changed) DwmFlush();
            var area=Desktop.Client(host);
            if(area.Width<=0 || area.Height<=0 || (long)area.Width*area.Height>10000000 || !Desktop.OnDisplays(area))
                throw new Exception("Peek needs a visible client area up to 10 megapixels.");
            Guard(host,pid,area);
            var copy=new Bitmap(area.Width,area.Height,PixelFormat.Format24bppRgb);
            try
            {
                using(var g=Graphics.FromImage(copy))
                    g.CopyFromScreen(area.Location,Point.Empty,area.Size,CopyPixelOperation.SourceCopy);
                Guard(host,pid,area);
                return Task.Run<object>(delegate {
                    using(copy)
                    {
                        Session.Check();
                        double scale=Math.Min(1.0,(double)max/Math.Max(area.Width,area.Height));
                        int w=Math.Max(1,(int)Math.Round(area.Width*scale));
                        int h=Math.Max(1,(int)Math.Round(area.Height*scale));
                        using(var small=new Bitmap(w,h,PixelFormat.Format24bppRgb))
                        using(var bytes=new MemoryStream())
                        {
                            using(var g=Graphics.FromImage(small))
                            {
                                g.InterpolationMode=InterpolationMode.Bilinear;
                                g.PixelOffsetMode=PixelOffsetMode.Half;
                                g.DrawImage(copy,new Rectangle(0,0,w,h));
                            }
                            small.Save(bytes,ImageFormat.Jpeg);
                            Session.Check();
                            return new {window=host.ToInt64(),width=w,height=h,intermediate=true,
                                data=Convert.ToBase64String(bytes.GetBuffer(),0,(int)bytes.Length)};
                        }
                    }
                });
            }
            catch { copy.Dispose(); throw; }
        }
    }
}
