function Start-VsCodeChat {
    <#
    .SYNOPSIS
        Starts a VS Code chat session with typed PowerShell parameters.
    .DESCRIPTION
        Wraps `code chat [options] [prompt]` with discoverable parameters.
    .PARAMETER Prompt
        The prompt to run in the chat session.
    .PARAMETER Mode
        The chat mode: ask, edit, agent, or a custom mode identifier.
        Defaults to agent.
    .PARAMETER AddFile
        Add files as context to the chat session.
    .PARAMETER Maximize
        Maximize the chat session view.
    .PARAMETER ReuseWindow
        Force using the last active window.
    .PARAMETER NewWindow
        Force opening an empty window.
    .PARAMETER Profile
        Open with the specified VS Code profile name.
    .PARAMETER RemainingArgs
        Any additional arguments are passed through to the `code chat` command.
    .EXAMPLE
        Start-VsCodeChat 'Fix the bug in main.cs'
        Starts an agent chat session with the given prompt.
    .EXAMPLE
        Start-VsCodeChat -Mode edit 'Refactor the auth module'
        Starts an edit-mode chat session.
    .EXAMPLE
        Start-VsCodeChat 'Add tests' -AddFile src\auth.cs, src\auth.test.cs
        Starts a chat session with context files attached.
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/Start-VsCodeChat.html')]
    param(
        [Parameter(Position = 0)]
        [string]$Prompt,

        [ArgumentCompleter({
            param($commandName, $parameterName, $wordToComplete)
            @('ask', 'edit', 'agent') |
                Where-Object { $_ -like "$wordToComplete*" }
        })]
        [string]$Mode,

        [string[]]$AddFile,

        [switch]$Maximize,

        [switch]$ReuseWindow,

        [switch]$NewWindow,

        [ArgumentCompleter({
            param($commandName, $parameterName, $wordToComplete)
            Get-VsCodeProfileNames |
                Where-Object { $_ -like "$wordToComplete*" } |
                ForEach-Object { if ($_ -match '\s') { "'$_'" } else { $_ } }
        })]
        [string]$Profile,

        [Parameter(ValueFromRemainingArguments)]
        [string[]]$RemainingArgs
    )

    if ($Mode) { Assert-VsCodeIdentifierArgument -Value $Mode -ParameterName 'Mode' }
    if ($AddFile) { foreach ($f in $AddFile) { Assert-VsCodeShimArgument -Value $f -ParameterName 'AddFile' } }
    if ($Profile) { Assert-VsCodeShimArgument -Value $Profile -ParameterName 'Profile' }
    if ($RemainingArgs) { foreach ($arg in $RemainingArgs) { Assert-VsCodeShimArgument -Value $arg -ParameterName 'RemainingArgs' } }

    $codeExe = (Get-Command code -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $chatArgs = @('chat')

    if ($Mode) { $chatArgs += '--mode', $Mode }
    if ($AddFile) { foreach ($f in $AddFile) { $chatArgs += '--add-file', $f } }
    if ($Maximize) { $chatArgs += '--maximize' }
    if ($ReuseWindow) { $chatArgs += '--reuse-window' }
    if ($NewWindow) { $chatArgs += '--new-window' }
    if ($Profile) { $chatArgs += '--profile', $Profile }

    if ($Prompt) { $chatArgs += $Prompt }

    if ($RemainingArgs) { $chatArgs += $RemainingArgs }

    if ($PSCmdlet.ShouldProcess("$codeExe $($chatArgs -join ' ')", 'Execute')) {
        & $codeExe @chatArgs
    }
}
