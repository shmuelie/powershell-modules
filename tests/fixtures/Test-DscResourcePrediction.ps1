param(
    [Parameter(Mandatory)][string]$AssemblyPath
)

$ErrorActionPreference = 'Stop'
$env:PSModulePath = Join-Path $PSHOME 'Modules'
$env:PATH = ''
if ('DscResourcePredictor.DscResourceCommandPredictor' -as [type]) {
    throw 'Run this fixture in a fresh no-profile process without a predictor loaded.'
}

$null = [Reflection.Assembly]::LoadFrom($AssemblyPath)
$predictorType = [DscResourcePredictor.DscResourceCommandPredictor]
$flags = [Reflection.BindingFlags]'Instance,NonPublic'
$cacheField = $predictorType.GetField('_cachedResourceTypes', $flags)
$cacheTicksField = $predictorType.GetField('_cacheTimeTicks', $flags)
$refreshingField = $predictorType.GetField('_refreshing', $flags)
$parseMethod = $predictorType.GetMethod('ParseResourceTypes', [Reflection.BindingFlags]'Static,NonPublic')
$client = [System.Management.Automation.Subsystem.Prediction.PredictionClient]::new(
    'DscResourceFixture', [System.Management.Automation.Subsystem.Prediction.PredictionClientKind]::Terminal)

function Get-FixtureSuggestion {
    param(
        [string]$InputText,
        [string[]]$Types
    )

    $predictor = [DscResourcePredictor.DscResourceCommandPredictor]::new()
    $cacheField.SetValue($predictor, $Types)
    $cacheTicksField.SetValue($predictor, [DateTime]::UtcNow.Ticks)
    $refreshingField.SetValue($predictor, 0)
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($InputText, [ref]$tokens, [ref]$errors)
    if ($errors.Count -gt 0) {
        throw "Fixture input must parse without errors: $InputText"
    }
    $context = [System.Management.Automation.Subsystem.Prediction.PredictionContext]::new($ast, $tokens)
    $package = $predictor.GetSuggestion($client, $context, [Threading.CancellationToken]::None)
    if ($null -eq $package.SuggestionEntries) {
        return @()
    }
    @($package.SuggestionEntries |
            ForEach-Object SuggestionText |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
}

function Assert-TypeSuggestion {
    param(
        [string]$Suggestion,
        [string]$Prefix,
        [string]$ExpectedType
    )

    if (-not $Suggestion.StartsWith($Prefix, [StringComparison]::Ordinal)) {
        throw "Typed prefix changed: $Suggestion"
    }

    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Suggestion, [ref]$tokens, [ref]$errors)
    if ($errors.Count -ne 0 -or
        $ast.EndBlock.Statements.Count -ne 1 -or
        $ast.EndBlock.Statements[0] -isnot [System.Management.Automation.Language.PipelineAst] -or
        $ast.EndBlock.Statements[0].PipelineElements.Count -ne 1) {
        throw "Suggestion did not parse as one command line: $Suggestion"
    }
    $command = $ast.EndBlock.Statements[0].PipelineElements[0]
    if ($command -isnot [System.Management.Automation.Language.CommandAst] -or
        $command.CommandElements.Count -lt 2 -or
        $command.Redirections.Count -ne 0) {
        throw "Suggestion did not produce a command literal argument: $Suggestion"
    }
    $typeToken = $command.CommandElements[-1]
    if ($typeToken -isnot [System.Management.Automation.Language.StringConstantExpressionAst] -or
        $typeToken.Value -cne $ExpectedType) {
        throw "Suggestion changed the expected resource type literal: $Suggestion"
    }
}

function Get-SuggestionTypeValue {
    param([string]$Suggestion)

    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Suggestion, [ref]$tokens, [ref]$errors)
    if ($errors.Count -ne 0 -or
        $ast.EndBlock.Statements.Count -ne 1 -or
        $ast.EndBlock.Statements[0] -isnot [System.Management.Automation.Language.PipelineAst] -or
        $ast.EndBlock.Statements[0].PipelineElements.Count -ne 1) {
        return $null
    }

    $command = $ast.EndBlock.Statements[0].PipelineElements[0]
    if ($command -isnot [System.Management.Automation.Language.CommandAst] -or $command.CommandElements.Count -lt 2) {
        return $null
    }

    $typeToken = $command.CommandElements[-1]
    if ($typeToken -isnot [System.Management.Automation.Language.StringConstantExpressionAst]) {
        return $null
    }

    return $typeToken.Value
}

$types = @(
    'Microsoft.Windows/Registry'
    'Shmuelie.Dsc/RegistryJsonString'
    'Shmuelie.Dsc/FileCopy'
    "Shmuelie.Dsc/Value With Space"
    "Shmuelie.Dsc/Type'WithQuote"
)

$positiveCases = @(
    @{ Input = 'Get-DscResourceState -Type registry'; Prefix = 'Get-DscResourceState -Type '; Expected = 'Shmuelie.Dsc/RegistryJsonString' }
    @{ Input = 'Get-DscResourceState -Resource registry'; Prefix = 'Get-DscResourceState -Resource '; Expected = 'Shmuelie.Dsc/RegistryJsonString' }
    @{ Input = 'Get-DscResourceState registry'; Prefix = 'Get-DscResourceState '; Expected = 'Shmuelie.Dsc/RegistryJsonString' }
    @{ Input = 'Get-DscResourceState -Type '; Prefix = 'Get-DscResourceState -Type '; Expected = 'Microsoft.Windows/Registry' }
    @{ Input = 'Test-DscResourceState -Type registry'; Prefix = 'Test-DscResourceState -Type '; Expected = 'Shmuelie.Dsc/RegistryJsonString' }
    @{ Input = 'Set-DscResourceState -Type registry'; Prefix = 'Set-DscResourceState -Type '; Expected = 'Shmuelie.Dsc/RegistryJsonString' }
    @{ Input = 'Find-DscResource -Type registry'; Prefix = 'Find-DscResource -Type '; Expected = 'Shmuelie.Dsc/RegistryJsonString' }
    @{ Input = 'Find-DscResource registry'; Prefix = 'Find-DscResource '; Expected = 'Shmuelie.Dsc/RegistryJsonString' }
    @{ Input = 'Find-DscResource -Adapter Microsoft.DSC/PowerShell registry'; Prefix = 'Find-DscResource -Adapter Microsoft.DSC/PowerShell '; Expected = 'Shmuelie.Dsc/RegistryJsonString' }
    @{ Input = 'Get-DscResourceState -Type value'; Prefix = 'Get-DscResourceState -Type '; Expected = 'Shmuelie.Dsc/Value With Space' }
    @{ Input = 'Get-DscResourceState -Type quote'; Prefix = 'Get-DscResourceState -Type '; Expected = "Shmuelie.Dsc/Type'WithQuote" }
)

$positiveCount = 0
foreach ($case in $positiveCases) {
    $suggestions = @(Get-FixtureSuggestion -InputText $case.Input -Types $types)
    if ($suggestions.Count -eq 0) {
        throw "Expected predictor suggestion(s) for: $($case.Input)"
    }
    $match = $suggestions | Where-Object {
        $_ -like "$($case.Prefix)*" -and
        (Get-SuggestionTypeValue -Suggestion $_) -ceq $case.Expected
    } | Select-Object -First 1
    if (-not $match) {
        throw "Expected prefix-preserving suggestion for: $($case.Input). Suggestions: $($suggestions -join '; ')"
    }
    Assert-TypeSuggestion -Suggestion $match -Prefix $case.Prefix -ExpectedType $case.Expected
    $positiveCount++
}

$negativeCount = 0
foreach ($case in @(
    'Get-DscResourceState -RequiredVersion 1.0',
    'Get-DscResourceState -Type $resourceType',
    'Get-DscResourceState -Type (Get-TypeName)',
    'Get-DscResourceState -Type',
    'Find-DscResource -Adapter registry',
    'Find-DscResource -Description registry',
    'Find-DscResource -Type -RequiredVersion',
    'Set-DscResourceState -File .\payload.json',
    'Get-DscConfig -Type registry',
    'Find-DscResource -Ty'
)) {
    $suggestions = @(Get-FixtureSuggestion -InputText $case -Types $types)
    if ($suggestions.Count -ne 0) {
        throw "Unexpected predictor suggestion(s) for negative case: $case"
    }
    $negativeCount++
}

$parserCount = 0
foreach ($case in @(
    @{ Name = 'json-array'; Input = '[{"type":"A/B"},{"type":"C/D"}]'; Expected = @('A/B', 'C/D') }
    @{ Name = 'json-object-results'; Input = '{"results":[{"type":"R/Z"},{"type":"A/B"}]}'; Expected = @('A/B', 'R/Z') }
    @{ Name = 'ndjson'; Input = "{`"type`":`"N/B`"}`n{`"type`":`"M/A`"}"; Expected = @('M/A', 'N/B') }
    @{ Name = 'malformed-ndjson-fails-closed'; Input = "{`"type`":`"N/B`"}`n{broken}"; Expected = @() }
    @{ Name = 'whitespace'; Input = '   '; Expected = @() }
)) {
    $actual = @($parseMethod.Invoke($null, @($case.Input)))
    if ($actual.Count -ne $case.Expected.Count -or ($actual -join '|') -cne ($case.Expected -join '|')) {
        throw "Unexpected parser result for $($case.Name): actual=[$($actual -join ',')] expected=[$($case.Expected -join ',')]"
    }
    $parserCount++
}

$eventSubscribersBefore = @(Get-EventSubscriber -Force)
$jobsBefore = @(Get-Job)
$dscUnavailableSuggestions = @(Get-FixtureSuggestion -InputText 'Get-DscResourceState -Type registry' -Types @())
$eventSubscribersAfter = @(Get-EventSubscriber -Force)
$jobsAfter = @(Get-Job)
if ($dscUnavailableSuggestions.Count -ne 0) {
    throw 'Unavailable dsc path did not fail closed.'
}
if ($eventSubscribersAfter.Count -ne $eventSubscribersBefore.Count) {
    throw 'Predictor unexpectedly created event subscribers.'
}
if ($jobsAfter.Count -ne $jobsBefore.Count) {
    throw 'Predictor unexpectedly created jobs.'
}

[pscustomobject]@{
    Passed        = $positiveCount + $negativeCount + $parserCount + 1
    Failed        = 0
    PositiveCases = $positiveCount
    NegativeCases = $negativeCount
    ParserCases   = $parserCount
} | ConvertTo-Json -Compress
