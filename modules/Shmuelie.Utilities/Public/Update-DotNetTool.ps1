function Update-DotNetTool {
    <#
    .SYNOPSIS
        Update one or more .NET tools to the latest version.
    .DESCRIPTION
        Wraps 'dotnet tool update' for global or local tools. Accepts pipeline
        input from Get-DotNetTool. Returns typed result objects.
        Compatibility wrapper for Shmuelie.DotNet\Update-DotNetTool, retained
        until Utilities 1.0. Install the dependency explicitly with
        'Install-PSResource Shmuelie.DotNet'; use Shmuelie.DotNet in new scripts.
        The dependency loads only when a .NET tool wrapper is called.
    .PARAMETER InputObject
        A DotNetTool object from Get-DotNetTool.
    .PARAMETER Name
        The package ID to update.
    .PARAMETER Local
        Update a local tool instead of global.
    .EXAMPLE
        Get-DotNetTool | Update-DotNetTool
        Updates all globally installed .NET tools.
    .EXAMPLE
        Update-DotNetTool -Name dotnet-ef
        Updates a specific tool by name.
    #>
    [OutputType('DotNetToolUpdateResult')]
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'ByObject', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/Update-DotNetTool.html')]
    param(
        [Parameter(ParameterSetName = 'ByObject', ValueFromPipeline, Mandatory)]
        [PSObject]$InputObject,

        [Parameter(ParameterSetName = 'ByName', Position = 0, Mandatory)]
        [string]$Name,

        [Parameter(ParameterSetName = 'ByName')]
        [switch]$Local
    )
    begin {
        $command = Resolve-DotNetToolCommand -Name 'Update-DotNetTool'
        foreach ($parameter in 'PipelineVariable', 'OutVariable', 'ErrorVariable', 'WarningVariable', 'InformationVariable') {
            $null = $PSBoundParameters.Remove($parameter)
        }
        # One canonical pipeline retains per-record binding and confirmation state.
        $pipeline = { & $command @PSBoundParameters }.GetSteppablePipeline($MyInvocation.CommandOrigin)
        $pipeline.Begin($PSCmdlet)
    }
    process { $pipeline.Process($_) }
    end { $pipeline.End() }
    clean {
        if ($null -ne $pipeline) { $pipeline.Clean() }
    }
}
