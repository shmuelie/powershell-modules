function Disable-CopilotSkill {
    <#
    .SYNOPSIS
        Disable a GitHub Copilot CLI skill by name.
    .DESCRIPTION
        Wraps 'copilot skill disable <name>' to persist a skill as disabled for
        future sessions. Accepts -Name or pipeline input from Get-CopilotSkill.
    .PARAMETER InputObject
        A CopilotSkill object from Get-CopilotSkill.
    .PARAMETER Name
        Skill name to disable.
    .EXAMPLE
        Disable-CopilotSkill -Name my-skill
        Disables the specified skill.
    .EXAMPLE
        Get-CopilotSkill temp-* | Disable-CopilotSkill
        Disables matching skills via pipeline.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'ByObject', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Disable-CopilotSkill.html')]
    param(
        [Parameter(ParameterSetName = 'ByObject', ValueFromPipeline, Mandatory)]
        [PSObject]$InputObject,

        [Parameter(ParameterSetName = 'ByName', Position = 0, Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Name
    )
    process {
        $target = if ($PSCmdlet.ParameterSetName -eq 'ByName') { $Name } else { [string]$InputObject.Name }
        Assert-CopilotShimArgument -Value $target -ParameterName 'Name'

        $cliArgs = @('skill', 'disable', $target)
        if ($PSCmdlet.ShouldProcess($target, 'copilot skill disable')) {
            $result = Invoke-CopilotCliCapture -Arguments $cliArgs
            if ($result.ExitCode -isnot [int] -or $result.ExitCode -ne 0) {
                Write-CopilotDiscoveryFailure -Arguments $cliArgs -Result $result
            } else {
                Invoke-CopilotPredictorCacheInvalidation
            }
        }
    }
}
