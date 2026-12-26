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

$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("wincli-reg-tasks-netsh-" + [guid]::NewGuid().ToString('N'))

try {
    $stagedModuleDir = Join-Path $tempRoot 'Shmuelie.Windows'
    Copy-Item -LiteralPath (Split-Path $ModuleManifestPath -Parent) -Destination $stagedModuleDir -Recurse -Force
    $binDir = Join-Path $stagedModuleDir 'bin'
    New-Item -ItemType Directory -Path $binDir -Force | Out-Null
    Copy-Item -LiteralPath $AssemblyPath -Destination (Join-Path $binDir 'WindowsCliPredictor.dll') -Force

    Import-Module (Join-Path $stagedModuleDir 'Shmuelie.Windows.psd1') -Force

    $asm = [WindowsCliPredictor.WindowsCliCommandPredictor].Assembly

    # Deterministic Registry overrides (never touches live machine hives)
    $regType = $asm.GetType('WindowsCliPredictor.RegCommandHandler', $true)
    $subKeys = [System.Collections.Generic.Dictionary[string, string[]]]::new([StringComparer]::OrdinalIgnoreCase)
    $subKeys['HKLM\SOFTWARE'] = @('Microsoft', 'My Vendor')
    $regType.GetProperty('SubKeysOverride', [Reflection.BindingFlags]'Static,NonPublic').SetValue($null, $subKeys)

    $valNames = [System.Collections.Generic.Dictionary[string, string[]]]::new([StringComparer]::OrdinalIgnoreCase)
    $valNames['HKLM\SOFTWARE\Microsoft'] = @('InstallPath', 'Build Version')
    $regType.GetProperty('ValueNamesOverride', [Reflection.BindingFlags]'Static,NonPublic').SetValue($null, $valNames)

    # Deterministic scheduled tasks & network interface overrides
    $tasksType = $asm.GetType('WindowsCliPredictor.ScheduledTasksLocalDiscovery', $true)
    $tasksType.GetProperty('TasksOverride', [Reflection.BindingFlags]'Static,NonPublic').SetValue($null, [string[]]@(
        '\Microsoft\Windows\UpdateOrchestrator\Schedule Scan'
        '\MyCompany\NightlyBackup'
    ))

    $netType = $asm.GetType('WindowsCliPredictor.NetworkInterfaceLocalDiscovery', $true)
    $netType.GetProperty('InterfacesOverride', [Reflection.BindingFlags]'Static,NonPublic').SetValue($null, [string[]]@(
        'Ethernet'
        'Wi-Fi'
        'Local Area Connection'
    ))

    [WindowsCliPredictor.WindowsCliCommandPredictor]::InvalidateCache()

    $predictor = [WindowsCliPredictor.WindowsCliCommandPredictor]::new()
    $client = [System.Management.Automation.Subsystem.Prediction.PredictionClient]::new(
        'WinRegTasksNetshFixture', [System.Management.Automation.Subsystem.Prediction.PredictionClientKind]::Terminal)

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

    # 1. reg subcommands, hives, subkey traversal, /v value names, /t types, and remote / /d fail-closed
    $regHives = @(Get-TabMatches -Line 'reg query HK')
    Assert-Fixture ($regHives -contains 'HKLM\' -and $regHives -contains 'HKCU\') "Expected root hives, got: $($regHives -join ', ')"
    $regSub = @(Get-FixtureSuggestions -InputText 'reg query HKLM\SOFTWARE\My')
    Assert-Fixture ($regSub -contains "reg query 'HKLM\SOFTWARE\My Vendor'") "Expected quoted subkey, got: $($regSub -join ', ')"
    $regVals = @(Get-TabMatches -Line 'reg.exe query HKLM\SOFTWARE\Microsoft /v ')
    Assert-Fixture ($regVals -contains 'InstallPath' -and $regVals -contains "'Build Version'") "Expected value names, got: $($regVals -join ', ')"
    $regTypes = @(Get-TabMatches -Line 'reg add HKLM\SOFTWARE\Microsoft /v Test /t REG_')
    Assert-Fixture ($regTypes -contains 'REG_DWORD' -and $regTypes -contains 'REG_SZ') 'Expected registry value types.'
    $regData = @(Get-FixtureSuggestions -InputText 'reg add HKLM\SOFTWARE\Microsoft /v Test /d ')
    $regRemote = @(Get-FixtureSuggestions -InputText 'reg query \\server\HKLM\SOFTWARE\')
    Assert-Fixture ($regData.Count -eq 0 -and $regRemote.Count -eq 0) 'reg /d and remote \\server paths must fail closed.'
    $passed++

    # 2. schtasks verbs, /TN task discovery, /FO / /SC / /RL enums, and /RP / /P / /S fail-closed
    $stTasks = @(Wait-FixtureSuggestions -InputText 'schtasks /Query /TN ' -Expected 'schtasks /Query /TN \MyCompany\NightlyBackup')
    Assert-Fixture ($stTasks -contains '\MyCompany\NightlyBackup' -or $stTasks -contains 'schtasks /Query /TN \MyCompany\NightlyBackup') 'Expected NightlyBackup task.'
    Assert-Fixture ($stTasks -contains "schtasks /Query /TN '\Microsoft\Windows\UpdateOrchestrator\Schedule Scan'") "Expected quoted task path, got: $($stTasks -join ', ')"
    $stSc = @(Get-TabMatches -Line 'schtasks /Create /SC ')
    Assert-Fixture ($stSc -contains 'DAILY' -and $stSc -contains 'ONLOGON') 'Expected /SC schedule types.'
    $stRl = @(Get-TabMatches -Line 'schtasks.exe /Create /RL ')
    Assert-Fixture ($stRl -contains 'HIGHEST' -and $stRl -contains 'LIMITED') 'Expected /RL run levels.'
    $stPass = @(Get-FixtureSuggestions -InputText 'schtasks /Create /RP ')
    $stRemote = @(Get-FixtureSuggestions -InputText 'schtasks /Query /S remote /TN ')
    Assert-Fixture ($stPass.Count -eq 0 -and $stRemote.Count -eq 0) 'schtasks /RP and remote /S must fail closed.'
    $passed++

    # 3. netsh context hierarchy, firewall/portproxy params, and local network interface discovery
    $netshSub = @(Get-TabMatches -Line 'netsh interface ipv4 show ')
    Assert-Fixture ($netshSub -contains 'interfaces' -and $netshSub -contains 'addresses') "Expected interface ipv4 show targets, got: $($netshSub -join ', ')"
    $netshFw = @(Get-TabMatches -Line 'netsh advfirewall firewall add rule dir')
    Assert-Fixture ($netshFw -contains 'dir=in' -and $netshFw -contains 'dir=out') "Expected firewall rule dir= params, got: $($netshFw -join ', ')"
    $netshIf = @(Wait-FixtureSuggestions -InputText 'netsh interface ipv4 show addresses name=' -Expected 'netsh interface ipv4 show addresses name=Ethernet')
    Assert-Fixture ($netshIf -contains 'netsh interface ipv4 show addresses name=Wi-Fi') 'Expected Wi-Fi interface.'
    Assert-Fixture ($netshIf -contains "netsh interface ipv4 show addresses 'name=Local Area Connection'") "Expected quoted interface name, got: $($netshIf -join ', ')"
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
