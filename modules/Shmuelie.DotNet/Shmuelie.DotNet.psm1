foreach ($script in Get-ChildItem $PSScriptRoot -Filter '*.ps1' -File | Sort-Object Name) {
    . $script.FullName
}

function Reset-DotNetToolPredictionCache {
    $predictorType = 'DotNetToolPredictor.DotNetToolCommandPredictor' -as [type]
    if ($null -ne $predictorType -and $null -ne $predictorType.GetMethod('InvalidateCache', [Type]::EmptyTypes)) {
        $predictorType::InvalidateCache()
    }
}

function Update-DotNetToolPrediction {
    [CmdletBinding()]
    param(
        [switch]$Force
    )

    $predictorType = 'DotNetToolPredictor.DotNetToolCommandPredictor' -as [type]
    if ($null -ne $predictorType) {
        if ($Force) {
            Reset-DotNetToolPredictionCache
        }
        $location = Get-Location
        if ($location.Provider.Name -eq 'FileSystem') {
            $predictorType::UpdateWorkingDirectory($location.ProviderPath)
        }
    }
}

$script:predictorModule = $null
$script:locationChangedHandler = $null
$predictorPath = Join-Path $PSScriptRoot 'bin' 'DotNetToolPredictor.dll'
if (Test-Path -LiteralPath $predictorPath) {
    $predictorRegistered = (Get-PSSubsystem -Kind CommandPredictor).Implementations.Name -contains 'DotNetTool'
    if (-not $predictorRegistered) {
        $script:predictorModule = Import-Module $predictorPath -Force -PassThru -ErrorAction Stop
    }
}

if ($null -ne ('DotNetToolPredictor.DotNetToolCommandPredictor' -as [type])) {
    Update-DotNetToolPrediction
    $script:locationChangedHandler = [EventHandler[System.Management.Automation.LocationChangedEventArgs]] {
        param($sender, $eventArgs)
        if ($null -ne $eventArgs.NewPath -and $eventArgs.NewPath.Provider.Name -eq 'FileSystem') {
            $predictorType = 'DotNetToolPredictor.DotNetToolCommandPredictor' -as [type]
            if ($null -ne $predictorType) {
                $predictorType::UpdateWorkingDirectory($eventArgs.NewPath.ProviderPath)
            }
        }
    }
    $ExecutionContext.SessionState.InvokeCommand.LocationChangedAction = [Delegate]::Combine(
        $ExecutionContext.SessionState.InvokeCommand.LocationChangedAction,
        $script:locationChangedHandler
    )
}

$ExecutionContext.SessionState.Module.OnRemove = {
    if ($script:locationChangedHandler) {
        $ExecutionContext.SessionState.InvokeCommand.LocationChangedAction = [Delegate]::Remove(
            $ExecutionContext.SessionState.InvokeCommand.LocationChangedAction,
            $script:locationChangedHandler
        )
        $script:locationChangedHandler = $null
    }
    if ($script:predictorModule) {
        Remove-Module $script:predictorModule -Force -ErrorAction Ignore
    }
}

Export-ModuleMember -Function @(
    'Get-DotNetTool',
    'Install-DotNetSdk',
    'Install-DotNetTool',
    'Update-DotNetTool',
    'Uninstall-DotNetTool'
)
