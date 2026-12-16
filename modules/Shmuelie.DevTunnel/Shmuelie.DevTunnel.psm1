foreach ($folder in @('Private', 'Public')) {
    $folderPath = Join-Path $PSScriptRoot $folder
    if (Test-Path -LiteralPath $folderPath -PathType Container) {
        foreach ($script in Get-ChildItem -LiteralPath $folderPath -Filter '*.ps1' -File | Sort-Object Name) {
            . $script.FullName
        }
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
