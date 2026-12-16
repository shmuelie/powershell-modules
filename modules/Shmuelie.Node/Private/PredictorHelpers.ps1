function Reset-NodePredictorCache {
    $predictorType = 'NodePredictor.NodeCommandPredictor' -as [type]
    if ($null -ne $predictorType -and $null -ne $predictorType.GetMethod('InvalidateCache', [Type]::EmptyTypes)) {
        $predictorType::InvalidateCache()
    }
}
