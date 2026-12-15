param(
    [Parameter(Mandatory)][string]$AssemblyPath
)

$ErrorActionPreference = 'Stop'
$env:PSModulePath = Join-Path $PSHOME 'Modules'
$env:PATH = ''
if ('NodePredictor.NodeCommandPredictor' -as [type]) {
    throw 'Run this fixture in a fresh no-profile process without a predictor loaded.'
}

$null = [Reflection.Assembly]::LoadFrom($AssemblyPath)
$predictor = [NodePredictor.NodeCommandPredictor]::new()
$predictorType = [NodePredictor.NodeCommandPredictor]
$flags = [Reflection.BindingFlags]'Instance,NonPublic'
$client = [System.Management.Automation.Subsystem.Prediction.PredictionClient]::new(
    'NodeLiteralFixture', [System.Management.Automation.Subsystem.Prediction.PredictionClientKind]::Terminal)
$versionAndAliasCache = $predictorType.GetField('_versionAndAliasCandidates', $flags)
$aliasCache = $predictorType.GetField('_aliasCandidates', $flags)
$packageCache = $predictorType.GetField('_npmPackageCandidates', $flags)
$nvmAvailable = $predictorType.GetField('_nvmAvailable', $flags)
$npmAvailable = $predictorType.GetField('_npmAvailable', $flags)
$cacheTicks = $predictorType.GetField('_cacheTimeTicks', $flags)
$refreshing = $predictorType.GetField('_refreshing', $flags)

function Get-FixtureSuggestion {
    param(
        [Parameter(Mandatory)][string]$InputText,
        [Parameter(Mandatory)][string[]]$VersionAndAliasCandidates,
        [Parameter(Mandatory)][string[]]$AliasCandidates,
        [Parameter(Mandatory)][string[]]$PackageCandidates,
        [switch]$NvmUnavailable,
        [switch]$NpmUnavailable
    )

    $versionAndAliasCache.SetValue($predictor, $VersionAndAliasCandidates)
    $aliasCache.SetValue($predictor, $AliasCandidates)
    $packageCache.SetValue($predictor, $PackageCandidates)
    $nvmAvailable.SetValue($predictor, (-not $NvmUnavailable))
    $npmAvailable.SetValue($predictor, (-not $NpmUnavailable))
    $cacheTicks.SetValue($predictor, [DateTime]::UtcNow.Ticks)
    $refreshing.SetValue($predictor, 0)

    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($InputText, [ref]$tokens, [ref]$errors)
    $context = [System.Management.Automation.Subsystem.Prediction.PredictionContext]::new($ast, $tokens)
    $package = $predictor.GetSuggestion($client, $context, [Threading.CancellationToken]::None)
    if ($refreshing.GetValue($predictor) -ne 0) {
        throw 'Prediction unexpectedly started a background refresh for fixture data.'
    }
    if ($cacheTicks.GetValue($predictor) -eq [datetime]::MinValue.Ticks) {
        throw 'Prediction unexpectedly invalidated fixture cache.'
    }
    @(@($package.SuggestionEntries) | Where-Object { $null -ne $_ } | ForEach-Object SuggestionText)
}

$versionAndAliases = @('20.11.1', '18.19.1', 'lts', 'default')
$aliases = @('lts', 'default', 'nightly')
$packages = @('typescript', '@scope/pkg', 'eslint-config')
$positiveCases = 0
$negativeCases = 0

foreach ($case in @(
    @{ Input = 'Set-NodeVersion 11.1'; Expected = @('Set-NodeVersion 20.11.1') }
    @{ Input = 'uNiNsTaLl-NoDeVeRsIoN -VeRsIoN 19'; Expected = @('uNiNsTaLl-NoDeVeRsIoN -VeRsIoN 18.19.1') }
    @{ Input = 'Set-NodeVersion -Version l'; Expected = @('Set-NodeVersion -Version lts', 'Set-NodeVersion -Version default') }
    @{ Input = 'rEmOvE-nOdEaLiAs -nAmE ght'; Expected = @('rEmOvE-nOdEaLiAs -nAmE nightly') }
    @{ Input = 'Update-NpmPackage -Name scope'; Expected = @('Update-NpmPackage -Name ''@scope/pkg''') }
    @{ Input = 'Update-NpmPackage -Name ''@sc'; Expected = @('Update-NpmPackage -Name ''@scope/pkg''') }
    @{ Input = 'Update-NpmPackage eslint'; Expected = @('Update-NpmPackage eslint-config') }
    @{ Input = 'Update-NpmPackage -Global '; Expected = @('Update-NpmPackage -Global typescript', 'Update-NpmPackage -Global ''@scope/pkg''', 'Update-NpmPackage -Global eslint-config') }
    @{ Input = 'Set-NodeVersion -Architecture 64 '; Expected = @('Set-NodeVersion -Architecture 64 20.11.1', 'Set-NodeVersion -Architecture 64 18.19.1', 'Set-NodeVersion -Architecture 64 lts', 'Set-NodeVersion -Architecture 64 default') }
    @{ Input = 'Set-NodeVersion -Version ''11'; Expected = @('Set-NodeVersion -Version 20.11.1') }
)) {
    $actual = @(Get-FixtureSuggestion -InputText $case.Input -VersionAndAliasCandidates $versionAndAliases -AliasCandidates $aliases -PackageCandidates $packages)
    if (($actual -join "`0") -cne ($case.Expected -join "`0")) {
        throw "Unexpected suggestions for '$($case.Input)'. Expected: [$($case.Expected -join ', ')] Actual: [$($actual -join ', ')]"
    }
    $positiveCases++
}

foreach ($case in @(
    @{ Input = 'Set-NodeVersion -Latest '; Reason = 'latest switch suppresses version suggestions' }
    @{ Input = 'Set-NodeVersion -Architecture 6'; Reason = 'architecture value slot is not the version slot' }
    @{ Input = 'Update-NpmPackage -Name $pkg'; Reason = 'non-literal expression must fail closed' }
    @{ Input = 'Update-NpmPackage -Name -Global'; Reason = 'missing parameter value must fail closed' }
    @{ Input = 'Remove-NodeAlias default'; Reason = 'Remove-NodeAlias has no positional name argument' }
    @{ Input = 'Uninstall-NodeVersion -Version:$node'; Reason = 'inline non-literal value must fail closed' }
    @{ Input = 'Set-NodeVersion -Version:20.11.1'; Reason = 'inline parameter syntax is not a prediction slot' }
    @{ Input = 'Update-NpmPackage @sc'; Reason = '@-prefixed variable expression must fail closed' }
    @{ Input = 'Set-NodeVersion 11.1'; Reason = 'nvm unavailable' ; NvmUnavailable = $true }
    @{ Input = 'Update-NpmPackage scope'; Reason = 'npm unavailable'; NpmUnavailable = $true }
)) {
    $actual = @(Get-FixtureSuggestion -InputText $case.Input -VersionAndAliasCandidates $versionAndAliases -AliasCandidates $aliases -PackageCandidates $packages -NvmUnavailable:([bool]$case.NvmUnavailable) -NpmUnavailable:([bool]$case.NpmUnavailable))
    if ($actual.Count -ne 0) {
        throw "Unexpected prediction for '$($case.Input)' ($($case.Reason)): [$($actual -join ', ')]"
    }
    $negativeCases++
}

[pscustomobject]@{
    Passed = $positiveCases + $negativeCases
    Failed = 0
    PositiveCases = $positiveCases
    NegativeCases = $negativeCases
} | ConvertTo-Json -Compress
