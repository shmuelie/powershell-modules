function Get-CopilotInstruction {
    <#
    .SYNOPSIS
        List instruction sources discovered by the GitHub Copilot CLI.
    .DESCRIPTION
        Parses 'copilot instruction list --json' into typed CopilotInstruction
        objects (Id, Label, Location, Type, SourcePath, DefaultDisabled). Fails
        closed on non-zero exit codes or invalid JSON.
    .PARAMETER Name
        Optional wildcard filter matched against Id, Label, or SourcePath.
        Defaults to '*'.
    .PARAMETER Location
        Optional location filter (for example, 'user', 'repository', or 'plugin').
    .EXAMPLE
        Get-CopilotInstruction
        Lists all discovered instruction sources for the current directory.
    .EXAMPLE
        Get-CopilotInstruction -Location repository
        Lists only repository-scoped instruction sources.
    #>
    [OutputType('CopilotInstruction')]
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Get-CopilotInstruction.html')]
    param(
        [Parameter(Position = 0)]
        [string]$Name = '*',

        [ValidateNotNullOrEmpty()]
        [string]$Location
    )

    $cliArgs = @('instruction', 'list', '--json')
    $result = Invoke-CopilotCliCapture -Arguments $cliArgs
    if ($result.ExitCode -isnot [int] -or $result.ExitCode -ne 0) {
        Write-CopilotDiscoveryFailure -Arguments $cliArgs -Result $result
        return
    }

    try {
        $items = @(ConvertFrom-CopilotInstructionListJson -Output $result.Output)
    } catch {
        $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
            $_.Exception,
            'CopilotDiscoveryInvalidResult',
            [System.Management.Automation.ErrorCategory]::InvalidData,
            ($result.Output -join [Environment]::NewLine)))
        return
    }

    foreach ($item in $items) {
        if ($Location -and $item.Location -ine $Location) { continue }
        if ($item.Id -like $Name -or $item.Label -like $Name -or $item.SourcePath -like $Name) {
            $item
        }
    }
}
