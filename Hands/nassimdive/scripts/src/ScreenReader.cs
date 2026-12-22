using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace Nassimdive
{
    // Owned for exactly one session, inside the desktop mutex. Never persist
    // this setting to the user profile or disable an existing screen reader.
    internal sealed class ScreenReader
    {
        const uint SPI_GETSCREENREADER=0x46, SPI_SETSCREENREADER=0x47, SPIF_SENDCHANGE=2;
        [DllImport("user32.dll",EntryPoint="SystemParametersInfoW")]
        static extern bool GetParameter(uint action,uint unused,out int value,uint flags);
        [DllImport("user32.dll",EntryPoint="SystemParametersInfoW")]
        static extern bool SetParameter(uint action,uint value,IntPtr unused,uint flags);
        static bool? Get()
        {
            int value;
            return GetParameter(SPI_GETSCREENREADER,0,out value,0) ? (bool?)(value!=0) : null;
        }
        static bool Set(bool enabled)
        {
            return SetParameter(SPI_SETSCREENREADER,enabled ? 1u : 0u,IntPtr.Zero,SPIF_SENDCHANGE);
        }

        readonly Func<bool?> read;
        readonly Func<bool,bool> write;
        readonly object gate=new object();
        readonly bool supervise;
        volatile Process owner;
        bool ownerFailed,awaitingConfirmation;
        volatile bool owned;
        internal string Status { get; private set; }
        internal bool Active { get { return Status=="enabled" || Status=="already"; } }
        internal ScreenReader() : this(Get,Set) {supervise=true;}
        internal ScreenReader(Func<bool?> read,Func<bool,bool> write)
        {
            this.read=read;
            this.write=write;
        }

        // The overlay process is subject to a hard startup kill. Only the
        // independent owner writes the flag. Its stdin reaches EOF even if
        // the overlay never reaches Ready or the write is still broadcasting.
        string StartOwner()
        {
            string exe;
            using(var self=Process.GetCurrentProcess()) exe=self.MainModule.FileName;
            owner=Process.Start(new ProcessStartInfo(exe,"--accessibility-owner") {
                UseShellExecute=false,CreateNoWindow=true,
                RedirectStandardInput=true,RedirectStandardOutput=true
            });
            owner.StandardInput.WriteLine("begin");
            owner.StandardInput.Flush();
            string status=owner.StandardOutput.ReadLine();
            if(status!="enabled" && status!="already" && status!="unavailable" && status!="off")
                throw new Exception("The accessibility owner did not start.");
            return status;
        }

        internal static int RunOwner()
        {
            try {
                using(var input=new StreamReader(Console.OpenStandardInput()))
                using(var output=new StreamWriter(Console.OpenStandardOutput(),new UTF8Encoding(false)){AutoFlush=true}) {
                    if(input.ReadLine()!="begin") return 1;
                    // Keep the desktop reservation alive through restoration.
                    // A second session must not inherit our temporary setting.
                    using(var desktop=Mutex.OpenExisting(Session.DesktopMutex)) {
                        if(desktop.WaitOne(0)) {desktop.ReleaseMutex();return 1;}
                        var setting=new ScreenReader(Get,Set);
                        setting.Run(delegate {
                            output.WriteLine(setting.Status);
                            if(setting.owned) input.ReadLine();
                        });
                    }
                }
                return 0;
            } catch(Exception) {return 2;}
        }

        bool? ReadBack()
        {
            for(int n=0;n<3;n++) {
                bool? value=read();
                if(value.HasValue) return value;
                if(n<2) Thread.Sleep(20);
            }
            return null;
        }
        bool ConfirmEnable()
        {
            bool? enabled=ReadBack();
            if(!enabled.HasValue) return false;
            owned=enabled.Value;
            awaitingConfirmation=false;
            return true;
        }
        string Enable()
        {
            if(Environment.GetEnvironmentVariable("NASSIMDIVE_A11Y")=="0") return "off";
            lock(gate)
            {
                bool? original=read();
                if(!original.HasValue) return "unavailable";
                if(original.Value) return "already";
                if(supervise) return StartOwner();
                // Re-read in the process that actually performs the change.
                // A pre-existing setting or failed transition grants no ownership.
                if(!write(true)) return "unavailable";
                awaitingConfirmation=true;
                if(!ConfirmEnable()) throw new Exception("Windows could not confirm the screen-reader setting.");
                return owned ? "enabled" : "unavailable";
            }
        }
        // Stop may run in a keyboard hook. Let a worker start the broadcast
        // promptly without ever delaying cancellation or key/button release.
        internal void OnStop()
        {
            if(owned || owner!=null) ThreadPool.QueueUserWorkItem(delegate { Restore(); });
        }
        internal bool Restore()
        {
            lock(gate)
            {
                if(owner!=null) {
                    try {owner.StandardInput.Close();} catch(IOException) {}
                    if(!owner.WaitForExit(2500)) return false;
                    ownerFailed=owner.ExitCode!=0;
                    owner.Dispose();
                    owner=null;
                }
                if(awaitingConfirmation && !ConfirmEnable()) return false;
                for(int n=0;owned && n<3;n++)
                {
                    if(write(false) && ReadBack()==false) owned=false;
                    else if(n<2) Thread.Sleep(20);
                }
                return !owned && !ownerFailed;
            }
        }
        internal void Run(Action session)
        {
            var domain=AppDomain.CurrentDomain;
            UnhandledExceptionEventHandler fatal=delegate { Restore(); };
            EventHandler exit=delegate { Restore(); };
            domain.UnhandledException+=fatal;
            domain.ProcessExit+=exit;
            try
            {
                Status=Enable();
                session();
            }
            finally
            {
                if(!Restore()) throw new Exception("Windows could not restore the screen-reader setting.");
                domain.UnhandledException-=fatal;
                domain.ProcessExit-=exit;
            }
        }
    }
}
