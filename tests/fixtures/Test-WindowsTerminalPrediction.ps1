param(
    [Parameter(Mandatory)][string]$AssemblyPath,
    [Parameter(Mandatory)][string]$RootPath
)

$ErrorActionPreference = 'Stop'
$env:PSModulePath = Join-Path $PSHOME 'Modules'
$env:PATH = ''
if ('WindowsTerminalPredictor.WindowsTerminalCommandPredictor' -as [type]) {
    throw 'Run this fixture in a fresh no-profile process without a predictor loaded.'
}

$null = [Reflection.Assembly]::LoadFrom($AssemblyPath)
$predictorType = [WindowsTerminalPredictor.WindowsTerminalCommandPredictor]
$predictor = [WindowsTerminalPredictor.WindowsTerminalCommandPredictor]::new()
$flags = [Reflection.BindingFlags]'Static,NonPublic,Public'
$fetchProfiles = $predictorType.GetMethod('FetchProfileNames', $flags)
if ($null -eq $fetchProfiles) {
    throw 'FetchProfileNames was not found on the predictor type.'
}
$formatLiteral = $predictorType.GetMethod('FormatLiteralArgument', $flags)
if ($null -eq $formatLiteral) {
    throw 'FormatLiteralArgument was not found on the predictor type.'
}
$predictorIdField = $predictorType.GetField('PredictorId', [Reflection.BindingFlags]'Static,NonPublic')
if ($null -eq $predictorIdField) {
    throw 'PredictorId field not found.'
}
$predictorId = $predictorIdField.GetValue($null)
$client = [System.Management.Automation.Subsystem.Prediction.PredictionClient]::new(
    'WindowsTerminalFixture', [System.Management.Automation.Subsystem.Prediction.PredictionClientKind]::Terminal)
$onIdleBefore = @(Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -ErrorAction SilentlyContinue).Count
$registeredBefore = @((Get-PSSubsystem -Kind CommandPredictor).Implementations.Name | Where-Object { $_ -eq 'WindowsTerminal' }).Count
$passed = 0

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        throw $Message
    }
    $script:passed++
}

function Get-FixtureSuggestions {
    param(
        [string]$InputText,
        [WindowsTerminalPredictor.WindowsTerminalCommandPredictor]$PredictorInstance,
        [int]$TimeoutMs = 5000
    )

    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($InputText, [ref]$tokens, [ref]$errors)
    $context = [System.Management.Automation.Subsystem.Prediction.PredictionContext]::new($ast, $tokens)
    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    $suggestions = @()
    do {
        $package = $PredictorInstance.GetSuggestion($client, $context, [Threading.CancellationToken]::None)
        if ($null -eq $package.SuggestionEntries) {
            $suggestions = @()
        } else {
            $suggestions = @($package.SuggestionEntries |
                ForEach-Object { $_.SuggestionText } |
                Where-Object { -not [string]::IsNullOrEmpty($_) })
        }
        if ($suggestions.Count -gt 0 -or [DateTime]::UtcNow -gt $deadline) {
            return $suggestions
        }
        Start-Sleep -Milliseconds 25
    } while ($true)
}

$null = New-Item -ItemType Directory -Path $RootPath -Force
$localAppData = Join-Path $RootPath 'LocalAppData'
$programData = Join-Path $RootPath 'ProgramData'
$settingsDir = Join-Path $localAppData 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState'
$localFragmentDir = Join-Path $localAppData 'Microsoft\Windows Terminal\Fragments\LocalFixture'
$programFragmentDir = Join-Path $programData 'Microsoft\Windows Terminal\Fragments\ProgramFixture'
foreach ($dir in @($settingsDir, $localFragmentDir, $programFragmentDir)) {
    $null = New-Item -ItemType Directory -Path $dir -Force
}

Set-Content -LiteralPath (Join-Path $settingsDir 'settings.json') -Value @'
{
  // comments and trailing commas must parse
  "profiles": {
    "list": [
      { "name": "PowerShell 7", "guid": "{11111111-1111-1111-1111-111111111111}" },
      { "name": "Developer (VS)", "guid": "{22222222-2222-2222-2222-222222222222}" },
      { "name": "Don't \"quote\" me", "guid": "{33333333-3333-3333-3333-333333333333}" },
      { "name": "Dollar $profile", "guid": "{44444444-4444-4444-4444-444444444444}" },
    ],
  },
}
'@
Set-Content -LiteralPath (Join-Path $localFragmentDir 'local.json') -Value @'
{
  "profiles": [
    { "name": "Fragment Local", "guid": "{aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa}" }
  ]
}
'@
Set-Content -LiteralPath (Join-Path $programFragmentDir 'program.json') -Value @'
{
  "profiles": [
    { "name": "Fragment Shared", "guid": "{bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb}" }
  ]
}
'@

$savedLocalAppData = $env:LOCALAPPDATA
$savedProgramData = $env:ProgramData
try {
    $env:LOCALAPPDATA = $localAppData
    $env:ProgramData = $programData

    Assert-True ($predictor.Id -eq $predictorId) 'Predictor Id did not match PredictorId single source.'
    Assert-True ($predictor.Name -eq 'WindowsTerminal') 'Predictor name changed.'
    Assert-True ($registeredBefore -eq 0) 'Assembly-only fixture should not register a subsystem predictor.'

    $settingsOnly = @($fetchProfiles.Invoke($null, @($false)))
    $withFragments = @($fetchProfiles.Invoke($null, @($true)))

    Assert-True ($settingsOnly.Count -eq 4) 'Expected 4 settings profile names.'
    Assert-True ($settingsOnly -contains 'PowerShell 7') 'Settings profile names missing PowerShell.'
    Assert-True ($withFragments.Count -eq 6) 'Expected settings plus fragment profile names.'
    Assert-True ($withFragments -contains 'Fragment Local' -and $withFragments -contains 'Fragment Shared') 'Fragment discovery failed.'

    $quoted = [string]$formatLiteral.Invoke($null, @("Don't ""quote"" me"))
    Assert-True ($quoted -eq "'Don''t ""quote"" me'") 'FormatLiteralArgument did not single-quote embedded apostrophes.'
    $dollarQuoted = [string]$formatLiteral.Invoke($null, @('Dollar $profile'))
    Assert-True ($dollarQuoted -eq '''Dollar $profile''') 'FormatLiteralArgument should quote dollar-containing names.'

    $shellSuggestions = Get-FixtureSuggestions -InputText 'Get-WindowsTerminalProfile -Name shell' -PredictorInstance $predictor
    Assert-True ($shellSuggestions -contains "Get-WindowsTerminalProfile -Name 'PowerShell 7'") 'Substring matching for -Name parameter failed.'

    $positionalSuggestions = Get-FixtureSuggestions -InputText 'Get-WindowsTerminalProfile velop' -PredictorInstance $predictor
    Assert-True ($positionalSuggestions -contains "Get-WindowsTerminalProfile 'Developer (VS)'") 'Positional Name fuzzy matching failed.'

    $withoutFragments = Get-FixtureSuggestions -InputText 'Get-WindowsTerminalProfile -Name fragment' -PredictorInstance $predictor -TimeoutMs 750
    Assert-True ($withoutFragments.Count -eq 0) 'Fragment suggestions leaked without -IncludeFragments.'

    $withFragmentSuggestions = Get-FixtureSuggestions -InputText 'Get-WindowsTerminalProfile -IncludeFragments -Name fragment' -PredictorInstance $predictor
    Assert-True ($withFragmentSuggestions -contains "Get-WindowsTerminalProfile -IncludeFragments -Name 'Fragment Local'") 'Local fragment suggestion missing with -IncludeFragments.'
    Assert-True ($withFragmentSuggestions -contains "Get-WindowsTerminalProfile -IncludeFragments -Name 'Fragment Shared'") 'Shared fragment suggestion missing with -IncludeFragments.'

    $quoteSuggestions = Get-FixtureSuggestions -InputText "Get-WindowsTerminalProfile -Name don" -PredictorInstance $predictor
    Assert-True ($quoteSuggestions -contains "Get-WindowsTerminalProfile -Name 'Don''t ""quote"" me'") 'Quoted suggestion formatting changed.'

    @(Get-FixtureSuggestions -InputText 'Get-WindowsTerminalProfile -Id {11111111-1111-1111-1111-111111111111}' -PredictorInstance $predictor -TimeoutMs 750).Count |
        ForEach-Object { Assert-True ($_ -eq 0) 'Predictor must fail closed for -Id parameter values.' }
    @(Get-FixtureSuggestions -InputText 'Get-WindowsTerminalProfile -Name (Get-Date)' -PredictorInstance $predictor -TimeoutMs 750).Count |
        ForEach-Object { Assert-True ($_ -eq 0) 'Predictor must fail closed for non-literal expressions.' }
    @(Get-FixtureSuggestions -InputText 'Get-WindowsTerminalProfile -Verbose' -PredictorInstance $predictor -TimeoutMs 750).Count |
        ForEach-Object { Assert-True ($_ -eq 0) 'Predictor must fail closed for unsupported parameter slots.' }

    $env:LOCALAPPDATA = Join-Path $RootPath 'MissingLocal'
    $env:ProgramData = Join-Path $RootPath 'MissingProgram'
    $predictorType::InvalidateCache()
    $missingSuggestions = Get-FixtureSuggestions -InputText 'Get-WindowsTerminalProfile -Name shell' -PredictorInstance ([WindowsTerminalPredictor.WindowsTerminalCommandPredictor]::new()) -TimeoutMs 750
    Assert-True ($missingSuggestions.Count -eq 0) 'Predictor must fail closed when no settings.json is available.'
}
finally {
    $env:LOCALAPPDATA = $savedLocalAppData
    $env:ProgramData = $savedProgramData
}

$onIdleAfter = @(Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -ErrorAction SilentlyContinue).Count
Assert-True ($onIdleBefore -eq $onIdleAfter) 'Predictor fixture changed PowerShell.OnIdle subscriptions.'
Assert-True (@((Get-PSSubsystem -Kind CommandPredictor).Implementations.Name | Where-Object { $_ -eq 'WindowsTerminal' }).Count -eq 0) 'Assembly-only predictor fixture registered a subsystem predictor.'

[pscustomobject]@{
    Passed = $passed
    Failed = 0
    ProfilesWithoutFragments = $settingsOnly.Count
    ProfilesWithFragments = $withFragments.Count
} | ConvertTo-Json -Compress
