function Invoke-CopilotPredictorCacheInvalidation {
    $predictorType = 'CopilotPredictor.CopilotCommandPredictor' -as [type]
    if ($null -ne $predictorType -and $null -ne $predictorType.GetMethod('InvalidateCache', [Type]::EmptyTypes)) {
        $predictorType::InvalidateCache()
    }
}
