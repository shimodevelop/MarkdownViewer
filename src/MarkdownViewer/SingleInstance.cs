using System.Diagnostics;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Text;

namespace MarkdownViewer;

/// <summary>
/// 常駐プロセスとの通信 (名前付きパイプ)。
/// 2 つ目以降の起動はパスを常駐プロセスに渡してすぐ終了する。
/// </summary>
internal static class SingleInstance
{
    private static readonly string Suffix =
        Environment.UserName + "." + Process.GetCurrentProcess().SessionId;

    public static readonly string PipeName = "MarkdownViewer." + Suffix;
    public static readonly string MutexName = @"Local\MarkdownViewer.Server." + Suffix;

    /// <summary>常駐プロセスへメッセージを送る。常駐プロセスが無ければ false。</summary>
    public static bool TrySend(string message, int timeoutMs = 0)
    {
        try
        {
            using var client = new NamedPipeClientStream(".", PipeName, PipeDirection.Out, PipeOptions.CurrentUserOnly);
            client.Connect(timeoutMs);

            // 常駐プロセスが新しいウィンドウを前面に出せるよう許可する
            if (GetNamedPipeServerProcessId(client.SafePipeHandle.DangerousGetHandle(), out var pid))
                AllowSetForegroundWindow(pid);

            var bytes = Encoding.UTF8.GetBytes(message);
            client.Write(bytes, 0, bytes.Length);
            client.Flush();
            Log.Write("Sent to server: " + message);
            return true;
        }
        catch (Exception ex) when (ex is TimeoutException or IOException or UnauthorizedAccessException)
        {
            return false;
        }
    }

    public static void StartServer(Action<string> onMessage)
    {
        var thread = new Thread(() => ServerLoop(onMessage)) { IsBackground = true, Name = "PipeServer" };
        thread.Start();
    }

    private static void ServerLoop(Action<string> onMessage)
    {
        while (true)
        {
            try
            {
                using var server = new NamedPipeServerStream(PipeName, PipeDirection.In,
                    NamedPipeServerStream.MaxAllowedServerInstances, PipeTransmissionMode.Byte,
                    PipeOptions.CurrentUserOnly);
                server.WaitForConnection();
                using var ms = new MemoryStream();
                server.CopyTo(ms);
                onMessage(Encoding.UTF8.GetString(ms.ToArray()));
            }
            catch (Exception ex)
            {
                Log.Write("Pipe error: " + ex.Message);
                Thread.Sleep(100);
            }
        }
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetNamedPipeServerProcessId(IntPtr pipe, out uint serverProcessId);

    [DllImport("user32.dll")]
    private static extern bool AllowSetForegroundWindow(uint processId);
}
