if (-not $IsWindows) {
    throw [System.PlatformNotSupportedException]::new(
        'Shmuelie.WinRT requires Windows 10 (build 19041 or later) with PowerShell 7.4+.'
    )
}

$exportedCmdlets = @()
$binaryModule = Join-Path $PSScriptRoot 'bin' 'Shmuelie.WinRT.Cmdlets.dll'
if (Test-Path -LiteralPath $binaryModule -PathType Leaf) {
    Import-Module -Name $binaryModule -Force -ErrorAction Stop
    $exportedCmdlets = @('ConvertTo-WinRTTask', 'Get-WinRTType', 'Import-WinRTProjection', 'Wait-WinRTAsync')
}

$exportParams = @{}
if ($exportedCmdlets.Count -gt 0) {
    $exportParams.Cmdlet = $exportedCmdlets
}

Export-ModuleMember @exportParams
