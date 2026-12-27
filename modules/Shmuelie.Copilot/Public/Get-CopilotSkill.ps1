function Get-CopilotSkill {
    <#
    .SYNOPSIS
        List available GitHub Copilot CLI skills.
    .DESCRIPTION
        Parses 'copilot skill list --json' into typed CopilotSkill objects
        (Name, Description, Source, Path, Enabled, Removable). Fails closed on
        non-zero exit codes or invalid JSON.
    .PARAMETER Name
        Optional wildcard filter matched against skill Name. Defaults to '*'.
    .PARAMETER Source
        Optional source filter (for example, 'project', 'personal', 'plugin',
        'custom', or 'builtin').
    .EXAMPLE
        Get-CopilotSkill
        Lists all available Copilot skills.
    .EXAMPLE
        Get-CopilotSkill -Source personal
        Lists only personal skills.
    #>
    [OutputType('CopilotSkill')]
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Get-CopilotSkill.html')]
    param(
        [Parameter(Position = 0)]
        [string]$Name = '*',

        [ValidateNotNullOrEmpty()]
        [string]$Source
    )

    $cliArgs = @('skill', 'list', '--json')
    $result = Invoke-CopilotCliCapture -Arguments $cliArgs
    if ($result.ExitCode -isnot [int] -or $result.ExitCode -ne 0) {
        Write-CopilotDiscoveryFailure -Arguments $cliArgs -Result $result
        return
    }

    try {
        $skills = @(ConvertFrom-CopilotSkillListJson -Output $result.Output)
    } catch {
        $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
            $_.Exception,
            'CopilotDiscoveryInvalidResult',
            [System.Management.Automation.ErrorCategory]::InvalidData,
            ($result.Output -join [Environment]::NewLine)))
        return
    }

    foreach ($skill in $skills) {
        if ($Source -and $skill.Source -ine $Source) { continue }
        if ($skill.Name -like $Name) {
            $skill
        }
    }
}
