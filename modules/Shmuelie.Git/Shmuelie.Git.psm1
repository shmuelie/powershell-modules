foreach ($folder in @('Private', 'Public')) {
    $folderPath = Join-Path $PSScriptRoot $folder
    if (Test-Path -LiteralPath $folderPath -PathType Container) {
        foreach ($script in Get-ChildItem -LiteralPath $folderPath -Filter '*.ps1' -File | Sort-Object Name) {
            . $script.FullName
        }
    }
}

foreach ($parameter in 'Name', 'Org') {
    Register-ArgumentCompleter -CommandName Set-Repository -ParameterName $parameter -ScriptBlock {
        param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
        Get-LocalRepositoryCompletion -ParameterName $parameterName -WordToComplete $wordToComplete -CommandAst $commandAst -BoundParameters $fakeBoundParameters
    }
}

Register-ArgumentCompleter -CommandName Set-Worktree, Remove-Worktree, Move-Worktree -ParameterName BranchName -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    Get-WorktreeBranchCompletion -WordToComplete $wordToComplete -CommandAst $commandAst -BoundParameters $fakeBoundParameters
}

Register-ArgumentCompleter -CommandName Add-Worktree -ParameterName BranchName -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    Get-WorktreeBranchCompletion -WordToComplete $wordToComplete -CommandAst $commandAst -BoundParameters $fakeBoundParameters -AvailableBranch
}

$script:predictorModule = $null
$script:locationChangedHandler = $null
$predictorPath = Join-Path $PSScriptRoot 'bin' 'WorktreePredictor.dll'
if (Test-Path -LiteralPath $predictorPath) {
    $predictorRegistered = (Get-PSSubsystem -Kind CommandPredictor).Implementations.Name -contains 'Worktree'
    if (-not $predictorRegistered) {
        $script:predictorModule = Import-Module $predictorPath -Force -PassThru -ErrorAction Stop
    }
}

if ($null -ne ('WorktreePredictor.WorktreeCommandPredictor' -as [type])) {
    Update-WorktreePrediction
    $script:locationChangedHandler = [EventHandler[System.Management.Automation.LocationChangedEventArgs]] {
        param($sender, $eventArgs)
        if ($null -ne $eventArgs.NewPath -and $eventArgs.NewPath.Provider.Name -eq 'FileSystem') {
            $predictorType = 'WorktreePredictor.WorktreeCommandPredictor' -as [type]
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
    'Sync-GitRemote',
    'Get-GitStatusSummary',
    'Get-GitTag',
    'Save-GitStash',
    'Remove-Branch',
    'Set-Branch',
    'Restore-GitStash',
    'Restore-Items',
    'Format-GitStatusSegment',
    'Get-Worktrees',
    'Get-Branch',
    'Set-Config',
    'Get-CurrentWorktree',
    'Get-RepositoryName',
    'Get-RootWorktree',
    'Get-WorktreePath',
    'Add-Worktree',
    'New-Worktree',
    'Remove-Worktree',
    'Move-Worktree',
    'Set-Worktree',
    'Remove-StaleWorktree',
    'Repair-Worktree',
    'Lock-Worktree',
    'Unlock-Worktree',
    'Update-Worktrees',
    'Update-AllWorktrees',
    'Find-StaleBranch',
    'New-Repository',
    'Set-Repository',
    'Repair-RepositoryLayout',
    'Update-WorktreePrediction'
)
