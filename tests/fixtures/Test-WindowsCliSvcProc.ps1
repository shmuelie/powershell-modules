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

$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("wincli-svc-proc-" + [guid]::NewGuid().ToString('N'))

try {
    $stagedModuleDir = Join-Path $tempRoot 'Shmuelie.Windows'
    Copy-Item -LiteralPath (Split-Path $ModuleManifestPath -Parent) -Destination $stagedModuleDir -Recurse -Force
    $binDir = Join-Path $stagedModuleDir 'bin'
    New-Item -ItemType Directory -Path $binDir -Force | Out-Null
    Copy-Item -LiteralPath $AssemblyPath -Destination (Join-Path $binDir 'WindowsCliPredictor.dll') -Force

    Import-Module (Join-Path $stagedModuleDir 'Shmuelie.Windows.psd1') -Force

    $asm = [WindowsCliPredictor.WindowsCliCommandPredictor].Assembly
    $svcType = $asm.GetType('WindowsCliPredictor.ServiceEntry', $true)
    $svcArray = [Array]::CreateInstance($svcType, 3)
    $svcArray.SetValue([Activator]::CreateInstance($svcType, @('Spooler', 'Print Spooler')), 0)
    $svcArray.SetValue([Activator]::CreateInstance($svcType, @('wuauserv', 'Windows Update')), 1)
    $svcArray.SetValue([Activator]::CreateInstance($svcType, @('My Custom Svc', 'My Custom Service')), 2)
    $svcDiscType = $asm.GetType('WindowsCliPredictor.WindowsServiceDiscovery', $true)
    $svcDiscType.GetProperty('ServicesOverride', [Reflection.BindingFlags]'Static,NonPublic').SetValue($null, $svcArray)

    $procType = $asm.GetType('WindowsCliPredictor.ProcessEntry', $true)
    $procArray = [Array]::CreateInstance($procType, 3)
    $procArray.SetValue([Activator]::CreateInstance($procType, @(1234, 'notepad.exe')), 0)
    $procArray.SetValue([Activator]::CreateInstance($procType, @(5678, 'pwsh.exe')), 1)
    $procArray.SetValue([Activator]::CreateInstance($procType, @(9012, 'my app.exe')), 2)
    $procDiscType = $asm.GetType('WindowsCliPredictor.WindowsProcessDiscovery', $true)
    $procDiscType.GetProperty('ProcessesOverride', [Reflection.BindingFlags]'Static,NonPublic').SetValue($null, $procArray)

    [WindowsCliPredictor.WindowsCliCommandPredictor]::InvalidateCache()

    $predictor = [WindowsCliPredictor.WindowsCliCommandPredictor]::new()
    $client = [System.Management.Automation.Subsystem.Prediction.PredictionClient]::new(
        'WinSvcProcFixture', [System.Management.Automation.Subsystem.Prediction.PredictionClientKind]::Terminal)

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

    $passed = 0

    # 1. sc.exe subcommands, service names, key= value syntax, remote fail-closed, AND bare `sc` untouched
    $scSvcs = @(Wait-FixtureSuggestions -InputText 'sc.exe query ' -Expected 'sc.exe query Spooler')
    Assert-Fixture ($scSvcs -contains 'sc.exe query Spooler' -and $scSvcs -contains "sc.exe query 'My Custom Svc'") "Expected sc.exe service names, got: $($scSvcs -join ', ')"
    $scStart = @(Get-TabMatches -Line 'sc.exe config Spooler start= ')
    Assert-Fixture ($scStart -contains 'auto' -and $scStart -contains 'demand' -and $scStart -contains 'delayed-auto') "Expected start= values, got: $($scStart -join ', ')"
    $scRemote = @(Get-FixtureSuggestions -InputText 'sc.exe \\remote query ')
    Assert-Fixture ($scRemote.Count -eq 0) 'sc.exe with \\remote target must fail closed.'
    $bareScPred = @(Get-FixtureSuggestions -InputText 'sc query ')
    $scTokens = $null; $scErrors = $null
    $scAst = ([System.Management.Automation.Language.Parser]::ParseInput('sc query ', [ref]$scTokens, [ref]$scErrors)).EndBlock.Statements[0].PipelineElements[0]
    $bareScTab = @([WindowsCliPredictor.WindowsCliCommandPredictor]::CompleteNativeCommand('sc', '', $scAst, 9, $null))
    Assert-Fixture ($bareScPred.Count -eq 0 -and $bareScTab.Count -eq 0) 'Bare sc must never receive sc.exe predictions or completions.'
    $passed++

    # 2. net subcommands, service names, net help, and subcommand options
    $netSvcs = @(Get-FixtureSuggestions -InputText 'net stop wuau')
    Assert-Fixture ($netSvcs -contains 'net stop wuauserv') "Expected net stop wuauserv, got: $($netSvcs -join ', ')"
    $netHelp = @(Get-TabMatches -Line 'net help lo')
    Assert-Fixture ($netHelp -contains 'localgroup') "Expected net help localgroup, got: $($netHelp -join ', ')"
    $netUse = @(Get-TabMatches -Line 'net.exe use /per')
    Assert-Fixture ($netUse -contains '/persistent:yes' -and $netUse -contains '/persistent:no') "Expected net use /persistent options, got: $($netUse -join ', ')"
    $passed++

    # 3. taskkill /IM, /PID, quoted /FI, and /P / /S fail-closed
    $tkImages = @(Wait-FixtureSuggestions -InputText 'taskkill /IM ' -Expected 'taskkill /IM notepad.exe')
    Assert-Fixture ($tkImages -contains 'taskkill /IM notepad.exe' -and $tkImages -contains "taskkill /IM 'my app.exe'") "Expected taskkill /IM images, got: $($tkImages -join ', ')"
    $tkPids = @(Get-FixtureSuggestions -InputText 'taskkill /PID 56')
    Assert-Fixture ($tkPids -contains 'taskkill /PID 5678') "Expected taskkill /PID 5678, got: $($tkPids -join ', ')"
    $tkFilter = @(Get-TabMatches -Line 'taskkill /FI NOT')
    Assert-Fixture ($tkFilter -contains "'STATUS eq NOT RESPONDING'") "Expected quoted /FI template, got: $($tkFilter -join ', ')"
    $tkPass = @(Get-FixtureSuggestions -InputText 'taskkill /P ')
    $tkRemote = @(Get-FixtureSuggestions -InputText 'taskkill /S remote /IM ')
    Assert-Fixture ($tkPass.Count -eq 0 -and $tkRemote.Count -eq 0) 'taskkill /P and remote /S must fail closed.'
    $passed++

    # 4. tasklist /FO, quoted /FI, and /P fail-closed
    $tlFo = @(Get-TabMatches -Line 'tasklist /FO ')
    Assert-Fixture ($tlFo -contains 'TABLE' -and $tlFo -contains 'LIST' -and $tlFo -contains 'CSV') 'Expected tasklist /FO formats.'
    $tlFi = @(Get-FixtureSuggestions -InputText 'tasklist.exe /FI MEM')
    Assert-Fixture ($tlFi -contains "tasklist.exe /FI 'MEMUSAGE gt '") "Expected quoted tasklist /FI, got: $($tlFi -join ', ')"
    $tlPass = @(Get-FixtureSuggestions -InputText 'tasklist /P ')
    Assert-Fixture ($tlPass.Count -eq 0) 'tasklist /P must fail closed.'
    $passed++

    [pscustomobject]@{
        Passed = $passed
        Failed = 0
    } | ConvertTo-Json -Compress
} finally {
    Remove-Module Shmuelie.Windows -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
