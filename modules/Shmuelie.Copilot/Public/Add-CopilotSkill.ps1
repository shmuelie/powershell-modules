function Add-CopilotSkill {
    <#
    .SYNOPSIS
        Add a skill from a local file, HTTPS URL, or custom skill directory.
    .DESCRIPTION
        Wraps 'copilot skill add [--project] <source>'. Passes a local SKILL.md
        file, an HTTPS URL to a SKILL.md file, or a custom skills directory.
        Use -Project to materialize a file or URL skill into the repository's
        .github/skills directory instead of ~/.copilot/skills.
    .PARAMETER Source
        Skill source: local file path, directory path, or HTTPS URL.
    .PARAMETER Project
        Install a file or URL skill into the project's .github/skills directory
        (maps to --project).
    .EXAMPLE
        Add-CopilotSkill -Source .\my-skill\SKILL.md
        Installs a personal skill from a local SKILL.md file.
    .EXAMPLE
        Add-CopilotSkill -Source .\my-skill\SKILL.md -Project
        Installs a skill into the current project's .github/skills directory.
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Add-CopilotSkill.html')]
    param(
        [Parameter(Position = 0, Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Source,

        [switch]$Project
    )

    Assert-CopilotShimTextArgument -Value $Source -ParameterName 'Source'

    $cliArgs = @('skill', 'add')
    if ($Project) { $cliArgs += '--project' }
    $cliArgs += $Source

    $action = if ($Project) { 'copilot skill add --project' } else { 'copilot skill add' }
    if ($PSCmdlet.ShouldProcess($Source, $action)) {
        $result = Invoke-CopilotCliCapture -Arguments $cliArgs
        if ($result.ExitCode -isnot [int] -or $result.ExitCode -ne 0) {
            Write-CopilotDiscoveryFailure -Arguments $cliArgs -Result $result
        } else {
            Invoke-CopilotPredictorCacheInvalidation
        }
    }
}
