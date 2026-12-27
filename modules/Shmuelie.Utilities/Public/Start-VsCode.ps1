function Start-VsCode {
    <#
    .SYNOPSIS
        Opens Visual Studio Code with typed PowerShell parameters.
    .DESCRIPTION
        Wraps the `code` CLI with discoverable, tab-completable parameters.
        Supports opening files/folders, profiles, diff, goto, extension management,
        and more. Niche options can be passed via -RemainingArgs.
    .PARAMETER Path
        One or more files or folders to open.
    .PARAMETER Profile
        Open with the specified VS Code profile name. Tab-completes from
        profiles defined in VS Code's globalStorage/storage.json.
    .PARAMETER NewWindow
        Force opening in a new window.
    .PARAMETER ReuseWindow
        Force opening in an existing window.
    .PARAMETER Diff
        Compare two files. Provide exactly two file paths.
    .PARAMETER Goto
        Open a file at a specific line and character (file:line[:character]).
    .PARAMETER Add
        Add folder(s) to the last active window.
    .PARAMETER Wait
        Wait for the files to be closed before returning.
    .PARAMETER Agents
        Open the agents window.
    .PARAMETER DisableExtensions
        Disable all installed extensions for this window.
    .PARAMETER DisableExtension
        Disable specific extensions by ID for this window.
    .PARAMETER Log
        Set the log level.
    .PARAMETER InstallExtension
        Install or update extensions by ID or VSIX path.
    .PARAMETER UninstallExtension
        Uninstall extensions by ID.
    .PARAMETER ListExtensions
        List installed extensions.
    .PARAMETER ShowVersions
        Show versions when listing extensions. Only valid with -ListExtensions.
    .PARAMETER AddMcp
        Add an MCP server definition (JSON string).
    .PARAMETER RemainingArgs
        Additional arguments passed through to the code CLI.
    .EXAMPLE
        Start-VsCode .
        Opens the current directory in VS Code.
    .EXAMPLE
        Start-VsCode -Profile 'Backend'
        Opens VS Code with the Backend profile.
    .EXAMPLE
        Start-VsCode -Diff file1.cs file2.cs
        Compares two files in the VS Code diff editor.
    .EXAMPLE
        Start-VsCode -Goto 'src\main.cs:42'
        Opens main.cs at line 42.
    .EXAMPLE
        Start-VsCode -ListExtensions -ShowVersions
        Lists installed extensions with version numbers.
    .EXAMPLE
        Start-VsCode -Agents
        Opens the VS Code agents window.
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/Start-VsCode.html')]
    param(
        [Parameter(Position = 0)]
        [string[]]$Path,

        [ArgumentCompleter({
            param($commandName, $parameterName, $wordToComplete)
            Get-VsCodeProfileNames |
                Where-Object { $_ -like "$wordToComplete*" } |
                ForEach-Object { if ($_ -match '\s') { "'$_'" } else { $_ } }
        })]
        [string]$Profile,

        [switch]$NewWindow,

        [switch]$ReuseWindow,

        [ValidateCount(2, 2)]
        [string[]]$Diff,

        [string]$Goto,

        [string[]]$Add,

        [switch]$Wait,

        [switch]$Agents,

        [switch]$DisableExtensions,

        [string[]]$DisableExtension,

        [ValidateSet('critical', 'error', 'warn', 'info', 'debug', 'trace', 'off')]
        [string]$Log,

        [string[]]$InstallExtension,

        [string[]]$UninstallExtension,

        [switch]$ListExtensions,

        [switch]$ShowVersions,

        [string]$AddMcp,

        [Parameter(ValueFromRemainingArguments)]
        [string[]]$RemainingArgs
    )

    if ($Profile) { Assert-VsCodeShimArgument -Value $Profile -ParameterName 'Profile' }
    if ($Diff) { foreach ($p in $Diff) { Assert-VsCodeShimArgument -Value $p -ParameterName 'Diff' } }
    if ($Goto) { Assert-VsCodeGotoArgument -Value $Goto }
    if ($Add) { foreach ($a in $Add) { Assert-VsCodeShimArgument -Value $a -ParameterName 'Add' } }
    if ($DisableExtension) { foreach ($e in $DisableExtension) { Assert-VsCodeIdentifierArgument -Value $e -ParameterName 'DisableExtension' } }
    if ($InstallExtension) { foreach ($e in $InstallExtension) { Assert-VsCodeExtensionInstallArgument -Value $e } }
    if ($UninstallExtension) { foreach ($e in $UninstallExtension) { Assert-VsCodeIdentifierArgument -Value $e -ParameterName 'UninstallExtension' } }
    if ($AddMcp) { Assert-VsCodeShimArgument -Value $AddMcp -ParameterName 'AddMcp' }
    if ($RemainingArgs) { foreach ($arg in $RemainingArgs) { Assert-VsCodeShimArgument -Value $arg -ParameterName 'RemainingArgs' } }
    if ($Path) { foreach ($p in $Path) { Assert-VsCodeShimArgument -Value $p -ParameterName 'Path' } }

    $codeExe = (Get-Command code -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $codeArgs = @()

    if ($Profile) { $codeArgs += '--profile', $Profile }
    if ($NewWindow) { $codeArgs += '--new-window' }
    if ($ReuseWindow) { $codeArgs += '--reuse-window' }
    if ($Diff) { $codeArgs += '--diff', $Diff[0], $Diff[1] }
    if ($Goto) { $codeArgs += '--goto', $Goto }
    if ($Add) { foreach ($a in $Add) { $codeArgs += '--add', $a } }
    if ($Wait) { $codeArgs += '--wait' }
    if ($Agents) { $codeArgs += '--agents' }
    if ($DisableExtensions) { $codeArgs += '--disable-extensions' }
    if ($DisableExtension) { foreach ($e in $DisableExtension) { $codeArgs += '--disable-extension', $e } }
    if ($Log) { $codeArgs += '--log', $Log }
    if ($InstallExtension) { foreach ($e in $InstallExtension) { $codeArgs += '--install-extension', $e } }
    if ($UninstallExtension) { foreach ($e in $UninstallExtension) { $codeArgs += '--uninstall-extension', $e } }
    if ($ListExtensions) { $codeArgs += '--list-extensions' }
    if ($ShowVersions) { $codeArgs += '--show-versions' }
    if ($AddMcp) { $codeArgs += '--add-mcp', $AddMcp }

    if ($RemainingArgs) { $codeArgs += $RemainingArgs }
    if ($Path) { $codeArgs += '--'; $codeArgs += $Path }

    if ($PSCmdlet.ShouldProcess("$codeExe $($codeArgs -join ' ')", 'Execute')) {
        & $codeExe @codeArgs
    }
}
