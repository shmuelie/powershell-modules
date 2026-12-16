param(
    [Parameter(Mandatory)][string]$AssemblyPath
)

$ErrorActionPreference = 'Stop'
$env:PSModulePath = Join-Path $PSHOME 'Modules'
if ('VsCodePredictor.VsCodeCommandPredictor' -as [type]) {
    throw 'Run this fixture in a fresh no-profile process without a predictor loaded.'
}

$null = [Reflection.Assembly]::LoadFrom($AssemblyPath)
$predictor = [VsCodePredictor.VsCodeCommandPredictor]::new()
$predictorType = [VsCodePredictor.VsCodeCommandPredictor]
$flags = [Reflection.BindingFlags]'Instance,NonPublic'
$profilesField = $predictorType.GetField('_cachedProfiles', $flags)
$extensionsField = $predictorType.GetField('_cachedExtensionsByProfile', $flags)
$cacheTicksField = $predictorType.GetField('_cacheTimeTicks', $flags)
$refreshingField = $predictorType.GetField('_refreshing', $flags)
$client = [System.Management.Automation.Subsystem.Prediction.PredictionClient]::new(
    'VsCodeLiteralFixture', [System.Management.Automation.Subsystem.Prediction.PredictionClientKind]::Terminal)

function Set-FixtureCache {
    param(
        [AllowNull()][string[]]$Profiles,
        [AllowNull()][System.Collections.Generic.Dictionary[string, string[]]]$ExtensionsByProfile
    )

    $profilesField.SetValue($predictor, $Profiles)
    $extensionsField.SetValue($predictor, $ExtensionsByProfile)
    $cacheTicksField.SetValue($predictor, [DateTime]::UtcNow.Ticks)
}

function Reset-FixtureCache {
    $profilesField.SetValue($predictor, $null)
    $extensionsField.SetValue($predictor, $null)
    $cacheTicksField.SetValue($predictor, [DateTime]::MinValue.Ticks)
}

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

function Assert-Fixture {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        throw $Message
    }
}

function Wait-FixtureSuggestions {
    param(
        [string]$InputText,
        [string]$ExpectedSubstring,
        [int]$TimeoutMs = 7000
    )

    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    do {
        $suggestions = @(Get-FixtureSuggestions -InputText $InputText)
        if ($suggestions -match [regex]::Escape($ExpectedSubstring)) {
            return $suggestions
        }

        Start-Sleep -Milliseconds 50
    } while ([DateTime]::UtcNow -lt $deadline)

    return @()
}

$casesPassed = 0

$cache = [System.Collections.Generic.Dictionary[string, string[]]]::new([StringComparer]::OrdinalIgnoreCase)
$cache[[string]::Empty] = @(
    'ms-dotnettools.csharp'
    'ms-python.python'
    'ms-vscode.powershell'
)
$cache['Backend Team'] = @(
    'contoso.backend-tools'
    'ms-dotnettools.csharp'
)
Set-FixtureCache -Profiles @(
    'Default'
    'Backend Team'
    "Team's Profile"
) -ExtensionsByProfile $cache

$literalCases = @(
    @{
        Input = 'Start-VsCode -Profile back'
        Expect = "Start-VsCode -Profile 'Backend Team'"
    }
    @{
        Input = "Start-VsCodeChat -Profile tea"
        Expect = "Start-VsCodeChat -Profile 'Team''s Profile'"
    }
    @{
        Input = 'Uninstall-VsCodeExtension -Id sharp'
        Expect = 'Uninstall-VsCodeExtension -Id ms-dotnettools.csharp'
    }
    @{
        Input = 'Uninstall-VsCodeExtension csharp'
        Expect = 'Uninstall-VsCodeExtension ms-dotnettools.csharp'
    }
    @{
        Input = "Update-VsCodeExtension -Profile 'Backend Team' -Id back"
        Expect = 'Update-VsCodeExtension -Profile ''Backend Team'' -Id contoso.backend-tools'
    }
    @{
        Input = 'sTaRt-VsCoDe -PrOfIlE bac'
        Expect = 'sTaRt-VsCoDe -PrOfIlE ''Backend Team'''
    }
)

foreach ($testCase in $literalCases) {
    $suggestions = @(Get-FixtureSuggestions -InputText $testCase.Input)
    Assert-Fixture ($suggestions -contains $testCase.Expect) "Missing suggestion '$($testCase.Expect)' for '$($testCase.Input)'. Got: $($suggestions -join ', ')"
    $casesPassed++
}

$negativeCases = @(
    'Start-VsCode -Path src'
    'Start-VsCode -Pro'
    'Update-VsCodeExtension -Profile $profile -Id csharp'
    'Uninstall-VsCodeExtension -InputObject $extension'
    'Get-VsCodeExtension csharp'
)
foreach ($inputText in $negativeCases) {
    $suggestions = @(Get-FixtureSuggestions -InputText $inputText)
    Assert-Fixture ($suggestions.Count -eq 0) "Expected no suggestions for '$inputText'. Got: $($suggestions -join ', ')"
    $casesPassed++
}

# Verify asynchronous cache refresh from platform-local storage.json and profile-scoped extension lists.
$sandboxRoot = Join-Path ([System.IO.Path]::GetDirectoryName($AssemblyPath)) "vscode-predictor-fixture-$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $sandboxRoot -Force | Out-Null
$originalEnv = @{
    APPDATA = $env:APPDATA
    HOME = $env:HOME
    XDG_CONFIG_HOME = $env:XDG_CONFIG_HOME
    PATH = $env:PATH
}

try {
    $storagePath = $null
    if ($IsWindows) {
        $appData = Join-Path $sandboxRoot 'AppData'
        $env:APPDATA = $appData
        $storagePath = Join-Path $appData 'Code\User\globalStorage\storage.json'
    } elseif ($IsMacOS) {
        $home = Join-Path $sandboxRoot 'home'
        $env:HOME = $home
        $storagePath = Join-Path $home 'Library/Application Support/Code/User/globalStorage/storage.json'
    } else {
        $home = Join-Path $sandboxRoot 'home'
        $configRoot = Join-Path $sandboxRoot 'xdg-config'
        $env:HOME = $home
        $env:XDG_CONFIG_HOME = $configRoot
        $storagePath = Join-Path $configRoot 'Code/User/globalStorage/storage.json'
    }

    New-Item -ItemType Directory -Path ([System.IO.Path]::GetDirectoryName($storagePath)) -Force | Out-Null
    Set-Content -LiteralPath $storagePath -Encoding utf8 -Value @'
{
  "userDataProfiles": [
    { "name": "Backend Team" },
    { "name": "QA Team" }
  ]
}
'@

    $codeBin = Join-Path $sandboxRoot 'bin'
    New-Item -ItemType Directory -Path $codeBin -Force | Out-Null
    if ($IsWindows) {
        Set-Content -LiteralPath (Join-Path $codeBin 'code.cmd') -Encoding ascii -Value @'
@echo off
set "profileArg="
:scan
if "%~1"=="" goto emit
if /i "%~1"=="--profile" (
    set "profileArg=%~2"
    goto emit
)
shift
goto scan
:emit
if /i "%profileArg%"=="Backend Team" (
    echo contoso.backend-tools@2.0.0
    echo ms-dotnettools.csharp@3.0.0
) else (
    echo ms-python.python@1.2.3
    echo ms-dotnettools.csharp@3.0.0
)
exit /b 0
'@
    } else {
        $codePath = Join-Path $codeBin 'code'
        Set-Content -LiteralPath $codePath -Encoding utf8 -Value @'
#!/usr/bin/env sh
case " $* " in
  *" --profile Backend Team "*)
    echo "contoso.backend-tools@2.0.0"
    echo "ms-dotnettools.csharp@3.0.0"
    ;;
  *)
    echo "ms-python.python@1.2.3"
    echo "ms-dotnettools.csharp@3.0.0"
    ;;
esac
exit 0
'@
        & /bin/chmod +x $codePath
    }

    $env:PATH = "$codeBin$([IO.Path]::PathSeparator)$($env:PATH)"
    Reset-FixtureCache

    $profileSuggestions = Wait-FixtureSuggestions -InputText 'Start-VsCode -Profile qa' -ExpectedSubstring "Start-VsCode -Profile 'QA Team'"
    Assert-Fixture ($profileSuggestions -contains "Start-VsCode -Profile 'QA Team'") "Asynchronous profile refresh did not surface QA Team. Got: $($profileSuggestions -join ', ')"
    $casesPassed++

    $extensionSuggestions = Wait-FixtureSuggestions -InputText "Update-VsCodeExtension -Profile 'Backend Team' -Id back" -ExpectedSubstring 'contoso.backend-tools'
    Assert-Fixture ($extensionSuggestions -contains "Update-VsCodeExtension -Profile 'Backend Team' -Id contoso.backend-tools") "Profile-scoped extension refresh did not surface backend extension. Got: $($extensionSuggestions -join ', ')"
    Assert-Fixture (-not ($extensionSuggestions -contains "Update-VsCodeExtension -Profile 'Backend Team' -Id ms-python.python")) 'Profile-scoped extension suggestions leaked default-profile extension IDs.'
    $casesPassed++

    Assert-Fixture ($refreshingField.GetValue($predictor) -in 0, 1) 'Unexpected refreshing state value.'
} finally {
    foreach ($name in $originalEnv.Keys) {
        [System.Environment]::SetEnvironmentVariable($name, $originalEnv[$name])
    }

    if (Test-Path -LiteralPath $sandboxRoot) {
        Remove-Item -LiteralPath $sandboxRoot -Recurse -Force -ErrorAction Stop
    }
}

[pscustomobject]@{
    Passed = $casesPassed
    Failed = 0
} | ConvertTo-Json -Compress
