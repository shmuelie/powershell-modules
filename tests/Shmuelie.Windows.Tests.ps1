#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
    $repoRoot = Split-Path (Split-Path $PSCommandPath -Parent) -Parent
    $binlogRoot = Join-Path $repoRoot 'artifacts' 'windows-tests'
    New-Item -ItemType Directory -Path $binlogRoot -Force | Out-Null
    $cmdletsProject = Join-Path $repoRoot 'modules' 'Shmuelie.Windows' 'Cmdlets' 'Shmuelie.Windows.Cmdlets.csproj'
    $cmdletsBin = Join-Path $repoRoot 'modules' 'Shmuelie.Windows' 'bin'
    dotnet build $cmdletsProject --configuration Release --output $cmdletsBin --nologo "-bl:$(Join-Path $binlogRoot "windows-cmdlets-$([guid]::NewGuid()).binlog")"
    if ($LASTEXITCODE -ne 0) {
        throw 'Shmuelie.Windows.Cmdlets build failed; cannot run Shmuelie.Windows tests.'
    }
    if ($IsWindows) {
        $appInstallerProject = Join-Path $repoRoot 'modules' 'Shmuelie.Windows' 'Cmdlets.AppInstaller' 'Shmuelie.Windows.AppInstaller.csproj'
        # Publish so the WinRT projection runtime assemblies land next to the
        # cmdlet DLL in the shared source bin; a plain build omits them.
        dotnet publish $appInstallerProject --configuration Release --output $cmdletsBin --nologo "-bl:$(Join-Path $binlogRoot "windows-appinstaller-$([guid]::NewGuid()).binlog")"
        if ($LASTEXITCODE -ne 0) {
            throw 'Shmuelie.Windows.AppInstaller publish failed; cannot run Shmuelie.Windows tests.'
        }

    }
    $predictorProject = Join-Path $repoRoot 'modules' 'Shmuelie.Windows' 'Predictor' 'WindowsTerminalPredictor.csproj'
    dotnet build $predictorProject --configuration Release --output $cmdletsBin --nologo "-bl:$(Join-Path $binlogRoot "windows-predictor-$([guid]::NewGuid()).binlog")"
    if ($LASTEXITCODE -ne 0) {
        throw 'WindowsTerminalPredictor build failed; cannot run Shmuelie.Windows tests.'
    }
    Import-Module (Join-Path $repoRoot 'modules' 'Shmuelie.Windows' 'Shmuelie.Windows.psd1') -Force

    function Get-FreeSubstDriveLetter {
        $used = [System.IO.Directory]::GetLogicalDrives() |
            ForEach-Object { $_.Substring(0, 1).ToUpperInvariant() }
        $substUsed = @()
        if ($IsWindows) {
            $substUsed = @(Get-SubstDrive | ForEach-Object { $_.DriveLetter.Substring(0, 1) })
        }
        foreach ($code in ([int][char]'D')..([int][char]'Z')) {
            $letter = [string][char]$code
            if ($letter -notin $used -and $letter -notin $substUsed) {
                return $letter
            }
        }
        return $null
    }
}

AfterAll {
    Remove-Module Shmuelie.Windows -Force -ErrorAction SilentlyContinue
}

Describe 'Windows supported module boundary' {
    It 'loads the source module without importing experimental behavior' {
        $output = & pwsh -NoProfile -NonInteractive -File (Join-Path $PSScriptRoot 'fixtures' 'Test-WindowsModuleBoundary.ps1') `
            -ManifestPath (Join-Path $repoRoot 'modules' 'Shmuelie.Windows' 'Shmuelie.Windows.psd1')
        $LASTEXITCODE | Should -Be 0
        $output | Should -Contain 'Windows supported boundary passed.'
    }

    It 'ignores stale experimental binaries and help in a source-like module' {
        $copy = Join-Path $TestDrive 'stale-source' 'Shmuelie.Windows'
        New-Item -ItemType Directory -Path (Split-Path $copy -Parent) -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $repoRoot 'modules' 'Shmuelie.Windows') -Destination $copy -Recurse
        $help = New-Item -ItemType Directory -Path (Join-Path $copy 'bin' 'en-US') -Force
        Set-Content -LiteralPath (Join-Path $copy 'bin' 'Shmuelie.Windows.AppInstall.dll') -Value 'must not be loaded'
        Set-Content -LiteralPath (Join-Path $help.FullName 'Shmuelie.Windows.AppInstall.dll-Help.xml') -Value 'must not be loaded'
        $output = & pwsh -NoProfile -NonInteractive -File (Join-Path $PSScriptRoot 'fixtures' 'Test-WindowsModuleBoundary.ps1') `
            -ManifestPath (Join-Path $copy 'Shmuelie.Windows.psd1')
        $LASTEXITCODE | Should -Be 0
        $output | Should -Contain 'Windows supported boundary passed.'
    }

    It 'packages Windows independently and preserves its supported exports' {
        $buildOutput = @(& (Join-Path $repoRoot 'build' 'Build-Module.ps1') -Module Shmuelie.Windows -OutputPath (Join-Path $TestDrive 'packaged'))
        $artifact = @($buildOutput | Where-Object { $_ -is [IO.DirectoryInfo] })
        $artifact | Should -HaveCount 1
        $output = & pwsh -NoProfile -NonInteractive -File (Join-Path $PSScriptRoot 'fixtures' 'Test-WindowsModuleBoundary.ps1') `
            -ManifestPath (Join-Path $artifact[0].FullName 'Shmuelie.Windows.psd1')
        $LASTEXITCODE | Should -Be 0
        $output | Should -Contain 'Windows supported boundary passed.'
        Test-Path -LiteralPath (Join-Path $artifact[0].FullName 'bin' 'Shmuelie.Windows.AppInstall.dll') | Should -BeFalse
    }
}

Describe 'Windows-only guards' {
    Context 'when the platform is not Windows' {
        BeforeEach {
            Mock -ModuleName Shmuelie.Windows Test-IsWindowsPlatform { $false }
        }

        It 'stops Get-WindowsTerminalSettings before filesystem access' {
            Mock -ModuleName Shmuelie.Windows Test-Path { throw 'filesystem side effect' }
            Mock -ModuleName Shmuelie.Windows Get-Content { throw 'content side effect' }

            { Get-WindowsTerminalSettings } |
                Should -Throw '*Get-WindowsTerminalSettings is only supported on Windows.*'

            Should -Invoke -ModuleName Shmuelie.Windows Test-Path -Times 0
            Should -Invoke -ModuleName Shmuelie.Windows Get-Content -Times 0
        }

        It 'stops Get-WindowsTerminalProfile before loading settings or fragments' {
            Mock -ModuleName Shmuelie.Windows Get-WindowsTerminalSettings { throw 'settings side effect' }
            Mock -ModuleName Shmuelie.Windows Test-Path { throw 'fragment side effect' }
            Mock -ModuleName Shmuelie.Windows Get-ChildItem { throw 'fragment enumeration side effect' }

            { Get-WindowsTerminalProfile -Name PowerShell } |
                Should -Throw '*Get-WindowsTerminalProfile is only supported on Windows.*'

            Should -Invoke -ModuleName Shmuelie.Windows Get-WindowsTerminalSettings -Times 0
            Should -Invoke -ModuleName Shmuelie.Windows Test-Path -Times 0
            Should -Invoke -ModuleName Shmuelie.Windows Get-ChildItem -Times 0
        }

        It 'stops Start-WindowsPerformanceRecorder before invoking WPR' {
            { Start-WindowsPerformanceRecorder -PerformanceProfile GeneralProfile -Confirm:$false } |
                Should -Throw '*Start-WindowsPerformanceRecorder is only supported on Windows.*'
        }

        It 'stops Stop-WindowsPerformanceRecorder before invoking WPR' {
            { Stop-WindowsPerformanceRecorder -File C:\trace.etl -Confirm:$false } |
                Should -Throw '*Stop-WindowsPerformanceRecorder is only supported on Windows.*'
        }
    }

    Context 'when the platform is Windows' {
        BeforeEach {
            Mock -ModuleName Shmuelie.Windows Test-IsWindowsPlatform { $true }
        }

        It 'allows Get-WindowsTerminalSettings to read settings JSON' {
            Mock -ModuleName Shmuelie.Windows Test-Path { $true } -ParameterFilter { $Path -like '*Microsoft.WindowsTerminal_8wekyb3d8bbwe*' }
            Mock -ModuleName Shmuelie.Windows Test-Path { $false }
            Mock -ModuleName Shmuelie.Windows Get-Content { '{"profiles":{"list":[{"name":"PowerShell","guid":"{11111111-1111-1111-1111-111111111111}"}]}}' }

            $settings = Get-WindowsTerminalSettings

            $settings.profiles.list[0].name | Should -BeExactly 'PowerShell'
            Should -Invoke -ModuleName Shmuelie.Windows Test-Path -Times 1 -ParameterFilter { $Path -like '*Microsoft.WindowsTerminal_8wekyb3d8bbwe*' }
            Should -Invoke -ModuleName Shmuelie.Windows Get-Content -Times 1
        }

        It 'allows Get-WindowsTerminalProfile to search loaded profiles' {
            Mock -ModuleName Shmuelie.Windows Get-WindowsTerminalSettings {
                [PSCustomObject]@{
                    profiles = [PSCustomObject]@{
                        list = @(
                            [PSCustomObject]@{
                                name = 'PowerShell'
                                guid = '{11111111-1111-1111-1111-111111111111}'
                            }
                        )
                    }
                }
            }

            $profile = Get-WindowsTerminalProfile -Name PowerShell

            $profile.name | Should -BeExactly 'PowerShell'
            Should -Invoke -ModuleName Shmuelie.Windows Get-WindowsTerminalSettings -Times 1
        }

        It 'allows Start-WindowsPerformanceRecorder to reach ShouldProcess' {
            { Start-WindowsPerformanceRecorder -PerformanceProfile GeneralProfile -WhatIf } | Should -Not -Throw
        }

        It 'allows Stop-WindowsPerformanceRecorder to reach ShouldProcess' {
            { Stop-WindowsPerformanceRecorder -File C:\trace.etl -WhatIf } | Should -Not -Throw
        }
    }
}

Describe 'WPR profile alias management' {
    BeforeEach {
        $script:SavedWprProfilesPath = [Environment]::GetEnvironmentVariable('SHMUELIE_WPR_PROFILES_PATH')
        $script:WprProfilesPath = Join-Path $TestDrive ("wpr-profiles-{0}.json" -f ([guid]::NewGuid().ToString('N')))
        [Environment]::SetEnvironmentVariable('SHMUELIE_WPR_PROFILES_PATH', $script:WprProfilesPath)
    }

    AfterEach {
        [Environment]::SetEnvironmentVariable('SHMUELIE_WPR_PROFILES_PATH', $script:SavedWprProfilesPath)
    }

    It 'returns nothing when the alias config does not exist' {
        @(Get-WindowsPerformanceRecorderProfile) | Should -BeNullOrEmpty
    }

    It 'registers aliases and returns typed objects from Get-WindowsPerformanceRecorderProfile' {
        $profilePath = Join-Path $TestDrive 'profiles\TeamCpu.wprp'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $profilePath -Parent) -Force
        Set-Content -LiteralPath $profilePath -Value '<WPRProfile />'

        $registered = Register-WindowsPerformanceRecorderProfile -Name TeamCpu -Path $profilePath -Confirm:$false
        $registered.PSTypeNames[0] | Should -BeExactly 'Shmuelie.Windows.WprProfileAlias'
        $registered.Name | Should -BeExactly 'TeamCpu'
        $registered.Path | Should -BeExactly $profilePath
        $registered.Exists | Should -BeTrue

        Test-Path -LiteralPath $script:WprProfilesPath -PathType Leaf | Should -BeTrue
        $savedMap = Get-Content -LiteralPath $script:WprProfilesPath -Raw | ConvertFrom-Json -AsHashtable
        $savedMap.TeamCpu | Should -BeExactly $profilePath

        $fetched = @(Get-WindowsPerformanceRecorderProfile)
        $fetched | Should -HaveCount 1
        $fetched[0].PSTypeNames[0] | Should -BeExactly 'Shmuelie.Windows.WprProfileAlias'
        $fetched[0].Exists | Should -BeTrue
    }

    It 'supports wildcard Name filters and reports missing alias targets' {
        $alphaPath = Join-Path $TestDrive 'profiles\Alpha.wprp'
        $betaPath = Join-Path $TestDrive 'profiles\Beta.wprp'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $alphaPath -Parent) -Force
        Set-Content -LiteralPath $alphaPath -Value '<WPRProfile />'
        Set-Content -LiteralPath $betaPath -Value '<WPRProfile />'

        Register-WindowsPerformanceRecorderProfile -Name Alpha -Path $alphaPath -Confirm:$false | Out-Null
        Register-WindowsPerformanceRecorderProfile -Name Beta -Path $betaPath -Confirm:$false | Out-Null
        Remove-Item -LiteralPath $betaPath -Force

        @(Get-WindowsPerformanceRecorderProfile -Name 'A*').Name | Should -Be @('Alpha')
        $beta = @(Get-WindowsPerformanceRecorderProfile -Name 'B*')
        $beta | Should -HaveCount 1
        $beta[0].Exists | Should -BeFalse
    }

    It 'requires valid alias names and existing .wprp paths' {
        $validPath = Join-Path $TestDrive 'profiles\Valid.wprp'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $validPath -Parent) -Force
        Set-Content -LiteralPath $validPath -Value '<WPRProfile />'

        { Register-WindowsPerformanceRecorderProfile -Name 'Bad/Name' -Path $validPath -Confirm:$false } |
            Should -Throw '*cannot contain path separators*'

        $txtPath = Join-Path $TestDrive 'profiles\WrongExtension.txt'
        Set-Content -LiteralPath $txtPath -Value 'text'
        { Register-WindowsPerformanceRecorderProfile -Name WrongExtension -Path $txtPath -Confirm:$false } |
            Should -Throw '*.wprp extension*'

        $missingPath = Join-Path $TestDrive 'profiles\Missing.wprp'
        { Register-WindowsPerformanceRecorderProfile -Name MissingPath -Path $missingPath -Confirm:$false } |
            Should -Throw '*does not exist as a file*'
    }

    It 'supports -WhatIf and -Force when registering aliases' {
        $firstPath = Join-Path $TestDrive 'profiles\Profile1.wprp'
        $secondPath = Join-Path $TestDrive 'profiles\Profile2.wprp'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $firstPath -Parent) -Force
        Set-Content -LiteralPath $firstPath -Value '<WPRProfile />'
        Set-Content -LiteralPath $secondPath -Value '<WPRProfile />'

        Register-WindowsPerformanceRecorderProfile -Name TeamProfile -Path $firstPath -WhatIf
        Test-Path -LiteralPath $script:WprProfilesPath -PathType Leaf | Should -BeFalse

        Register-WindowsPerformanceRecorderProfile -Name TeamProfile -Path $firstPath -Confirm:$false | Out-Null
        { Register-WindowsPerformanceRecorderProfile -Name TeamProfile -Path $secondPath -Confirm:$false } |
            Should -Throw '*already exists*'
        Register-WindowsPerformanceRecorderProfile -Name TeamProfile -Path $secondPath -Force -Confirm:$false | Out-Null

        @(Get-WindowsPerformanceRecorderProfile -Name TeamProfile).Path | Should -Be @($secondPath)
    }

    It 'supports pipeline removal and reports missing aliases' {
        $profilePath = Join-Path $TestDrive 'profiles\RemoveMe.wprp'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $profilePath -Parent) -Force
        Set-Content -LiteralPath $profilePath -Value '<WPRProfile />'

        Register-WindowsPerformanceRecorderProfile -Name RemoveMe -Path $profilePath -Confirm:$false | Out-Null
        Register-WindowsPerformanceRecorderProfile -Name KeepMe -Path $profilePath -Force -Confirm:$false | Out-Null

        Get-WindowsPerformanceRecorderProfile -Name Remove* | Unregister-WindowsPerformanceRecorderProfile -Confirm:$false
        @(Get-WindowsPerformanceRecorderProfile).Name | Should -Be @('KeepMe')

        { Unregister-WindowsPerformanceRecorderProfile -Name MissingAlias -Confirm:$false -ErrorAction Stop } |
            Should -Throw '*No WPR profile alias named ''MissingAlias'' exists.*'
    }

    It 'does not remove aliases under -WhatIf' {
        $profilePath = Join-Path $TestDrive 'profiles\WhatIfRemove.wprp'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $profilePath -Parent) -Force
        Set-Content -LiteralPath $profilePath -Value '<WPRProfile />'

        Register-WindowsPerformanceRecorderProfile -Name WhatIfRemove -Path $profilePath -Confirm:$false | Out-Null
        Unregister-WindowsPerformanceRecorderProfile -Name WhatIfRemove -WhatIf
        @(Get-WindowsPerformanceRecorderProfile -Name WhatIfRemove) | Should -HaveCount 1
    }
}

Describe 'Start-WindowsPerformanceRecorder alias resolution' {
    BeforeEach {
        $script:SavedWprProfilesPath = [Environment]::GetEnvironmentVariable('SHMUELIE_WPR_PROFILES_PATH')
        $script:WprProfilesPath = Join-Path $TestDrive ("wpr-start-profiles-{0}.json" -f ([guid]::NewGuid().ToString('N')))
        [Environment]::SetEnvironmentVariable('SHMUELIE_WPR_PROFILES_PATH', $script:WprProfilesPath)

        Mock -ModuleName Shmuelie.Windows Test-IsWindowsPlatform { $true }
        Mock -ModuleName Shmuelie.Windows Invoke-WprNative { 'ok' }
    }

    AfterEach {
        [Environment]::SetEnvironmentVariable('SHMUELIE_WPR_PROFILES_PATH', $script:SavedWprProfilesPath)
    }

    It 'resolves a registered alias to its .wprp path before invoking WPR' {
        $profilePath = Join-Path $TestDrive 'profiles\AliasTarget.wprp'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $profilePath -Parent) -Force
        Set-Content -LiteralPath $profilePath -Value '<WPRProfile />'
        Register-WindowsPerformanceRecorderProfile -Name AliasCpu -Path $profilePath -Confirm:$false | Out-Null

        $result = @(Start-WindowsPerformanceRecorder -PerformanceProfile AliasCpu -Confirm:$false)
        $result | Should -Be @('ok')
        Should -Invoke -ModuleName Shmuelie.Windows Invoke-WprNative -Times 1 -ParameterFilter {
            $Operation -ceq 'start' -and
            $Arguments.Count -eq 3 -and
            $Arguments[0] -ceq 'wpr' -and
            $Arguments[1] -ceq '-start' -and
            $Arguments[2] -ceq $profilePath
        }
    }

    It 'keeps direct built-in and .wprp path values unchanged' {
        $profilePath = Join-Path $TestDrive 'profiles\DirectTarget.wprp'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $profilePath -Parent) -Force
        Set-Content -LiteralPath $profilePath -Value '<WPRProfile />'
        Register-WindowsPerformanceRecorderProfile -Name AliasCpu -Path $profilePath -Confirm:$false | Out-Null

        Start-WindowsPerformanceRecorder -PerformanceProfile GeneralProfile -Confirm:$false | Out-Null
        Start-WindowsPerformanceRecorder -Profile $profilePath -FileMode -Confirm:$false | Out-Null

        Should -Invoke -ModuleName Shmuelie.Windows Invoke-WprNative -Times 1 -ParameterFilter {
            $Arguments.Count -eq 3 -and $Arguments[2] -ceq 'GeneralProfile'
        }
        Should -Invoke -ModuleName Shmuelie.Windows Invoke-WprNative -Times 1 -ParameterFilter {
            $Arguments.Count -eq 4 -and
            $Arguments[2] -ceq $profilePath -and
            $Arguments[3] -ceq '-filemode'
        }
    }

    It 'allows built-in names and direct paths when alias config JSON is malformed' {
        $profilePath = Join-Path $TestDrive 'profiles\MalformedConfigTarget.wprp'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $profilePath -Parent) -Force
        Set-Content -LiteralPath $profilePath -Value '<WPRProfile />'
        Set-Content -LiteralPath $script:WprProfilesPath -Value '{ malformed json'

        { Start-WindowsPerformanceRecorder -PerformanceProfile GeneralProfile -Confirm:$false } | Should -Not -Throw
        { Start-WindowsPerformanceRecorder -PerformanceProfile $profilePath -FileMode -Confirm:$false } | Should -Not -Throw

        Should -Invoke -ModuleName Shmuelie.Windows Invoke-WprNative -Times 1 -ParameterFilter {
            $Arguments.Count -eq 3 -and $Arguments[2] -ceq 'GeneralProfile'
        }
        Should -Invoke -ModuleName Shmuelie.Windows Invoke-WprNative -Times 1 -ParameterFilter {
            $Arguments.Count -eq 4 -and
            $Arguments[2] -ceq $profilePath -and
            $Arguments[3] -ceq '-filemode'
        }
    }

    It 'fails clearly when an alias points to a missing file' {
        $missingPath = Join-Path $TestDrive 'profiles\MissingAliasTarget.wprp'
        Set-Content -LiteralPath $script:WprProfilesPath -Value (@{ MissingAlias = $missingPath } | ConvertTo-Json) -Encoding UTF8

        { Start-WindowsPerformanceRecorder -PerformanceProfile MissingAlias -Confirm:$false -ErrorAction Stop } |
            Should -Throw '*Registered WPR profile alias ''MissingAlias'' points to a missing file*'

        Should -Invoke -ModuleName Shmuelie.Windows Invoke-WprNative -Times 0
    }

    It 'fails clearly for unknown aliases once aliases are configured' {
        $profilePath = Join-Path $TestDrive 'profiles\KnownAlias.wprp'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $profilePath -Parent) -Force
        Set-Content -LiteralPath $profilePath -Value '<WPRProfile />'
        Register-WindowsPerformanceRecorderProfile -Name KnownAlias -Path $profilePath -Confirm:$false | Out-Null

        { Start-WindowsPerformanceRecorder -PerformanceProfile UnknownAlias -Confirm:$false -ErrorAction Stop } |
            Should -Throw '*Unknown WPR profile alias ''UnknownAlias''*'

        Should -Invoke -ModuleName Shmuelie.Windows Invoke-WprNative -Times 0
    }
}

Describe 'WPR profile alias argument completion' {
    BeforeEach {
        $script:SavedWprProfilesPath = [Environment]::GetEnvironmentVariable('SHMUELIE_WPR_PROFILES_PATH')
        $script:WprProfilesPath = Join-Path $TestDrive ("wpr-completion-profiles-{0}.json" -f ([guid]::NewGuid().ToString('N')))
        [Environment]::SetEnvironmentVariable('SHMUELIE_WPR_PROFILES_PATH', $script:WprProfilesPath)

        $profilePath = Join-Path $TestDrive 'profiles\CompletionProfile.wprp'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $profilePath -Parent) -Force
        Set-Content -LiteralPath $profilePath -Value '<WPRProfile />'
        Register-WindowsPerformanceRecorderProfile -Name TeamAlpha -Path $profilePath -Confirm:$false | Out-Null
        Register-WindowsPerformanceRecorderProfile -Name 'Team Beta' -Path $profilePath -Force -Confirm:$false | Out-Null
    }

    AfterEach {
        [Environment]::SetEnvironmentVariable('SHMUELIE_WPR_PROFILES_PATH', $script:SavedWprProfilesPath)
    }

    It 'suggests registered aliases for Start/Get/Unregister profile parameters' {
        $startLine = 'Start-WindowsPerformanceRecorder -PerformanceProfile Team'
        $startMatches = @([System.Management.Automation.CommandCompletion]::CompleteInput($startLine, $startLine.Length, $null).CompletionMatches |
            Where-Object ResultType -EQ ParameterValue)
        $startMatches.ListItemText | Should -Contain 'TeamAlpha'
        $startMatches.ListItemText | Should -Contain 'Team Beta'
        ($startMatches | Where-Object ListItemText -EQ 'Team Beta').CompletionText | Should -BeExactly "'Team Beta'"

        $getLine = 'Get-WindowsPerformanceRecorderProfile -Name Team'
        $getMatches = @([System.Management.Automation.CommandCompletion]::CompleteInput($getLine, $getLine.Length, $null).CompletionMatches |
            Where-Object ResultType -EQ ParameterValue)
        $getMatches.ListItemText | Should -Contain 'TeamAlpha'
        $getMatches.ListItemText | Should -Contain 'Team Beta'

        $unregisterLine = 'Unregister-WindowsPerformanceRecorderProfile -Name Team'
        $unregisterMatches = @([System.Management.Automation.CommandCompletion]::CompleteInput($unregisterLine, $unregisterLine.Length, $null).CompletionMatches |
            Where-Object ResultType -EQ ParameterValue)
        $unregisterMatches.ListItemText | Should -Contain 'TeamAlpha'
        $unregisterMatches.ListItemText | Should -Contain 'Team Beta'
    }
}

Describe 'WPR native errors (hermetic)' -Skip:(-not $IsWindows) {
    It 'propagates native failures without invoking sudo or WPR' {
        $fixture = Join-Path $PSScriptRoot 'fixtures' 'Test-WprErrors.ps1'
        $output = & pwsh -NoProfile -NonInteractive -File $fixture
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
        $result = ($output -join "`n") | ConvertFrom-Json -ErrorAction Stop
        $result.Passed | Should -Be 91
        $result.Failed | Should -Be 0
        @($result.Cases | Where-Object { -not $_.Passed }) | Should -HaveCount 0
    }
}

Describe 'Windows Terminal predictor suggestions (hermetic)' -Skip:(-not $IsWindows) {
    It 'supports fuzzy Name matching, literal quoting, fragment scoping, and fail-closed behavior' {
        $fixture = Join-Path $PSScriptRoot 'fixtures' 'Test-WindowsTerminalPrediction.ps1'
        $fixtureRoot = Join-Path $TestDrive "windows-predictor-$([guid]::NewGuid().ToString('N'))"
        $output = & pwsh -NoProfile -NonInteractive -File $fixture `
            -AssemblyPath (Join-Path $repoRoot 'modules' 'Shmuelie.Windows' 'bin' 'WindowsTerminalPredictor.dll') `
            -RootPath $fixtureRoot
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
        $result = ($output -join "`n") | ConvertFrom-Json -ErrorAction Stop
        $result.Failed | Should -Be 0
        $result.Passed | Should -Be 21
        $result.ProfilesWithoutFragments | Should -Be 4
        $result.ProfilesWithFragments | Should -Be 6
    }

    It 'registers and unregisters module-owned predictor instances without OnIdle subscriptions' {
        $manifestPath = Join-Path $repoRoot 'modules' 'Shmuelie.Windows' 'Shmuelie.Windows.psd1'
        $lifecycleScript = Join-Path $TestDrive ("windows-predictor-lifecycle-{0}.ps1" -f ([guid]::NewGuid().ToString('N')))
        Set-Content -LiteralPath $lifecycleScript -Value @'
param([Parameter(Mandatory)][string]$ManifestPath)
$ErrorActionPreference = 'Stop'
$beforeOnIdle = @(Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -ErrorAction SilentlyContinue).Count
$external = Register-EngineEvent -SourceIdentifier PowerShell.OnIdle -Action { }
$module = $null
try {
    $beforeWindowsTerminal = @((Get-PSSubsystem -Kind CommandPredictor).Implementations.Name | Where-Object { $_ -eq 'WindowsTerminal' }).Count
    $module = Import-Module $ManifestPath -PassThru -Force -ErrorAction Stop
    $duringWindowsTerminal = @((Get-PSSubsystem -Kind CommandPredictor).Implementations.Name | Where-Object { $_ -eq 'WindowsTerminal' }).Count
    $duringOnIdle = @(Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -ErrorAction SilentlyContinue).Count
    Remove-Module $module -Force -ErrorAction Stop
    $module = $null
    $afterWindowsTerminal = @((Get-PSSubsystem -Kind CommandPredictor).Implementations.Name | Where-Object { $_ -eq 'WindowsTerminal' }).Count
    $afterOnIdle = @(Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -ErrorAction SilentlyContinue).Count
    [pscustomobject]@{
        BeforeWindowsTerminal = $beforeWindowsTerminal
        DuringWindowsTerminal = $duringWindowsTerminal
        AfterWindowsTerminal = $afterWindowsTerminal
        BeforeOnIdle = $beforeOnIdle
        DuringOnIdle = $duringOnIdle
        AfterOnIdle = $afterOnIdle
    } | ConvertTo-Json -Compress
}
finally {
    if ($module) { Remove-Module $module -Force -ErrorAction SilentlyContinue }
    if ($external -and $external.PSObject.Properties.Name -contains 'PSEventSubscriber' -and $external.PSEventSubscriber) {
        Unregister-Event -SubscriptionId $external.PSEventSubscriber.SubscriptionId -ErrorAction SilentlyContinue
    }
}
'@

        $output = & pwsh -NoProfile -NonInteractive -File $lifecycleScript -ManifestPath $manifestPath
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
        $result = ($output -join "`n") | ConvertFrom-Json -ErrorAction Stop
        $result.BeforeWindowsTerminal | Should -Be 0
        $result.DuringWindowsTerminal | Should -Be 1
        $result.AfterWindowsTerminal | Should -Be 0
        $result.DuringOnIdle | Should -Be ($result.BeforeOnIdle + 1)
        $result.AfterOnIdle | Should -Be ($result.BeforeOnIdle + 1)
    }
}

Describe 'New-SubstDrive target resolution (hermetic)' -Skip:(-not $IsWindows) {
    It 'requires one directory before reaching the fake mapping boundary' {
        $fixture = Join-Path $PSScriptRoot 'fixtures' 'Test-SubstTarget.ps1'
        $output = & pwsh -NoProfile -NonInteractive -File $fixture
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
        $result = ($output -join "`n") | ConvertFrom-Json -ErrorAction Stop
        $result.Failed | Should -Be 0
        $result.Passed | Should -Be 28
        @($result.Cases | Where-Object { -not $_.Passed }) | Should -HaveCount 0
        $result.OwnedRootRemoved | Should -BeTrue
    }
}

Describe 'New-SubstDrive validation' -Skip:(-not $IsWindows) {
    It 'rejects invalid drive letters without creating a mapping' -ForEach @(
        @{ DriveLetter = '1' }
        @{ DriveLetter = 'AB' }
        @{ DriveLetter = 'S:&' }
    ) {
        $safeName = $DriveLetter -replace '[^A-Za-z0-9]', '_'
        $target = New-Item -ItemType Directory -Path (Join-Path $TestDrive "Invalid-$safeName")

        { New-SubstDrive -DriveLetter $DriveLetter -TargetPath $target.FullName -Confirm:$false } |
            Should -Throw '*single letter A-Z*'
    }

    It 'rejects a non-existent target directory' {
        $missing = Join-Path $TestDrive 'MissingTarget'

        { New-SubstDrive -DriveLetter S -TargetPath $missing -Confirm:$false } |
            Should -Throw '*existing directory*'
    }

    It 'creates nothing under -WhatIf' {
        $free = Get-FreeSubstDriveLetter
        if (-not $free) {
            Set-ItResult -Skipped -Because 'no free drive letter is available'
            return
        }

        $target = New-Item -ItemType Directory -Path (Join-Path $TestDrive 'WhatIfTarget')

        New-SubstDrive -DriveLetter $free -TargetPath $target.FullName -WhatIf | Should -BeNullOrEmpty
        Get-SubstDrive -DriveLetter $free | Should -BeNullOrEmpty
        Test-Path ($free + ':\') | Should -BeFalse
    }
}

Describe 'subst drive integration' -Skip:(-not $IsWindows) {
    It 'creates, lists, and removes a subst mapping as typed objects' {
        $free = Get-FreeSubstDriveLetter
        if (-not $free) {
            Set-ItResult -Skipped -Because 'no free drive letter is available'
            return
        }

        $target = New-Item -ItemType Directory -Path (Join-Path $TestDrive 'IntegrationTarget')

        try {
            $created = New-SubstDrive -DriveLetter $free -TargetPath $target.FullName -Confirm:$false
            $created | Should -BeOfType ([Shmuelie.Windows.Cmdlets.SubstDrive])
            $created.DriveLetter | Should -BeExactly ($free + ':')
            $created.TargetPath | Should -BeExactly $target.FullName

            $listed = Get-SubstDrive -DriveLetter $free
            $listed | Should -BeOfType ([Shmuelie.Windows.Cmdlets.SubstDrive])
            $listed.DriveLetter | Should -BeExactly ($free + ':')
            $listed.TargetPath | Should -BeExactly $target.FullName

            Test-Path ($free + ':\') | Should -BeTrue

            Remove-SubstDrive -DriveLetter $free -Confirm:$false
            Get-SubstDrive -DriveLetter $free | Should -BeNullOrEmpty
        }
        finally {
            if (Get-SubstDrive -DriveLetter $free) {
                Remove-SubstDrive -DriveLetter $free -Confirm:$false
            }
        }
    }

    It 'removes a mapping supplied through the pipeline by property name' {
        $free = Get-FreeSubstDriveLetter
        if (-not $free) {
            Set-ItResult -Skipped -Because 'no free drive letter is available'
            return
        }

        $target = New-Item -ItemType Directory -Path (Join-Path $TestDrive 'PipelineTarget')

        try {
            New-SubstDrive -DriveLetter $free -TargetPath $target.FullName -Confirm:$false | Out-Null
            Get-SubstDrive -DriveLetter $free | Remove-SubstDrive -Confirm:$false
            Get-SubstDrive -DriveLetter $free | Should -BeNullOrEmpty
        }
        finally {
            if (Get-SubstDrive -DriveLetter $free) {
                Remove-SubstDrive -DriveLetter $free -Confirm:$false
            }
        }
    }

    It 'errors when removing a drive letter that is not mapped' {
        $free = Get-FreeSubstDriveLetter
        if (-not $free) {
            Set-ItResult -Skipped -Because 'no free drive letter is available'
            return
        }

        { Remove-SubstDrive -DriveLetter $free -Confirm:$false } |
            Should -Throw '*No subst mapping exists*'
    }
}

Describe 'Get-InstalledApplications' -Skip:(-not $IsWindows) {
    $isElevated = $IsWindows -and ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

    It 'is a compiled binary cmdlet' {
        (Get-Command Get-InstalledApplications).CommandType | Should -Be 'Cmdlet'
    }

    It 'returns machine-wide applications carrying a DisplayName' {
        # Every Windows install has HKLM uninstall entries; no elevation needed.
        $apps = @(Get-InstalledApplications -Scope Global)

        $apps.Count | Should -BeGreaterThan 0
        $named = @($apps | Where-Object { $_.DisplayName })
        $named.Count | Should -BeGreaterThan 0
        $named[0].PSTypeNames | Should -Contain 'System.Management.Automation.PSCustomObject'
        $named[0].PSObject.Properties.Name | Should -Contain 'PSChildName'
    }

    It 'shapes each uninstall subkey value into a note property on the emitted object' {
        $keyName = "ShmuelieWindowsPesterApp_$([guid]::NewGuid().ToString('N'))"
        $key = "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\$keyName"
        try {
            New-Item -Path $key -Force | Out-Null
            Set-ItemProperty -Path $key -Name DisplayName -Value 'Pester Fake App'
            Set-ItemProperty -Path $key -Name DisplayVersion -Value '9.9.9'

            $match = @(Get-InstalledApplications -Scope CurrentUser |
                Where-Object { $_.PSChildName -eq $keyName })

            $match | Should -HaveCount 1
            $match[0].DisplayName | Should -BeExactly 'Pester Fake App'
            $match[0].DisplayVersion | Should -BeExactly '9.9.9'
        }
        finally {
            Remove-Item -Path $key -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'previews AllUsers under -WhatIf without elevation and without mounting a hive' {
        # -WhatIf performs no offline mount, so it must not require elevation and
        # must not surface any load/unload failure warnings.
        $warnings = $null
        { Get-InstalledApplications -Scope AllUsers -WhatIf -WarningVariable warnings -WarningAction SilentlyContinue } |
            Should -Not -Throw

        @($warnings | Where-Object { $_ -like '*Failed to load*' -or $_ -like '*Failed to unload*' }) |
            Should -BeNullOrEmpty
    }

    It 'requires an elevated session for AllUsers when not previewing' -Skip:($isElevated) {
        { Get-InstalledApplications -Scope AllUsers } |
            Should -Throw '*requires an elevated*'
    }

    It 'mounts and unmounts offline hives without throwing when elevated' -Skip:(-not $isElevated) {
        # Real offline-hive coverage: exercises RegLoadKey/RegUnLoadKey against
        # the machine's actual unmounted profiles. Requires elevation.
        { Get-InstalledApplications -Scope AllUsers -WarningAction SilentlyContinue | Out-Null } |
            Should -Not -Throw
    }
}

Describe 'Get-InstalledApplications scope binding (hermetic)' -Skip:(-not $IsWindows) {
    It 'dispatches every accepted case variant without live registry access' {
        $fixture = Join-Path $PSScriptRoot 'fixtures' 'Test-InstalledApplicationsScope.ps1'
        $output = & pwsh -NoProfile -NonInteractive -File $fixture
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
        $result = ($output -join "`n") | ConvertFrom-Json -ErrorAction Stop
        $result.Failed | Should -Be 0
        $result.Passed | Should -BeGreaterOrEqual 75
        @($result.Cases | Where-Object { -not $_.Passed }) | Should -HaveCount 0
    }
}

Describe 'Get-InstalledApplications hive-cleanup regression' -Skip:(-not $IsWindows) {
    BeforeAll {
        $repoRoot    = Split-Path (Split-Path $PSCommandPath -Parent) -Parent
        $cmdletsBin  = Join-Path $repoRoot 'modules' 'Shmuelie.Windows' 'bin'
        $script:cmdletsDll = Join-Path $cmdletsBin 'Shmuelie.Windows.Cmdlets.dll'
        $script:helperDll  = Join-Path $cmdletsBin 'Shmuelie.Windows.Tests.Helpers.dll'
        $script:smaDll     = [PSObject].Assembly.Location

        # Build the test helper project; its AssemblyName matches the
        # InternalsVisibleTo("Shmuelie.Windows.Tests.Helpers") attribute in the
        # cmdlets assembly, granting access to internal types.
        $helpersProject = Join-Path $repoRoot 'tests' 'TestHelpers' 'TestHelpers.csproj'
        dotnet build $helpersProject --configuration Release --output $cmdletsBin --nologo "-bl:$(Join-Path $binlogRoot "windows-testhelpers-$([guid]::NewGuid()).binlog")"
        if ($LASTEXITCODE -ne 0) {
            throw 'TestHelpers build failed; cannot run hive-cleanup regression tests.'
        }
        [System.Reflection.Assembly]::LoadFrom($script:helperDll) | Out-Null
    }

    AfterEach {
        [FakeHiveOperations]::Uninstall()
    }

    It 'always calls UnloadHive once after a successful LoadHive' {
        $tempProfile = Join-Path $TestDrive 'FakeProfile'
        $null = New-Item -ItemType Directory -Path $tempProfile -Force
        $null = New-Item -ItemType File -Path (Join-Path $tempProfile 'NTUSER.DAT') -Force

        $fake = [FakeHiveOperations]::new()
        $fake.AddOfflineProfile('S-1-5-21-fake', $tempProfile)
        $fake.Install()

        Get-InstalledApplications -Scope AllUsers -Confirm:$false

        $fake.LoadCallCount   | Should -BeExactly 1
        $fake.UnloadCallCount | Should -BeExactly 1
    }

    It 'calls UnloadHive even when ReadMountedUserHive throws' {
        # Verifies the finally guarantee: unload is unconditional cleanup, not
        # conditioned on the read succeeding.
        $tempProfile = Join-Path $TestDrive 'FakeProfileThrow'
        $null = New-Item -ItemType Directory -Path $tempProfile -Force
        $null = New-Item -ItemType File -Path (Join-Path $tempProfile 'NTUSER.DAT') -Force

        $fake = [FakeHiveOperations]::new()
        $fake.AddOfflineProfile('S-1-5-21-fake', $tempProfile)
        $fake.ThrowInRead = $true
        $fake.Install()

        { Get-InstalledApplications -Scope AllUsers -Confirm:$false } | Should -Throw

        $fake.LoadCallCount   | Should -BeExactly 1
        $fake.UnloadCallCount | Should -BeExactly 1
    }

    It 'does not call LoadHive or UnloadHive under -WhatIf' {
        $tempProfile = Join-Path $TestDrive 'FakeProfileWhatIf'
        $null = New-Item -ItemType Directory -Path $tempProfile -Force
        $null = New-Item -ItemType File -Path (Join-Path $tempProfile 'NTUSER.DAT') -Force

        $fake = [FakeHiveOperations]::new()
        $fake.AddOfflineProfile('S-1-5-21-fake', $tempProfile)
        $fake.Install()

        Get-InstalledApplications -Scope AllUsers -WhatIf

        $fake.LoadCallCount   | Should -BeExactly 0
        $fake.UnloadCallCount | Should -BeExactly 0
    }

    It 'does not call UnloadHive when LoadHive fails' {
        $tempProfile = Join-Path $TestDrive 'FakeProfileFailedLoad'
        $null = New-Item -ItemType Directory -Path $tempProfile -Force
        $null = New-Item -ItemType File -Path (Join-Path $tempProfile 'NTUSER.DAT') -Force

        $fake = [FakeHiveOperations]::new()
        $fake.AddOfflineProfile('S-1-5-21-fake', $tempProfile)
        $fake.LoadReturnValue = 5  # non-zero = RegLoadKey failure; try/finally never entered
        $fake.Install()

        Get-InstalledApplications -Scope AllUsers -Confirm:$false -WarningAction SilentlyContinue

        $fake.LoadCallCount   | Should -BeExactly 1
        $fake.UnloadCallCount | Should -BeExactly 0
    }

    It 'source has no ShouldProcess gate around REG UNLOAD' {
        # Belt-and-suspenders: structural verification that the fix is present.
        $srcPath = Join-Path (Split-Path (Split-Path $PSCommandPath -Parent) -Parent) `
            'modules\Shmuelie.Windows\Cmdlets\GetInstalledApplicationsCommand.cs'
        $source = Get-Content $srcPath -Raw
        $source | Should -Not -Match 'ShouldProcess[^;]*REG\s*UNLOAD'
    }
}

Describe 'Windows Terminal settings parsing' -Skip:(-not $IsWindows) {
    BeforeEach {
        $script:OriginalLocalAppData = $env:LOCALAPPDATA
        $script:OriginalProgramData = $env:ProgramData
        $env:LOCALAPPDATA = Join-Path $TestDrive 'LocalAppData'
        $env:ProgramData = Join-Path $TestDrive 'ProgramData'

        $settingsDir = Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState'
        New-Item -ItemType Directory -Path $settingsDir -Force | Out-Null
        Set-Content -Path (Join-Path $settingsDir 'settings.json') -Value @'
{
  "profiles": {
    "list": [
      { "guid": "{11111111-1111-1111-1111-111111111111}", "name": "PowerShell", "commandline": "pwsh.exe" },
      { "guid": "{22222222-2222-2222-2222-222222222222}", "name": "Developer Command Prompt", "commandline": "cmd.exe" }
    ]
  }
}
'@
    }

    AfterEach {
        $env:LOCALAPPDATA = $script:OriginalLocalAppData
        $env:ProgramData = $script:OriginalProgramData
    }

    It 'reads the stable settings.json as an object' {
        $settings = Get-WindowsTerminalSettings

        $settings.profiles.list | Should -HaveCount 2
        $settings.profiles.list[0].name | Should -BeExactly 'PowerShell'
        $settings.profiles.list[0].guid | Should -BeExactly '{11111111-1111-1111-1111-111111111111}'
    }

    It 'finds profiles by name and GUID' {
        $byName = Get-WindowsTerminalProfile -Name '*Command Prompt'
        $byId = Get-WindowsTerminalProfile -Id '{11111111-1111-1111-1111-111111111111}'

        $byName.name | Should -BeExactly 'Developer Command Prompt'
        $byName.guid | Should -BeExactly '{22222222-2222-2222-2222-222222222222}'
        $byId.name | Should -BeExactly 'PowerShell'
    }

    It 'documents and enumerates all settings and fragment profiles without changing the current-profile default' {
        $localFragments = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\Fragments\Fixture'
        $sharedFragments = Join-Path $env:ProgramData 'Microsoft\Windows Terminal\Fragments\Fixture'
        New-Item -ItemType Directory -Path $localFragments, $sharedFragments -Force -ErrorAction Stop | Out-Null
        Set-Content -LiteralPath (Join-Path $localFragments 'local.json') -Value '{"profiles":[{"name":"Local fragment","guid":"{33333333-3333-3333-3333-333333333333}"}]}'
        Set-Content -LiteralPath (Join-Path $sharedFragments 'shared.json') -Value '{"profiles":[{"name":"Shared fragment","guid":"{44444444-4444-4444-4444-444444444444}"}]}'
        $originalProfileId = $env:WT_PROFILE_ID
        try {
            $env:WT_PROFILE_ID = '{44444444-4444-4444-4444-444444444444}'
            $all = @(Get-WindowsTerminalProfile -Name '*' -IncludeFragments)
            $all | Should -HaveCount 4
            $all.name | Should -Be @('PowerShell', 'Developer Command Prompt', 'Local fragment', 'Shared fragment')
            @(Get-WindowsTerminalProfile -IncludeFragments).name | Should -Be @('Shared fragment')
            @(Get-WindowsTerminalProfile).name | Should -Be @('Shared fragment')
            $exampleCode = (Get-Help Get-WindowsTerminalProfile).Examples.Example.Code -join "`n"
            $exampleCode | Should -Match ([regex]::Escape("Get-WindowsTerminalProfile -Name '*' -IncludeFragments"))
        } finally {
            if ($null -eq $originalProfileId) {
                Remove-Item Env:WT_PROFILE_ID -ErrorAction Ignore
            } else {
                $env:WT_PROFILE_ID = $originalProfileId
            }
        }
    }
}

Describe 'Get-ServiceProcess status validity (hermetic)' -Skip:(-not $IsWindows) {
    It 'resolves only PIDs guaranteed valid by the captured native status' {
        $fixture = Join-Path $PSScriptRoot 'fixtures' 'Test-ServiceProcessStatus.ps1'
        $output = & pwsh -NoProfile -NonInteractive -File $fixture
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
        $result = ($output -join "`n") | ConvertFrom-Json -ErrorAction Stop
        $result.Failed | Should -Be 0
        $result.Passed | Should -BeGreaterOrEqual 50
        @($result.Cases | Where-Object { -not $_.Passed }) | Should -HaveCount 0
    }
}

Describe 'Get-ServiceProcess' -Skip:(-not $IsWindows) {
    BeforeAll {
        $script:runningService = Get-Service -ErrorAction SilentlyContinue |
            Where-Object { $_.Status -eq 'Running' } |
            Select-Object -First 1
    }

    It 'is a compiled binary cmdlet' {
        (Get-Command Get-ServiceProcess).CommandType | Should -Be 'Cmdlet'
    }

    It 'returns the hosting process for a single running service' {
        if (-not $script:runningService) { Set-ItResult -Skipped -Because 'no running service is available' }
        $result = Get-ServiceProcess -Name $script:runningService.Name

        $result | Should -Not -BeNullOrEmpty
        $result.Id | Should -BeGreaterThan 0
        $result.ProcessName | Should -Not -BeNullOrEmpty
    }

    It 'returns a System.Diagnostics.Process when a single running service is matched' {
        if (-not $script:runningService) { Set-ItResult -Skipped -Because 'no running service is available' }
        $result = Get-ServiceProcess -Name $script:runningService.Name

        $result | Should -BeOfType [System.Diagnostics.Process]
        $realProcess = Get-Process -Id $result.Id -ErrorAction Stop
        $result.Id | Should -Be $realProcess.Id
    }

    It 'accepts pipeline input from Get-Service' {
        if (-not $script:runningService) { Set-ItResult -Skipped -Because 'no running service is available' }
        $result = Get-Service -Name $script:runningService.Name | Get-ServiceProcess

        $result | Should -Not -BeNullOrEmpty
        $result.Id | Should -BeGreaterThan 0
    }

    It 'accepts input by property name from a custom object' {
        if (-not $script:runningService) { Set-ItResult -Skipped -Because 'no running service is available' }
        $result = [pscustomobject]@{ Name = $script:runningService.Name } | Get-ServiceProcess

        $result | Should -Not -BeNullOrEmpty
        $result.Id | Should -BeGreaterThan 0
    }

    It 'supports wildcards in -Name and emits ServiceProcessInfo objects for multiple matches' {
        $results = @(Get-ServiceProcess -Name '*')

        $results.Count | Should -BeGreaterThan 1
        $results[0].PSObject.TypeNames | Should -Contain 'Shmuelie.Windows.Cmdlets.ServiceProcessInfo'
        if ($script:runningService) {
            $results.Name | Should -Contain $script:runningService.Name
        }
    }

    It 'writes a non-terminating error when no service matches' {
        Get-ServiceProcess -Name 'ThisServiceDoesNotExist_ZZZ*' -ErrorVariable svcErr -ErrorAction SilentlyContinue |
            Out-Null

        $svcErr | Should -Not -BeNullOrEmpty
        [string]$svcErr[0] | Should -BeLike "*No service matched*"
    }

    It 'does not reconfigure anything with -PerService -WhatIf' {
        if (-not $script:runningService) { Set-ItResult -Skipped -Because 'no running service is available' }
        { Get-ServiceProcess -Name $script:runningService.Name -PerService -WhatIf } |
            Should -Not -Throw
    }
}

Describe 'AppInstaller helpers (unit)' -Skip:(-not $IsWindows) {
    It 'formats a package version as Major.Minor.Build.Revision' {
        [Shmuelie.Windows.Cmdlets.AppInstallerHelpers]::FormatVersion(1, 2, 3, 4) |
            Should -BeExactly '1.2.3.4'
    }

    It 'matches <Field> case-insensitively' -ForEach @(
        @{ Field = 'Name'; Value = 'Contoso.App' }
        @{ Field = 'PackageFullName'; Value = 'Contoso.App_1.0.0.0_x64__8wekyb3d8bbwe' }
        @{ Field = 'PackageFamilyName'; Value = 'Contoso.App_8wekyb3d8bbwe' }
    ) {
        $app = [Shmuelie.Windows.Cmdlets.AppInstallerApplication]@{
            Name              = 'Contoso.App'
            PackageFullName   = 'Contoso.App_1.0.0.0_x64__8wekyb3d8bbwe'
            PackageFamilyName = 'Contoso.App_8wekyb3d8bbwe'
        }

        [Shmuelie.Windows.Cmdlets.AppInstallerHelpers]::NameMatches($app, $Value.ToUpperInvariant()) |
            Should -BeTrue
    }

    It 'does not match an unrelated name' {
        $app = [Shmuelie.Windows.Cmdlets.AppInstallerApplication]@{ Name = 'Contoso.App' }
        [Shmuelie.Windows.Cmdlets.AppInstallerHelpers]::NameMatches($app, 'Fabrikam.App') |
            Should -BeFalse
    }

    It 'returns every app when no names are requested' {
        $apps = [Shmuelie.Windows.Cmdlets.AppInstallerApplication[]]@(
            [Shmuelie.Windows.Cmdlets.AppInstallerApplication]@{ Name = 'Contoso.App' }
            [Shmuelie.Windows.Cmdlets.AppInstallerApplication]@{ Name = 'Fabrikam.App' }
        )

        $filtered = @([Shmuelie.Windows.Cmdlets.AppInstallerHelpers]::FilterByNames($apps, $null))
        $filtered | Should -HaveCount 2
    }

    It 'filters to only the requested names' {
        $apps = [Shmuelie.Windows.Cmdlets.AppInstallerApplication[]]@(
            [Shmuelie.Windows.Cmdlets.AppInstallerApplication]@{ Name = 'Contoso.App' }
            [Shmuelie.Windows.Cmdlets.AppInstallerApplication]@{ Name = 'Fabrikam.App' }
        )
        $names = [System.Collections.Generic.List[string]]::new()
        $names.Add('fabrikam.app')

        $filtered = @([Shmuelie.Windows.Cmdlets.AppInstallerHelpers]::FilterByNames($apps, $names))
        $filtered | Should -HaveCount 1
        $filtered[0].Name | Should -BeExactly 'Fabrikam.App'
    }
}

Describe 'Get-AppInstallerApp' -Skip:(-not $IsWindows) {
    It 'is exported as a compiled cmdlet' {
        $command = Get-Command Get-AppInstallerApp
        $command.CommandType | Should -Be 'Cmdlet'
    }

    It 'enumerates without throwing and returns zero or more apps' {
        # CI has no .appinstaller-installed apps, so an empty result is the
        # expected pass. The live WinRT PackageManager enumeration cannot be
        # mocked; assert only that it runs (a throw fails the test) and yields an
        # array (count >= 0).
        $apps = @(Get-AppInstallerApp)
        $apps.Count | Should -BeGreaterOrEqual 0
    }
}

Describe 'Update-AppInstallerApp' -Skip:(-not $IsWindows) {
    It 'is exported as a compiled cmdlet supporting ShouldProcess' {
        $command = Get-Command Update-AppInstallerApp
        $command.CommandType | Should -Be 'Cmdlet'
        $command.Parameters['WhatIf'] | Should -Not -BeNullOrEmpty
    }

    It 'is a no-op under -WhatIf when nothing matches' {
        # No apps match a name that cannot exist, so no update is attempted and
        # -WhatIf must not throw regardless of what is installed.
        { Update-AppInstallerApp -Name 'NoSuch.App.That.Cannot.Exist' -WhatIf } |
            Should -Not -Throw
    }

    It 'accepts pipeline input by package identity property name' {
        $command = Get-Command Update-AppInstallerApp
        $nameParam = $command.Parameters['Name']
        $nameParam.Aliases | Should -Contain 'PackageFamilyName'
        $nameParam.Attributes.ValueFromPipelineByPropertyName | Should -Contain $true
    }

    It 'supports an explicit ByUri parameter set with pipeline-by-value URI input' {
        $command = Get-Command Update-AppInstallerApp
        $command.DefaultParameterSet | Should -BeExactly 'ByName'
        $uriParam = $command.Parameters['Uri']
        $uriParam.Attributes.ValueFromPipeline | Should -Contain $true
        $uriParam.Attributes.ValueFromPipelineByPropertyName | Should -Contain $true
        $uriParam.ParameterSets.Keys | Should -Contain 'ByUri'
        $uriParam.ParameterSets.Keys | Should -Not -Contain 'ByName'
    }
}

Describe 'AppInstaller compiled selection binding (hermetic)' -Skip:(-not $IsWindows) {
    It 'preserves explicit selection across real parameter binding and lifecycle' {
        $fixture = Join-Path $PSScriptRoot 'fixtures' 'Test-AppInstallerSelection.ps1'
        $output = & pwsh -NoProfile -NonInteractive -File $fixture
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
        $result = ($output -join "`n") | ConvertFrom-Json -ErrorAction Stop
        $result.Failed | Should -Be 0
        $result.Passed | Should -BeGreaterOrEqual 47
        @($result.Cases | Where-Object { -not $_.Passed }) | Should -HaveCount 0
    }
}

Describe 'AppInstaller compiled deployment routing (hermetic)' -Skip:(-not $IsWindows) {
    It 'uses only the non-forcing App Installer route on all supported builds without activating WinRT' {
        $fixture = Join-Path $PSScriptRoot 'fixtures' 'Test-AppInstallerDeployment.ps1'
        $output = & pwsh -NoProfile -NonInteractive -File $fixture -AssemblyDirectory (Join-Path $TestDrive 'deployment')
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
        $result = ($output -join "`n") | ConvertFrom-Json -ErrorAction Stop
        $result.Failed | Should -Be 0
        $result.Passed | Should -Be 40
        @($result.Cases | Where-Object { -not $_.Passed }) | Should -HaveCount 0
    }
}

Describe 'AppInstaller compiled request results (hermetic)' -Skip:(-not $IsWindows) {
        BeforeAll {
            if (-not ('AppInstallerTestRuntime' -as [type])) {
                Add-Type -Path (Join-Path $PSScriptRoot 'fixtures' 'AppInstallerTestRuntime.cs') -ErrorAction Stop
            }
            $script:AppInstallerCommandType = [Shmuelie.Windows.Cmdlets.UpdateAppInstallerAppCommand]
            $script:AppInstallerFlags = [Reflection.BindingFlags]'Instance,NonPublic'
            $script:AppInstallerConstructor = $script:AppInstallerCommandType.GetConstructors($script:AppInstallerFlags) |
                Where-Object { $_.GetParameters().Count -eq 2 }
            if (-not $script:AppInstallerConstructor) { throw 'The injectable AppInstaller constructor is required; never use the live service.' }

            function Invoke-AppInstallerTestPhase {
                param([string]$Phase)
                $method = $script:AppInstallerCommandType.GetMethod($Phase, $script:AppInstallerFlags)
                if (-not $method) { throw "Unknown AppInstaller lifecycle phase '$Phase'." }
                $null = $method.Invoke($script:AppInstallerCommand, $null)
            }
        }

        BeforeEach {
            $script:AppInstallerApps = [System.Collections.Generic.List[Shmuelie.Windows.Cmdlets.AppInstallerApplication]]::new()
            $script:AppInstallerApps.Add([Shmuelie.Windows.Cmdlets.AppInstallerApplication]@{
                Name = 'Example.App'
                PackageFullName = 'Example.App_1.2.3.4_x64__publisher'
                PackageFamilyName = 'Example.App_publisher'
                Version = '1.2.3.4'
                AppInstallerUri = 'https://example.com/app.appinstaller'
            })
            $script:AppInstallerRequests = [System.Collections.Generic.List[string]]::new()
            $script:AppInstallerRuntime = [AppInstallerTestRuntime]::new()
            $script:AppInstallerDiscoveryCount = 0
            $script:AppInstallerFailure = $false
            $script:AppInstallerFailureAfter = 0
            $getApps = [Func[System.Collections.Generic.IReadOnlyList[Shmuelie.Windows.Cmdlets.AppInstallerApplication]]]{
                $script:AppInstallerDiscoveryCount++
                return ,$script:AppInstallerApps
            }
            $update = [Action[string]]{
                param($uri)
                # Completion must not be emitted before the service returns.
                if ($script:AppInstallerRuntime.Output.Count -ge $script:AppInstallerRequests.Count + 1) {
                    throw 'Premature request completion.'
                }
                $script:AppInstallerRequests.Add($uri)
                if ($script:AppInstallerFailure -and $script:AppInstallerRequests.Count -gt $script:AppInstallerFailureAfter) {
                    throw 'Synthetic AppInstaller service failure.'
                }
            }
            $script:AppInstallerCommand = $script:AppInstallerConstructor.Invoke([object[]]@($getApps, $update))
            $script:AppInstallerCommand.CommandRuntime = $script:AppInstallerRuntime
            $script:AppInstallerCommand.PassThru.IsPresent | Should -BeFalse
            $script:AppInstallerCommand.PassThru = $true
            Invoke-AppInstallerTestPhase BeginProcessing
        }

        It 'advertises opt-in PassThru, ShouldProcess, and the request result type' {
            $command = Get-Command 'Shmuelie.Windows\Update-AppInstallerApp' -ListImported
            $command.CommandType | Should -Be Cmdlet
            $command.Parameters.PassThru.ParameterType | Should -Be ([System.Management.Automation.SwitchParameter])
            $command.Parameters.Keys | Should -Contain WhatIf
            $command.Parameters.Keys | Should -Contain Confirm
            $command.OutputType.Name | Should -Contain 'Shmuelie.Windows.Cmdlets.AppInstallerUpdateRequestResult'
        }

        It 'preserves property-name pipeline binding for Name and its identity aliases' {
            $parameter = (Get-Command 'Shmuelie.Windows\Update-AppInstallerApp' -ListImported).Parameters.Name
            $parameter.ParameterType | Should -Be ([string[]])
            $parameter.Attributes.ValueFromPipelineByPropertyName | Should -Contain $true
            foreach ($alias in 'PackageName', 'PackageFullName', 'PackageFamilyName') {
                $parameter.Aliases | Should -Contain $alias
            }
            $uriParameter = (Get-Command 'Shmuelie.Windows\Update-AppInstallerApp' -ListImported).Parameters.Uri
            $uriParameter.Attributes.ValueFromPipeline | Should -Contain $true
            $uriParameter.Attributes.ValueFromPipelineByPropertyName | Should -Contain $true
            $uriParameter.Aliases | Should -Not -Contain 'AppInstallerUri'
        }

        It 'matches <Field> and emits completion only after the synthetic service returns' -ForEach @(
            @{ Field = 'Name' }; @{ Field = 'PackageFullName' }; @{ Field = 'PackageFamilyName' }
        ) {
            $script:AppInstallerCommand.Name = @($script:AppInstallerApps[0].$Field.ToUpperInvariant())
            Invoke-AppInstallerTestPhase ProcessRecord
            $script:AppInstallerDiscoveryCount | Should -Be 0
            $script:AppInstallerRuntime.Output | Should -HaveCount 0
            Invoke-AppInstallerTestPhase EndProcessing
            $script:AppInstallerRequests | Should -Be @('https://example.com/app.appinstaller')
            $script:AppInstallerRuntime.PromptCount | Should -Be 1
            $script:AppInstallerRuntime.Output | Should -HaveCount 1
            $result = $script:AppInstallerRuntime.Output[0]
            $result.PSTypeNames[0] | Should -BeExactly 'Shmuelie.Windows.AppInstallerUpdateRequestResult'
            $result.PackageFullName | Should -BeExactly $script:AppInstallerApps[0].PackageFullName
            $result.PackageFamilyName | Should -BeExactly $script:AppInstallerApps[0].PackageFamilyName
            $result.AppInstallerUri | Should -BeExactly 'https://example.com/app.appinstaller'
            $result.Uri | Should -BeExactly 'https://example.com/app.appinstaller'
            $result.Operation | Should -BeExactly UpdateCheck
            $result.Status | Should -BeExactly Completed
            $result.Error | Should -BeNullOrEmpty
            $result.RequestCompleted | Should -BeTrue
            $result.PSObject.Properties.Name | Should -Not -Contain ResultingVersion
            $result.PSObject.Properties.Name | Should -Not -Contain Updated
        }

        It 'keeps default and explicit PassThru false calls void' {
            $script:AppInstallerCommand.PassThru = $false
            Invoke-AppInstallerTestPhase ProcessRecord
            Invoke-AppInstallerTestPhase EndProcessing
            $script:AppInstallerRequests | Should -HaveCount 1
            $script:AppInstallerRuntime.Output | Should -HaveCount 0
        }

        It 'accumulates multiple requested identities across records and emits per request' {
            $script:AppInstallerApps.Add([Shmuelie.Windows.Cmdlets.AppInstallerApplication]@{
                Name = 'Other.App'
                PackageFullName = 'Other.App_2.0.0.0_x64__publisher'
                PackageFamilyName = 'Other.App_publisher'
                AppInstallerUri = 'https://example.com/other.appinstaller'
            })
            foreach ($app in $script:AppInstallerApps) {
                $script:AppInstallerCommand.Name = @($app.PackageFullName)
                Invoke-AppInstallerTestPhase ProcessRecord
            }
            Invoke-AppInstallerTestPhase EndProcessing
            $script:AppInstallerRuntime.Output | Should -HaveCount 2
            $script:AppInstallerRequests | Should -HaveCount 2
        }

        It 'does not emit completion or call the service when ShouldProcess declines' {
            $script:AppInstallerRuntime.Approve = $false
            Invoke-AppInstallerTestPhase ProcessRecord
            Invoke-AppInstallerTestPhase EndProcessing
            $script:AppInstallerRuntime.PromptCount | Should -Be 1
            $script:AppInstallerRequests | Should -HaveCount 0
            $script:AppInstallerRuntime.Errors | Should -HaveCount 0
            $script:AppInstallerRuntime.Output | Should -HaveCount 0
        }

        It 'never reports an unmatched or disappeared application as completed' {
            $script:AppInstallerCommand.Name = @('Missing.App')
            Invoke-AppInstallerTestPhase ProcessRecord
            Invoke-AppInstallerTestPhase EndProcessing
            $script:AppInstallerRuntime.PromptCount | Should -Be 0
            $script:AppInstallerRequests | Should -HaveCount 0
            $script:AppInstallerRuntime.Errors | Should -HaveCount 0
            $script:AppInstallerRuntime.Output | Should -HaveCount 0
        }

        It 'never reports an application with a missing URI as completed' {
            $script:AppInstallerApps.Clear()
            $script:AppInstallerApps.Add([Shmuelie.Windows.Cmdlets.AppInstallerApplication]@{ Name = 'Example.App' })
            Invoke-AppInstallerTestPhase ProcessRecord
            Invoke-AppInstallerTestPhase EndProcessing
            $script:AppInstallerRuntime.PromptCount | Should -Be 0
            $script:AppInstallerRequests | Should -HaveCount 0
            $script:AppInstallerRuntime.Errors | Should -HaveCount 0
            $script:AppInstallerRuntime.Output | Should -HaveCount 0
        }

        It 'reports service failures without terminating and emits failed completion output' {
            $script:AppInstallerFailure = $true
            Invoke-AppInstallerTestPhase ProcessRecord
            Invoke-AppInstallerTestPhase EndProcessing
            $script:AppInstallerRequests | Should -HaveCount 1
            $script:AppInstallerRuntime.Errors | Should -HaveCount 1
            $script:AppInstallerRuntime.Errors[0].FullyQualifiedErrorId | Should -BeExactly 'AppInstallerUpdateFailed'
            $script:AppInstallerRuntime.Output | Should -HaveCount 1
            $script:AppInstallerRuntime.Output[0].Status | Should -BeExactly Failed
            $script:AppInstallerRuntime.Output[0].RequestCompleted | Should -BeFalse
        }

        It 'retains earlier completed requests when a later request fails' {
            $script:AppInstallerApps.Add([Shmuelie.Windows.Cmdlets.AppInstallerApplication]@{
                Name = 'Other.App'
                AppInstallerUri = 'https://example.com/other.appinstaller'
            })
            $script:AppInstallerFailure = $true
            $script:AppInstallerFailureAfter = 1
            Invoke-AppInstallerTestPhase ProcessRecord
            Invoke-AppInstallerTestPhase EndProcessing
            $script:AppInstallerRequests | Should -HaveCount 2
            $script:AppInstallerRuntime.Errors | Should -HaveCount 1
            $script:AppInstallerRuntime.Output | Should -HaveCount 2
            $script:AppInstallerRuntime.Output[0].Name | Should -BeExactly 'Example.App'
            $script:AppInstallerRuntime.Output[0].Status | Should -BeExactly Completed
            $script:AppInstallerRuntime.Output[1].Status | Should -BeExactly Failed
        }
}

Describe 'WindowsCli wsl and wt predictor and native tab completion' -Tag 'WindowsCliWslWt' -Skip:(-not $IsWindows) {
    BeforeAll {
        $script:winCliRoot = (New-Item -ItemType Directory -Path (
            Join-Path $TestDrive "windows-cli-wsl-wt-$([guid]::NewGuid().ToString('N'))"
        ) -ErrorAction Stop).FullName
        $script:winCliSource = Join-Path $repoRoot 'modules' 'Shmuelie.Windows' 'Predictor'
        Copy-Item -LiteralPath (Join-Path $script:winCliSource 'WindowsCliPredictor.csproj') -Destination $script:winCliRoot -ErrorAction Stop
        Copy-Item -LiteralPath (Join-Path $script:winCliSource 'WindowsCli') -Destination (Join-Path $script:winCliRoot 'WindowsCli') -Recurse -ErrorAction Stop
        $script:winCliBin = Join-Path $script:winCliRoot 'bin'
        $dotnet = (Get-Command dotnet -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        $buildOutput = & $dotnet build (Join-Path $script:winCliRoot 'WindowsCliPredictor.csproj') `
            -c Release -o $script:winCliBin --nologo -v q --disable-build-servers -p:UseSharedCompilation=false 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "WindowsCliPredictor source build failed (exit $LASTEXITCODE): $($buildOutput -join [Environment]::NewLine)"
        }
        $script:winCliPwsh = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    }

    AfterAll {
        if ($script:winCliRoot -and (Test-Path -LiteralPath $script:winCliRoot)) {
            if ((Split-Path $script:winCliRoot -Parent) -cne $TestDrive) {
                throw 'Refusing cleanup outside the owned WindowsCli TestDrive.'
            }
            Remove-Item -LiteralPath $script:winCliRoot -Recurse -Force -ErrorAction Stop
        }
    }

    It 'predicts and tab-completes wsl and wt safely from local metadata' {
        $output = & $script:winCliPwsh -NoProfile -NonInteractive -File (
            Join-Path $PSScriptRoot 'fixtures' 'Test-WindowsCliWslWt.ps1'
        ) -AssemblyPath (Join-Path $script:winCliBin 'WindowsCliPredictor.dll') `
            -ModuleManifestPath (Join-Path $repoRoot 'modules' 'Shmuelie.Windows' 'Shmuelie.Windows.psd1') 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Isolated wsl/wt prediction/completion test failed (exit $LASTEXITCODE): $($output -join [Environment]::NewLine)"
        }
        $result = ($output -join "`n") | ConvertFrom-Json
        $result.Failed | Should -Be 0
        $result.Passed | Should -Be 4
    }

    It 'predicts and tab-completes sc.exe, net, taskkill, and tasklist without touching PowerShell sc alias' {
        $output = & $script:winCliPwsh -NoProfile -NonInteractive -File (
            Join-Path $PSScriptRoot 'fixtures' 'Test-WindowsCliSvcProc.ps1'
        ) -AssemblyPath (Join-Path $script:winCliBin 'WindowsCliPredictor.dll') `
            -ModuleManifestPath (Join-Path $repoRoot 'modules' 'Shmuelie.Windows' 'Shmuelie.Windows.psd1') 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Isolated svc/proc prediction/completion test failed (exit $LASTEXITCODE): $($output -join [Environment]::NewLine)"
        }
        $result = ($output -join "`n") | ConvertFrom-Json
        $result.Failed | Should -Be 0
        $result.Passed | Should -Be 4
    }

    It 'predicts and tab-completes reg, schtasks, and netsh safely' {
        $output = & $script:winCliPwsh -NoProfile -NonInteractive -File (
            Join-Path $PSScriptRoot 'fixtures' 'Test-WindowsCliRegTasksNetsh.ps1'
        ) -AssemblyPath (Join-Path $script:winCliBin 'WindowsCliPredictor.dll') `
            -ModuleManifestPath (Join-Path $repoRoot 'modules' 'Shmuelie.Windows' 'Shmuelie.Windows.psd1') 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Isolated reg/schtasks/netsh prediction/completion test failed (exit $LASTEXITCODE): $($output -join [Environment]::NewLine)"
        }
        $result = ($output -join "`n") | ConvertFrom-Json
        $result.Failed | Should -Be 0
        $result.Passed | Should -Be 3
    }

    It 'predicts and tab-completes robocopy, icacls, certutil, and dism safely' {
        $output = & $script:winCliPwsh -NoProfile -NonInteractive -File (
            Join-Path $PSScriptRoot 'fixtures' 'Test-WindowsCliFileSecDism.ps1'
        ) -AssemblyPath (Join-Path $script:winCliBin 'WindowsCliPredictor.dll') `
            -ModuleManifestPath (Join-Path $repoRoot 'modules' 'Shmuelie.Windows' 'Shmuelie.Windows.psd1') 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Isolated robocopy/icacls/certutil/dism prediction/completion test failed (exit $LASTEXITCODE): $($output -join [Environment]::NewLine)"
        }
        $result = ($output -join "`n") | ConvertFrom-Json
        $result.Failed | Should -Be 0
        $result.Passed | Should -Be 4
    }

    It 'registers and unregisters WindowsCli predictor cleanly without PowerShell.OnIdle' {
        $staged = Join-Path $script:winCliRoot ("lifecycle-" + [guid]::NewGuid().ToString('N')) 'Shmuelie.Windows'
        Copy-Item -LiteralPath (Join-Path $repoRoot 'modules' 'Shmuelie.Windows') -Destination $staged -Recurse -Force
        $bin = New-Item -ItemType Directory -Path (Join-Path $staged 'bin') -Force
        Copy-Item -LiteralPath (Join-Path $script:winCliBin 'WindowsCliPredictor.dll') -Destination (Join-Path $bin.FullName 'WindowsCliPredictor.dll') -Force
        $manifest = Join-Path $staged 'Shmuelie.Windows.psd1'
        $probe = @"
`$ErrorActionPreference = 'Stop'
`$idleBefore = @(Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -Force -ErrorAction Ignore).Count
`$mod = Import-Module '$($manifest.Replace("'", "''"))' -Force -PassThru
if (@(Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -Force -ErrorAction Ignore).Count -ne `$idleBefore) { throw 'Added PowerShell.OnIdle subscriber.' }
if ((Get-PSSubsystem -Kind CommandPredictor).Implementations.Name -notcontains 'WindowsCli') { throw 'WindowsCli predictor not registered.' }
Remove-Module `$mod -Force
if ((Get-PSSubsystem -Kind CommandPredictor).Implementations.Name -contains 'WindowsCli') { throw 'WindowsCli predictor leaked after removal.' }
'ok'
"@
        $output = & $script:winCliPwsh -NoProfile -NonInteractive -Command $probe 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "WindowsCli lifecycle probe failed (exit $LASTEXITCODE): $($output -join [Environment]::NewLine)"
        }
        ($output | Select-Object -Last 1).ToString().Trim() | Should -BeExactly 'ok'
    }
}
