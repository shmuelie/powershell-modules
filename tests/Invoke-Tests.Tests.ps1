#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
    $script:repoRoot = Split-Path (Split-Path $PSCommandPath -Parent) -Parent
    $script:runnerPath = Join-Path $script:repoRoot 'build' 'Invoke-Tests.ps1'

    function New-RunnerTestPesterModule {
        param([version]$Version, [string]$Prerelease = '')

        [pscustomobject]@{
            Name = 'Pester'
            Version = $Version
            Path = Join-Path $script:repoRoot 'mock-modules' 'Pester' $Version.ToString() 'Pester.psd1'
            PrivateData = @{ PSData = @{ Prerelease = $Prerelease } }
        }
    }

    # Keep bootstrap tests independent of installed package managers and feeds.
    function Install-Module {
        [CmdletBinding()]
        param(
            [string[]]$Name,
            [version]$MinimumVersion,
            [version]$MaximumVersion,
            [string]$Scope,
            [switch]$Force,
            [switch]$AllowPrerelease
        )
        throw 'Unmocked module installation is forbidden.'
    }
}

Describe 'Invoke-Tests runner policy' {
    # Dot-source the runner below so its mocks share the test's script-scoped state.
    BeforeEach {
        $script:availableModules = @()
        $script:runnerConfiguration = New-PesterConfiguration

        Mock Get-Module { $script:availableModules } -ParameterFilter {
            $ListAvailable -and $Name -eq 'Pester'
        }
        Mock Install-Module { throw 'Unexpected module installation.' }
        Mock Import-Module {}
        Mock New-PesterConfiguration { $script:runnerConfiguration }
        Mock Invoke-Pester {}
        Mock Write-Information {}
    }

    It 'selects <ExpectedVersion> from <Scenario> without installing' -ForEach @(
        @{
            Scenario = 'mixed installed major versions in non-version order'
            Versions = @('7.0.0', '6.9.0', '6.12.0', '5.12.0', '6.2.0', '6.10.0', '8.0.0')
            ExpectedVersion = '6.12.0'
        }
        @{
            Scenario = 'the exact minimum with older and newer unsupported releases'
            Versions = @('6.1.999', '7.0.0', '6.2.0')
            ExpectedVersion = '6.2.0'
        }
        @{
            Scenario = 'four-component patch versions'
            Versions = @('6.2.0', '6.2.0.1', '7.0.0')
            ExpectedVersion = '6.2.0.1'
        }
        @{
            Scenario = 'the highest representable version in the supported major'
            Versions = @('7.0.0', '6.2147483647.2147483647.2147483647', '6.9.0')
            ExpectedVersion = '6.2147483647.2147483647.2147483647'
        }
    ) {
        $script:availableModules = @($Versions | ForEach-Object { New-RunnerTestPesterModule $_ })
        $script:expectedModulePath = (New-RunnerTestPesterModule $ExpectedVersion).Path

        . $script:runnerPath -Path 'selected.Tests.ps1'

        Should -Invoke Get-Module -Exactly -Times 1 -ParameterFilter {
            $ListAvailable -and $Name -eq 'Pester'
        }
        Should -Invoke Install-Module -Times 0
        Should -Invoke Import-Module -Exactly -Times 1
        Should -Invoke Import-Module -Exactly -Times 1 -ParameterFilter {
            $Name -eq $script:expectedModulePath -and $Force
        }
        Should -Invoke Invoke-Pester -Exactly -Times 1
        $script:runnerConfiguration.Run.Path.Value | Should -Be @('selected.Tests.ps1')
        $script:runnerConfiguration.Run.Throw.Value | Should -BeTrue
        $script:runnerConfiguration.Output.Verbosity.Value | Should -Be 'Detailed'
        $script:runnerConfiguration.TestResult.Enabled.Value | Should -BeFalse
    }

    It 'prefers a stable release over a newer prerelease' {
        $script:availableModules = @(
            New-RunnerTestPesterModule '6.3.0' -Prerelease 'beta.1'
            New-RunnerTestPesterModule '6.2.0'
        )
        $script:expectedModulePath = (New-RunnerTestPesterModule '6.2.0').Path

        . $script:runnerPath

        Should -Invoke Install-Module -Times 0
        Should -Invoke Import-Module -Exactly -Times 1 -ParameterFilter {
            $Name -eq $script:expectedModulePath -and $Force
        }
    }

    It 'installs only the supported range when <Scenario>' -ForEach @(
        @{ Scenario = 'no Pester is installed'; Versions = @(); Prerelease = '' }
        @{ Scenario = 'only versions below the minimum are installed'; Versions = @('3.4.0', '5.12.0', '6.1.999'); Prerelease = '' }
        @{ Scenario = 'only unsupported newer majors are installed'; Versions = @('7.0.0', '7.2.0', '8.0.0'); Prerelease = '' }
        @{ Scenario = 'only prereleases are installed'; Versions = @('6.2.0', '6.3.0'); Prerelease = 'beta.1' }
    ) {
        $script:availableModules = @($Versions | ForEach-Object { New-RunnerTestPesterModule $_ -Prerelease $Prerelease })
        $script:expectedModulePath = (New-RunnerTestPesterModule '6.9.0').Path
        Mock Install-Module {
            $script:availableModules += @(
                New-RunnerTestPesterModule '6.2.0'
                New-RunnerTestPesterModule '6.9.0'
                New-RunnerTestPesterModule '7.0.0'
                New-RunnerTestPesterModule '6.10.0' -Prerelease 'beta.1'
            )
        }

        . $script:runnerPath -Path 'selected.Tests.ps1'

        Should -Invoke Install-Module -Exactly -Times 1
        Should -Invoke Install-Module -Exactly -Times 1 -ParameterFilter {
            $Name -eq 'Pester' -and
            [version]$MinimumVersion -eq [version]'6.2.0' -and
            [version]$MaximumVersion -eq [version]'6.2147483647.2147483647.2147483647' -and
            $Scope -eq 'CurrentUser' -and $Force -and -not $AllowPrerelease
        }
        Should -Invoke Get-Module -Exactly -Times 2 -ParameterFilter {
            $ListAvailable -and $Name -eq 'Pester'
        }
        Should -Invoke Import-Module -Exactly -Times 1 -ParameterFilter {
            $Name -eq $script:expectedModulePath -and $Force
        }
        Should -Invoke Invoke-Pester -Exactly -Times 1
    }

    It 'fails rather than importing an unsupported version after installation' {
        $script:availableModules = @(New-RunnerTestPesterModule '7.0.0')
        Mock Install-Module {}

        { . $script:runnerPath } |
            Should -Throw '*Unable to locate or install stable Pester >=6.2.0 and <7.0.0.*'

        Should -Invoke Install-Module -Exactly -Times 1
        Should -Invoke Import-Module -Times 0
        Should -Invoke Invoke-Pester -Times 0
    }

    It 'propagates installation errors without importing or running tests' {
        Mock Install-Module { throw 'Module installation failed.' }

        { . $script:runnerPath } | Should -Throw '*Module installation failed.*'

        Should -Invoke Import-Module -Times 0
        Should -Invoke Invoke-Pester -Times 0
    }

    It 'propagates import errors without running tests' {
        $script:availableModules = @(New-RunnerTestPesterModule '6.9.0')
        Mock Import-Module { throw 'Module import failed.' }

        { . $script:runnerPath } | Should -Throw '*Module import failed.*'

        Should -Invoke Install-Module -Times 0
        Should -Invoke Invoke-Pester -Times 0
    }

    It 'defaults to the repository tests directory' {
        $script:availableModules = @(New-RunnerTestPesterModule '6.9.0')

        . $script:runnerPath

        $script:runnerConfiguration.Run.Path.Value | Should -Be @(Join-Path $script:repoRoot 'tests')
        Should -Invoke Invoke-Pester -Exactly -Times 1 -ParameterFilter {
            $Configuration -eq $script:runnerConfiguration
        }
    }

    It 'propagates test failures to the caller' {
        $script:availableModules = @(New-RunnerTestPesterModule '6.9.0')
        Mock Invoke-Pester { throw 'Test run failed.' }

        { . $script:runnerPath } | Should -Throw '*Test run failed.*'

        $script:runnerConfiguration.Run.Throw.Value | Should -BeTrue
    }

    It 'rejects invalid shard parameters before discovering or running tests' -ForEach @(
        @{ ShardArgs = @{ ShardIndex = 1 }; Pattern = '*both -ShardIndex and -ShardCount*' }
        @{ ShardArgs = @{ ShardCount = 4 }; Pattern = '*both -ShardIndex and -ShardCount*' }
        @{ ShardArgs = @{ ShardIndex = 0; ShardCount = 4 }; Pattern = '*both -ShardIndex and -ShardCount*' }
        @{ ShardArgs = @{ ShardIndex = 5; ShardCount = 4 }; Pattern = '*must be between 1 and ShardCount*' }
        @{ ShardArgs = @{ ShardIndex = -1; ShardCount = 4 }; Pattern = '*positive integers*' }
    ) {
        $script:availableModules = @(New-RunnerTestPesterModule '6.9.0')

        { . $script:runnerPath @ShardArgs } | Should -Throw $Pattern

        Should -Invoke Invoke-Pester -Times 0
    }

    It 'expands Path directories and excludes files listed in ExcludePath' {
        $script:availableModules = @(New-RunnerTestPesterModule '6.9.0')
        $dir = Join-Path $TestDrive ('exclude-' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -Path $dir -ItemType Directory
        $alpha = Join-Path $dir 'Alpha.Tests.ps1'
        $beta = Join-Path $dir 'Beta.Tests.ps1'
        $gamma = Join-Path $dir 'Gamma.Tests.ps1'
        Set-Content -LiteralPath $alpha, $beta, $gamma -Value '# fixture'

        . $script:runnerPath -Path $dir -ExcludePath @('Beta.Tests.ps1')

        $script:runnerConfiguration.Run.Path.Value | Should -Be @($alpha, $gamma)
        Should -Invoke Invoke-Pester -Exactly -Times 1
    }

    It 'fails closed when ExcludePath removes every test file' {
        $script:availableModules = @(New-RunnerTestPesterModule '6.9.0')
        $dir = Join-Path $TestDrive ('exclude-all-' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -Path $dir -ItemType Directory
        Set-Content -LiteralPath (Join-Path $dir 'Only.Tests.ps1') -Value '# fixture'

        { . $script:runnerPath -Path $dir -ExcludePath @('Only.Tests.ps1') } |
            Should -Throw '*No test files remained*'

        Should -Invoke Invoke-Pester -Times 0
    }

    It 'partitions discovered top-level Describe blocks across shards without overlap or omission, keeping -ForEach expansions together' {
        $script:availableModules = @(New-RunnerTestPesterModule '6.9.0')
        $fakeDiscovery = [pscustomobject]@{
            Containers = @(
                [pscustomobject]@{
                    Blocks = @(
                        [pscustomobject]@{ ScriptBlock = [pscustomobject]@{ File = 'A.Tests.ps1' }; StartLine = 10; Tests = @(1..10); Blocks = @() }
                        # Two expanded blocks sharing the same File:StartLine (Describe -ForEach)
                        [pscustomobject]@{ ScriptBlock = [pscustomobject]@{ File = 'A.Tests.ps1' }; StartLine = 30; Tests = @(1..4); Blocks = @() }
                        [pscustomobject]@{ ScriptBlock = [pscustomobject]@{ File = 'A.Tests.ps1' }; StartLine = 30; Tests = @(1..4); Blocks = @() }
                        [pscustomobject]@{ ScriptBlock = [pscustomobject]@{ File = 'A.Tests.ps1' }; StartLine = 50; Tests = @(1..6); Blocks = @() }
                        [pscustomobject]@{ ScriptBlock = [pscustomobject]@{ File = 'A.Tests.ps1' }; StartLine = 70; Tests = @(1..3); Blocks = @() }
                        [pscustomobject]@{ ScriptBlock = [pscustomobject]@{ File = 'A.Tests.ps1' }; StartLine = 90; Tests = @(1..2); Blocks = @() }
                    )
                }
            )
        }

        $selectedByShard = @{}
        foreach ($shard in 1..3) {
            $script:configs = [System.Collections.Generic.List[object]]::new()
            Mock New-PesterConfiguration {
                $c = [pscustomobject]@{
                    Run        = [pscustomobject]@{ Path = $null; SkipRun = $false; PassThru = $false; Throw = $false }
                    Output     = [pscustomobject]@{ Verbosity = '' }
                    TestResult = [pscustomobject]@{ Enabled = $true }
                    Filter     = [pscustomobject]@{ Line = $null }
                }
                $script:configs.Add($c)
                $c
            }
            Mock Invoke-Pester {
                if ($Configuration.Run.SkipRun) { return $fakeDiscovery }
            }

            . $script:runnerPath -Path 'A.Tests.ps1' -ShardIndex $shard -ShardCount 3
            $runConfig = $script:configs | Where-Object { -not $_.Run.SkipRun } | Select-Object -First 1
            $selectedByShard[$shard] = @($runConfig.Filter.Line)
        }

        $allAssigned = @($selectedByShard.Values | ForEach-Object { $_ })
        $expectedKeys = @('A.Tests.ps1:10', 'A.Tests.ps1:30', 'A.Tests.ps1:50', 'A.Tests.ps1:70', 'A.Tests.ps1:90')
        ($allAssigned | Sort-Object) | Should -Be ($expectedKeys | Sort-Object)
        ($allAssigned | Select-Object -Unique).Count | Should -Be $expectedKeys.Count
    }
}
