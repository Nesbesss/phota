using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace Nassimdive
{
    internal static partial class Desktop
    {
        [DllImport("user32.dll")] static extern IntPtr GetShellWindow();
        [DllImport("user32.dll",CharSet=CharSet.Unicode)]
        static extern IntPtr FindWindowEx(IntPtr parent,IntPtr after,string cls,string title);

        // An auto-hidden taskbar leaves a narrow activation edge inside maximized
        // clients. Exclude those pixels from capture and frame mapping. Never
        // whitelist the taskbar in the occlusion or input checks.
        internal static Rectangle TrimEdge(Rectangle client,Rectangle screen,Rectangle bar)
        {
            const int limit=4;
            var edge=Rectangle.Intersect(bar,screen);
            if(edge.Width<=0 || edge.Height<=0 || !client.IntersectsWith(edge)) return client;
            if(edge.Width==screen.Width && edge.Height<=limit && bar.Height>limit)
            {
                if(edge.Top==screen.Top && client.Top==screen.Top && client.Bottom>edge.Bottom)
                    return Rectangle.FromLTRB(client.Left,edge.Bottom,client.Right,client.Bottom);
                if(edge.Bottom==screen.Bottom && client.Bottom==screen.Bottom && client.Top<edge.Top)
                    return Rectangle.FromLTRB(client.Left,client.Top,client.Right,edge.Top);
            }
            if(edge.Height==screen.Height && edge.Width<=limit && bar.Width>limit)
            {
                if(edge.Left==screen.Left && client.Left==screen.Left && client.Right>edge.Right)
                    return Rectangle.FromLTRB(edge.Right,client.Top,client.Right,client.Bottom);
                if(edge.Right==screen.Right && client.Right==screen.Right && client.Left<edge.Left)
                    return Rectangle.FromLTRB(client.Left,client.Top,edge.Left,client.Bottom);
            }
            return client;
        }

        static Rectangle VisibleClient(Rectangle client)
        {
            var screen=Screen.FromRectangle(client).Bounds;
            if(!screen.Contains(client) || (client.Left!=screen.Left && client.Top!=screen.Top &&
                client.Right!=screen.Right && client.Bottom!=screen.Bottom)) return client;
            int shell;
            var owner=GetShellWindow();
            if(owner==IntPtr.Zero || GetWindowThreadProcessId(owner,out shell)==0) return client;
            foreach(string cls in new[]{"Shell_TrayWnd","Shell_SecondaryTrayWnd"})
            {
                IntPtr h=IntPtr.Zero;
                for(int n=0;n<32;n++)
                {
                    h=FindWindowEx(IntPtr.Zero,h,cls,null);
                    if(h==IntPtr.Zero) break;
                    int pid;
                    Rect r;
                    if(GetWindowThreadProcessId(h,out pid)==0 || pid!=shell || !Visible(h) ||
                       !GetWindowRect(h,out r)) continue;
                    client=TrimEdge(client,screen,Rectangle.FromLTRB(r.left,r.top,r.right,r.bottom));
                }
            }
            return client;
        }
    }
}
