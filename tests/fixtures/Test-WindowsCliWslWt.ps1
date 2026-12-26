param(
    [Parameter(Mandatory)][string]$AssemblyPath,
    [Parameter(Mandatory)][string]$ModuleManifestPath
)

$ErrorActionPreference = 'Stop'
$env:PSModulePath = Join-Path $PSHOME 'Modules'
if ('WindowsCliPredictor.WindowsCliCommandPredictor' -as [type]) {
    throw 'Run this fixture in a fresh no-profile process without WindowsCliPredictor loaded.'
}

function Assert-Fixture {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        throw $Message
    }
}

$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("wincli-wsl-wt-" + [guid]::NewGuid().ToString('N'))
$fakeLocalAppData = Join-Path $tempRoot 'LocalAppData'
$fakeProgramData = Join-Path $tempRoot 'ProgramData'
$wtStateDir = Join-Path $fakeLocalAppData 'Packages' 'Microsoft.WindowsTerminal_8wekyb3d8bbwe' 'LocalState'
$wtFragmentDir = Join-Path $fakeLocalAppData 'Microsoft' 'Windows Terminal' 'Fragments' 'Contoso'
$workDir = Join-Path $tempRoot 'work'
$subDir = Join-Path $workDir 'dev project'

$savedLocalAppData = [Environment]::GetEnvironmentVariable('LOCALAPPDATA')
$savedProgramData = [Environment]::GetEnvironmentVariable('ProgramData')
$originalLocation = Get-Location

try {
    New-Item -ItemType Directory -Path $wtStateDir, $wtFragmentDir, $subDir -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $wtStateDir 'settings.json') -Value @'
{
  // comment allowed in WT settings.json
  "profiles": {
    "list": [
      { "name": "PowerShell" },
      { "name": "Ubuntu 24.04" },
      { "name": "Team's Dev Shell" }
    ]
  },
  "schemes": [
    { "name": "One Half Dark" },
    { "name": "Solarized Light" }
  ],
}
'@
    Set-Content -LiteralPath (Join-Path $wtFragmentDir 'extra.json') -Value @'
{
  "profiles": [
    { "name": "Fragment Shell" }
  ],
  "schemes": [
    { "name": "Fragment Theme" }
  ]
}
'@

    [Environment]::SetEnvironmentVariable('LOCALAPPDATA', $fakeLocalAppData)
    [Environment]::SetEnvironmentVariable('ProgramData', $fakeProgramData)

    $stagedModuleDir = Join-Path $tempRoot 'Shmuelie.Windows'
    Copy-Item -LiteralPath (Split-Path $ModuleManifestPath -Parent) -Destination $stagedModuleDir -Recurse -Force
    $binDir = Join-Path $stagedModuleDir 'bin'
    New-Item -ItemType Directory -Path $binDir -Force | Out-Null
    Copy-Item -LiteralPath $AssemblyPath -Destination (Join-Path $binDir 'WindowsCliPredictor.dll') -Force

    Import-Module (Join-Path $stagedModuleDir 'Shmuelie.Windows.psd1') -Force

    # Configure deterministic WSL distro override so tests don't depend on host WSL installations.
    $wslDiscoveryType = [WindowsCliPredictor.WindowsCliCommandPredictor].Assembly.GetType('WindowsCliPredictor.WslLocalDiscovery', $true)
    $providerProp = $wslDiscoveryType.GetProperty('DistributionsOverride', [Reflection.BindingFlags]'Static,NonPublic')
    $providerProp.SetValue($null, [string[]]@('Ubuntu-24.04', 'Debian', "Team's Distro"))
    [WindowsCliPredictor.WindowsCliCommandPredictor]::InvalidateCache()

    $predictor = [WindowsCliPredictor.WindowsCliCommandPredictor]::new()
    $client = [System.Management.Automation.Subsystem.Prediction.PredictionClient]::new(
        'WindowsCliFixture', [System.Management.Automation.Subsystem.Prediction.PredictionClientKind]::Terminal)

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

    function Wait-FixtureSuggestions {
        param([string]$InputText, [string]$Expected, [int]$TimeoutMs = 5000)
        $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
        do {
            $items = @(Get-FixtureSuggestions -InputText $InputText)
            if ($items -contains $Expected) {
                return $items
            }
            Start-Sleep -Milliseconds 40
        } while ([DateTime]::UtcNow -lt $deadline)
        return @(Get-FixtureSuggestions -InputText $InputText)
    }

    function Get-TabMatches {
        param([string]$Line)
        @((TabExpansion2 -InputScript $Line -CursorColumn $Line.Length).CompletionMatches |
            ForEach-Object { $_.CompletionText })
    }

    Set-Location -LiteralPath $workDir
    $passed = 0

    # 1. wsl distro discovery, fuzzy matching, quoting, and .exe alias
    $wslDistros = @(Wait-FixtureSuggestions -InputText 'wsl -d ' -Expected 'wsl -d Ubuntu-24.04')
    Assert-Fixture ($wslDistros -contains 'wsl -d Ubuntu-24.04') 'Expected Ubuntu-24.04 distro.'
    Assert-Fixture ($wslDistros -contains 'wsl -d Debian') 'Expected Debian distro.'
    Assert-Fixture ($wslDistros -contains "wsl -d 'Team''s Distro'") "Expected quoted distro, got: $($wslDistros -join ', ')"
    $wslFuzzy = @(Get-FixtureSuggestions -InputText 'wsl.exe --terminate 24')
    Assert-Fixture ($wslFuzzy -contains 'wsl.exe --terminate Ubuntu-24.04') "Expected fuzzy distro match, got: $($wslFuzzy -join ', ')"
    $passed++

    # 2. wsl flags, list sub-options, --shell-type, and -- / -e pass-through fail-closed
    $wslList = @(Get-TabMatches -Line 'wsl --list --')
    Assert-Fixture ($wslList -contains '--verbose' -and $wslList -contains '--running') "Expected list sub-flags, got: $($wslList -join ', ')"
    $wslShell = @(Get-TabMatches -Line 'wsl --shell-type ')
    Assert-Fixture ($wslShell -contains 'login' -and $wslShell -contains 'standard' -and $wslShell -contains 'none') 'Expected --shell-type values.'
    $wslAfterDash = @(Get-FixtureSuggestions -InputText 'wsl -d Debian -- ls -')
    $wslAfterExec = @(Get-FixtureSuggestions -InputText 'wsl -e bash -')
    Assert-Fixture ($wslAfterDash.Count -eq 0 -and $wslAfterExec.Count -eq 0) 'Must fail closed after -- and -e pass-through.'
    $passed++

    # 3. wt subcommands, profiles (settings + fragments), colorSchemes, quoting, and chained \; segments
    $wtProfiles = @(Wait-FixtureSuggestions -InputText 'wt new-tab -p ' -Expected 'wt new-tab -p PowerShell')
    Assert-Fixture ($wtProfiles -contains 'wt new-tab -p PowerShell') 'Expected PowerShell profile.'
    Assert-Fixture ($wtProfiles -contains "wt new-tab -p 'Ubuntu 24.04'") 'Expected quoted profile with space.'
    Assert-Fixture ($wtProfiles -contains "wt new-tab -p 'Team''s Dev Shell'") 'Expected quoted profile with apostrophe.'
    Assert-Fixture ($wtProfiles -contains "wt new-tab -p 'Fragment Shell'") 'Expected fragment profile.'
    $wtSchemes = @(Get-FixtureSuggestions -InputText 'wt.exe sp --colorScheme dark')
    Assert-Fixture ($wtSchemes -contains "wt.exe sp --colorScheme 'One Half Dark'") "Expected fuzzy scheme match, got: $($wtSchemes -join ', ')"
    $wtFragmentScheme = @(Get-TabMatches -Line 'wt nt --colorScheme Frag')
    Assert-Fixture ($wtFragmentScheme -contains "'Fragment Theme'") "Expected fragment scheme in TabExpansion2, got: $($wtFragmentScheme -join ', ')"
    $wtChained = @(Get-FixtureSuggestions -InputText "wt new-tab -p PowerShell ';' split-pane -p frag")
    Assert-Fixture ($wtChained -contains "wt new-tab -p PowerShell ';' split-pane -p 'Fragment Shell'") "Expected chained segment profile match, got: $($wtChained -join ', ')"
    $wtBacktickChained = @(Get-FixtureSuggestions -InputText 'wt new-tab -p PowerShell `; split-pane -p frag')
    Assert-Fixture ($wtBacktickChained -contains "wt new-tab -p PowerShell ``; split-pane -p 'Fragment Shell'") "Expected backtick-chained profile match, got: $($wtBacktickChained -join ', ')"
    $wtDir = @(Get-TabMatches -Line 'wt nt -d dev')
    Assert-Fixture ($wtDir -contains "'dev project\'") "Expected quoted directory tab completion for -d, got: $($wtDir -join ', ')"
    $wtSub = @(Get-TabMatches -Line 'wt spl')
    Assert-Fixture ($wtSub -contains 'split-pane') "Expected split-pane subcommand, got: $($wtSub -join ', ')"
    $passed++

    # 4. Missing settings / empty distros fail closed
    $providerProp.SetValue($null, [string[]]@())
    [Environment]::SetEnvironmentVariable('LOCALAPPDATA', (Join-Path $tempRoot 'missing'))
    [Environment]::SetEnvironmentVariable('ProgramData', (Join-Path $tempRoot 'missing'))
    [WindowsCliPredictor.WindowsCliCommandPredictor]::InvalidateCache()
    $wtTokens = $null; $wtErrors = $null
    $wtAst = ([System.Management.Automation.Language.Parser]::ParseInput('wt -p ', [ref]$wtTokens, [ref]$wtErrors)).EndBlock.Statements[0].PipelineElements[0]
    $wtMissing = @([WindowsCliPredictor.WindowsCliCommandPredictor]::CompleteNativeCommand('wt', '', $wtAst, 6, $workDir))
    $wslTokens = $null; $wslErrors = $null
    $wslAst = ([System.Management.Automation.Language.Parser]::ParseInput('wsl -d ', [ref]$wslTokens, [ref]$wslErrors)).EndBlock.Statements[0].PipelineElements[0]
    $wslMissing = @([WindowsCliPredictor.WindowsCliCommandPredictor]::CompleteNativeCommand('wsl', '', $wslAst, 7, $workDir))
    Assert-Fixture ($wtMissing.Count -eq 0 -and $wslMissing.Count -eq 0) 'Missing WT settings and empty WSL distros must fail closed.'
    $passed++

    [pscustomobject]@{
        Passed = $passed
        Failed = 0
    } | ConvertTo-Json -Compress
} finally {
    Set-Location -LiteralPath $originalLocation.ProviderPath -ErrorAction SilentlyContinue
    [Environment]::SetEnvironmentVariable('LOCALAPPDATA', $savedLocalAppData)
    [Environment]::SetEnvironmentVariable('ProgramData', $savedProgramData)
    Remove-Module Shmuelie.Windows -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
