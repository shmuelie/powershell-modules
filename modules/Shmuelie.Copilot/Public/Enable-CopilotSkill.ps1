function Enable-CopilotSkill {
    <#
    .SYNOPSIS
        Enable a GitHub Copilot CLI skill by name.
    .DESCRIPTION
        Wraps 'copilot skill enable <name>' to persist a skill as enabled for
        future sessions. Accepts -Name or pipeline input from Get-CopilotSkill.
    .PARAMETER InputObject
        A CopilotSkill object from Get-CopilotSkill.
    .PARAMETER Name
        Skill name to enable.
    .EXAMPLE
        Enable-CopilotSkill -Name my-skill
        Enables the specified skill.
    .EXAMPLE
        Get-CopilotSkill | Where-Object { -not $_.Enabled } | Enable-CopilotSkill
        Enables all disabled skills via pipeline.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'ByObject', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Enable-CopilotSkill.html')]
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

        $cliArgs = @('skill', 'enable', $target)
        if ($PSCmdlet.ShouldProcess($target, 'copilot skill enable')) {
            $result = Invoke-CopilotCliCapture -Arguments $cliArgs
            if ($result.ExitCode -isnot [int] -or $result.ExitCode -ne 0) {
                Write-CopilotDiscoveryFailure -Arguments $cliArgs -Result $result
            } else {
                Invoke-CopilotPredictorCacheInvalidation
            }
        }
    }
}
