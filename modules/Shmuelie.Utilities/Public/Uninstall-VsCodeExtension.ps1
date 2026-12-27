function Uninstall-VsCodeExtension {
    <#
    .SYNOPSIS
        Uninstall a VS Code extension.
    .DESCRIPTION
        Wraps 'code --uninstall-extension'. Accepts pipeline from Get-VsCodeExtension.
    .PARAMETER Id
        The extension ID (publisher.name).
    .PARAMETER InputObject
        A VsCodeExtension object from Get-VsCodeExtension.
    .EXAMPLE
        Uninstall-VsCodeExtension -Id ms-python.python
    .EXAMPLE
        Get-VsCodeExtension old-ext* | Uninstall-VsCodeExtension
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'ByObject', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/Uninstall-VsCodeExtension.html')]
    param(
        [Parameter(ParameterSetName = 'ById', Position = 0, Mandatory)]
        [Alias('Name')]
        [string]$Id,

        [Parameter(ParameterSetName = 'ByObject', Mandatory, ValueFromPipeline)]
        [PSObject]$InputObject
    )
    process {
        $extId = if ($PSCmdlet.ParameterSetName -eq 'ById') { $Id } else { $InputObject.FullId }
        Assert-VsCodeIdentifierArgument -Value $extId -ParameterName 'Id'

        $codeExe = (Get-Command code -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        if ($PSCmdlet.ShouldProcess($extId, 'code --uninstall-extension')) {
            & $codeExe '--uninstall-extension' $extId 2>&1 | ForEach-Object { Write-Verbose $_ }
            if ($LASTEXITCODE -eq 0) {
                Invoke-VsCodePredictorCacheInvalidation
            }
        }
    }
}
