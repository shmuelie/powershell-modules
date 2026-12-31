foreach ($folder in @('Private', 'Public')) {
    $folderPath = Join-Path $PSScriptRoot $folder
    if (Test-Path -LiteralPath $folderPath -PathType Container) {
        foreach ($script in Get-ChildItem -LiteralPath $folderPath -Filter '*.ps1' -File | Sort-Object Name) {
            . $script.FullName
        }
    }
}

$exportedCmdlets = @()
$binaryModule = Join-Path $PSScriptRoot 'bin' 'Shmuelie.Windows.Cmdlets.dll'
if (Test-Path $binaryModule) {
    Import-Module $binaryModule -Force -ErrorAction Stop
    $exportedCmdlets = @('Get-InstalledApplications', 'Get-ServiceProcess', 'Get-SubstDrive', 'New-SubstDrive', 'Remove-SubstDrive')
}

# The App Installer cmdlets depend on the WinRT PackageManager projection, which
# requires a Windows-targeted assembly that cannot load on Linux/macOS. Load that
# second DLL only on Windows; off Windows the two cmdlets are simply absent.
if ($IsWindows) {
    $appInstallerModule = Join-Path $PSScriptRoot 'bin' 'Shmuelie.Windows.AppInstaller.dll'
    if (Test-Path $appInstallerModule) {
        Import-Module $appInstallerModule -Force -ErrorAction Stop
        $exportedCmdlets += 'Get-AppInstallerApp', 'Update-AppInstallerApp'
    }
}

$script:predictorModules = [System.Collections.Generic.List[psmoduleinfo]]::new()
$predictorSpecs = @(
    @{ FileName = 'WindowsTerminalPredictor.dll'; Id = [guid]'7c57f8e0-a8c0-4b89-b9e3-1d3d4d1f319f' }
    @{ FileName = 'WindowsCliPredictor.dll'; Id = [guid]'9a4c6e12-5d83-4b29-8f1a-2e7b3c90d41e' }
)
$registeredPredictorIds = @((Get-PSSubsystem -Kind CommandPredictor).Implementations.Id)
foreach ($spec in $predictorSpecs) {
    $predictorPath = Join-Path $PSScriptRoot 'bin' $spec.FileName
    if (Test-Path -LiteralPath $predictorPath) {
        if ($registeredPredictorIds -notcontains $spec.Id) {
            $loaded = Import-Module $predictorPath -Force -PassThru -ErrorAction Stop
            if ($null -ne $loaded) {
                $script:predictorModules.Add($loaded)
                $registeredPredictorIds += $spec.Id
            }
        }
    }
}

$ExecutionContext.SessionState.Module.OnRemove = {
    foreach ($predictorModule in $script:predictorModules) {
        Remove-Module $predictorModule -Force -ErrorAction Ignore
    }
    $script:predictorModules.Clear()
}

$exportParams = @{
    Function = @(
        'Get-WindowsTerminalSettings', 'Get-WindowsTerminalProfile',
        'Get-WindowsPerformanceRecorderProfile',
        'Register-WindowsPerformanceRecorderProfile',
        'Unregister-WindowsPerformanceRecorderProfile',
        'Start-WindowsPerformanceRecorder', 'Stop-WindowsPerformanceRecorder'
    )
}
if ($exportedCmdlets.Count -gt 0) {
    $exportParams.Cmdlet = $exportedCmdlets
}

Export-ModuleMember @exportParams
