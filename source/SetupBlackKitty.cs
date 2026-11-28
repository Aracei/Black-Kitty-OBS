using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;

internal static class SetupBlackKitty
{
    [STAThread]
    private static int Main()
    {
        const string title = "Black Kitty OBS 0.7.4";
        try
        {
            string directory = AppDomain.CurrentDomain.BaseDirectory;
            string script = Path.Combine(directory, "source", "Setup.ps1");
            if (!File.Exists(script))
                throw new IOException("Распакуй весь архив и снова открой установщик.");

            if (MessageBox.Show("Установить Black Kitty для OBS? На время установки закрой OBS.",
                title, MessageBoxButtons.OKCancel, MessageBoxIcon.Question) != DialogResult.OK)
                return 0;

            string powershell = Path.Combine(Environment.SystemDirectory,
                "WindowsPowerShell", "v1.0", "powershell.exe");
            var info = new ProcessStartInfo(powershell,
                "-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + script + "\"");
            info.UseShellExecute = false;
            info.CreateNoWindow = true;
            info.RedirectStandardError = true;
            info.RedirectStandardOutput = true;
            info.StandardErrorEncoding = System.Text.Encoding.GetEncoding(
                System.Globalization.CultureInfo.CurrentCulture.TextInfo.OEMCodePage);
            using (var process = new Process())
            {
                process.StartInfo = info;
                string error = "";
                process.ErrorDataReceived += (sender, e) => {
                    if (!String.IsNullOrEmpty(e.Data)) error += e.Data + Environment.NewLine;
                };
                process.OutputDataReceived += (sender, e) => {};
                process.Start();
                process.BeginOutputReadLine();
                process.BeginErrorReadLine();
                process.WaitForExit();
                if (process.ExitCode != 0)
                    throw new Exception(String.IsNullOrWhiteSpace(error) ? "Установка прервана." : error.Trim());
            }
            MessageBox.Show("Готово. Открой Black Kitty в OBS. В окне «Взаимодействие» нажми H, затем выбери вкладку «Лицо».",
                title, MessageBoxButtons.OK, MessageBoxIcon.Information);
            return 0;
        }
        catch (Exception ex)
        {
            MessageBox.Show(ex.Message, title, MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
