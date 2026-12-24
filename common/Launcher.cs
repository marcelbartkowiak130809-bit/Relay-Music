using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;
using System.Runtime.InteropServices;
using System.Reflection;

[assembly: AssemblyTitle("Relay Music")]
[assembly: AssemblyProduct("Relay Music")]
[assembly: AssemblyCompany("Relay Music contributors")]
[assembly: AssemblyVersion("0.2.5.0")]
[assembly: AssemblyFileVersion("0.2.5.0")]

internal static class Launcher
{
    [STAThread]
    static int Main(string[] args)
    {
        bool background = Array.IndexOf(args, "--background") >= 0;
        try
        {
            string root = AppDomain.CurrentDomain.BaseDirectory;
            string script = Path.Combine(root, "Relay-Tray.ps1");
            if (!File.Exists(script))
                throw new FileNotFoundException("Relay-Tray.ps1", script);
            string powershell = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows),
                @"System32\WindowsPowerShell\v1.0\powershell.exe");
            var start = new ProcessStartInfo(powershell,
                "-NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File \"" + script + "\"" +
                (background ? "" : " -ShowSettings"));
            start.WorkingDirectory = root;
            start.UseShellExecute = false;
            start.CreateNoWindow = true;
            start.WindowStyle = ProcessWindowStyle.Hidden;
            using (Process process = Process.Start(start))
                if (process == null) throw new InvalidOperationException("PowerShell");
            return 0;
        }
        catch (Exception ex)
        {
            try
            {
                string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RelayMusic");
                Directory.CreateDirectory(dir);
                File.AppendAllText(Path.Combine(dir, "launcher-error.log"), DateTime.Now.ToString("s") + " " + ex.Message + Environment.NewLine);
            }
            catch {}
            if (!background)
            {
#if PL
                MessageBox.Show("Nie udało się uruchomić Relay Music. Rozpakuj cały folder programu.\n\n" + ex.Message, "Relay Music", MessageBoxButtons.OK, MessageBoxIcon.Error);
#else
                MessageBox.Show("Unable to start Relay Music. Extract the entire application folder.\n\n" + ex.Message, "Relay Music", MessageBoxButtons.OK, MessageBoxIcon.Error);
#endif
            }
            return 1;
        }
    }
}
