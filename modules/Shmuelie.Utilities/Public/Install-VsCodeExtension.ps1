function Install-VsCodeExtension {
    <#
    .SYNOPSIS
        Install a VS Code extension.
    .DESCRIPTION
        Wraps 'code --install-extension'. Idempotent — installs or updates.
        Accepts pipeline input from Get-VsCodeExtension or string IDs.
    .PARAMETER Id
        The extension ID (publisher.name) or path to a .vsix file.
    .PARAMETER InputObject
        A VsCodeExtension object from Get-VsCodeExtension.
    .PARAMETER PreRelease
        Install the pre-release version.
    .PARAMETER Profile
        Install into a specific VS Code profile.
    .EXAMPLE
        Install-VsCodeExtension -Id ms-python.python
        Installs the Python extension.
    .EXAMPLE
        Install-VsCodeExtension -Id ms-python.python -PreRelease
        Installs the pre-release version.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'ById', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/Install-VsCodeExtension.html')]
    param(
        [Parameter(ParameterSetName = 'ById', Position = 0, Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Id,

        [Parameter(ParameterSetName = 'ByObject', Mandatory, ValueFromPipeline)]
        [PSObject]$InputObject,

        [switch]$PreRelease,

        [string]$Profile
    )
    process {
        $extId = if ($PSCmdlet.ParameterSetName -eq 'ById') { $Id } else { $InputObject.FullId }
        Assert-VsCodeExtensionInstallArgument -Value $extId
        if ($Profile) { Assert-VsCodeShimArgument -Value $Profile -ParameterName 'Profile' }

        $codeExe = (Get-Command code -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        if ($PSCmdlet.ShouldProcess($extId, 'code --install-extension')) {
            $installArgs = @('--install-extension', $extId)
            if ($PreRelease) { $installArgs += '--pre-release' }
            if ($Profile) { $installArgs += '--profile', $Profile }
            & $codeExe @installArgs 2>&1 | ForEach-Object { Write-Verbose $_ }
            if ($LASTEXITCODE -eq 0) {
                Invoke-VsCodePredictorCacheInvalidation
            }
        }
    }
}
