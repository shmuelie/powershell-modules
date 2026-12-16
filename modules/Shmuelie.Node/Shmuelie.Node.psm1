function Reset-NodePredictorCache {
    $predictorType = 'NodePredictor.NodeCommandPredictor' -as [type]
    if ($null -ne $predictorType -and $null -ne $predictorType.GetMethod('InvalidateCache', [Type]::EmptyTypes)) {
        $predictorType::InvalidateCache()
    }
}

$script:predictorModule = $null
$script:nodePredictorId = [Guid]'5e5e6f9c-d7f8-4de5-8fcb-09022ca95f69'
$predictorPath = Join-Path $PSScriptRoot 'bin' 'NodePredictor.dll'
if (Test-Path -LiteralPath $predictorPath) {
    $predictorRegistered = @((Get-PSSubsystem -Kind CommandPredictor).Implementations | Where-Object {
        $_.Id -eq $script:nodePredictorId
    }).Count -gt 0
    if (-not $predictorRegistered) {
        $script:predictorModule = Import-Module $predictorPath -Force -PassThru -ErrorAction Stop
    }
}

foreach ($script in Get-ChildItem $PSScriptRoot -Filter '*.ps1' -File | Sort-Object Name) {
    . $script.FullName
}

$ExecutionContext.SessionState.Module.OnRemove = {
    if ($script:predictorModule) {
        Remove-Module -ModuleInfo $script:predictorModule -Force -ErrorAction Ignore
    }
}

Export-ModuleMember -Function @(
    'Get-NpmPackage', 'Update-NpmPackage', 'Get-NodeVersion', 'Install-NodeVersion',
    'Uninstall-NodeVersion', 'Set-NodeVersion', 'Set-NodeAlias', 'Remove-NodeAlias',
    'Enable-Nvm', 'Disable-Nvm', 'Set-NvmProxy', 'Set-NvmNodeMirror',
    'Set-NvmNpmMirror', 'Get-NvmRoot', 'Get-NvmVersion', 'Test-NvmInstalled',
    'Update-AdoNpmToken'
)
