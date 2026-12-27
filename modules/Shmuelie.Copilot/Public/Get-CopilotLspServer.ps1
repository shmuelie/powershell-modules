function Get-CopilotLspServer {
    <#
    .SYNOPSIS
        List language servers configured for the GitHub Copilot CLI.
    .DESCRIPTION
        Parses 'copilot lsp list --json' into typed CopilotLspServer objects
        (Name, Command, Extensions, Source, Plugin, Enabled). Fails closed on
        non-zero exit codes or invalid JSON.
    .PARAMETER Name
        Optional wildcard filter matched against server Name. Defaults to '*'.
    .EXAMPLE
        Get-CopilotLspServer
        Lists all configured language servers.
    .EXAMPLE
        Get-CopilotLspServer csharp*
        Lists configured language servers matching 'csharp*'.
    #>
    [OutputType('CopilotLspServer')]
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Get-CopilotLspServer.html')]
    param(
        [Parameter(Position = 0)]
        [string]$Name = '*'
    )

    $cliArgs = @('lsp', 'list', '--json')
    $result = Invoke-CopilotCliCapture -Arguments $cliArgs
    if ($result.ExitCode -isnot [int] -or $result.ExitCode -ne 0) {
        Write-CopilotDiscoveryFailure -Arguments $cliArgs -Result $result
        return
    }

    try {
        $servers = @(ConvertFrom-CopilotLspListJson -Output $result.Output)
    } catch {
        $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
            $_.Exception,
            'CopilotDiscoveryInvalidResult',
            [System.Management.Automation.ErrorCategory]::InvalidData,
            ($result.Output -join [Environment]::NewLine)))
        return
    }

    foreach ($server in $servers) {
        if ($server.Name -like $Name) {
            $server
        }
    }
}
