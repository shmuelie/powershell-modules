param(
    [Parameter(Mandatory)][string]$AssemblyPath,
    [Parameter(Mandatory)][string]$ModuleManifestPath
)

$ErrorActionPreference = 'Stop'
$env:PSModulePath = Join-Path $PSHOME 'Modules'
if ('UtilitiesCliPredictor.UtilitiesCliCommandPredictor' -as [type]) {
    throw 'Run this fixture in a fresh no-profile process without UtilitiesCliPredictor loaded.'
}

function Assert-Fixture {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        throw $Message
    }
}

$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("tar-curl-fixture-" + [guid]::NewGuid().ToString('N'))
$workDir = Join-Path $tempRoot 'work'
$extractDir = Join-Path $workDir 'out dir'
$originalLocation = Get-Location

try {
    New-Item -ItemType Directory -Path $extractDir -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $workDir 'release.tar.gz') -Value 'archive'
    Set-Content -LiteralPath (Join-Path $workDir 'my backup.tgz') -Value 'archive'
    Set-Content -LiteralPath (Join-Path $workDir 'payload.json') -Value '{}'
    Set-Content -LiteralPath (Join-Path $workDir 'notes.txt') -Value 'text'

    $stagedModuleDir = Join-Path $tempRoot 'Shmuelie.Utilities'
    Copy-Item -LiteralPath (Split-Path $ModuleManifestPath -Parent) -Destination $stagedModuleDir -Recurse -Force
    $binDir = Join-Path $stagedModuleDir 'bin'
    New-Item -ItemType Directory -Path $binDir -Force | Out-Null
    Copy-Item -LiteralPath $AssemblyPath -Destination (Join-Path $binDir 'UtilitiesCliPredictor.dll') -Force

    Import-Module (Join-Path $stagedModuleDir 'Shmuelie.Utilities.psd1') -Force

    $predictor = [UtilitiesCliPredictor.UtilitiesCliCommandPredictor]::new()
    $client = [System.Management.Automation.Subsystem.Prediction.PredictionClient]::new(
        'TarCurlFixture', [System.Management.Automation.Subsystem.Prediction.PredictionClientKind]::Terminal)

    function Get-FixtureSuggestions {
        param([string]$InputText)
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($InputText, [ref]$tokens, [ref]$errors)
        $context = [System.Management.Automation.Subsystem.Prediction.PredictionContext]::new($ast, $tokens)
        $package = $predictor.GetSuggestion($client, $context, [Threading.CancellationToken]::None)
        @(
            $package.SuggestionEntries |
                Where-Object { $null -ne $_ -and -not [string]::IsNullOrWhiteSpace($_.SuggestionText) } |
                ForEach-Object { $_.SuggestionText }
        )
    }

    function Get-TabMatches {
        param([string]$Line)
        @((TabExpansion2 -InputScript $Line -CursorColumn $Line.Length).CompletionMatches |
            ForEach-Object { $_.CompletionText })
    }

    Set-Location -LiteralPath $workDir
    $passed = 0

    # 1. tar flags, bundled -xzf archive completion (archives prioritized, spaces quoted), -C directory completion, --format
    $tarFlags = @(Get-FixtureSuggestions -InputText 'tar --str')
    Assert-Fixture ($tarFlags -contains 'tar --strip-components') "Expected --strip-components, got: $($tarFlags -join ', ')"
    $tarBundled = @(Get-TabMatches -Line 'tar -xzf ')
    Assert-Fixture ($tarBundled.Count -ge 2) 'Expected archive files after bundled -xzf.'
    Assert-Fixture ($tarBundled[0] -eq "'my backup.tgz'" -or $tarBundled[0] -eq 'release.tar.gz') "Expected archive prioritized first, got: $($tarBundled -join ', ')"
    Assert-Fixture ($tarBundled -contains "'my backup.tgz'" -and $tarBundled -contains 'release.tar.gz') 'Expected quoted and plain archive names.'
    $tarDir = @(Get-TabMatches -Line 'tar.exe -xf release.tar.gz -C out')
    Assert-Fixture ($tarDir -contains "'out dir\'") "Expected quoted directory for -C, got: $($tarDir -join ', ')"
    $tarFmt = @(Get-FixtureSuggestions -InputText 'tar --format ')
    Assert-Fixture ($tarFmt -contains 'tar --format pax' -and $tarFmt -contains 'tar --format zip') 'Expected --format archive values.'
    $tarFmtEq = @(Get-FixtureSuggestions -InputText 'tar --format=gn')
    Assert-Fixture ($tarFmtEq -contains 'tar --format=gnutar') "Expected --format=gnutar, got: $($tarFmtEq -join ', ')"
    $passed++

    # 2. curl flags, HTTP methods, quoted headers, @file payload completion, and credential fail-closed
    $curlMethods = @(Get-FixtureSuggestions -InputText 'curl -X PO')
    Assert-Fixture ($curlMethods -contains 'curl -X POST') "Expected POST method, got: $($curlMethods -join ', ')"
    $curlMethodTab = @(Get-TabMatches -Line 'curl.exe --request ')
    Assert-Fixture ($curlMethodTab -contains 'GET' -and $curlMethodTab -contains 'DELETE') 'Expected HTTP verbs in TabExpansion2.'
    $curlHeaders = @(Get-FixtureSuggestions -InputText 'curl -H content')
    Assert-Fixture ($curlHeaders -contains "curl -H 'Content-Type: application/json'") "Expected quoted header, got: $($curlHeaders -join ', ')"
    $curlPayload = @(Get-TabMatches -Line "curl --json '@pay")
    Assert-Fixture ($curlPayload -contains "'@payload.json'") "Expected quoted '@payload.json' completion, got: $($curlPayload -join ', ')"
    $curlCredPred = @(Get-FixtureSuggestions -InputText 'curl -u ')
    $curlBearerPred = @(Get-FixtureSuggestions -InputText 'curl --oauth2-bearer ')
    $cTokens = $null; $cErrors = $null
    $cAst = ([System.Management.Automation.Language.Parser]::ParseInput('curl -u ', [ref]$cTokens, [ref]$cErrors)).EndBlock.Statements[0].PipelineElements[0]
    $curlCredTab = @([UtilitiesCliPredictor.UtilitiesCliCommandPredictor]::CompleteNativeCommand('curl', '', $cAst, 8, $workDir))
    Assert-Fixture ($curlCredPred.Count -eq 0 -and $curlBearerPred.Count -eq 0 -and $curlCredTab.Count -eq 0) 'curl credential slots must fail closed.'
    $passed++

    [pscustomobject]@{
        Passed = $passed
        Failed = 0
    } | ConvertTo-Json -Compress
} finally {
    Set-Location -LiteralPath $originalLocation.ProviderPath -ErrorAction SilentlyContinue
    Remove-Module Shmuelie.Utilities -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
