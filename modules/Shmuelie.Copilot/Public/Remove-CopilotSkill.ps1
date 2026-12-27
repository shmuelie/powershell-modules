function Remove-CopilotSkill {
    <#
    .SYNOPSIS
        Remove a personal/project skill or unregister a custom skill directory.
    .DESCRIPTION
        Wraps 'copilot skill remove <name-or-directory>'. Accepts -Name or
        pipeline input from Get-CopilotSkill. Skills contributed by plugins or
        the builtin set cannot be removed and are rejected from the object
        pipeline.
    .PARAMETER InputObject
        A CopilotSkill object from Get-CopilotSkill.
    .PARAMETER Name
        Skill name or custom skill directory path to remove.
    .EXAMPLE
        Remove-CopilotSkill -Name my-skill
        Removes the personal or project skill named my-skill.
    .EXAMPLE
        Get-CopilotSkill -Source personal | Where-Object Name -like 'temp-*' | Remove-CopilotSkill
        Removes matching personal skills via pipeline.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'ByObject', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Remove-CopilotSkill.html')]
    param(
        [Parameter(ParameterSetName = 'ByObject', ValueFromPipeline, Mandatory)]
        [PSObject]$InputObject,

        [Parameter(ParameterSetName = 'ByName', Position = 0, Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Name
    )
    process {
        $target = if ($PSCmdlet.ParameterSetName -eq 'ByName') { $Name } else { [string]$InputObject.Name }
        Assert-CopilotShimTextArgument -Value $target -ParameterName 'Name'

        if ($PSCmdlet.ParameterSetName -eq 'ByObject' -and
            $InputObject.PSObject.Properties['Removable'] -and
            -not [bool]$InputObject.Removable) {
            Write-Error "Cannot remove skill '$target' because skills from source '$($InputObject.Source)' are not removable with 'copilot skill remove'."
            return
        }

        $cliArgs = @('skill', 'remove', $target)
        if ($PSCmdlet.ShouldProcess($target, 'copilot skill remove')) {
            $result = Invoke-CopilotCliCapture -Arguments $cliArgs
            if ($result.ExitCode -isnot [int] -or $result.ExitCode -ne 0) {
                Write-CopilotDiscoveryFailure -Arguments $cliArgs -Result $result
            } else {
                Invoke-CopilotPredictorCacheInvalidation
            }
        }
    }
}
