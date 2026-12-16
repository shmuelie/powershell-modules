param(
    [Parameter(Mandatory)][string]$AssemblyPath
)

$ErrorActionPreference = 'Stop'
$env:PSModulePath = Join-Path $PSHOME 'Modules'
$env:PATH = ''
if ('DotNetToolPredictor.DotNetToolCommandPredictor' -as [type]) {
    throw 'Run this fixture in a fresh no-profile process without a predictor loaded.'
}

$null = [Reflection.Assembly]::LoadFrom($AssemblyPath)
$predictorType = [DotNetToolPredictor.DotNetToolCommandPredictor]
$flags = [Reflection.BindingFlags]'Instance,NonPublic'
$globalCache = $predictorType.GetField('_globalPackageIds', $flags)
$localCache = $predictorType.GetField('_localPackageIds', $flags)
$globalTicks = $predictorType.GetField('_globalCacheTimeTicks', $flags)
$localTicks = $predictorType.GetField('_localCacheTimeTicks', $flags)
$localDirectory = $predictorType.GetField('_localCacheDirectory', $flags)
$targetCwd = $predictorType.GetField('_targetCwd', $flags)
$cachedCwd = $predictorType.GetField('_cachedWorkingDirectory', $flags)
$globalRefreshing = $predictorType.GetField('_globalRefreshing', $flags)
$localRefreshing = $predictorType.GetField('_localRefreshing', $flags)
$client = [System.Management.Automation.Subsystem.Prediction.PredictionClient]::new(
    'DotNetToolFixture',
    [System.Management.Automation.Subsystem.Prediction.PredictionClientKind]::Terminal)

function Get-FixtureSuggestion {
    param(
        [string]$InputText,
        [AllowNull()][string[]]$GlobalPackages,
        [AllowNull()][string[]]$LocalPackages,
        [string]$WorkingDirectory = 'D:\fixture\repo'
    )

    $predictor = [DotNetToolPredictor.DotNetToolCommandPredictor]::new()
    $cacheTicks = [DateTime]::UtcNow.Ticks
    $globalCache.SetValue($predictor, $GlobalPackages)
    $localCache.SetValue($predictor, $LocalPackages)
    $globalTicks.SetValue($predictor, $cacheTicks)
    $localTicks.SetValue($predictor, $cacheTicks)
    $localDirectory.SetValue($predictor, $WorkingDirectory)
    $targetCwd.SetValue($predictor, $WorkingDirectory)
    $cachedCwd.SetValue($predictor, $WorkingDirectory)

    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($InputText, [ref]$tokens, [ref]$errors)
    $context = [System.Management.Automation.Subsystem.Prediction.PredictionContext]::new($ast, $tokens)
    $package = $predictor.GetSuggestion($client, $context, [Threading.CancellationToken]::None)

    if ($globalRefreshing.GetValue($predictor) -ne 0 -or $localRefreshing.GetValue($predictor) -ne 0) {
        throw 'Prediction unexpectedly started a background refresh.'
    }

    foreach ($entry in $package.SuggestionEntries) {
        $entry.SuggestionText
    }
}

function Assert-LiteralSuggestion {
    param(
        [string]$Suggestion,
        [string]$Prefix,
        [string]$PackageId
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
        throw "Suggestion did not parse as one pipeline: $Suggestion ($errors)"
    }

    $command = $ast.EndBlock.Statements[0].PipelineElements[0]
    if ($command -isnot [System.Management.Automation.Language.CommandAst] -or
        $command.CommandElements.Count -lt 2 -or
        $command.Redirections.Count -ne 0) {
        throw "Suggestion did not parse as one command: $Suggestion"
    }

    $argument = Get-SuggestionPackageArgument -Suggestion $Suggestion
    if ($argument -isnot [System.Management.Automation.Language.StringConstantExpressionAst] -or
        $argument.Value -cne $PackageId -or
        $argument.StringConstantType -notin @('BareWord', 'SingleQuoted')) {
        throw "Suggestion changed package literal: $Suggestion"
    }
}

function Get-SuggestionPackageArgument {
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
    if ($command -isnot [System.Management.Automation.Language.CommandAst] -or
        $command.CommandElements.Count -lt 2 -or
        $command.Redirections.Count -ne 0) {
        return $null
    }

    $lastElement = $command.CommandElements[-1]
    if ($lastElement -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
        return $lastElement
    }

    if ($lastElement -is [System.Management.Automation.Language.CommandParameterAst]) {
        return $lastElement.Argument
    }

    return $null
}

$globalPackages = @(
    'dotnet-ef'
    'dotnet-outdated'
    "dotnet tool"
    "dotnet'tool"
    'dotnet-aspire'
)
$localPackages = @(
    'local-tool'
    'local-ef-helper'
    'local updater'
)

$literalCases = 0
foreach ($case in @(
    @{ InputText = 'Update-DotNetTool ef'; Prefix = 'Update-DotNetTool '; Package = 'dotnet-ef'; Scope = 'Global' }
    @{ InputText = 'update-dotnettool -na ef'; Prefix = 'update-dotnettool -na '; Package = 'dotnet-ef'; Scope = 'Global' }
    @{ InputText = 'Update-DotNetTool -Name dotnet'; Prefix = 'Update-DotNetTool -Name '; Package = "dotnet'tool"; Scope = 'Global' }
    @{ InputText = 'Update-DotNetTool -Name:dotnet'; Prefix = 'Update-DotNetTool -Name:'; Package = "dotnet'tool"; Scope = 'Global' }
    @{ InputText = 'Update-DotNetTool dotnet'; Prefix = 'Update-DotNetTool '; Package = 'dotnet tool'; Scope = 'Global' }
    @{ InputText = 'Update-DotNetTool -Local ef'; Prefix = 'Update-DotNetTool -Local '; Package = 'local-ef-helper'; Scope = 'Local' }
    @{ InputText = 'Update-DotNetTool -Local -Name local'; Prefix = 'Update-DotNetTool -Local -Name '; Package = 'local updater'; Scope = 'Local' }
    @{ InputText = 'Uninstall-DotNetTool aspire'; Prefix = 'Uninstall-DotNetTool '; Package = 'dotnet-aspire'; Scope = 'Global' }
)) {
    $suggestions = @(Get-FixtureSuggestion $case.InputText $globalPackages $localPackages)
    $match = $suggestions | Where-Object {
        $argument = Get-SuggestionPackageArgument -Suggestion $_
        $argument -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
        $argument.Value -eq $case.Package
    } | Select-Object -First 1

    if (-not $match) {
        throw "Missing suggestion for '$($case.InputText)' => '$($case.Package)'"
    }

    Assert-LiteralSuggestion -Suggestion $match -Prefix $case.Prefix -PackageId $case.Package
    $literalCases++
}

$negativeCases = 0
foreach ($inputText in @(
    'Update-DotNetTool -Na',
    'Update-DotNetTool -ErrorAction St',
    'Update-DotNetTool -Name $(Get-Item)',
    'Update-DotNetTool -InputObject tool',
    'Update-DotNetTool -Local:$false local',
    'Uninstall-DotNetTool -WhatIf',
    'Get-DotNetTool dotnet-ef',
    'Update-DotNetTool'
)) {
    $suggestions = @(Get-FixtureSuggestion $inputText $globalPackages $localPackages)
    if ($suggestions.Count -ne 0) {
        throw "Unexpected suggestion for negative case '$inputText'."
    }

    $negativeCases++
}

$quoted = @(Get-FixtureSuggestion 'Update-DotNetTool dotnet' $globalPackages $localPackages) |
    Where-Object { $_ -eq "Update-DotNetTool 'dotnet tool'" }
if ($quoted.Count -ne 1) {
    throw 'Expected a single safely quoted suggestion for dotnet tool.'
}

$escaped = @(Get-FixtureSuggestion 'Update-DotNetTool -Name:dotnet' $globalPackages $localPackages) |
    Where-Object { $_ -eq "Update-DotNetTool -Name:'dotnet''tool'" }
if ($escaped.Count -ne 1) {
    throw 'Expected a single safely escaped suggestion for dotnet''tool.'
}

$predictor = [DotNetToolPredictor.DotNetToolCommandPredictor]::new()
$globalTicks.SetValue($predictor, [DateTime]::UtcNow.Ticks)
$localTicks.SetValue($predictor, [DateTime]::UtcNow.Ticks)
$instanceProperty = $predictorType.GetProperty('Instance', [Reflection.BindingFlags]'Static,NonPublic')
$instanceProperty.SetValue($null, $predictor)
[DotNetToolPredictor.DotNetToolCommandPredictor]::InvalidateCache()
$instanceProperty.SetValue($null, $null)
$invalidateCases = if (
    $globalTicks.GetValue($predictor) -eq [datetime]::MinValue.Ticks -and
    $localTicks.GetValue($predictor) -eq [datetime]::MinValue.Ticks
) { 1 } else { throw 'InvalidateCache did not reset cache timestamps.' }

[pscustomobject]@{
    Passed = $literalCases + $negativeCases + $invalidateCases
    Failed = 0
    LiteralCases = $literalCases
    NegativeCases = $negativeCases
    InvalidateCases = $invalidateCases
} | ConvertTo-Json -Compress
