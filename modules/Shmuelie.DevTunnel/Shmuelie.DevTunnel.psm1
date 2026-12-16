foreach ($script in Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.ps1' -File) {
    . $script.FullName
}

function Reset-DevTunnelPredictionCache {
    $predictorType = 'DevTunnelPredictor.DevTunnelCommandPredictor' -as [type]
    if ($null -ne $predictorType -and $null -ne $predictorType.GetMethod('InvalidateCache', [Type]::EmptyTypes)) {
        $predictorType::InvalidateCache()
    }
}

$script:predictorModule = $null
$predictorPath = Join-Path $PSScriptRoot 'bin' 'DevTunnelPredictor.dll'
if (Test-Path -LiteralPath $predictorPath) {
    $predictorRegistered = (Get-PSSubsystem -Kind CommandPredictor).Implementations.Name -contains 'DevTunnel'
    if (-not $predictorRegistered) {
        $script:predictorModule = Import-Module $predictorPath -Force -PassThru -ErrorAction Stop
    }
}

$ExecutionContext.SessionState.Module.OnRemove = {
    if ($script:predictorModule) {
        Remove-Module -ModuleInfo $script:predictorModule -Force -ErrorAction Ignore
        $script:predictorModule = $null
    }
}

Export-ModuleMember -Function @(
    'Get-DevTunnelVersion', 'Connect-DevTunnelAccount', 'Disconnect-DevTunnelAccount',
    'Get-DevTunnelAccount', 'Get-DevTunnel', 'New-DevTunnel', 'Set-DevTunnel',
    'Remove-DevTunnel', 'Start-DevTunnel', 'Connect-DevTunnel',
    'Get-DevTunnelPort', 'New-DevTunnelPort', 'Set-DevTunnelPort', 'Remove-DevTunnelPort',
    'Get-DevTunnelAccess', 'Add-DevTunnelAccess', 'Remove-DevTunnelAccess',
    'Reset-DevTunnelAccess', 'New-DevTunnelToken', 'Set-DevTunnelDefault',
    'Clear-DevTunnelDefault', 'Get-DevTunnelCluster', 'Get-DevTunnelLimit',
    'Start-DevTunnelEcho', 'Test-DevTunnel'
)
