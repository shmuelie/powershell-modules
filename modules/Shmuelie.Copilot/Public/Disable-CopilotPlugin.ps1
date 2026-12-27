function Disable-CopilotPlugin {
    <#
    .SYNOPSIS
        Disable an installed Copilot CLI plugin.
    .DESCRIPTION
        Wraps 'copilot plugin disable <name>' to persist a plugin as disabled
        for future sessions. Accepts a bare name, marketplace-qualified
        'name@marketplace', direct-install source ID, or pipeline input from
        Get-CopilotPlugin. Built-in plugins and --plugin-dir mounts are rejected
        from the object pipeline because they are not managed installations.
    .PARAMETER InputObject
        A CopilotPlugin object from Get-CopilotPlugin.
    .PARAMETER Name
        The plugin name, name@marketplace, or direct-install source ID to disable.
    .EXAMPLE
        Disable-CopilotPlugin -Name arch@awesome-copilot
        Disables the specified marketplace plugin.
    .EXAMPLE
        Get-CopilotPlugin old-plugin | Disable-CopilotPlugin
        Disables matching plugins via pipeline.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'ByObject', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Disable-CopilotPlugin.html')]
    param(
        [Parameter(ParameterSetName = 'ByObject', ValueFromPipeline, Mandatory)]
        [PSObject]$InputObject,

        [Parameter(ParameterSetName = 'ByName', Position = 0, Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Name
    )
    process {
        $targetName = if ($PSCmdlet.ParameterSetName -eq 'ByName') {
            $Name
        } elseif ($InputObject.PSObject.Properties['FullName'] -and $InputObject.FullName) {
            [string]$InputObject.FullName
        } else {
            [string]$InputObject.Name
        }
        Assert-CopilotShimArgument -Value $targetName -ParameterName 'Name'

        if ($PSCmdlet.ParameterSetName -eq 'ByObject' -and
            $InputObject.PSObject.Properties['Managed'] -and
            -not [bool]$InputObject.Managed) {
            Write-Error (Get-CopilotUnmanagedPluginMessage -Name $targetName -Source ([string]$InputObject.Source))
            return
        }

        $exe = Resolve-CliExe -Name copilot
        if ($PSCmdlet.ShouldProcess($targetName, 'copilot plugin disable')) {
            $output = & $exe plugin disable $targetName 2>&1
            if ($LASTEXITCODE -ne 0) {
                $details = ($output | ForEach-Object { "$_" }) -join [Environment]::NewLine
                $message = "Failed to disable plugin '$targetName' (exit code $LASTEXITCODE)."
                if ($details) { $message += " $details" }
                Write-Error $message
            } else {
                Invoke-CopilotPredictorCacheInvalidation
            }
        }
    }
}
