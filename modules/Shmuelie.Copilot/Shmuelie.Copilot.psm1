foreach ($folder in @('Private', 'Public')) {
    $folderPath = Join-Path $PSScriptRoot $folder
    if (Test-Path -LiteralPath $folderPath -PathType Container) {
        foreach ($script in Get-ChildItem -LiteralPath $folderPath -Filter '*.ps1' -File | Sort-Object Name) {
            . $script.FullName
        }
    }
}

Register-ArgumentCompleter -CommandName Get-CopilotSession, Select-CopilotSession, Remove-CopilotSession, Rename-CopilotSession, Resume-CopilotSession, Merge-CopilotSession, Compress-CopilotSession, Repair-CopilotSessionEvents -ParameterName Id -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete)
    $sessionStateDir = Join-Path (Get-CopilotHome) '.copilot' 'session-state'
    if (-not (Test-Path -LiteralPath $sessionStateDir -PathType Container)) { return }
    foreach ($dirPath in [System.IO.Directory]::EnumerateDirectories($sessionStateDir)) {
        $name = [System.IO.Path]::GetFileName($dirPath)
        if ($name -like "$wordToComplete*") {
            [System.Management.Automation.CompletionResult]::new($name, $name, 'ParameterValue', $name)
        }
    }
}

$script:copilotPredictorModule = $null
$copilotPredictorPath = Join-Path $PSScriptRoot 'bin' 'CopilotPredictor.dll'
if (Test-Path -LiteralPath $copilotPredictorPath) {
    $predictorRegistered = (Get-PSSubsystem -Kind CommandPredictor).Implementations.Name -contains 'Copilot'
    if (-not $predictorRegistered) {
        $script:copilotPredictorModule = Import-Module $copilotPredictorPath -Force -PassThru -ErrorAction Stop
    }
}

$ExecutionContext.SessionState.Module.OnRemove = {
    if ($script:copilotPredictorModule) {
        Remove-Module $script:copilotPredictorModule -Force -ErrorAction Ignore
    }
}

Export-ModuleMember -Function @(
    'Get-CopilotConfig', 'Set-CopilotConfig', 'Remove-CopilotConfig',
    'Get-CopilotSkill', 'Add-CopilotSkill', 'Remove-CopilotSkill',
    'Enable-CopilotSkill', 'Disable-CopilotSkill',
    'Get-CopilotInstruction', 'Get-CopilotLspServer',
    'Get-CopilotMarketplace', 'Register-CopilotMarketplace',
    'Unregister-CopilotMarketplace', 'Update-CopilotMarketplace',
    'Get-CopilotMarketplacePlugin',
    'Get-CopilotMcpServer', 'Register-CopilotMcpServer', 'Unregister-CopilotMcpServer',
    'Enable-CopilotMcpServer', 'Disable-CopilotMcpServer',
    'Get-CopilotPlugin', 'Enable-CopilotPlugin', 'Disable-CopilotPlugin',
    'Update-CopilotPlugin', 'Install-CopilotPlugin',
    'Uninstall-CopilotPlugin', 'Merge-CopilotSession', 'Compress-CopilotSession',
    'Repair-CopilotSessionEvents', 'Get-CopilotSession', 'Import-CopilotSession', 'Select-CopilotSession',
    'Remove-CopilotSession', 'Rename-CopilotSession', 'Resume-CopilotSession',
    'Get-CopilotLaunchPlan', 'Start-Copilot'
)
