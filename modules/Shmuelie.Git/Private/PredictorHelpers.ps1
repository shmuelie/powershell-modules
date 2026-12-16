function Reset-WorktreePredictionCache {
    $predictorType = 'WorktreePredictor.WorktreeCommandPredictor' -as [type]
    if ($null -ne $predictorType -and $null -ne $predictorType.GetMethod('InvalidateCache', [Type]::EmptyTypes)) {
        $predictorType::InvalidateCache()
    }
}
