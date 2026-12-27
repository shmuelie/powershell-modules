function Update-DotNetTool {
    <#
    .SYNOPSIS
        Update one or more .NET tools to the latest version.
    .DESCRIPTION
        Wraps 'dotnet tool update' for global or local tools. Accepts pipeline
        input from Get-DotNetTool. Returns typed result objects.
        A native failure reports a PowerShell error with its exit code and
        diagnostics, not an unchanged result, regardless of
        PSNativeCommandUseErrorActionPreference. Use -ErrorAction Stop to stop
        subsequent pipeline records after a failure.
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
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'ByObject', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DotNet/Update-DotNetTool.html')]
    param(
        [Parameter(ParameterSetName = 'ByObject', ValueFromPipeline, Mandatory)]
        [PSObject]$InputObject,

        [Parameter(ParameterSetName = 'ByName', Position = 0, Mandatory)]
        [string]$Name,

        [Parameter(ParameterSetName = 'ByName')]
        [switch]$Local
    )
    process {
        $toolName = if ($PSCmdlet.ParameterSetName -eq 'ByName') { $Name } else { $InputObject.PackageId }
        $isGlobal = if ($PSCmdlet.ParameterSetName -eq 'ByName') { -not $Local } else { $InputObject.Global }
        $scope = if ($isGlobal) { '-g' } else { '--local' }

        if ($PSCmdlet.ShouldProcess($toolName, 'dotnet tool update')) {
            Write-Verbose "Updating $toolName"
            $previousVersion = if ($PSCmdlet.ParameterSetName -eq 'ByObject') { $InputObject.Version } else { $null }
            $completion = Invoke-DotNetToolCommand -Arguments @('tool', 'update', $toolName, $scope)
            if ($null -eq $completion) { return }
            Reset-DotNetToolPredictionCache
            $output = $completion.Output
            $output | ForEach-Object { Write-Verbose $_ }
            $outputText = $output -join "`n"

            # Parse the new version from output
            $newVersion = if ($outputText -match "version '([^']+)'\.\s*$") { $Matches[1] }
                          elseif ($outputText -match "version '([^']+)' to version '([^']+)'") { $Matches[2] }
                          else { $null }
            $updated = $outputText -match 'was successfully updated from version'

            [PSCustomObject]@{
                PSTypeName = 'DotNetToolUpdateResult'
                PackageId  = $toolName
                Version    = $newVersion
                Updated    = $updated
            }
        }
    }
}
