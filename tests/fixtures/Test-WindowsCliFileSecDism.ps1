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

$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("wincli-file-sec-dism-" + [guid]::NewGuid().ToString('N'))
$workDir = Join-Path $tempRoot 'work'
$srcDir = Join-Path $workDir 'src folder'
$originalLocation = Get-Location

try {
    New-Item -ItemType Directory -Path $srcDir -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $workDir 'sample.bin') -Value 'data'

    $stagedModuleDir = Join-Path $tempRoot 'Shmuelie.Windows'
    Copy-Item -LiteralPath (Split-Path $ModuleManifestPath -Parent) -Destination $stagedModuleDir -Recurse -Force
    $binDir = Join-Path $stagedModuleDir 'bin'
    New-Item -ItemType Directory -Path $binDir -Force | Out-Null
    Copy-Item -LiteralPath $AssemblyPath -Destination (Join-Path $binDir 'WindowsCliPredictor.dll') -Force

    Import-Module (Join-Path $stagedModuleDir 'Shmuelie.Windows.psd1') -Force

    $predictor = [WindowsCliPredictor.WindowsCliCommandPredictor]::new()
    $client = [System.Management.Automation.Subsystem.Prediction.PredictionClient]::new(
        'WinFileSecDismFixture', [System.Management.Automation.Subsystem.Prediction.PredictionClientKind]::Terminal)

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

    # 1. robocopy directory slots (no trailing backslash trap), /COPY: / /DCOPY: values, and switches
    $rcDir = @(Get-TabMatches -Line 'robocopy src')
    Assert-Fixture ($rcDir -contains "'src folder'") "Expected quoted dir without trailing backslash, got: $($rcDir -join ', ')"
    $rcCopy = @(Get-FixtureSuggestions -InputText 'robocopy src dst /COPY:DATS')
    Assert-Fixture ($rcCopy -contains 'robocopy src dst /COPY:DATS' -and $rcCopy -contains 'robocopy src dst /COPY:DATSOU') "Expected /COPY: values, got: $($rcCopy -join ', ')"
    $rcSwitch = @(Get-TabMatches -Line 'robocopy.exe src dst /MI')
    Assert-Fixture ($rcSwitch -contains '/MIR') 'Expected /MIR switch.'
    $passed++

    # 2. icacls switches, principals, and safely quoted permission/inheritance masks with parentheses
    $icPrin = @(Get-TabMatches -Line 'icacls sample.bin /grant Users')
    Assert-Fixture ($icPrin -contains 'BUILTIN\Users:') "Expected BUILTIN\Users:, got: $($icPrin -join ', ')"
    $icMask = @(Get-FixtureSuggestions -InputText 'icacls.exe sample.bin /grant BUILTIN\Users:')
    Assert-Fixture ($icMask -contains "icacls.exe sample.bin /grant 'BUILTIN\Users:(OI)(CI)RX'") "Expected safely single-quoted permission mask, got: $($icMask -join ', ')"
    $icMaskQuoted = @(Get-FixtureSuggestions -InputText "icacls.exe sample.bin /grant 'BUILTIN\Users:(OI")
    Assert-Fixture ($icMaskQuoted -contains "icacls.exe sample.bin /grant 'BUILTIN\Users:(OI)(CI)RX'") "Expected quoted permission mask completion, got: $($icMaskQuoted -join ', ')"
    $icInt = @(Get-TabMatches -Line 'icacls sample.bin /setintegritylevel ')
    Assert-Fixture ($icInt -contains 'H' -and $icInt -contains "'(OI)(CI)M'") "Expected integrity levels, got: $($icInt -join ', ')"
    $passed++

    # 3. certutil -hashfile <file> <alg>, certificate stores, and -p password fail-closed
    $cuFile = @(Get-TabMatches -Line 'certutil -hashfile sam')
    Assert-Fixture ($cuFile -contains 'sample.bin') "Expected file completion for -hashfile, got: $($cuFile -join ', ')"
    $cuAlg = @(Get-FixtureSuggestions -InputText 'certutil -hashfile sample.bin SHA')
    Assert-Fixture ($cuAlg -contains 'certutil -hashfile sample.bin SHA256' -and $cuAlg -contains 'certutil -hashfile sample.bin SHA512') "Expected hash algorithms, got: $($cuAlg -join ', ')"
    $cuStore = @(Get-TabMatches -Line 'certutil.exe -store Trust')
    Assert-Fixture ($cuStore -contains 'TrustedPublisher' -and $cuStore -contains 'TrustedPeople') 'Expected certificate stores.'
    $cuPass = @(Get-FixtureSuggestions -InputText 'certutil -p ')
    Assert-Fixture ($cuPass.Count -eq 0) 'certutil -p password slot must fail closed.'
    $passed++

    # 4. dism image targets, servicing commands, and command-specific sub-options
    $dismTarget = @(Get-TabMatches -Line 'dism /On')
    Assert-Fixture ($dismTarget -contains '/Online') 'Expected /Online target.'
    $dismCleanup = @(Get-FixtureSuggestions -InputText 'dism /Online /Cleanup-Image /Res')
    Assert-Fixture ($dismCleanup -contains 'dism /Online /Cleanup-Image /RestoreHealth') "Expected /RestoreHealth, got: $($dismCleanup -join ', ')"
    $dismFeat = @(Get-TabMatches -Line 'dism.exe /Online /Enable-Feature /Fe')
    Assert-Fixture ($dismFeat -contains '/FeatureName:') "Expected /FeatureName:, got: $($dismFeat -join ', ')"
    $passed++

    [pscustomobject]@{
        Passed = $passed
        Failed = 0
    } | ConvertTo-Json -Compress
} finally {
    Set-Location -LiteralPath $originalLocation.ProviderPath -ErrorAction SilentlyContinue
    Remove-Module Shmuelie.Windows -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
