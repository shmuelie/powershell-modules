function Get-DotNetTool {
    <#
    .SYNOPSIS
        List installed .NET tools.
    .DESCRIPTION
        Parses the output of 'dotnet tool list' into typed DotNetTool objects.
        By default lists globally installed tools. Use -Local for local manifest tools.
        Native failures report PowerShell errors with the exit code and diagnostics,
        regardless of PSNativeCommandUseErrorActionPreference. Failed or incomplete
        discovery emits no tool objects; use -ErrorAction Stop to stop on failure.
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
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DotNet/Get-DotNetTool.html')]
    param(
        [Parameter(Position = 0)]
        [string]$Name = '*',

        [switch]$Local
    )
    $scope = if ($Local) { '--local' } else { '-g' }
    Invoke-InLocation -Location ~ -ScriptBlock {
        $completion = Invoke-DotNetToolCommand -Arguments @('tool', 'list', $scope)
        if ($null -eq $completion) { return }
        $standardOutput = $completion.Output | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }
        $standardOutput | Select-Object -Skip 2 | ForEach-Object {
            $parts = $_ -split '\s{2,}'
            if ($parts.Count -ge 3) {
                $tool = [PSCustomObject]@{
                    PSTypeName = 'DotNetTool'
                    PackageId  = $parts[0].Trim()
                    Version    = $parts[1].Trim()
                    Commands   = $parts[2].Trim()
                    Global     = -not $Local
                }
                if ($tool.PackageId -like $Name) { $tool }
            }
        }
    }
}
