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
