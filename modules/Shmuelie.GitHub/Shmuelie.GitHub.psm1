foreach ($folder in @('Private', 'Public')) {
    $folderPath = Join-Path $PSScriptRoot $folder
    if (Test-Path -LiteralPath $folderPath -PathType Container) {
        foreach ($script in Get-ChildItem -LiteralPath $folderPath -Filter '*.ps1' -File | Sort-Object Name) {
            . $script.FullName
        }
    }
}

$accountCommands = @(
    'Switch-GitHubAccount',
    'Get-GitHubRepository',
    'Get-GitHubFork',
    'Sync-GitHubFork',
    'Get-GitHubIssue',
    'New-GitHubIssue',
    'Set-GitHubIssue',
    'Close-GitHubIssue',
    'Get-GitHubLabel',
    'Set-GitHubLabel',
    'Get-GitHubMilestone',
    'Get-GitHubPullRequest',
    'New-GitHubPullRequest',
    'Set-GitHubPullRequest',
    'Get-GitHubPullRequestCheck',
    'Merge-GitHubPullRequest',
    'Close-GitHubPullRequest',
    'Get-GitHubRelease',
    'New-GitHubRelease',
    'Remove-GitHubRelease',
    'Get-GitHubWorkflow',
    'Get-GitHubWorkflowRun',
    'Start-GitHubWorkflow',
    'Restart-GitHubWorkflowRun'
)
Register-ArgumentCompleter -CommandName $accountCommands -ParameterName 'Account' -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    Get-GitHubAccountCompletion -WordToComplete $wordToComplete -BoundParameters $fakeBoundParameters
}

$hostnameCommands = @('Get-GitHubAccount') + $accountCommands
Register-ArgumentCompleter -CommandName $hostnameCommands -ParameterName 'Hostname' -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    Get-GitHubHostnameCompletion -WordToComplete $wordToComplete
}

Register-ArgumentCompleter -CommandName @('Get-GitHubIssue', 'New-GitHubIssue', 'Get-GitHubPullRequest', 'New-GitHubPullRequest') -ParameterName 'Label' -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    Get-GitHubLabelCompletion -WordToComplete $wordToComplete -BoundParameters $fakeBoundParameters
}

foreach ($labelParam in 'AddLabel', 'RemoveLabel') {
    Register-ArgumentCompleter -CommandName @('Set-GitHubIssue', 'Set-GitHubPullRequest') -ParameterName $labelParam -ScriptBlock {
        param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
        Get-GitHubLabelCompletion -WordToComplete $wordToComplete -BoundParameters $fakeBoundParameters
    }
}

Register-ArgumentCompleter -CommandName @('Set-GitHubLabel') -ParameterName 'Name' -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    Get-GitHubLabelCompletion -WordToComplete $wordToComplete -BoundParameters $fakeBoundParameters
}

Register-ArgumentCompleter -CommandName @('Get-GitHubWorkflowRun', 'Start-GitHubWorkflow') -ParameterName 'Workflow' -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    Get-GitHubWorkflowCompletion -WordToComplete $wordToComplete -BoundParameters $fakeBoundParameters
}

Register-ArgumentCompleter -CommandName @('Sync-GitHubFork', 'Get-GitHubWorkflowRun') -ParameterName 'Branch' -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    Get-GitHubBranchCompletion -WordToComplete $wordToComplete -BoundParameters $fakeBoundParameters
}

Register-ArgumentCompleter -CommandName @('Get-GitHubPullRequest', 'New-GitHubPullRequest', 'Set-GitHubPullRequest') -ParameterName 'Base' -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    Get-GitHubBranchCompletion -WordToComplete $wordToComplete -BoundParameters $fakeBoundParameters
}

Register-ArgumentCompleter -CommandName @('Get-GitHubPullRequest', 'New-GitHubPullRequest') -ParameterName 'Head' -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    Get-GitHubBranchCompletion -WordToComplete $wordToComplete -BoundParameters $fakeBoundParameters
}

Register-ArgumentCompleter -CommandName @('Start-GitHubWorkflow') -ParameterName 'Ref' -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    Get-GitHubBranchCompletion -WordToComplete $wordToComplete -BoundParameters $fakeBoundParameters
}

Register-ArgumentCompleter -Native -CommandName @('gh', 'gh.exe') -ScriptBlock {
    param($wordToComplete, $commandAst, $cursorPosition)
    Get-GitHubNativeCompletion -WordToComplete $wordToComplete -CommandAst $commandAst -CursorPosition $cursorPosition
}

$script:gitHubPredictorModule = $null
$script:gitHubPredictorId = [guid]'4b8c7d2e-91a3-4f6c-b5e0-2d9f8a1c6e43'
$predictorPath = Join-Path $PSScriptRoot 'bin' 'GitHubPredictor.dll'
if (Test-Path -LiteralPath $predictorPath) {
    $registeredIds = @((Get-PSSubsystem -Kind CommandPredictor).Implementations.Id)
    if ($registeredIds -notcontains $script:gitHubPredictorId) {
        $script:gitHubPredictorModule = Import-Module -Name $predictorPath -Force -PassThru -ErrorAction Stop
    }
}

$ExecutionContext.SessionState.Module.OnRemove = {
    if ($script:gitHubPredictorModule) {
        Remove-Module -ModuleInfo $script:gitHubPredictorModule -Force -ErrorAction Ignore
        $script:gitHubPredictorModule = $null
    }
}

Export-ModuleMember -Function @(
    'Get-GitHubAccount',
    'Switch-GitHubAccount',
    'Get-GitHubRepository',
    'Get-GitHubFork',
    'Sync-GitHubFork',
    'Get-GitHubIssue',
    'New-GitHubIssue',
    'Set-GitHubIssue',
    'Close-GitHubIssue',
    'Get-GitHubLabel',
    'Set-GitHubLabel',
    'Get-GitHubMilestone',
    'Get-GitHubPullRequest',
    'New-GitHubPullRequest',
    'Set-GitHubPullRequest',
    'Get-GitHubPullRequestCheck',
    'Merge-GitHubPullRequest',
    'Close-GitHubPullRequest',
    'Get-GitHubRelease',
    'New-GitHubRelease',
    'Remove-GitHubRelease',
    'Get-GitHubWorkflow',
    'Get-GitHubWorkflowRun',
    'Start-GitHubWorkflow',
    'Restart-GitHubWorkflowRun'
)
