namespace Shmuelie.Tui;

/// <summary>
/// Normalized terminal key event consumed by <see cref="TuiSelectorEngine"/>.
/// </summary>
public readonly record struct TuiKeyEvent(ConsoleKey Key, char KeyChar, ConsoleModifiers Modifiers)
{
    public bool IsCtrl => (Modifiers & ConsoleModifiers.Control) != 0;
    public bool IsAlt => (Modifiers & ConsoleModifiers.Alt) != 0;
    public bool IsCtrlC => Key == ConsoleKey.C && IsCtrl || KeyChar == '\x03';
}

/// <summary>
/// Abstract terminal I/O boundary enabling deterministic no-TTY testing of
/// rendering, navigation, resize, NO_COLOR, and state restoration.
/// </summary>
public interface ITerminalBackend
{
    bool IsInteractiveSupported { get; }
    string UnsupportedReason { get; }
    bool NoColor { get; }
    int WindowWidth { get; }
    int WindowHeight { get; }

    void EnterAlternateScreen();
    void ExitAlternateScreen();
    void WriteFrame(string frame);
    TuiKeyEvent ReadKey();
}

/// <summary>
/// Live cross-platform console VT/ANSI terminal backend.
/// </summary>
public sealed class ConsoleTerminalBackend : ITerminalBackend
{
    private bool _previousTreatControlCAsInput;
    private bool _entered;

    public bool IsInteractiveSupported
    {
        get
        {
            if (Console.IsInputRedirected || Console.IsOutputRedirected)
            {
                return false;
            }

            try
            {
                return Console.WindowWidth > 0 && Console.WindowHeight > 0;
            }
            catch
            {
                return false;
            }
        }
    }

    public string UnsupportedReason =>
        "Select-TuiItem requires an interactive VT-capable terminal (stdin and stdout must not be redirected).";

    public bool NoColor => !string.IsNullOrEmpty(Environment.GetEnvironmentVariable("NO_COLOR"));

    public int WindowWidth
    {
        get
        {
            try { return Math.Max(20, Console.WindowWidth); }
            catch { return 80; }
        }
    }

    public int WindowHeight
    {
        get
        {
            try { return Math.Max(6, Console.WindowHeight); }
            catch { return 24; }
        }
    }

    public void EnterAlternateScreen()
    {
        _previousTreatControlCAsInput = Console.TreatControlCAsInput;
        Console.TreatControlCAsInput = true;
        _entered = true;
        // Enter alternate screen buffer, hide cursor, clear screen, home cursor.
        Console.Write("\x1B[?1049h\x1B[?25l\x1B[2J\x1B[H");
        Console.Out.Flush();
    }

    public void ExitAlternateScreen()
    {
        if (!_entered)
        {
            return;
        }

        _entered = false;
        try
        {
            // Reset SGR attributes, show cursor, leave alternate screen buffer.
            Console.Write("\x1B[0m\x1B[?25h\x1B[?1049l");
            Console.Out.Flush();
        }
        finally
        {
            try
            {
                Console.TreatControlCAsInput = _previousTreatControlCAsInput;
            }
            catch
            {
            }
        }
    }

    public void WriteFrame(string frame)
    {
        Console.Write(frame);
        Console.Out.Flush();
    }

    public TuiKeyEvent ReadKey()
    {
        ConsoleKeyInfo info = Console.ReadKey(intercept: true);
        return new TuiKeyEvent(info.Key, info.KeyChar, info.Modifiers);
    }
}
