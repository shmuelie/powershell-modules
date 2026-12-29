foreach ($folder in @('Private', 'Public')) {
    $folderPath = Join-Path $PSScriptRoot $folder
    if (Test-Path -LiteralPath $folderPath -PathType Container) {
        foreach ($script in Get-ChildItem -LiteralPath $folderPath -Filter '*.ps1' -File | Sort-Object Name) {
            . $script.FullName
        }
    }
}

$script:predictorModules = [System.Collections.Generic.List[psmoduleinfo]]::new()
$predictorSpecs = @(
    @{ FileName = 'VsCodePredictor.dll'; Id = [guid]'c6f47c82-5d7e-4d03-9d8f-92854f9f09f1' }
    @{ FileName = 'UtilitiesCliPredictor.dll'; Id = [guid]'3f7a2c91-8b4e-4d61-a21f-6e9c4b0d1f58' }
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

Export-ModuleMember -Function @(
    'Get-DotNetTool',
    'Update-DotNetTool',
    'Install-DotNetTool',
    'Uninstall-DotNetTool',
    'Get-PipPackages',
    'Update-PipPackage',
    'Test-IsElevated',
    'Test-SshSession',
    'New-GlobalConstant',
    'New-PathVariable',
    'Get-SessionTitle',
    'Reset-TerminalModes',
    'Import-ModuleSafe',
    'Invoke-InLocation',
    'Repair-GlobalJson',
    'Format-Duration',
    'Compare-PackageVersion',
    'Get-UvPackages',
    'Update-UvPackage',
    'Update-InstalledPSResource',
    'Start-VsCode',
    'Start-VsCodeChat',
    'Get-VsCodeExtension',
    'Install-VsCodeExtension',
    'Uninstall-VsCodeExtension',
    'Update-VsCodeExtension'
)
