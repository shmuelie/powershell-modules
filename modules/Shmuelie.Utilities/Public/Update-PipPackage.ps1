function Update-PipPackage {
    <#
    .SYNOPSIS
    Update a pip package to the latest version.
    .DESCRIPTION
    Upgrades a package installed via pip using pip install --upgrade.
    Returns a typed result object with the package name and success status.
    .PARAMETER PackageName
    The name of the package to update. Accepts pipeline input from Get-PipPackages.
    .EXAMPLE
    Update-PipPackage -PackageName requests
    .EXAMPLE
    Get-PipPackages -PackageState Outdated | Update-PipPackage
    Updates all outdated pip packages.
    #>
    [OutputType('PipUpdateResult')]
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/Update-PipPackage.html')]
    param (
        [Parameter(ValueFromPipeline=$true,ValueFromPipelineByPropertyName=$true)]
        [ValidateNotNullOrEmpty()]
        [Alias('name')]
        [string]$PackageName
    )
    process {
        if ($PSCmdlet.ShouldProcess($PackageName, 'pip install --upgrade')) {
            Write-Verbose "Updating $PackageName"
            pip install --upgrade $PackageName 2>&1 | ForEach-Object { Write-Verbose $_ }
            [PSCustomObject]@{
                PSTypeName = 'PipUpdateResult'
                Name       = $PackageName
                Success    = $LASTEXITCODE -eq 0
            }
        }
    }
}
