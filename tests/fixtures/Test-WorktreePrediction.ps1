param(
    [Parameter(Mandatory)][string]$AssemblyPath
)

$ErrorActionPreference = 'Stop'
$env:PSModulePath = Join-Path $PSHOME 'Modules'
$env:PATH = ''
$env:SOURCE_REPOS = $null
if ('WorktreePredictor.WorktreeCommandPredictor' -as [type]) {
    throw 'Run this fixture in a fresh no-profile process without a predictor loaded.'
}

# Loading the assembly as a type library does not run its module initializer.
# No predictor registration, cache refresh, history access or command execution.
$null = [Reflection.Assembly]::LoadFrom($AssemblyPath)
$predictorType = [WorktreePredictor.WorktreeCommandPredictor]
$repoEntryType = $predictorType.GetNestedType('RepositoryEntry', [Reflection.BindingFlags]'NonPublic')
$flags = [Reflection.BindingFlags]'Instance,NonPublic'
$worktreeCache = $predictorType.GetField('_cachedWorktreeBranches', $flags)
$checkoutCache = $predictorType.GetField('_cachedCheckoutableBranches', $flags)
$repoCache = $predictorType.GetField('_cachedRepositories', $flags)
$repoRootCache = $predictorType.GetField('_cachedRepoRoot', $flags)
$repoTimeCache = $predictorType.GetField('_repoCacheTimeTicks', $flags)
$targetCwdField = $predictorType.GetField('_targetCwd', $flags)
$client = [System.Management.Automation.Subsystem.Prediction.PredictionClient]::new(
    'LiteralArgumentFixture', [System.Management.Automation.Subsystem.Prediction.PredictionClientKind]::Terminal)

function New-RepositoryEntryArray {
    param([AllowNull()][object[]]$Entries)
    if ($null -eq $Entries) { return $null }
    $typed = [Array]::CreateInstance($repoEntryType, $Entries.Count)
    for ($i = 0; $i -lt $Entries.Count; $i++) {
        $typed.SetValue([Activator]::CreateInstance($repoEntryType, @([string]$Entries[$i].Org, [string]$Entries[$i].Name)), $i)
    }
    return ,$typed
}

function Get-RepositoryFixtureSuggestion {
    param(
        [string]$InputText,
        [AllowNull()][object[]]$Repositories,
        [AllowNull()][string]$CachedRoot = $null,
        [AllowNull()][string]$TargetCwd = $null,
        [switch]$Cancelled
    )

    $predictor = [WorktreePredictor.WorktreeCommandPredictor]::new()
    $repoCache.SetValue($predictor, (New-RepositoryEntryArray $Repositories))
    $expectedTicks = [datetime]::MinValue.Ticks
    if ($PSBoundParameters.ContainsKey('CachedRoot') -and $CachedRoot) {
        $repoRootCache.SetValue($predictor, $CachedRoot)
        $expectedTicks = [datetime]::UtcNow.Ticks
        $repoTimeCache.SetValue($predictor, $expectedTicks)
    }
    if ($PSBoundParameters.ContainsKey('TargetCwd') -and $TargetCwd) {
        $targetCwdField.SetValue($predictor, $TargetCwd)
    }
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($InputText, [ref]$tokens, [ref]$errors)
    $context = [System.Management.Automation.Subsystem.Prediction.PredictionContext]::new($ast, $tokens)
    $package = $predictor.GetSuggestion($client, $context, [Threading.CancellationToken]::new([bool]$Cancelled))
    if ($predictorType.GetField('_refreshingRepos', $flags).GetValue($predictor) -ne 0 -or
        $predictorType.GetField('_repoCacheTimeTicks', $flags).GetValue($predictor) -ne $expectedTicks) {
        throw "Repository prediction unexpectedly refreshed the cache for: $InputText"
    }
    foreach ($entry in $package.SuggestionEntries) { $entry.SuggestionText }
}

function Get-FixtureSuggestion {
    param(
        [string]$InputText,
        [AllowNull()][string[]]$WorktreeBranches,
        [AllowNull()][string[]]$CheckoutableBranches,
        [switch]$Cancelled
    )

    $predictor = [WorktreePredictor.WorktreeCommandPredictor]::new()
    $worktreeCache.SetValue($predictor, $WorktreeBranches)
    $checkoutCache.SetValue($predictor, $CheckoutableBranches)
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($InputText, [ref]$tokens, [ref]$errors)
    $context = [System.Management.Automation.Subsystem.Prediction.PredictionContext]::new($ast, $tokens)
    $package = $predictor.GetSuggestion($client, $context, [Threading.CancellationToken]::new([bool]$Cancelled))
    if ($predictorType.GetField('_refreshing', $flags).GetValue($predictor) -ne 0 -or
        $null -ne $predictorType.GetField('_cachedCwd', $flags).GetValue($predictor) -or
        $predictorType.GetField('_cacheTimeTicks', $flags).GetValue($predictor) -ne [datetime]::MinValue.Ticks) {
        throw 'Prediction unexpectedly refreshed the cache.'
    }
    foreach ($entry in $package.SuggestionEntries) { $entry.SuggestionText }
}

function Assert-LiteralSuggestion {
    param(
        [string]$Suggestion,
        [string]$Prefix,
        [string]$Branch,
        [switch]$Bare
    )

    if (-not $Suggestion.StartsWith($Prefix, [StringComparison]::Ordinal)) {
        throw "Typed prefix changed: $Suggestion"
    }
    $tokens = $null
    $errors = $null
    $prefixAst = [System.Management.Automation.Language.Parser]::ParseInput($Prefix, [ref]$tokens, [ref]$errors)
    $prefixCount = $prefixAst.EndBlock.Statements[0].PipelineElements[0].CommandElements.Count
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Suggestion, [ref]$tokens, [ref]$errors)
    if ($errors.Count -ne 0 -or $ast.EndBlock.Statements.Count -ne 1 -or
        $ast.EndBlock.Statements[0] -isnot [System.Management.Automation.Language.PipelineAst] -or
        $ast.EndBlock.Statements[0].PipelineElements.Count -ne 1) {
        throw "Suggestion did not parse as one pipeline: $Suggestion ($errors)"
    }
    $command = $ast.EndBlock.Statements[0].PipelineElements[0]
    if ($command -isnot [System.Management.Automation.Language.CommandAst] -or
        $command.Redirections.Count -ne 0 -or $command.CommandElements.Count -ne ($prefixCount + 1)) {
        throw "Suggestion did not add exactly one argument: $Suggestion"
    }
    $argument = $command.CommandElements[-1]
    if ($argument -isnot [System.Management.Automation.Language.StringConstantExpressionAst] -or
        $argument.Value -cne $Branch -or $argument.StringConstantType -notin @('BareWord', 'SingleQuoted')) {
        throw "Suggestion changed or expanded the literal branch: $Suggestion"
    }
    if ($Bare -and $Suggestion -cne ($Prefix + $Branch)) {
        throw "Ordinary bare-branch suggestion changed: $Suggestion"
    }
}

$branches = @(
    'main'
    'feature/simple-branch'
    'Feature/Case.Mixed_42'
    'feature/a+b'
    "feature/quote'branch"
    "feature/two''quotes"
    'feature/"branch"'
    'feature/$branch'
    'feature/${branch}'
    'feature/$(Get-Item)'
    'feature/`branch'
    'feature/a;b'
    'feature/a|b'
    'feature/a&b'
    'feature/(branch)'
    'feature/{branch}'
    'feature/a,b'
    'feature/a<b>c'
    '#branch'
    '@branch'
    '$branch'
    '$(Get-Item)'
    '(Get-Item)'
    '{Get-Item}'
    'branch;Get-Item'
    '>branch'
    '001'
    '0x10'
    '1e2'
    "feature/$([char]0x2018)branch"
    "feature/$([char]0x2019)branch"
    "feature/$([char]0x201a)branch"
    "feature/$([char]0x201b)branch"
    "feature/$([char]0x201c)branch$([char]0x201d)"
    "feature/$([char]0x96ea)"
)
$commands = @(
    @{ Prefix = 'sEt-WoRkTrEe -bRaNcHnAmE '; Checkoutable = $false }
    @{ Prefix = 'Remove-Worktree -KeepBranch -Force -BranchName '; Checkoutable = $false }
    @{ Prefix = 'CW '; Checkoutable = $false }
    @{ Prefix = "rw`t-RemoveBranch`t-Force`t"; Checkoutable = $false }
    @{ Prefix = 'aDd-WoRkTrEe -NoSetLocation -BranchName '; Checkoutable = $true }
)
$literalCases = 0
foreach ($command in $commands) {
    foreach ($branch in $branches) {
        $worktrees = if ($command.Checkoutable) { @('wrong-cache') } else { @($branch) }
        $checkoutable = if ($command.Checkoutable) { @($branch) } else { @('wrong-cache') }
        $suggestions = @(Get-FixtureSuggestion $command.Prefix $worktrees $checkoutable)
        if ($suggestions.Count -ne 1) { throw "Expected exactly one suggestion for $($command.Prefix)$branch" }
        Assert-LiteralSuggestion $suggestions[0] $command.Prefix $branch -Bare:($branch -in $branches[0..3])
        $literalCases++
    }
}

$compatibilityCases = 0
foreach ($case in @(
    @{ InputText = 'Remove-Worktree -BranchName feature/q'; Prefix = 'Remove-Worktree -BranchName '; Branch = "feature/quote'branch"; Checkoutable = $false }
    @{ InputText = "Remove-Worktree -BranchName quote'"; Prefix = 'Remove-Worktree -BranchName '; Branch = "feature/quote'branch"; Checkoutable = $false }
    @{ InputText = 'rEmOvE-wOrKtReE -KeepBranch -FORCE -bRaNcHnAmE QuOtE'; Prefix = 'rEmOvE-wOrKtReE -KeepBranch -FORCE -bRaNcHnAmE '; Branch = "Feature/Quote'Branch"; Checkoutable = $false }
    @{ InputText = 'aDd-WoRkTrEe -NoSetLocation -BranchName QuOtE'; Prefix = 'aDd-WoRkTrEe -NoSetLocation -BranchName '; Branch = "Feature/Quote'Branch"; Checkoutable = $true }
    @{ InputText = 'cw wIM'; Prefix = 'cw '; Branch = 'user/alex/wim-work'; Checkoutable = $false }
    @{ InputText = "Set-Worktree`t -BranchName`t$"; Prefix = "Set-Worktree`t -BranchName`t"; Branch = 'feature/$branch'; Checkoutable = $false }
    @{ InputText = 'Add-Worktree'; Prefix = 'Add-Worktree '; Branch = 'main'; Checkoutable = $true }
    @{ InputText = 'Remove-Worktree'; Prefix = 'Remove-Worktree '; Branch = 'main'; Checkoutable = $false }
)) {
    $worktrees = if ($case.Checkoutable) { @('wrong-cache') } else { @($case.Branch, 'unmatched') }
    $checkoutable = if ($case.Checkoutable) { @($case.Branch, 'unmatched') } else { @('wrong-cache') }
    $suggestions = @(Get-FixtureSuggestion $case.InputText $worktrees $checkoutable)
    $expectedCount = if ($case.InputText -in @('Add-Worktree', 'Remove-Worktree')) { 2 } else { 1 }
    if ($suggestions.Count -ne $expectedCount) { throw "Incorrect substring matches for $($case.InputText)" }
    Assert-LiteralSuggestion $suggestions[0] $case.Prefix $case.Branch -Bare:($case.Branch -in @('main', 'user/alex/wim-work'))
    if ($expectedCount -eq 2 -and $suggestions[1] -cne ($case.Prefix + 'unmatched')) {
        throw 'Cache ordering changed.'
    }
    $compatibilityCases++
}

foreach ($case in @(
    @{ InputText = 'Remove-Worktree -Rem'; Worktrees = @('main'); Checkoutable = @('main') }
    @{ InputText = 'Add-Worktree -Bra'; Worktrees = @('main'); Checkoutable = @('main') }
    @{ InputText = 'cwd main'; Worktrees = @('main'); Checkoutable = @('main') }
    @{ InputText = 'Set-WorktreeOther main'; Worktrees = @('main'); Checkoutable = @('main') }
    @{ InputText = 'Set-Worktree nope'; Worktrees = @('main'); Checkoutable = @('main') }
    @{ InputText = 'Set-Worktree '; Worktrees = $null; Checkoutable = @('main') }
    @{ InputText = 'Add-Worktree '; Worktrees = @('main'); Checkoutable = @() }
    @{ InputText = ''; Worktrees = @('main'); Checkoutable = @('main') }
    @{ InputText = 'Set-Worktree '; Worktrees = @('main'); Checkoutable = @('main'); Cancelled = $true }
)) {
    $suggestions = @(Get-FixtureSuggestion $case.InputText $case.Worktrees $case.Checkoutable -Cancelled:([bool]$case.Cancelled))
    if ($suggestions.Count -ne 0) { throw "Unexpected prediction for negative case: $($case.InputText)" }
    $compatibilityCases++
}

$repositoryCases = 0
$repoNamesForQuoting = @(
    'terminal'
    'powershell-modules'
    'Repo.Mixed_42'
    'my repo'
    "repo'quote"
    "repo''two"
    'repo "double"'
    'repo $value'
    'repo $(Get-Item)'
    'repo;Get-Item'
    'repo|a&b'
    'repo [x]'
    '001'
    '0x10'
    '1e2'
    "repo$([char]0x2018)smart"
    "repo$([char]0x96ea)"
)
foreach ($repoName in $repoNamesForQuoting) {
    $repos = @(@{ Org = 'owner'; Name = $repoName })
    foreach ($prefix in @('Set-Repository ', 'sEt-RePoSiToRy -nAmE ', 'Set-Repository -Org owner ')) {
        $suggestions = @(Get-RepositoryFixtureSuggestion $prefix $repos)
        if ($suggestions.Count -ne 1) { throw "Expected 1 repository suggestion for '$prefix' + '$repoName'" }
        Assert-LiteralSuggestion $suggestions[0] $prefix $repoName -Bare:($repoName -in $repoNamesForQuoting[0..2])
        $repositoryCases++
    }
}

$sampleRepos = @(
    @{ Org = 'microsoft'; Name = 'SEnglard' }
    @{ Org = 'microsoft'; Name = 'terminal' }
    @{ Org = 'other'; Name = 'my repo' }
    @{ Org = 'other'; Name = 'widget' }
    @{ Org = 'shmuelie'; Name = '-dash-repo' }
    @{ Org = 'shmuelie'; Name = 'powershell-modules' }
    @{ Org = 'shmuelie'; Name = 'widget' }
)
foreach ($case in @(
    @{ InputText = 'Set-Repository'; Expected = @('Set-Repository SEnglard', 'Set-Repository terminal', "Set-Repository 'my repo'", 'Set-Repository other/widget', "Set-Repository '-dash-repo'", 'Set-Repository powershell-modules', 'Set-Repository shmuelie/widget') }
    @{ InputText = 'Set-Repository mod'; Expected = @('Set-Repository powershell-modules') }
    @{ InputText = 'sEt-RePoSiToRy -nAmE sEnG'; Expected = @('sEt-RePoSiToRy -nAmE SEnglard') }
    @{ InputText = 'Set-Repository -Name:mod'; Expected = @('Set-Repository -Name:powershell-modules') }
    @{ InputText = 'Set-Repository -Name:'; Expected = @('Set-Repository -Name:SEnglard', 'Set-Repository -Name:terminal', "Set-Repository -Name:'my repo'", 'Set-Repository -Name:other/widget', "Set-Repository -Name:'-dash-repo'", 'Set-Repository -Name:powershell-modules', 'Set-Repository -Name:shmuelie/widget') }
    @{ InputText = 'Set-Repository -WhatIf mod'; Expected = @('Set-Repository -WhatIf powershell-modules') }
    @{ InputText = 'Set-Repository -Branch main term'; Expected = @('Set-Repository -Branch main terminal') }
    @{ InputText = "Set-Repository 'my "; Expected = @("Set-Repository 'my repo'") }
    @{ InputText = 'Set-Repository "my'; Expected = @("Set-Repository 'my repo'") }
    @{ InputText = 'Set-Repository -- -dash'; Expected = @("Set-Repository -- '-dash-repo'") }
    @{ InputText = 'Set-Repository wid'; Expected = @('Set-Repository other/widget', 'Set-Repository shmuelie/widget') }
    @{ InputText = 'Set-Repository -Org shmuelie wid'; Expected = @('Set-Repository -Org shmuelie widget') }
    @{ InputText = 'Set-Repository -Org:shmuelie wid'; Expected = @('Set-Repository -Org:shmuelie widget') }
    @{ InputText = 'Set-Repository -Org SHMUELIE wid'; Expected = @() }
    @{ InputText = 'Set-Repository micro/term'; Expected = @('Set-Repository microsoft/terminal') }
    @{ InputText = 'Set-Repository shmuelie/'; Expected = @('Set-Repository shmuelie/-dash-repo', 'Set-Repository shmuelie/powershell-modules', 'Set-Repository shmuelie/widget') }
    @{ InputText = 'Set-Repository /term'; Expected = @('Set-Repository microsoft/terminal') }
    @{ InputText = 'Set-Repository -Org '; Expected = @('Set-Repository -Org microsoft', 'Set-Repository -Org other', 'Set-Repository -Org shmuelie') }
    @{ InputText = 'Set-Repository -Org mic'; Expected = @('Set-Repository -Org microsoft') }
    @{ InputText = 'Set-Repository -Org:shmu'; Expected = @('Set-Repository -Org:shmuelie') }
    @{ InputText = 'Set-Repository widget -Org oth'; Expected = @('Set-Repository widget -Org other') }
    @{ InputText = 'Update-AllWorktrees -Organization micro'; Expected = @('Update-AllWorktrees -Organization microsoft') }
    @{ InputText = 'Update-AllWorktrees -Organization microsoft,'; Expected = @('Update-AllWorktrees -Organization microsoft,other', 'Update-AllWorktrees -Organization microsoft,shmuelie') }
    @{ InputText = 'Update-AllWorktrees -Organization microsoft, sh'; Expected = @('Update-AllWorktrees -Organization microsoft, shmuelie') }
    @{ InputText = 'Update-AllWorktrees -Organization microsoft, other, '; Expected = @('Update-AllWorktrees -Organization microsoft, other, shmuelie') }
    @{ InputText = 'Update-AllWorktrees -Name wid'; Expected = @('Update-AllWorktrees -Name widget') }
    @{ InputText = 'Update-AllWorktrees -Organization sh* -Name '; Expected = @("Update-AllWorktrees -Organization sh* -Name '-dash-repo'", 'Update-AllWorktrees -Organization sh* -Name powershell-modules', 'Update-AllWorktrees -Organization sh* -Name widget') }
    @{ InputText = 'Update-AllWorktrees -Name terminal,mod'; Expected = @('Update-AllWorktrees -Name terminal,powershell-modules') }
    @{ InputText = 'Update-AllWorktrees -Exclude wid'; Expected = @('Update-AllWorktrees -Exclude other/widget', 'Update-AllWorktrees -Exclude shmuelie/widget') }
    @{ InputText = 'Update-AllWorktrees -Exclude shmu'; Expected = @('Update-AllWorktrees -Exclude shmuelie') }
    @{ InputText = 'Update-AllWorktrees -Exclude micro/term'; Expected = @('Update-AllWorktrees -Exclude microsoft/terminal') }
    @{ InputText = 'Repair-RepositoryLayout -Organization oth'; Expected = @('Repair-RepositoryLayout -Organization other') }
    @{ InputText = 'Repair-RepositoryLayout -Organization shmuelie -Name mod'; Expected = @('Repair-RepositoryLayout -Organization shmuelie -Name powershell-modules') }
    @{ InputText = 'Repair-RepositoryLayout -Name wid'; Expected = @('Repair-RepositoryLayout -Name widget') }
)) {
    $suggestions = @(Get-RepositoryFixtureSuggestion $case.InputText $sampleRepos)
    if (($suggestions -join "`n") -cne ($case.Expected -join "`n")) {
        throw "Unexpected repository suggestions for '$($case.InputText)': got [$($suggestions -join ', ')], expected [$($case.Expected -join ', ')]"
    }
    $repositoryCases++
}

$fakeRoot = [IO.Path]::GetFullPath((Join-Path ([IO.Path]::GetTempPath()) 'fake-source-repos'))
$fakeRootWithSlash = $fakeRoot + [IO.Path]::DirectorySeparatorChar
$explicitRootSuggestions = @(Get-RepositoryFixtureSuggestion "Set-Repository -Root '$fakeRootWithSlash' term" $sampleRepos -CachedRoot $fakeRoot)
if (($explicitRootSuggestions -join "`n") -cne "Set-Repository -Root '$fakeRootWithSlash' terminal") {
    throw "Explicit -Root normalized cache hit failed: [$($explicitRootSuggestions -join ', ')]"
}
$repositoryCases++

foreach ($case in @(
    @{ InputText = 'Set-Repository owner/widget -Org '; Repos = $sampleRepos }
    @{ InputText = 'Set-Repository -Root '; Repos = $sampleRepos }
    @{ InputText = 'Set-Repository -Root C:\repos'; Repos = $sampleRepos }
    @{ InputText = 'Set-Repository widget -Branch '; Repos = $sampleRepos }
    @{ InputText = 'Set-Repository widget -Branch ma'; Repos = $sampleRepos }
    @{ InputText = 'Set-Repository widget -Worktree '; Repos = $sampleRepos }
    @{ InputText = 'Set-Repository widget '; Repos = $sampleRepos }
    @{ InputText = 'Set-Repository widget extra'; Repos = $sampleRepos }
    @{ InputText = 'Set-Repository -Name widget '; Repos = $sampleRepos }
    @{ InputText = 'Set-Repository -Name widget -Name '; Repos = $sampleRepos }
    @{ InputText = 'Set-Repository -Na'; Repos = $sampleRepos }
    @{ InputText = 'Set-Repository -O '; Repos = $sampleRepos }
    @{ InputText = 'Set-Repository -Unknown '; Repos = $sampleRepos }
    @{ InputText = 'Set-Repository -Org $unknown wid'; Repos = $sampleRepos }
    @{ InputText = 'Set-Repository -Root $(throw "no") wid'; Repos = $sampleRepos }
    @{ InputText = 'Set-Repository -Org shmuelie shmuelie/wid'; Repos = $sampleRepos }
    @{ InputText = 'Set-Repository a/b/c'; Repos = $sampleRepos }
    @{ InputText = 'Set-Repository $var'; Repos = $sampleRepos }
    @{ InputText = 'Set-RepositoryOther term'; Repos = $sampleRepos }
    @{ InputText = 'Set-Repository term | Out-Null'; Repos = $sampleRepos }
    @{ InputText = 'Set-Repository nope'; Repos = $sampleRepos }
    @{ InputText = 'Set-Repository '; Repos = $null }
    @{ InputText = 'Set-Repository '; Repos = @() }
    @{ InputText = 'Set-Repository '; Repos = $sampleRepos; Cancelled = $true }
    @{ InputText = 'Set-Repository -Root Env: term'; Repos = $sampleRepos }
    @{ InputText = 'Update-AllWorktrees '; Repos = $sampleRepos }
    @{ InputText = 'Update-AllWorktrees term'; Repos = $sampleRepos }
    @{ InputText = 'Update-AllWorktrees -Path '; Repos = $sampleRepos }
    @{ InputText = 'Update-AllWorktrees -ThrottleLimit '; Repos = $sampleRepos }
    @{ InputText = 'Update-AllWorktrees -Organization $var -Name '; Repos = $sampleRepos }
    @{ InputText = 'Update-AllWorktrees -Organization $var,'; Repos = $sampleRepos }
    @{ InputText = 'Repair-RepositoryLayout '; Repos = $sampleRepos }
    @{ InputText = 'Repair-RepositoryLayout -Root '; Repos = $sampleRepos }
)) {
    $suggestions = @(Get-RepositoryFixtureSuggestion $case.InputText $case.Repos -Cancelled:([bool]$case.Cancelled))
    if ($suggestions.Count -ne 0) {
        throw "Unexpected repository prediction for negative case '$($case.InputText)': [$($suggestions -join ', ')]"
    }
    $repositoryCases++
}

$astBranchCases = 0
$wtBranches = @('main', 'user/alex/wim-work', "feature/quote'branch")
$coBranches = @('feature/checkout-me', 'release/1.0', "topic/'quoted")
foreach ($case in @(
    @{ InputText = 'Move-Worktree wim'; Expected = @('Move-Worktree user/alex/wim-work') }
    @{ InputText = 'Move-Worktree -Branch quote'; Expected = @("Move-Worktree -Branch 'feature/quote''branch'") }
    @{ InputText = 'Move-Worktree -Force wim'; Expected = @('Move-Worktree -Force user/alex/wim-work') }
    @{ InputText = 'Lock-Worktree wim'; Expected = @('Lock-Worktree user/alex/wim-work') }
    @{ InputText = "Lock-Worktree -Reason 'busy' wim"; Expected = @("Lock-Worktree -Reason 'busy' user/alex/wim-work") }
    @{ InputText = 'Unlock-Worktree wim'; Expected = @('Unlock-Worktree user/alex/wim-work') }
    @{ InputText = 'Get-WorktreePath wim'; Expected = @('Get-WorktreePath user/alex/wim-work') }
    @{ InputText = 'Set-Branch check'; Expected = @('Set-Branch feature/checkout-me') }
    @{ InputText = 'Set-Branch -BranchName rel'; Expected = @('Set-Branch -BranchName release/1.0') }
    @{ InputText = 'Set-Branch -Force quoted'; Expected = @("Set-Branch -Force 'topic/''quoted'") }
    @{ InputText = 'Remove-Branch check'; Expected = @('Remove-Branch feature/checkout-me') }
    @{ InputText = 'Remove-Branch -Force -Name rel'; Expected = @('Remove-Branch -Force -Name release/1.0') }
    @{ InputText = 'Remove-Branch -Branch quoted'; Expected = @("Remove-Branch -Branch 'topic/''quoted'") }
)) {
    $suggestions = @(Get-FixtureSuggestion $case.InputText $wtBranches $coBranches)
    if (($suggestions -join "`n") -cne ($case.Expected -join "`n")) {
        throw "Unexpected AST branch suggestion for '$($case.InputText)': got [$($suggestions -join ', ')], expected [$($case.Expected -join ', ')]"
    }
    $astBranchCases++
}

foreach ($negativeInput in @(
    'Move-Worktree main '
    'Move-Worktree main ../dest'
    'Move-Worktree -DestinationPath '
    'Move-Worktree -Path C:\wt '
    'Lock-Worktree -Reason '
    'Lock-Worktree main '
    'Unlock-Worktree main '
    'Get-WorktreePath main '
    'Get-WorktreePath -Path C:\repo '
    'Set-Branch -CreateNew '
    'Set-Branch -CreateNew check'
    'Set-Branch -Track check'
    'Set-Branch -Path ../other check'
    'Set-Branch main '
    'Remove-Branch -Remote check'
    'Remove-Branch -RemoteName upstream check'
    'Remove-Branch -Path ../other check'
    'Remove-Branch main '
)) {
    $suggestions = @(Get-FixtureSuggestion $negativeInput $wtBranches $coBranches)
    if ($suggestions.Count -ne 0) {
        throw "Unexpected AST branch prediction for negative case '$negativeInput': [$($suggestions -join ', ')]"
    }
    $astBranchCases++
}

if ($null -ne $predictorType.GetProperty('Instance', [Reflection.BindingFlags]'Static,NonPublic').GetValue($null)) {
    throw 'The fixture unexpectedly registered a predictor instance.'
}
[pscustomobject]@{
    Passed = $literalCases + $compatibilityCases + $repositoryCases + $astBranchCases
    Failed = 0
    LiteralCases = $literalCases
    CompatibilityCases = $compatibilityCases
    RepositoryCases = $repositoryCases
    AstBranchCases = $astBranchCases
} | ConvertTo-Json -Compress
