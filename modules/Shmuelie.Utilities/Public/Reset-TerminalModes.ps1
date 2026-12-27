function Reset-TerminalModes {
    <#
    .SYNOPSIS
    Reset the terminal's DEC private modes and kitty keyboard flags after a crashed TUI.
    .DESCRIPTION
    A TUI program (e.g. the Copilot engine) that crashes can leave the terminal
    with mouse tracking, focus reporting, the alternate screen buffer, bracketed paste,
    synchronized output, and the kitty keyboard protocol still enabled — making the
    shell unusable. This emits a DECRST sequence that disables all of them so the shell
    recovers.

    The modes reset (via `CSI ? Pm l` — the '?' is REQUIRED; the ANSI-RM form `CSI Pm l`
    without it is a silent no-op for these DEC private modes): 2026 synchronized output,
    2004 bracketed paste, 1049 alternate screen, 1006/1003/1000 SGR/any-event/normal
    mouse, and 1004 focus reporting. It then force-resets the kitty keyboard flags with
    `CSI = 0 u` (more robust for crash recovery than `CSI < u`, which only pops one entry
    off the kitty stack).

    All modes are already off in a healthy terminal, so this is idempotent and harmless
    to call repeatedly (e.g. from the prompt). No-ops when stdout is redirected so the
    escape bytes can't corrupt captured output.
    .EXAMPLE
    Reset-TerminalModes
    Restores normal terminal input/output after an engine crash.
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/Reset-TerminalModes.html')]
    param()
    if ([Console]::IsOutputRedirected) { return }
    [Console]::Write("`e[?2026;2004;1049;1006;1004;1003;1000l`e[=0u")
}
