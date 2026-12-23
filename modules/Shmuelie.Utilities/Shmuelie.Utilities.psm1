foreach ($folder in @('Private', 'Public')) {
    $folderPath = Join-Path $PSScriptRoot $folder
    if (Test-Path -LiteralPath $folderPath -PathType Container) {
        foreach ($script in Get-ChildItem -LiteralPath $folderPath -Filter '*.ps1' -File | Sort-Object Name) {
            . $script.FullName
        }
    }
}

$script:predictorModule = $null
$predictorPath = Join-Path $PSScriptRoot 'bin' 'VsCodePredictor.dll'
if (Test-Path -LiteralPath $predictorPath) {
    $predictorId = [guid]'c6f47c82-5d7e-4d03-9d8f-92854f9f09f1'
    $predictorRegistered = (Get-PSSubsystem -Kind CommandPredictor).Implementations.Id -contains $predictorId
    if (-not $predictorRegistered) {
        $script:predictorModule = Import-Module $predictorPath -Force -PassThru -ErrorAction Stop
    }
}

$ExecutionContext.SessionState.Module.OnRemove = {
    if ($script:predictorModule) {
        Remove-Module $script:predictorModule -Force -ErrorAction Ignore
        $script:predictorModule = $null
    }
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
