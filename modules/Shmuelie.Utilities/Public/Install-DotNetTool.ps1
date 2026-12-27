function Install-DotNetTool {
    <#
    .SYNOPSIS
        Install a .NET global tool.
    .DESCRIPTION
        Wraps 'dotnet tool install -g'. Idempotent — skips if already installed.
        Compatibility wrapper for Shmuelie.DotNet\Install-DotNetTool, retained
        until Utilities 1.0. Install the dependency explicitly with
        'Install-PSResource Shmuelie.DotNet'; use Shmuelie.DotNet in new scripts.
        The dependency loads only when a .NET tool wrapper is called.
    .PARAMETER Name
        The package ID to install.
    .EXAMPLE
        Install-DotNetTool -Name dotnet-ef
        Installs dotnet-ef globally.
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/Install-DotNetTool.html')]
    param(
        [Parameter(Position = 0, Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Name
    )
    begin {
        $command = Resolve-DotNetToolCommand -Name 'Install-DotNetTool'
        foreach ($parameter in 'PipelineVariable', 'OutVariable', 'ErrorVariable', 'WarningVariable', 'InformationVariable') {
            $null = $PSBoundParameters.Remove($parameter)
        }
        $pipeline = { & $command @PSBoundParameters }.GetSteppablePipeline($MyInvocation.CommandOrigin)
        $pipeline.Begin($PSCmdlet)
    }
    process { $pipeline.Process($_) }
    end { $pipeline.End() }
    clean {
        if ($null -ne $pipeline) { $pipeline.Clean() }
    }
}
