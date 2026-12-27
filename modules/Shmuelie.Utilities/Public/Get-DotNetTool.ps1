function Get-DotNetTool {
    <#
    .SYNOPSIS
        List installed .NET tools.
    .DESCRIPTION
        Parses the output of 'dotnet tool list' into typed DotNetTool objects.
        By default lists globally installed tools. Use -Local for local manifest tools.
        Compatibility wrapper for Shmuelie.DotNet\Get-DotNetTool, retained until
        Utilities 1.0. Install the dependency explicitly with
        'Install-PSResource Shmuelie.DotNet'; use Shmuelie.DotNet in new scripts.
        The dependency loads only when a .NET tool wrapper is called.
    .PARAMETER Name
        Filter by package ID. Supports wildcards.
    .PARAMETER Local
        List tools from the local tool manifest instead of global.
    .EXAMPLE
        Get-DotNetTool
        Lists all globally installed .NET tools.
    .EXAMPLE
        Get-DotNetTool -Name dotnet-ef*
        Lists global tools matching the filter.
    .EXAMPLE
        Get-DotNetTool -Local
        Lists tools from the local tool manifest.
    #>
    [OutputType('DotNetTool')]
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/Get-DotNetTool.html')]
    param(
        [Parameter(Position = 0)]
        [string]$Name = '*',

        [switch]$Local
    )
    begin {
        $command = Resolve-DotNetToolCommand -Name 'Get-DotNetTool'
        # Capture variables belong to the outer command in the caller's scope.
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
