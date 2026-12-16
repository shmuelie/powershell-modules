param(
    [Parameter(Mandatory)][string]$AssemblyPath
)

$ErrorActionPreference = 'Stop'
$env:PSModulePath = Join-Path $PSHOME 'Modules'
$env:PATH = ''
if ('DevTunnelPredictor.DevTunnelCommandPredictor' -as [type]) {
    throw 'Run this fixture in a fresh no-profile process without a predictor loaded.'
}

$null = [Reflection.Assembly]::LoadFrom($AssemblyPath)
$predictorType = [DevTunnelPredictor.DevTunnelCommandPredictor]
$flags = [Reflection.BindingFlags]'Instance,NonPublic'
$cachedIdsField = $predictorType.GetField('_cachedTunnelIds', $flags)
$cacheTicksField = $predictorType.GetField('_cacheTimeTicks', $flags)
$refreshingField = $predictorType.GetField('_refreshing', $flags)
$parseMethod = $predictorType.GetMethod('ParseTunnelIds', [Reflection.BindingFlags]'Static,NonPublic')
$client = [System.Management.Automation.Subsystem.Prediction.PredictionClient]::new(
    'DevTunnelLiteralFixture', [System.Management.Automation.Subsystem.Prediction.PredictionClientKind]::Terminal)

function Get-FixtureSuggestions {
    param(
        [string]$InputText,
        [AllowNull()][string[]]$TunnelIds,
        [switch]$Cancelled
    )

    $predictor = [DevTunnelPredictor.DevTunnelCommandPredictor]::new()
    $cachedIdsField.SetValue($predictor, $TunnelIds)
    $cacheTicks = [DateTime]::UtcNow.Ticks
    $cacheTicksField.SetValue($predictor, $cacheTicks)
    $refreshingField.SetValue($predictor, 0)

    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($InputText, [ref]$tokens, [ref]$errors)
    $context = [System.Management.Automation.Subsystem.Prediction.PredictionContext]::new($ast, $tokens)
    $package = $predictor.GetSuggestion($client, $context, [Threading.CancellationToken]::new([bool]$Cancelled))
    if ($cacheTicksField.GetValue($predictor) -ne $cacheTicks -or $refreshingField.GetValue($predictor) -ne 0) {
        throw 'Prediction unexpectedly refreshed the cache.'
    }

    foreach ($entry in $package.SuggestionEntries) { $entry.SuggestionText }
}

function Assert-LiteralSuggestion {
    param(
        [string]$Suggestion,
        [string]$Prefix,
        [string]$TunnelId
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
        $argument.Value -cne $TunnelId -or $argument.StringConstantType -notin @('BareWord', 'SingleQuoted')) {
        throw "Suggestion changed or expanded the literal tunnel ID: $Suggestion"
    }
}

function Assert-ParseTunnelIds {
    param(
        [string]$Json,
        [AllowNull()][string[]]$Expected
    )

    $actual = @($parseMethod.Invoke($null, @($Json)))
    if ($null -eq $Expected) {
        if ($actual.Count -ne 0) { throw "Expected no IDs but received: $($actual -join ', ')" }
        return
    }
    if (($actual -join "`0") -cne (@($Expected) -join "`0")) {
        throw "Expected IDs '$($Expected -join ', ')' but received '$($actual -join ', ')'"
    }
}

$tunnelIds = @(
    'my-app-abc123.usw2',
    'team tunnel',
    "team tunnel's prod",
    'prod-007',
    'Dev.Mixed-Id'
)

$positiveCases = @(
    @{ InputText = 'Start-DevTunnel -TunnelId my-app'; Prefix = 'Start-DevTunnel -TunnelId '; TunnelId = 'my-app-abc123.usw2'; Count = 1 }
    @{ InputText = 'Set-DevTunnel -Id my-app'; Prefix = 'Set-DevTunnel -Id '; TunnelId = 'my-app-abc123.usw2'; Count = 1 }
    @{ InputText = 'Connect-DevTunnel my-app'; Prefix = 'Connect-DevTunnel '; TunnelId = 'my-app-abc123.usw2'; Count = 1 }
    @{ InputText = 'New-DevTunnelPort team'; Prefix = 'New-DevTunnelPort '; TunnelId = 'team tunnel'; Count = 2 }
    @{ InputText = 'Remove-DevTunnelAccess -TunnelId team'; Prefix = 'Remove-DevTunnelAccess -TunnelId '; TunnelId = 'team tunnel'; Count = 2 }
    @{ InputText = 'New-DevTunnelToken -Id prod-0'; Prefix = 'New-DevTunnelToken -Id '; TunnelId = 'prod-007'; Count = 1 }
    @{ InputText = "Set-DevTunnel -TunnelId ""tunnel'"""; Prefix = 'Set-DevTunnel -TunnelId '; TunnelId = "team tunnel's prod"; Count = 1 }
    @{ InputText = 'gEt-DeVtUnNeLaCcEsS -iD dev.m'; Prefix = 'gEt-DeVtUnNeLaCcEsS -iD '; TunnelId = 'Dev.Mixed-Id'; Count = 1 }
)

$negativeCases = @(
    @{ InputText = 'Get-DevTunnel my-app' }
    @{ InputText = 'Remove-DevTunnel my-app' }
    @{ InputText = 'Add-DevTunnelAccess my-app -Tenant' }
    @{ InputText = 'Start-DevTunnel -Protocol my-app' }
    @{ InputText = 'Connect-DevTunnel -Id my-app' }
    @{ InputText = 'Set-DevTunnel -TunnelId $env:TUNNEL' }
    @{ InputText = 'Set-DevTunnel -TunnelId $(Get-Item)' }
    @{ InputText = 'Start-DevTunnel -TunnelId -my-app' }
    @{ InputText = 'Get-ChildItem -TunnelId my-app' }
    @{ InputText = '' }
    @{ InputText = 'Start-DevTunnel -TunnelId my-app'; Cancelled = $true }
)

$parseCases = @(
    @{ Json = '{"tunnels":[{"tunnelId":"alpha"},{"tunnelId":"beta"}],"continuationToken":"next"}'; Expected = @('alpha', 'beta') }
    @{ Json = '[{"tunnelId":"first"},{"tunnelId":"second"}]'; Expected = @('first', 'second') }
    @{ Json = '{"value":[{"tunnelId":"outer-one"},{"tunnelId":"outer-two"}]}'; Expected = @('outer-one', 'outer-two') }
    @{ Json = '{"tunnels":[{"tunnelId":"dup"},{"tunnelId":"dup"},{"tunnelId":"Dup"}]}'; Expected = @('dup') }
    @{ Json = 'not-json'; Expected = $null }
    @{ Json = '' ; Expected = $null }
)

$literalCases = 0
foreach ($case in $positiveCases) {
    $suggestions = @(Get-FixtureSuggestions -InputText $case.InputText -TunnelIds $tunnelIds -Cancelled:([bool]$case.Cancelled))
    if ($suggestions.Count -ne $case.Count) {
        throw "Expected $($case.Count) suggestions for '$($case.InputText)', got $($suggestions.Count)."
    }
    Assert-LiteralSuggestion -Suggestion $suggestions[0] -Prefix $case.Prefix -TunnelId $case.TunnelId
    $literalCases++
}

$negativeCaseCount = 0
foreach ($case in $negativeCases) {
    $suggestions = @(Get-FixtureSuggestions -InputText $case.InputText -TunnelIds $tunnelIds -Cancelled:([bool]$case.Cancelled))
    if ($suggestions.Count -ne 0) {
        throw "Unexpected prediction for negative case: $($case.InputText)"
    }
    $negativeCaseCount++
}

$parseCaseCount = 0
foreach ($case in $parseCases) {
    Assert-ParseTunnelIds -Json $case.Json -Expected $case.Expected
    $parseCaseCount++
}

if ($null -ne $predictorType.GetProperty('Instance', [Reflection.BindingFlags]'Static,NonPublic').GetValue($null)) {
    throw 'The fixture unexpectedly registered a predictor instance.'
}

[pscustomobject]@{
    Passed = $literalCases + $negativeCaseCount + $parseCaseCount
    Failed = 0
    LiteralCases = $literalCases
    NegativeCases = $negativeCaseCount
    ParseCases = $parseCaseCount
} | ConvertTo-Json -Compress
