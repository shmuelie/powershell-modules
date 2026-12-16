foreach ($script in Get-ChildItem $PSScriptRoot -Filter '*.ps1' -File | Sort-Object Name) {
    . $script.FullName
}

function Invoke-CopilotPredictorCacheInvalidation {
    $predictorType = 'CopilotPredictor.CopilotCommandPredictor' -as [type]
    if ($null -ne $predictorType -and $null -ne $predictorType.GetMethod('InvalidateCache', [Type]::EmptyTypes)) {
        $predictorType::InvalidateCache()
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
if (Test-Path $copilotPredictorPath) {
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
    'Get-CopilotMarketplace', 'Register-CopilotMarketplace',
    'Unregister-CopilotMarketplace', 'Get-CopilotMarketplacePlugin',
    'Get-CopilotMcpServer', 'Register-CopilotMcpServer', 'Unregister-CopilotMcpServer',
    'Get-CopilotPlugin', 'Update-CopilotPlugin', 'Install-CopilotPlugin',
    'Uninstall-CopilotPlugin', 'Merge-CopilotSession', 'Compress-CopilotSession',
    'Repair-CopilotSessionEvents', 'Get-CopilotSession', 'Select-CopilotSession',
    'Remove-CopilotSession', 'Rename-CopilotSession', 'Resume-CopilotSession',
    'Get-CopilotLaunchPlan', 'Start-Copilot'
)
