using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography.X509Certificates;
using System.Text.RegularExpressions;
using Map = System.Collections.Generic.Dictionary<string,object>;

namespace Nassimdive
{
    internal static partial class Desktop
    {
        [StructLayout(LayoutKind.Sequential)]
        struct StartupInfo
        {
            public int size;
            public IntPtr reserved,desktop,title;
            public int x,y,width,height,columns,rows,attributes,flags;
            public ushort show,reservedSize;
            public IntPtr reservedData,input,output,error;
        }
        [StructLayout(LayoutKind.Sequential)]
        struct ProcessInfo
        {
            public IntPtr process,thread;
            public int pid,tid;
        }
        [DllImport("kernel32.dll",ExactSpelling=true,CharSet=CharSet.Unicode,SetLastError=true)]
        static extern bool CreateProcessW(string application,System.Text.StringBuilder command,
            IntPtr processAttributes,IntPtr threadAttributes,bool bInheritHandles,uint flags,
            IntPtr environment,string directory,ref StartupInfo startup,out ProcessInfo info);

        // Keep the validated executable explicit and Nassimdive's session pipes private.
        static int StartGuiProcess(string path,string arguments)
        {
            var command=new System.Text.StringBuilder("\""+path+"\"");
            if(arguments.Length!=0) command.Append(' ').Append(arguments);
            var startup=new StartupInfo{size=Marshal.SizeOf(typeof(StartupInfo))};
            ProcessInfo info;
            if(!CreateProcessW(path,command,IntPtr.Zero,IntPtr.Zero,false,0,IntPtr.Zero,
                               Path.GetDirectoryName(path),ref startup,out info))
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            CloseHandle(info.thread);
            CloseHandle(info.process);
            return info.pid;
        }

        static string ExeName(string name)
        {
            if(!Regex.IsMatch(name,@"\A[a-zA-Z0-9_][a-zA-Z0-9_. +()-]{0,119}\z") ||
                Regex.IsMatch(name,@"[. ]\z|\.exe | --",RegexOptions.IgnoreCase))
                throw new Exception("Expected a literal installed GUI app name.");
            return name.EndsWith(".exe",StringComparison.OrdinalIgnoreCase) ? name : name+".exe";
        }

        const string TeamsExe="ms-teams.exe";
        const string TeamsFamily="MSTeams_8wekyb3d8bbwe";
        const string NotepadFamily="Microsoft.WindowsNotepad_8wekyb3d8bbwe";
        const string CalculatorFamily="Microsoft.WindowsCalculator_8wekyb3d8bbwe";
        const string SettingsFamily="windows.immersivecontrolpanel_cw5n1h2txyewy";
        const string SpotifyFamily="SpotifyAB.SpotifyMusic_zpdnekdrzrea0";

        static string OpenName(string requested)
        {
            var name=ExeName(requested);
            switch(name.ToLowerInvariant())
            {
                case "microsoft teams.exe": case "teams.exe": case TeamsExe: return TeamsExe;
                case "calculator.exe": case "calculatorapp.exe": case "calc.exe": return "calc.exe";
                case "settings.exe": case "systemsettings.exe": return "settings.exe";
                case "microsoft edge.exe": case "edge.exe": case "msedge.exe": return "msedge.exe";
                case "google chrome.exe": case "chrome.exe": return "chrome.exe";
                case "file explorer.exe": case "explorer.exe": return "explorer.exe";
                case "notepad.exe": return "notepad.exe";
                case "discord.exe": return "Discord.exe";
                case "spotify.exe": return "Spotify.exe";
                default: return name;
            }
        }

        // Only fixed registered application IDs may reach ActivateApplication.
        static string ActivationId(string name)
        {
            switch(name)
            {
                case TeamsExe: return TeamsFamily+"!MSTeams";
                case "Spotify.exe": return SpotifyFamily+"!Spotify";
                case "settings.exe": return SettingsFamily+"!microsoft.windows.immersivecontrolpanel";
                case "calc.exe": return CalculatorFamily+"!App";
                case "notepad.exe": return NotepadFamily+"!App";
                default: return null;
            }
        }

        [DllImport("kernel32.dll",ExactSpelling=true,CharSet=CharSet.Unicode)]
        static extern int GetPackageFamilyName(IntPtr process,ref uint length,System.Text.StringBuilder family);

        // Query-limited access works across package boundaries and install volumes.
        static string ProcessImage(int pid,out string family)
        {
            family=null;
            var handle=OpenProcess(0x1000,false,pid);
            if(handle==IntPtr.Zero) return null;
            try
            {
                var path=new System.Text.StringBuilder(32768);
                int size=path.Capacity;
                if(!QueryFullProcessImageName(handle,0,path,ref size)) return null;
                uint length=128;
                var value=new System.Text.StringBuilder((int)length);
                if(GetPackageFamilyName(handle,ref length,value)==0) family=value.ToString();
                return path.ToString();
            }
            finally { CloseHandle(handle); }
        }

        [ComImport,Guid("2E941141-7F97-4756-BA1D-9DECDE894A3D"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IActivationManager
        {
            void ActivateApplication([MarshalAs(UnmanagedType.LPWStr)] string id,
                [MarshalAs(UnmanagedType.LPWStr)] string arguments,uint options,out uint pid);
        }
        static IActivationManager ActivationManager()
        {
            var cls=Type.GetTypeFromCLSID(new Guid("45BA127D-10A8-46EA-8AB7-56EA9078943C"),true);
            return (IActivationManager)Activator.CreateInstance(cls);
        }
        static object OpenPackage(string name)
        {
            var manager=ActivationManager();
            try
            {
                uint pid;
                string id=ActivationId(name);
                if(id==null) throw new Exception("App does not support package activation.");
                Session.CheckDesktop();
                Session.CheckDisplay();
                manager.ActivateApplication(id,null,0,out pid);
                return new { launched=name,pid=pid };
            }
            finally { Marshal.ReleaseComObject(manager); }
        }

        // Discord's version-independent launcher lives outside App Paths.
        // Trust only the signed launcher at this fixed location. No PATH, cwd,
        // shell arguments, version scans or launch of an arbitrary user file.
        [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)]
        sealed class FileInfoTrust
        {
            public int size=Marshal.SizeOf(typeof(FileInfoTrust));
            [MarshalAs(UnmanagedType.LPWStr)] public string path;
            public IntPtr file,subject;
        }
        [StructLayout(LayoutKind.Sequential)]
        sealed class TrustData
        {
            public int size=Marshal.SizeOf(typeof(TrustData));
            public IntPtr policy,sip;
            public uint ui=2,revocation=0,choice=1;
            public IntPtr file;
            public uint state=0;
            public IntPtr data,url;
            public uint flags=0x1000,context=0; // cache only, no network fetch
            public IntPtr settings;
        }
        [DllImport("wintrust.dll",ExactSpelling=true)]
        static extern int WinVerifyTrust(IntPtr hwnd,ref Guid action,[In,Out] TrustData data);

        // Keep the verified image read-locked only for this serialized Open
        // operation. A replacement file can have the same length and timestamp.
        [ThreadStatic] static FileStream verifiedImage;
        [ThreadStatic] static string verifiedPublisher;

        static bool PollPublisher(string path,string publisher)
        {
            if(verifiedImage!=null && SamePath(verifiedImage.Name,path) && verifiedPublisher==publisher) return true;
            if(verifiedImage!=null) verifiedImage.Dispose();
            verifiedPublisher=null;
            verifiedImage=File.OpenRead(path);
            if(!TrustedPublisher(path,publisher)) return false;
            verifiedPublisher=publisher;
            return true;
        }

        static bool TrustedPublisher(string path,string publisher)
        {
            var action=new Guid("00AAC56B-CD44-11D0-8CC2-00C04FC295EE");
            var file=new FileInfoTrust{path=path};
            var ptr=Marshal.AllocHGlobal(file.size);
            try
            {
                Marshal.StructureToPtr(file,ptr,false);
                try
                {
                    if(WinVerifyTrust(new IntPtr(-1),ref action,new TrustData{file=ptr})!=0) return false;
                    using(var signed=X509Certificate.CreateFromSignedFile(path))
                    using(var cert=new X509Certificate2(signed))
                        return cert.GetNameInfo(X509NameType.SimpleName,false)==publisher;
                }
                finally { Marshal.DestroyStructure(ptr,typeof(FileInfoTrust)); }
            }
            finally { Marshal.FreeHGlobal(ptr); }
        }
        static string AppDirectory(Environment.SpecialFolder folder,string name)
        {
            string root=Environment.GetFolderPath(folder);
            if(string.IsNullOrEmpty(root) || !Path.IsPathRooted(root)) throw new Exception("App directory unavailable.");
            return Path.Combine(root,name);
        }
        static string DiscordRoot
        {
            get { return AppDirectory(Environment.SpecialFolder.LocalApplicationData,"Discord"); }
        }
        static string SpotifyPath
        {
            get { return Path.Combine(AppDirectory(Environment.SpecialFolder.ApplicationData,"Spotify"),"Spotify.exe"); }
        }

        static bool RegularPath(string path)
        {
            if(path.Length<4 || path[1]!=':' || path[2]!='\\') return false;
            for(string part=path;part!=null;part=Path.GetDirectoryName(part))
                if((File.GetAttributes(part)&FileAttributes.ReparsePoint)!=0) return false;
            return true;
        }

        static string ResolveApp(string name)
        {
            if(name=="Discord.exe")
            {
                var stub=Path.Combine(DiscordRoot,"Discord.exe");
                if(File.Exists(stub)) return stub;
                var updater=Path.Combine(DiscordRoot,"Update.exe");
                if(File.Exists(updater)) return updater;
            }
            if(name=="Spotify.exe") return File.Exists(SpotifyPath) ? SpotifyPath : null;
            if(name==TeamsExe || name=="settings.exe") return null;
            if(name=="explorer.exe")
            {
                var shell=AppDirectory(Environment.SpecialFolder.Windows,"explorer.exe");
                return File.Exists(shell) ? shell : null;
            }
            if(name=="calc.exe" || name=="notepad.exe")
            {
                var inbox=Path.Combine(Environment.SystemDirectory,name);
                return File.Exists(inbox) ? inbox : null;
            }
            return InstalledPath(name);
        }

        static object LaunchResolved(string name,string path)
        {
            if(path==null && ActivationId(name)!=null) return OpenPackage(name);
            if(path!=null && (name=="Discord.exe" || name=="Spotify.exe"))
            {
                bool updater=name=="Discord.exe" && path.Equals(Path.Combine(DiscordRoot,"Update.exe"),StringComparison.OrdinalIgnoreCase);
                if(!updater && !name.Equals(Path.GetFileName(path),StringComparison.OrdinalIgnoreCase))
                    throw new Exception("Unexpected app launcher. No launch attempted.");
                using(var locked=File.OpenRead(path))
                {
                    string publisher=name=="Discord.exe" ? "Discord Inc." : "Spotify AB";
                    if(!RegularPath(path) || !TrustedPublisher(path,publisher))
                        throw new Exception("Cannot verify "+name+" launcher. No launch attempted.");
                    return LaunchPath(name,path,updater ? "--processStart Discord.exe" : "");
                }
            }
            return LaunchPath(name,path);
        }
        public static object Launch(string app)
        {
            var name=OpenName(app);
            return LaunchResolved(name,ResolveApp(name));
        }

        static bool SamePath(string left,string right)
        {
            return left!=null && string.Equals(left,right,StringComparison.OrdinalIgnoreCase);
        }

        static bool IsNotepadProcess(int pid)
        {
            string family;
            var file=ProcessImage(pid,out family);
            return file!=null && NotepadImage(file,family);
        }
        static bool NotepadImage(string file,string family)
        {
            return SamePath(Path.GetFileName(file),"notepad.exe") &&
                (family==NotepadFamily || SamePath(file,Path.Combine(Environment.SystemDirectory,"notepad.exe")) ||
                 SamePath(file,AppDirectory(Environment.SpecialFolder.Windows,"notepad.exe")));
        }
        static bool SettingsImage(string file,string family)
        {
            return SamePath(Path.GetFileName(file),"SystemSettings.exe") &&
                (family==SettingsFamily || SamePath(file,AppDirectory(Environment.SpecialFolder.Windows,@"ImmersiveControlPanel\SystemSettings.exe")));
        }
        static bool CalculatorImage(string file,string family)
        {
            string exe=Path.GetFileName(file);
            return family==CalculatorFamily && (SamePath(exe,"CalculatorApp.exe") || SamePath(exe,"Calculator.exe"));
        }

        static bool SameApp(string name,string path,int pid)
        {
            string family;
            var file=ProcessImage(pid,out family);
            if(file==null) return false;
            if(name=="calc.exe") return CalculatorImage(file,family) || SamePath(path,file);
            if(name=="settings.exe") return SettingsImage(file,family);
            if(name=="notepad.exe") return NotepadImage(file,family);
            if(name=="explorer.exe") return SamePath(path,file);
            string exe=Path.GetFileName(file);
            if(name==TeamsExe) return family==TeamsFamily && SamePath(exe,TeamsExe);
            if(name=="Spotify.exe") return SamePath(exe,name) && (family==SpotifyFamily ||
                (SamePath(file,SpotifyPath) && RegularPath(file) && PollPublisher(file,"Spotify AB")));
            if(name=="Discord.exe")
            {
                if(!SamePath(exe,name)) return false;
                var dir=Path.GetDirectoryName(file);
                bool client=SamePath(DiscordRoot,Path.GetDirectoryName(dir)) &&
                    Regex.IsMatch(Path.GetFileName(dir),@"\Aapp-\d+(\.\d+)+\z",RegexOptions.IgnoreCase);
                return (client || SamePath(path,file)) && RegularPath(file) && PollPublisher(file,"Discord Inc.");
            }
            if(SamePath(path,file)) return true;
            if(!SamePath(name,exe)) return false;
            // Retain same-name handoff for other registered System32 inbox apps.
            if(path==null) return true;
            string store=AppDirectory(Environment.SpecialFolder.ProgramFiles,"WindowsApps")+"\\";
            return SamePath(Path.GetDirectoryName(path),Environment.SystemDirectory) && family!=null &&
                file.StartsWith(store,StringComparison.OrdinalIgnoreCase);
        }

        // Report a single verified content owner, never the generic frame's PID.
        static int HostedPid(IntPtr frame,out string contentApp)
        {
            contentApp=null;
            int hostPid=VisiblePid(frame);
            string hostFamily;
            if(hostPid==0 || WClass(frame)!="ApplicationFrameWindow" ||
               !SamePath(ProcessImage(hostPid,out hostFamily),Path.Combine(Environment.SystemDirectory,"ApplicationFrameHost.exe")))
                return 0;
            int found=0;
            IntPtr child=IntPtr.Zero;
            while((child=FindWindowEx(frame,child,"Windows.UI.Core.CoreWindow",null))!=IntPtr.Zero)
            {
                int owner;
                if(GetWindowThreadProcessId(child,out owner)==0 || owner<=0 || owner==hostPid) continue;
                string family;
                var file=ProcessImage(owner,out family);
                if(file==null || (family==null && !SettingsImage(file,family)) || (found!=0 && found!=owner)) return 0;
                string exe=Path.GetFileName(file);
                if((SamePath(exe,"CalculatorApp.exe") || SamePath(exe,"Calculator.exe")) && !CalculatorImage(file,family)) return 0;
                if(SamePath(exe,"SystemSettings.exe") && !SettingsImage(file,family)) return 0;
                if(SamePath(exe,"notepad.exe") && !NotepadImage(file,family)) return 0;
                found=owner;
                contentApp=Path.GetFileNameWithoutExtension(file);
            }
            return found;
        }

        static bool SameWindow(Map match,string name,string path,IntPtr h,int pid)
        {
            if(ProcessOf(h)!=pid || (name=="explorer.exe" && WClass(h)!="CabinetWClass")) return false;
            object content;
            if(!match.TryGetValue("contentPid",out content)) return SameApp(name,path,pid);
            string app;
            return content is int && HostedPid(h,out app)==(int)content &&
                SamePath(app,(string)match["contentApp"]) && SameApp(name,null,(int)content);
        }

        sealed class AppSearch
        {
            internal string Name,Path;
            internal bool Found,Incomplete;
            internal bool Accept(Map entry)
            {
                object content;
                if(entry.TryGetValue("contentPid",out content))
                    return content is int && SameApp(Name,null,(int)content);
                object cls;
                if(Name=="explorer.exe" && (!entry.TryGetValue("className",out cls) || !Object.Equals(cls,"CabinetWClass")))
                    return false;
                return SameApp(Name,Path,(int)entry["pid"]);
            }
        }

        static List<object> AppWindows(string name,string path,Map action,out int unique,out AppSearch search)
        {
            search=new AppSearch{Name=name,Path=path};
            var ids=new HashSet<int>();
            // The launcher can be Update.exe or an inbox stub. Never use an
            // updater's process name as the identity of the client.
            var stems=new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
                Path.GetFileNameWithoutExtension(name),"ApplicationFrameHost"
            };
            if(name=="calc.exe") { stems.Add("Calculator"); stems.Add("CalculatorApp"); }
            if(name=="settings.exe") stems.Add("SystemSettings");
            if(path!=null && name!="Discord.exe") stems.Add(Path.GetFileNameWithoutExtension(path));
            foreach(string stem in stems)
                foreach(var p in Process.GetProcessesByName(stem)) using(p) ids.Add(p.Id);
            string title=Opt.Str(action,"title","");
            bool exact=action.ContainsKey("title") && action.ContainsKey("exact") && (bool)action["exact"];
            return EnumerateWindows(title,out unique,exact,0,ids,search);
        }

        static readonly Dictionary<string,long> PendingOpen=new Dictionary<string,long>(StringComparer.OrdinalIgnoreCase);

        // This operation never clicks or types. One unique app window or a
        // candidate list is returned. A timeout after launch must never retry.
        public static object Open(Map a,List<object> results,Map response)
        {
            var name=OpenName(Opt.Str(a,"app"));
            try { return OpenCore(a,results,response,name); }
            finally
            {
                if(verifiedImage!=null) verifiedImage.Dispose();
                verifiedImage=null;
                verifiedPublisher=null;
            }
        }

        static object OpenCore(Map a,List<object> results,Map response,string name)
        {
            var path=ResolveApp(name);
            var clock=Stopwatch.StartNew();
            int unique;
            AppSearch search;
            var matches=AppWindows(name,path,a,out unique,out search);
            // Preserve uncertainty across immediate retries without locking an
            // app out for the rest of the session after a failed handoff.
            foreach(string key in new List<string>(PendingOpen.Keys))
                if(Session.UiTime>=PendingOpen[key]) PendingOpen.Remove(key);
            bool pending=PendingOpen.ContainsKey(name);
            bool launch=!search.Found && !search.Incomplete && !pending;
            // Internal one-shot lookup only. Use Chrome's registered GUI
            // executable with one HTTPS URL, never a shell or the current tab.
            if(a.ContainsKey("lookupUrl"))
            {
                string url=Opt.Str(a,"lookupUrl");
                Uri parsed;
                if(!name.Equals("chrome.exe",StringComparison.OrdinalIgnoreCase) || path==null ||
                   pending || search.Incomplete || matches.Count>1 || url.Length>1000 || Regex.IsMatch(url,"[\\s\"\\\\]") ||
                   !Uri.TryCreate(url,UriKind.Absolute,out parsed) || parsed.Scheme!="https" ||
                   parsed.UserInfo.Length!=0 || !parsed.IsDefaultPort)
                    throw new Exception("Cannot verify a single Chrome destination. No URL opened.");
                results.Add(LaunchPath(name,path,"--new-tab \""+url+"\""));
                PendingOpen[name]=Session.UiTime+15000;
                launch=false;
                Session.Pause(150);
                matches=AppWindows(name,path,a,out unique,out search);
            }
            if(launch)
            {
                if(path==null && ActivationId(name)!=null)
                {
                    PendingOpen[name]=Session.UiTime+15000;
                    try { results.Add(OpenPackage(name)); }
                    catch(COMException)
                    {
                        response["skipped"]="Could not confirm package activation. Inspect windows without relaunching.";
                        return null;
                    }
                }
                else if(path==null)
                {
                    response["skipped"]="No matching window or registered app. Nothing launched. Inspect the Start menu.";
                    return null;
                }
                else
                {
                    results.Add(LaunchResolved(name,path));
                    PendingOpen[name]=Session.UiTime+15000;
                }
            }
            while(true)
            {
                Session.CheckDesktop();
                if(search.Incomplete)
                {
                    results.Add(matches);
                    response["skipped"]="App window search incomplete. Inspect the candidates before continuing.";
                    return null;
                }
                if(search.Found && matches.Count==0 && !launch && !pending)
                {
                    response["skipped"]="No app window matched the routine title. Nothing launched.";
                    return null;
                }
                if(matches.Count>1)
                {
                    if(a.ContainsKey("title") || !a.ContainsKey("strict") || (bool)a["strict"])
                    {
                        PendingOpen.Remove(name);
                        results.Add(matches);
                        response["skipped"]="Multiple app windows. Inspect the candidates and use an explicit ID.";
                        return null;
                    }
                    // An explicit non-strict request permits a foreground/Z-order preference.
                    IntPtr fg=Foreground();
                    object chosen=matches[0];
                    foreach(object row in matches)
                    {
                        if((IntPtr)Convert.ToInt32(((Map)row)["window"])==fg) { chosen=row; break; }
                    }
                    matches=new List<object> { chosen };
                    unique=Convert.ToInt32(((Map)chosen)["window"]);
                }
                if(unique>0)
                {
                    var match=(Map)matches[0];
                    var h=(IntPtr)unique;
                    var pid=(int)match["pid"];
                    // The updater splash also has a title, but it is not the client.
                    bool splash=name=="Discord.exe" && (launch || pending) &&
                        clock.ElapsedMilliseconds<(pending ? 1000 : 4500) && !IsIconic(h) &&
                        string.Equals((string)match["title"],"Discord",StringComparison.OrdinalIgnoreCase);
                    bool same=SameWindow(match,name,path,h,pid);
                    if(!splash && same)
                    {
                        PendingOpen.Remove(name);
                        results.Add(match);
                        if(ActivePopup(h)!=IntPtr.Zero || !IsWindowEnabled(h))
                        {
                            response["skipped"]="Inspect the app's dialog before continuing.";
                            return null;
                        }
                        try { Focus(h); }
                        catch(Exception)
                        {
                            Session.CheckDesktop();
                            response["skipped"]="Focus unavailable. Inspect before acting.";
                            return null;
                        }
                        if(!SameWindow(match,name,path,h,pid) || Foreground()!=h ||
                           (a.ContainsKey("title") && !CaptionIs(h,(string)match["title"],true)))
                            throw new Exception("App window changed. Inspect the app.");
                        object image=null;
                        if(a.ContainsKey("stream") && (bool)a["stream"]) Live.Start(h,pid,a);
                        else image=Capture.FirstView(h,pid,launch || pending,results);
                        match["waitedMs"]=clock.ElapsedMilliseconds;
                        return image;
                    }
                }
                if(clock.ElapsedMilliseconds>=(pending ? 1500 : 10000))
                {
                    response["skipped"]="Still opening. Inspect windows later without relaunching.";
                    return null;
                }
                Session.Pause(60);
                matches=AppWindows(name,path,a,out unique,out search);
            }
        }
    }
}
