using System;
using System.Diagnostics;
using System.IO;
using System.Text;

// Direct executable for the status line. The pager starts a path as a
// program, and a PowerShell command line with a drive-letter path is not a
// valid program name on Windows (os error 123).
internal static class StatusLine
{
    private static int Main()
    {
        string input;
        using (var reader = new StreamReader(Console.OpenStandardInput(), Encoding.UTF8))
        {
            input = reader.ReadToEnd();
        }

        string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        string script = Path.Combine(home, ".grok", "statusline.ps1");
        string powershell = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.System),
            "WindowsPowerShell", "v1.0", "powershell.exe");
        if (!File.Exists(powershell))
        {
            powershell = "powershell.exe";
        }

        var start = new ProcessStartInfo();
        start.FileName = powershell;
        start.Arguments = "-NoProfile -ExecutionPolicy Bypass -File \"" + script + "\"";
        start.UseShellExecute = false;
        start.CreateNoWindow = true;
        start.RedirectStandardInput = true;
        start.RedirectStandardOutput = true;
        start.RedirectStandardError = true;
        start.StandardOutputEncoding = new UTF8Encoding(false);
        start.StandardErrorEncoding = new UTF8Encoding(false);

        try
        {
            using (var process = Process.Start(start))
            {
                process.StandardInput.Write(input);
                process.StandardInput.Close();
                string output = process.StandardOutput.ReadToEnd();
                process.WaitForExit(8000);
                if (!string.IsNullOrEmpty(output))
                {
                    Console.Out.Write(output);
                }
                return 0;
            }
        }
        catch (Exception ex)
        {
            Console.Out.WriteLine("Weekly n/a  |  Session n/a");
            Console.Error.WriteLine(ex.Message);
            return 0;
        }
    }
}
