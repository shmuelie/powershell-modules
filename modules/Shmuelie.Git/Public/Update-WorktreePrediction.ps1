function Update-WorktreePrediction {
    <#
    .SYNOPSIS
        Refresh the bundled PSReadLine worktree and repository predictor for the current directory.
    .PARAMETER Force
        Invalidate the cached branch and repository predictions so they are refreshed immediately.
    .EXAMPLE
        Update-WorktreePrediction
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Git/Update-WorktreePrediction.html')]
    param(
        [switch]$Force
    )

    $predictorType = 'WorktreePredictor.WorktreeCommandPredictor' -as [type]
    if ($null -ne $predictorType) {
        if ($Force) {
            Reset-WorktreePredictionCache
        }
        $location = Get-Location
        if ($location.Provider.Name -eq 'FileSystem') {
            $predictorType::UpdateWorkingDirectory($location.ProviderPath)
        }
    }
}
