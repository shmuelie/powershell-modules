$exportedCmdlets = @()
$binaryModule = Join-Path $PSScriptRoot 'bin' 'Shmuelie.Tui.Spectre.Cmdlets.dll'
if (Test-Path -LiteralPath $binaryModule -PathType Leaf) {
    Import-Module -Name $binaryModule -Force -ErrorAction Stop
    $exportedCmdlets = @(
        'ConvertTo-SpectreEscapedMarkup',
        'Get-SpectreCapabilities',
        'Invoke-SpectreLive',
        'Invoke-SpectreProgress',
        'Invoke-SpectreStatus',
        'New-SpectreBarChart',
        'New-SpectreBreakdownChart',
        'New-SpectreCalendar',
        'New-SpectreColumns',
        'New-SpectreFigletText',
        'New-SpectreGrid',
        'New-SpectrePanel',
        'New-SpectreRows',
        'New-SpectreRule',
        'New-SpectreTable',
        'New-SpectreTextPath',
        'New-SpectreTree',
        'Read-SpectreConfirm',
        'Read-SpectreMultiSelection',
        'Read-SpectreSelection',
        'Read-SpectreText',
        'Write-SpectreException',
        'Write-SpectreHost',
        'Write-SpectreMarkup'
    )
}

$exportParams = @{}
if ($exportedCmdlets.Count -gt 0) {
    $exportParams.Cmdlet = $exportedCmdlets
}

Export-ModuleMember @exportParams
