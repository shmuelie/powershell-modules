$exportedCmdlets = @()
$binaryModule = Join-Path $PSScriptRoot 'bin' 'Shmuelie.Tui.Cmdlets.dll'
if (Test-Path -LiteralPath $binaryModule -PathType Leaf) {
    Import-Module -Name $binaryModule -Force -ErrorAction Stop
    $exportedCmdlets = @('Select-TuiItem')
}

$exportParams = @{}
if ($exportedCmdlets.Count -gt 0) {
    $exportParams.Cmdlet = $exportedCmdlets
}

Export-ModuleMember @exportParams
