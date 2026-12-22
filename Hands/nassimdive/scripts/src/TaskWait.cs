using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using Map = System.Collections.Generic.Dictionary<string,object>;

namespace Nassimdive
{
    // Called on Session.Execute's worker. Subscribe, pump and unhook on that
    // thread for this wait only. Never read control content in the callback.
    internal static class TaskWait
    {
        delegate void OnEvent(IntPtr hook, uint kind, IntPtr window, int obj, int child, uint thread, uint time);
        delegate bool OnChild(IntPtr window, IntPtr data);
        [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr parent, OnChild callback, IntPtr data);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
        [DllImport("user32.dll")] static extern IntPtr SetWinEventHook(uint first, uint last, IntPtr dll,
            OnEvent callback, uint pid, uint thread, uint flags);
        [DllImport("user32.dll")] static extern bool UnhookWinEvent(IntPtr hook);
        [DllImport("user32.dll")] static extern bool IsChild(IntPtr parent, IntPtr window);
        [DllImport("user32.dll")] static extern uint MsgWaitForMultipleObjectsEx(uint count, IntPtr[] handles,
            uint timeout, uint mask, uint flags);
        [StructLayout(LayoutKind.Sequential)]
        struct Message
        {
            public IntPtr window;
            public uint id;
            public IntPtr wParam, lParam;
            public uint time;
            public int x, y;
            public uint reserved;
        }
        [DllImport("user32.dll",EntryPoint="PeekMessageW")]
        static extern bool PeekMessage(out Message message, IntPtr window, uint first, uint last, uint flags);

        internal static object Run(Map a, System.Threading.ManualResetEvent cancel)
        {
            var host = Desktop.Window(a);
            var pid = (uint)Desktop.ProcessOf(host);
            int ms = Opt.Num(a,"maxMs",1,700);
            int quiet = Opt.Num(a,"quietMs",1,100);
            // Session owns this signal for the lifetime of the process.
            var handles = new[] {cancel.SafeWaitHandle.DangerousGetHandle()};
            long last = -1, end = Session.UiTime + ms;
            Action checkHost = delegate {
                Session.CheckDesktop();
                uint current;
                if (Desktop.Foreground() != host || GetWindowThreadProcessId(host,out current) == 0 || current != pid)
                    throw new Exception("Task window changed during wait.");
            };
            checkHost();
            // WebView2 can own descendant HWNDs in another process. Refresh
            // the set each wait. New or missed children get the timeout scan.
            var owners = new HashSet<uint> { pid };
            int visited = 0;
            EnumChildWindows(host, delegate(IntPtr window, IntPtr data) {
                uint owner;
                if (GetWindowThreadProcessId(window,out owner) != 0 && owner != 0) owners.Add(owner);
                return owners.Count < 8 && ++visited < 256 && Session.UiTime < end && !cancel.WaitOne(0);
            }, IntPtr.Zero);
            OnEvent callback = delegate(IntPtr h, uint kind, IntPtr window, int obj, int id, uint thread, uint time) {
                // Ignore caret activity, pointer movement and layout noise.
                if (obj == -8 || obj == -9 || kind == 0x800B) return;
                if (window == host || IsChild(host,window)) last = Session.UiTime;
            };
            var hooks = new List<IntPtr>(owners.Count);
            try
            {
                // EVENT_OBJECT_CREATE through EVENT_OBJECT_VALUECHANGE, out of context.
                foreach (uint owner in owners)
                {
                    IntPtr hook = SetWinEventHook(0x8000,0x800E,IntPtr.Zero,callback,owner,0,0);
                    if (hook != IntPtr.Zero) hooks.Add(hook);
                }
                if (hooks.Count == 0) return new {active=false};
                for (;;)
                {
                    checkHost();
                    // Pump out-of-context events without consuming unrelated messages.
                    Message unused;
                    PeekMessage(out unused,IntPtr.Zero,0,0,0);
                    long due = last < 0 ? end : Math.Min(end,last+quiet);
                    long remaining = due - Session.UiTime;
                    if (remaining <= 0) break;
                    if (MsgWaitForMultipleObjectsEx(1,handles,(uint)Math.Min(50,remaining),0x04FF,0)==uint.MaxValue)
                        return new {active=false};
                }
                checkHost();
                return new {active=true,changed=last>=0,quiet=last<0 || Session.UiTime-last>=quiet};
            }
            finally
            {
                foreach (IntPtr hook in hooks) UnhookWinEvent(hook);
                GC.KeepAlive(callback);
            }
        }
    }
}
