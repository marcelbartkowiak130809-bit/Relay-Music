# Temporary background layout for playlist UI Automation.
# Does not activate the window, simulate input, or enter full-screen player mode.
$script:windowAssistAvailable=$false
try {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Threading;
namespace RelayMusic {
    public static class WindowAssist {
        [StructLayout(LayoutKind.Sequential)] public struct Point {public int X,Y;}
        [StructLayout(LayoutKind.Sequential)] public struct Rect {public int Left,Top,Right,Bottom;}
        [StructLayout(LayoutKind.Sequential)] public struct Placement {
            public uint Length,Flags,ShowCmd;
            public Point MinPosition,MaxPosition;
            public Rect NormalPosition;
        }
        [StructLayout(LayoutKind.Sequential)] private struct MonitorInfo {
            public uint Size; public Rect Monitor,Work; public uint Flags;
        }
        public class State {
            public IntPtr Handle, InitialForeground;
            public uint ProcessId;
            public Placement OriginalPlacement;
            public Rect OriginalRect;
            public bool Minimized, Resized, Restored, Changed;
        }
        [DllImport("user32.dll")] private static extern bool GetWindowPlacement(IntPtr hwnd, ref Placement value);
        [DllImport("user32.dll")] private static extern bool SetWindowPlacement(IntPtr hwnd, ref Placement value);
        [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hwnd, out Rect rect);
        [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr hwnd);
        [DllImport("user32.dll")] private static extern bool IsZoomed(IntPtr hwnd);
        [DllImport("user32.dll")] private static extern bool IsWindow(IntPtr hwnd);
        [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hwnd);
        [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint id);
        [DllImport("user32.dll")] private static extern bool ShowWindowAsync(IntPtr hwnd,int command);
        [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr hwnd,IntPtr after,int x,int y,int cx,int cy,uint flags);
        [DllImport("user32.dll")] private static extern IntPtr MonitorFromWindow(IntPtr hwnd,uint flags);
        [DllImport("user32.dll")] private static extern bool GetMonitorInfo(IntPtr monitor,ref MonitorInfo info);
        private const uint NoActivate=0x0010, NoZOrder=0x0004, NoOwnerZOrder=0x0200,
            NoMove=0x0002, NoSize=0x0001, Async=0x4000;
        private const int ShowNoActivate=4, ShowMinNoActive=7;
        private static readonly IntPtr Bottom=new IntPtr(1);
        // Keep a temporarily restored window below the current foreground app.
        private static void PutBehind(IntPtr hwnd) {
            if (GetForegroundWindow()!=hwnd)
                SetWindowPos(hwnd,Bottom,0,0,0,0,NoActivate|NoMove|NoSize|NoOwnerZOrder|Async);
        }
        public static State Capture(IntPtr hwnd) {
            if (!IsWindow(hwnd) || !IsWindowVisible(hwnd)) return null;
            Placement p=new Placement(); p.Length=(uint)Marshal.SizeOf(typeof(Placement));
            Rect r;
            if (!GetWindowPlacement(hwnd,ref p) || !GetWindowRect(hwnd,out r)) return null;
            uint pid; GetWindowThreadProcessId(hwnd,out pid);
            return new State {Handle=hwnd, ProcessId=pid, OriginalPlacement=p, OriginalRect=r,
                InitialForeground=GetForegroundWindow(), Minimized=IsIconic(hwnd)};
        }
        private static bool SameWindow(State state) {
            if (state==null || !IsWindow(state.Handle)) return false;
            uint pid; GetWindowThreadProcessId(state.Handle,out pid);
            return pid==state.ProcessId;
        }
        public static bool Prepare(State s) {
            if (!SameWindow(s)) return false;
            IntPtr hwnd=s.Handle;
            if (s.Minimized) {
                s.Changed=true; s.Restored=true;
                PutBehind(hwnd);
                ShowWindowAsync(hwnd,ShowNoActivate);
                for(int i=0;i<20 && IsIconic(hwnd);i++) Thread.Sleep(100);
                if (IsIconic(hwnd)) return false;
                PutBehind(hwnd);
            }
            // Normal and maximized windows with adequate size need no change.
            Rect r;
            MonitorInfo m=new MonitorInfo(); m.Size=(uint)Marshal.SizeOf(typeof(MonitorInfo));
            if (!IsZoomed(hwnd) && GetWindowRect(hwnd,out r) &&
                GetMonitorInfo(MonitorFromWindow(hwnd,2),ref m)) {
                int w=m.Work.Right-m.Work.Left, h=m.Work.Bottom-m.Work.Top;
                if (r.Right-r.Left<Math.Min(1100,w) || r.Bottom-r.Top<Math.Min(700,h)) {
                    // Lay out the ordinary window, not a full-screen or topmost window.
                    // If the user is actively using Music, leave its current size alone.
                    if (GetForegroundWindow()==hwnd) return true;
                    s.Changed=true; s.Resized=true;
                    uint flags=NoActivate|NoOwnerZOrder|Async;
                    if(!SetWindowPos(hwnd,Bottom,m.Work.Left,m.Work.Top,w,h,flags))
                        return false;
                    Thread.Sleep(500);
                }
            }
            return true;
        }
        public static void Restore(State s) {
            if (!SameWindow(s) || !s.Changed) return;
            IntPtr hwnd=s.Handle;
            // Do not hide/resize the window if the user actively switched to it.
            if (GetForegroundWindow()==hwnd && s.InitialForeground!=hwnd) return;
            if(s.Minimized) {
                // Reinstate the original normal/maximized placement with no activation.
                Placement p=s.OriginalPlacement; p.ShowCmd=ShowMinNoActive;
                if(!SetWindowPlacement(hwnd,ref p)) ShowWindowAsync(hwnd,ShowMinNoActive);
            } else if(s.Resized && !IsIconic(hwnd) && !IsZoomed(hwnd)) {
                Rect r=s.OriginalRect;
                SetWindowPos(hwnd,IntPtr.Zero,r.Left,r.Top,r.Right-r.Left,r.Bottom-r.Top,
                    NoActivate|NoOwnerZOrder|NoZOrder|Async);
            }
        }
        public static bool IsMinimized(IntPtr hwnd) { return IsIconic(hwnd); }
    }
}
'@ -ErrorAction Stop
    $script:windowAssistAvailable=$true
} catch {}

function Get-AppleWindowHandle {
    # Prefer a normal Apple Music main window if several processes expose one.
    try {
        $p=@(Get-Process -Name 'AppleMusic*' -ErrorAction SilentlyContinue |
            Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero })
        if(!$p.Count){return [IntPtr]::Zero}
        $main=$p | Where-Object { $_.MainWindowTitle -notmatch '(?i)mini.?player|miniodtwarzacz' } | Select-Object -First 1
        if(!$main){$main=$p | Select-Object -First 1}
        return [IntPtr]$main.MainWindowHandle
    }catch{return [IntPtr]::Zero}
}

function Start-PlaylistWindow {
    if(!$script:windowAssistAvailable){return $null}
    $h=Get-AppleWindowHandle
    if($h -eq [IntPtr]::Zero){return $null}
    $s=[RelayMusic.WindowAssist]::Capture($h)
    if(!$s){return $null}
    try {
        if(![RelayMusic.WindowAssist]::Prepare($s)){
            [RelayMusic.WindowAssist]::Restore($s)
            return $null
        }
        if($s.Changed){Start-Sleep -Milliseconds 400}
        return $s
    } catch { [RelayMusic.WindowAssist]::Restore($s); return $null }
}
function Restore-PlaylistWindow($s) {
    if($s -and $script:windowAssistAvailable){
        try{[RelayMusic.WindowAssist]::Restore($s)}catch{}
    }
}
