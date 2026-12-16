function Reset-DevTunnelPredictionCache {
    $predictorType = 'DevTunnelPredictor.DevTunnelCommandPredictor' -as [type]
    if ($null -ne $predictorType -and $null -ne $predictorType.GetMethod('InvalidateCache', [Type]::EmptyTypes)) {
        $predictorType::InvalidateCache()
    }
}
