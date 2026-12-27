function Uninstall-DotNetTool {
    <#
    .SYNOPSIS
        Uninstall a .NET global tool.
    .DESCRIPTION
        Wraps 'dotnet tool uninstall -g'. Accepts pipeline input from Get-DotNetTool.
    .PARAMETER InputObject
        A DotNetTool object from Get-DotNetTool.
    .PARAMETER Name
        The package ID to uninstall.
    .EXAMPLE
        Uninstall-DotNetTool -Name dotnet-ef
        Uninstalls dotnet-ef globally.
    .EXAMPLE
        Get-DotNetTool old-tool | Uninstall-DotNetTool
        Uninstalls via pipeline.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'ByObject', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DotNet/Uninstall-DotNetTool.html')]
    param(
        [Parameter(ParameterSetName = 'ByObject', ValueFromPipeline, Mandatory)]
        [PSObject]$InputObject,

        [Parameter(ParameterSetName = 'ByName', Position = 0, Mandatory)]
        [string]$Name
    )
    process {
        $toolName = if ($PSCmdlet.ParameterSetName -eq 'ByName') { $Name } else { $InputObject.PackageId }
        if ($PSCmdlet.ShouldProcess($toolName, 'dotnet tool uninstall -g')) {
            dotnet tool uninstall -g $toolName 2>&1 | ForEach-Object { Write-Verbose $_ }
            if ($LASTEXITCODE -ne 0) {
                Write-Error "Failed to uninstall tool: $toolName"
                return
            }
            Reset-DotNetToolPredictionCache
        }
    }
}
