function Update-UvPackage {
    <#
    .SYNOPSIS
    Update a uv package to the latest version.
    .DESCRIPTION
    Upgrades a package installed via uv pip in the system Python environment.
    Returns a typed result object with the package name and success status.
    .PARAMETER PackageName
    The name of the package to update. Accepts pipeline input from Get-UvPackages.
    .EXAMPLE
    Update-UvPackage -PackageName requests
    .EXAMPLE
    Get-UvPackages -Outdated | Update-UvPackage
    Updates all outdated uv packages.
    #>
    [OutputType('UvUpdateResult')]
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/Update-UvPackage.html')]
    param(
        [Parameter(ValueFromPipeline=$true,ValueFromPipelineByPropertyName=$true)]
        [ValidateNotNullOrEmpty()]
        [Alias('name')]
        [string]$PackageName
    )
    process {
        if ($PSCmdlet.ShouldProcess($PackageName, 'uv pip install --upgrade')) {
            Write-Verbose "Updating $PackageName"
            uv pip install --upgrade $PackageName --system 2>&1 | ForEach-Object { Write-Verbose $_ }
            [PSCustomObject]@{
                PSTypeName = 'UvUpdateResult'
                Name       = $PackageName
                Success    = $LASTEXITCODE -eq 0
            }
        }
    }
}
