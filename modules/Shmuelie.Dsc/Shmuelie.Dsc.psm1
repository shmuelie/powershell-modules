foreach ($folder in @('Private', 'DscResources', 'Public')) {
    $folderPath = Join-Path $PSScriptRoot $folder
    if (Test-Path -LiteralPath $folderPath -PathType Container) {
        foreach ($script in Get-ChildItem -LiteralPath $folderPath -Filter '*.ps1' -File | Sort-Object Name) {
            . $script.FullName
        }
    }
}

$script:dscResourcePredictorModule = $null
$dscResourcePredictorPath = Join-Path $PSScriptRoot 'bin' 'DscResourcePredictor.dll'
if (Test-Path -LiteralPath $dscResourcePredictorPath) {
    $predictorRegistered = (Get-PSSubsystem -Kind CommandPredictor).Implementations.Name -contains 'DscResource'
    if (-not $predictorRegistered) {
        $script:dscResourcePredictorModule = Import-Module -Name $dscResourcePredictorPath -Force -PassThru -ErrorAction Stop
    }
}

$ExecutionContext.SessionState.Module.OnRemove = {
    if ($script:dscResourcePredictorModule) {
        Remove-Module -ModuleInfo $script:dscResourcePredictorModule -Force -ErrorAction Ignore
        $script:dscResourcePredictorModule = $null
    }
}

Export-ModuleMember -Function @(
    'Get-DscConfig',
    'Test-DscConfig',
    'Set-DscConfig',
    'Export-DscConfig',
    'Resolve-DscConfig',
    'Find-DscResource',
    'Get-DscResourceState',
    'Test-DscResourceState',
    'Set-DscResourceState'
)
