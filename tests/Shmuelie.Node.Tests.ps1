#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
    $repoRoot = Split-Path (Split-Path $PSCommandPath -Parent) -Parent
    $script:ModuleManifest = [System.IO.Path]::Combine($repoRoot, 'modules', 'Shmuelie.Node', 'Shmuelie.Node.psd1')
    Import-Module $script:ModuleManifest -Force

    # Provide a stub so 'nvm' is mockable on machines where nvm is not installed
    # (e.g. CI). Without an existing command, Pester's Mock throws
    # CommandNotFoundException. The stub also shadows any real nvm for determinism.
    function global:nvm { }
    function global:npm { }

    function ConvertTo-SingleQuotedLiteral {
        param([Parameter(Mandatory)][string]$Value)

        "'" + ($Value -replace "'", "''") + "'"
    }
}

Describe 'Node predictor literal arguments' -Tag 'PredictorLiteralArguments' {
        BeforeAll {
            $script:predictionRoot = (New-Item -ItemType Directory -Path (
                Join-Path $TestDrive "node-predictor-literals-$([guid]::NewGuid().ToString('N'))"
            ) -ErrorAction Stop).FullName
            $sourceRoot = Split-Path (Split-Path $PSCommandPath -Parent) -Parent
            $predictionSource = Join-Path $sourceRoot 'modules' 'Shmuelie.Node' 'Predictor'
            Copy-Item -LiteralPath @(
                Join-Path $predictionSource 'NodePredictor.cs'
                Join-Path $predictionSource 'NodePredictor.csproj'
            ) -Destination $script:predictionRoot -ErrorAction Stop
            $script:predictionBin = Join-Path $script:predictionRoot 'bin'
            $script:predictionPwsh = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
            $dotnet = (Get-Command dotnet -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
            $previousBuildLogPath = $env:MSBUILDDEBUGPATH
            try {
                $env:MSBUILDDEBUGPATH = Join-Path $script:predictionRoot 'build-logs'
                $buildOutput = & $dotnet build (Join-Path $script:predictionRoot 'NodePredictor.csproj') `
                    -c Release -o $script:predictionBin --nologo -v q --disable-build-servers -p:UseSharedCompilation=false 2>&1
                $buildExitCode = $LASTEXITCODE
            } finally {
                $env:MSBUILDDEBUGPATH = $previousBuildLogPath
            }
            if ($buildExitCode -ne 0) {
                throw "Node predictor source build failed (exit $buildExitCode): $($buildOutput -join [Environment]::NewLine)"
            }
        }

        AfterAll {
            if ($script:predictionRoot -and (Test-Path -LiteralPath $script:predictionRoot)) {
                if ((Split-Path $script:predictionRoot -Parent) -cne $TestDrive) {
                    throw 'Refusing cleanup outside the owned prediction TestDrive.'
                }
                Remove-Item -LiteralPath $script:predictionRoot -Recurse -Force -ErrorAction Stop
            }
        }

        It 'parses real cached Node predictions as unchanged literal arguments and fails closed for invalid slots' {
            $output = & $script:predictionPwsh -NoProfile -NonInteractive -File (
                Join-Path $PSScriptRoot 'fixtures' 'Test-NodePrediction.ps1'
            ) -AssemblyPath (Join-Path $script:predictionBin 'NodePredictor.dll') 2>&1
            if ($LASTEXITCODE -ne 0) {
                throw "Isolated Node prediction test failed (exit $LASTEXITCODE): $($output -join [Environment]::NewLine)"
            }

            $result = ($output -join "`n") | ConvertFrom-Json
            $result.Failed | Should -Be 0
            $result.PositiveCases | Should -Be 10
            $result.NegativeCases | Should -Be 10
            $result.Passed | Should -Be 20
        }
    }

    Describe 'Node predictor lifecycle ownership' -Tag 'PredictorLifecycle' {
        BeforeAll {
            $script:lifecycleRoot = (New-Item -ItemType Directory -Path (
                Join-Path $TestDrive "node-predictor-lifecycle-$([guid]::NewGuid().ToString('N'))"
            ) -ErrorAction Stop).FullName
            $script:lifecyclePwsh = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
            $script:lifecycleSource = Join-Path (Split-Path (Split-Path $PSCommandPath -Parent) -Parent) 'modules' 'Shmuelie.Node'
            $script:lifecycleScript = Join-Path $script:lifecycleRoot 'lifecycle.ps1'
                Set-Content -LiteralPath $script:lifecycleScript -Encoding utf8 -Value @'
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Root
    )
    $ErrorActionPreference = 'Stop'
    $module = $null
    $originalLocation = Get-Location
    try {
        $null = New-Item -ItemType Directory -Path $Root -ErrorAction Stop
        $staged = Join-Path $Root 'Shmuelie.Node'
        $null = New-Item -ItemType Directory -Path $staged -ErrorAction Stop
        Get-ChildItem -LiteralPath $Source -File | Copy-Item -Destination $staged -ErrorAction Stop
        foreach ($folder in @('Private', 'Public')) {
            $folderPath = Join-Path $Source $folder
            if (Test-Path -LiteralPath $folderPath -PathType Container) {
                Copy-Item -LiteralPath $folderPath -Destination (Join-Path $staged $folder) -Recurse -ErrorAction Stop
            }
        }
        Copy-Item -LiteralPath (Join-Path $Source 'Predictor') -Destination (Join-Path $staged 'Predictor') -Recurse -ErrorAction Stop
        $bin = Join-Path $staged 'bin'
        $dotnet = (Get-Command dotnet -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        $buildOutput = & $dotnet build (Join-Path $staged 'Predictor' 'NodePredictor.csproj') -c Release -o $bin --nologo -v q --disable-build-servers -p:UseSharedCompilation=false 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "NodePredictor build failed: $($buildOutput -join [Environment]::NewLine)"
        }

        $beforeSubscribers = @(Get-EventSubscriber -Force)
        $beforeJobs = @(Get-Job)
        $beforeOnIdle = @(Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -ErrorAction SilentlyContinue).Count
        $beforeIds = @($beforeSubscribers | Select-Object -ExpandProperty SubscriptionId)
        $beforeJobIds = @($beforeJobs | Select-Object -ExpandProperty Id)

        $module = Import-Module (Join-Path $staged 'Shmuelie.Node.psd1') -Force -PassThru -ErrorAction Stop
        if ((Get-PSSubsystem -Kind CommandPredictor).Implementations.Name -notcontains 'Node') {
            throw 'Node predictor must be registered while the module is loaded.'
        }
        if (-not ('NodePredictor.NodeCommandPredictor' -as [type])) {
            throw 'Node predictor type was not loaded.'
        }

        $afterImportSubscribers = @(Get-EventSubscriber -Force)
        $afterImportJobs = @(Get-Job)
        if (@($afterImportSubscribers | Where-Object SubscriptionId -NotIn $beforeIds).Count -ne 0) {
            throw 'Module created unexpected event subscribers during import.'
        }
        if (@($afterImportJobs | Where-Object Id -NotIn $beforeJobIds).Count -ne 0) {
            throw 'Module created unexpected jobs during import.'
        }
        if (@(Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -ErrorAction SilentlyContinue).Count -ne $beforeOnIdle) {
            throw 'Module subscribed to PowerShell.OnIdle during import.'
        }

        Remove-Module -ModuleInfo $module -Force -ErrorAction Stop
        $module = $null

        if ((Get-PSSubsystem -Kind CommandPredictor).Implementations.Name -contains 'Node') {
            throw 'Node predictor registration leaked after module removal.'
        }
        if (Get-Module NodePredictor) {
            throw 'Loader-owned NodePredictor binary module leaked after removal.'
        }
        if (@(Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -ErrorAction SilentlyContinue).Count -ne $beforeOnIdle) {
            throw 'Module modified PowerShell.OnIdle subscriptions during cleanup.'
        }
        if (@(Get-EventSubscriber -Force | Where-Object SubscriptionId -NotIn $beforeIds).Count -ne 0) {
            throw 'Module leaked event subscribers after removal.'
        }
        if (@(Get-Job | Where-Object Id -NotIn $beforeJobIds).Count -ne 0) {
            throw 'Module leaked jobs after removal.'
        }

        [pscustomobject]@{
            SubscribersPreserved = $beforeIds.Count
            JobsPreserved = $beforeJobIds.Count
            OnIdlePreserved = $beforeOnIdle
        } | ConvertTo-Json -Compress
    } finally {
        if ($module) { Remove-Module -ModuleInfo $module -Force -ErrorAction SilentlyContinue }
        Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -ErrorAction SilentlyContinue | Out-Null
        Set-Location -LiteralPath $originalLocation.ProviderPath -ErrorAction Stop
    }
'@
        }

        AfterAll {
            if ($script:lifecycleRoot -and (Test-Path -LiteralPath $script:lifecycleRoot)) {
                if ((Split-Path $script:lifecycleRoot -Parent) -cne $TestDrive) {
                    throw 'Refusing cleanup outside the owned lifecycle TestDrive.'
                }
                Remove-Item -LiteralPath $script:lifecycleRoot -Recurse -Force -ErrorAction Stop
            }
        }

        It 'keeps PowerShell.OnIdle and other session-owned resources untouched while registering and removing the predictor' {
            $scenarioRoot = Join-Path $script:lifecycleRoot ([guid]::NewGuid().ToString('N'))
            $output = & $script:lifecyclePwsh -NoProfile -NonInteractive -File $script:lifecycleScript `
                -Source $script:lifecycleSource `
                -Root $scenarioRoot 2>&1
            if ($LASTEXITCODE -ne 0) {
                throw "Isolated lifecycle test failed (exit $LASTEXITCODE): $($output -join [Environment]::NewLine)"
            }

            $result = ($output -join "`n") | ConvertFrom-Json
            $result.SubscribersPreserved | Should -BeGreaterOrEqual 0
            $result.JobsPreserved | Should -BeGreaterOrEqual 0
            $result.OnIdlePreserved | Should -BeGreaterOrEqual 0
        }
    }

    Describe 'Node predictor cache invalidation hooks' {
        BeforeAll {
            if (-not ('NodePredictor.NodeCommandPredictor' -as [type])) {
                Add-Type -TypeDefinition @'
namespace NodePredictor {
    public static class NodeCommandPredictor {
        public static int Invalidations;
        public static void InvalidateCache() {
            Invalidations++;
        }

        public static void Reset() {
            Invalidations = 0;
        }
    }
}
'@
            }
        }

        BeforeEach {
            [NodePredictor.NodeCommandPredictor]::Reset()
            $script:NvmExitCode = 0
            $script:NpmExitCode = 0
            Mock -CommandName Test-IsWindowsPlatform -ModuleName Shmuelie.Node -MockWith { $true }
            Mock -CommandName nvm -ModuleName Shmuelie.Node -MockWith {
                $global:LASTEXITCODE = $script:NvmExitCode
            }
            Mock -CommandName npm -ModuleName Shmuelie.Node -MockWith {
                $global:LASTEXITCODE = $script:NpmExitCode
            }
        }

        It 'invalidates the predictor cache after successful node and npm mutations' {
            $script:NvmExitCode = 0
            Install-NodeVersion -Version '20.11.1' -Confirm:$false
            Set-NodeAlias -Name default -Version '20.11.1' -Confirm:$false
            Remove-NodeAlias -Name default -Confirm:$false
            $script:NpmExitCode = 0
            $result = Update-NpmPackage -Name typescript -Confirm:$false

            [NodePredictor.NodeCommandPredictor]::Invalidations | Should -Be 4
            $result.Success | Should -BeTrue
        }

        It 'does not invalidate the predictor cache when native commands fail or are skipped' {
            $script:NvmExitCode = 1
            Uninstall-NodeVersion -Version '18.19.1' -Confirm:$false
            $script:NpmExitCode = 2
            $result = Update-NpmPackage -Name '@scope/tool' -Global -Confirm:$false
            Install-NodeVersion -Version '20.11.1' -WhatIf

            [NodePredictor.NodeCommandPredictor]::Invalidations | Should -Be 0
            $result.Success | Should -BeFalse
        }
    }

AfterAll {
    Remove-Item -Path Function:\nvm -ErrorAction SilentlyContinue
    Remove-Item -Path Function:\npm -ErrorAction SilentlyContinue
    Remove-Module Shmuelie.Node -Force -ErrorAction SilentlyContinue
}

Describe 'Get-NvmRoot' {
    BeforeEach {
        Mock -CommandName Test-IsWindowsPlatform -ModuleName Shmuelie.Node -MockWith { $true }
        Mock -CommandName nvm -ModuleName Shmuelie.Node -MockWith {
            if ($args.Count -eq 1 -and $args[0] -eq 'root') {
                'C:\nvm'
            }
        }
    }

    It 'does not set the root when WhatIf is specified and reports the action' {
        $path = Join-Path $TestDrive 'nvm-root'

        Get-NvmRoot -Path $path -WhatIf

        Should -Invoke -CommandName nvm -ModuleName Shmuelie.Node -Times 0 -Exactly -ParameterFilter {
            $args.Count -eq 2 -and $args[0] -eq 'root' -and $args[1] -eq $path
        }

        $whatIfScript = @"
Import-Module $(ConvertTo-SingleQuotedLiteral $script:ModuleManifest) -Force
Get-NvmRoot -Path $(ConvertTo-SingleQuotedLiteral $path) -WhatIf
"@
        $whatIfOutput = & (Get-Process -Id $PID).Path -NoLogo -NoProfile -NonInteractive -Command $whatIfScript 2>&1
        ($whatIfOutput | Out-String) | Should -Match ([regex]::Escape("Set to '$path'"))
    }

    It 'sets the root when confirmed' {
        $path = Join-Path $TestDrive 'nvm-root'

        Get-NvmRoot -Path $path -Confirm:$false

        Should -Invoke -CommandName nvm -ModuleName Shmuelie.Node -Times 1 -Exactly -ParameterFilter {
            $args.Count -eq 2 -and $args[0] -eq 'root' -and $args[1] -eq $path
        }
    }

    It 'reads the current root without ShouldProcess gating' {
        Get-NvmRoot | Should -BeExactly 'C:\nvm'

        Should -Invoke -CommandName nvm -ModuleName Shmuelie.Node -Times 1 -Exactly -ParameterFilter {
            $args.Count -eq 1 -and $args[0] -eq 'root'
        }
    }
}

Describe 'Get-NpmPackage' {
    BeforeAll {
        $listJson = @'
{
  "dependencies": {
    "typescript": {
      "version": "5.9.2",
      "description": "TypeScript is a language for application-scale JavaScript"
    },
    "@scope/tool": {
      "version": "1.2.3"
    }
  }
}
'@

        $outdatedJson = @'
{
  "typescript": {
    "current": "5.8.3",
    "wanted": "5.9.2",
    "latest": "5.9.2"
  },
  "@scope/tool": {
    "current": "1.0.0",
    "wanted": "1.5.0",
    "latest": "2.0.0"
  }
}
'@
    }

    BeforeEach {
        $script:NpmOutput = $null
        Mock -CommandName npm -ModuleName Shmuelie.Node -MockWith { $script:NpmOutput }
    }

    It 'parses packages from clean npm list JSON' {
        $script:NpmOutput = $listJson

        $packages = @(Get-NpmPackage)

        $packages | Should -HaveCount 2
        $packages[0].PSTypeNames[0] | Should -BeExactly 'NpmPackage'
        $packages[0].Name | Should -BeExactly 'typescript'
        $packages[0].Version | Should -BeExactly '5.9.2'
        $packages[0].Description | Should -BeExactly 'TypeScript is a language for application-scale JavaScript'
        $packages[0].Global | Should -BeFalse
        $packages[1].Name | Should -BeExactly '@scope/tool'
        $packages[1].Version | Should -BeExactly '1.2.3'

        Should -Invoke -CommandName npm -ModuleName Shmuelie.Node -Times 1 -Exactly -ParameterFilter {
            $args.Count -eq 3 -and $args[0] -eq 'list' -and $args[1] -eq '--json' -and $args[2] -eq '--depth=0'
        }
    }

    It 'parses packages when npm list JSON is surrounded by stdout warnings' {
        $script:NpmOutput = @"
npm warn config global ``--global``, ``--local`` are deprecated
$listJson
npm warn deprecated left-pad@1.3.0: use String.prototype.padStart()
"@

        $packages = @(Get-NpmPackage -Global)

        $packages | Should -HaveCount 2
        $packages[0].Name | Should -BeExactly 'typescript'
        $packages[0].Version | Should -BeExactly '5.9.2'
        $packages[0].Global | Should -BeTrue
        $packages[1].Name | Should -BeExactly '@scope/tool'

        Should -Invoke -CommandName npm -ModuleName Shmuelie.Node -Times 1 -Exactly -ParameterFilter {
            $args.Count -eq 4 -and $args[0] -eq 'list' -and $args[1] -eq '--json' -and $args[2] -eq '--depth=0' -and $args[3] -eq '--global'
        }
    }

    It 'returns no packages for empty npm list output' -ForEach @(
        @{ Output = '' }
        @{ Output = '{}' }
    ) {
        $script:NpmOutput = $Output

        @(Get-NpmPackage) | Should -HaveCount 0
    }

    It 'parses packages from clean npm outdated JSON' {
        $script:NpmOutput = $outdatedJson

        $packages = @(Get-NpmPackage -Outdated)

        $packages | Should -HaveCount 2
        $packages[0].PSTypeNames[0] | Should -BeExactly 'NpmPackage'
        $packages[0].Name | Should -BeExactly 'typescript'
        $packages[0].Version | Should -BeExactly '5.8.3'
        $packages[0].Latest | Should -BeExactly '5.9.2'
        $packages[0].Global | Should -BeFalse
        $packages[1].Name | Should -BeExactly '@scope/tool'
        $packages[1].Version | Should -BeExactly '1.0.0'
        $packages[1].Latest | Should -BeExactly '2.0.0'

        Should -Invoke -CommandName npm -ModuleName Shmuelie.Node -Times 1 -Exactly -ParameterFilter {
            $args.Count -eq 2 -and $args[0] -eq 'outdated' -and $args[1] -eq '--json'
        }
    }

    It 'parses packages when npm outdated JSON is surrounded by stdout warnings' {
        $script:NpmOutput = @"
npm warn config global ``--global``, ``--local`` are deprecated
$outdatedJson
npm warn deprecated request@2.88.2: request has been deprecated
"@

        $packages = @(Get-NpmPackage -Outdated -Global)

        $packages | Should -HaveCount 2
        $packages[0].Name | Should -BeExactly 'typescript'
        $packages[0].Version | Should -BeExactly '5.8.3'
        $packages[0].Latest | Should -BeExactly '5.9.2'
        $packages[0].Global | Should -BeTrue
        $packages[1].Name | Should -BeExactly '@scope/tool'

        Should -Invoke -CommandName npm -ModuleName Shmuelie.Node -Times 1 -Exactly -ParameterFilter {
            $args.Count -eq 3 -and $args[0] -eq 'outdated' -and $args[1] -eq '--json' -and $args[2] -eq '--global'
        }
    }

    It 'returns no packages for empty npm outdated output' -ForEach @(
        @{ Output = '' }
        @{ Output = '{}' }
    ) {
        $script:NpmOutput = $Output

        @(Get-NpmPackage -Outdated) | Should -HaveCount 0
    }
}

Describe 'Update-NpmPackage' {
    BeforeAll {
        $script:OriginalNpmExitCodeVariable = Get-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore
        $script:OriginalNpmExitCode = if ($script:OriginalNpmExitCodeVariable) { $script:OriginalNpmExitCodeVariable.Value }
    }

    AfterAll {
        if ($script:OriginalNpmExitCodeVariable) {
            $global:LASTEXITCODE = $script:OriginalNpmExitCode
        } else {
            Remove-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore
        }
    }

    Context 'command contract' {
        BeforeEach {
            Mock npm -ModuleName Shmuelie.Node { $global:LASTEXITCODE = 0 }
        }

        It 'preserves <Label> names and <Scope> arguments' -ForEach @(
            foreach ($case in @(
                @{ Label = 'ordinary'; Name = 'typescript' }
                @{ Label = 'scoped'; Name = '@scope/tool' }
                @{ Label = 'legacy uppercase'; Name = 'Legacy.Tool-2' }
                @{ Label = 'underscore'; Name = 'some_tool' }
                @{ Label = 'maximum length'; Name = ('a' * 214) }
                @{ Label = 'maximum scoped length'; Name = ('@scope/' + ('a' * 207)) }
            )) {
                foreach ($global in $false, $true) {
                    @{ Label = $case.Label; Name = $case.Name; Global = $global; Scope = $(if ($global) { 'global' } else { 'local' }) }
                }
            }
        ) {
            $ConfirmPreference = 'Low'
            $result = Update-NpmPackage -Name $Name -Global:$Global -Confirm:$false

            $result.PSTypeNames[0] | Should -BeExactly 'NpmUpdateResult'
            @($result.PSObject.Properties.Name) | Should -Be @('Name', 'Global', 'Success')
            $result.Name | Should -BeExactly $Name
            $result.Global | Should -Be $Global
            $result.Success | Should -BeTrue
            $expectedArguments = if ($Global) { @('install', '-g', "$Name@latest") } else { @('update', $Name) }
            Should -Invoke npm -ModuleName Shmuelie.Node -Times 1 -Exactly -ParameterFilter {
                ($args -join '|') -ceq ($expectedArguments -join '|')
            }
        }

        It 'rejects <Label> in <Scope> scope without invoking npm' -ForEach @(
            foreach ($case in @(
                @{ Label = 'unspaced ampersand'; Name = 'safe-package&echo.REVIEW_SENTINEL' }
                @{ Label = 'spaced ampersand'; Name = 'safe-package&echo REVIEW_SENTINEL' }
                @{ Label = 'pipe'; Name = 'tool|echo.sentinel' }
                @{ Label = 'input redirection'; Name = 'tool<input' }
                @{ Label = 'output redirection'; Name = 'tool>output' }
                @{ Label = 'percent expansion'; Name = 'tool%PATH%' }
                @{ Label = 'delayed expansion'; Name = 'tool!PATH!' }
                @{ Label = 'caret'; Name = 'tool^name' }
                @{ Label = 'quote'; Name = 'tool"name' }
                @{ Label = 'backtick'; Name = 'tool`name' }
                @{ Label = 'parentheses'; Name = 'tool(name)' }
                @{ Label = 'semicolon'; Name = 'tool;name' }
                @{ Label = 'space'; Name = 'two words' }
                @{ Label = 'tab'; Name = "tool`tname" }
                @{ Label = 'trailing newline'; Name = "tool`n" }
                @{ Label = 'carriage return'; Name = "tool`rname" }
                @{ Label = 'NUL'; Name = "tool`0name" }
                @{ Label = 'DEL'; Name = "tool$([char]127)name" }
                @{ Label = 'Unicode case folding'; Name = "tool$([char]0x212a)" }
                @{ Label = 'non-ASCII name'; Name = "caf$([char]0xe9)" }
                @{ Label = 'long option'; Name = '--global' }
                @{ Label = 'short option'; Name = '-g' }
                @{ Label = 'local path'; Name = './tool' }
                @{ Label = 'Windows path'; Name = 'C:\tool' }
                @{ Label = 'URL'; Name = 'https://example.test/tool' }
                @{ Label = 'version spec'; Name = 'tool@1.0.0' }
                @{ Label = 'scoped tag spec'; Name = '@scope/tool@latest' }
                @{ Label = 'missing scoped name'; Name = '@scope/' }
                @{ Label = 'additional slash'; Name = '@scope/tool/name' }
                @{ Label = 'overlong'; Name = ('a' * 215) }
                @{ Label = 'overlong scoped'; Name = ('@scope/' + ('a' * 208)) }
                @{ Label = 'empty'; Name = '' }
                @{ Label = 'null'; Name = $null }
            )) {
                foreach ($global in $false, $true) {
                    @{ Label = $case.Label; Name = $case.Name; Global = $global; Scope = $(if ($global) { 'global' } else { 'local' }) }
                }
            }
        ) {
            { Update-NpmPackage -Name $Name -Global:$Global -Confirm:$false -ErrorAction Stop } | Should -Throw
            Should -Invoke npm -ModuleName Shmuelie.Node -Times 0 -Exactly
        }

        It 'binds the name and global scope separately for each pipeline record' {
            $packages = @(
                [pscustomobject]@{ Name = 'typescript'; Global = $false }
                [pscustomobject]@{ Name = '@scope/tool'; Global = $true }
            )
            $results = @($packages | Update-NpmPackage -Confirm:$false)
            $results.Name | Should -Be @('typescript', '@scope/tool')
            $results.Global | Should -Be @($false, $true)
            Should -Invoke npm -ModuleName Shmuelie.Node -Times 1 -Exactly -ParameterFilter {
                ($args -join '|') -ceq 'update|typescript'
            }
            Should -Invoke npm -ModuleName Shmuelie.Node -Times 1 -Exactly -ParameterFilter {
                ($args -join '|') -ceq 'install|-g|@scope/tool@latest'
            }
        }

        It 'stops on an invalid pipeline record without updating it or later records' {
            $packages = @(
                [pscustomobject]@{ Name = 'typescript'; Global = $false }
                [pscustomobject]@{ Name = '--global'; Global = $false }
                [pscustomobject]@{ Name = '@scope/later'; Global = $true }
            )
            { $packages | Update-NpmPackage -Confirm:$false -ErrorAction Stop } | Should -Throw
            Should -Invoke npm -ModuleName Shmuelie.Node -Times 1 -Exactly
            Should -Invoke npm -ModuleName Shmuelie.Node -Times 1 -Exactly -ParameterFilter {
                ($args -join '|') -ceq 'update|typescript'
            }
        }

        It 'streams results without reading ahead of a downstream stop' {
            $results = @(& {
                [pscustomobject]@{ Name = 'typescript'; Global = $false }
                throw 'The updater read beyond the first input.'
            } | Update-NpmPackage -Confirm:$false | Select-Object -First 1)
            $results | Should -HaveCount 1
            $results[0].Name | Should -BeExactly 'typescript'
            Should -Invoke npm -ModuleName Shmuelie.Node -Times 1 -Exactly
        }

        It 'skips invalid pipeline records without reusing a previously bound name' {
            $packages = @(
                [pscustomobject]@{ Name = 'typescript'; Global = $false }
                [pscustomobject]@{ Name = 'tool&echo.REVIEW_SENTINEL'; Global = $true }
                [pscustomobject]@{ Name = '@scope/tool'; Global = $true }
            )
            $output = @($packages | Update-NpmPackage -Confirm:$false -ErrorAction Continue 2>&1)
            @($output | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] }) | Should -HaveCount 1
            $results = @($output | Where-Object { $_.PSTypeNames -contains 'NpmUpdateResult' })
            $results.Name | Should -Be @('typescript', '@scope/tool')
            $results.Global | Should -Be @($false, $true)
            Should -Invoke npm -ModuleName Shmuelie.Node -Times 2 -Exactly
            Should -Invoke npm -ModuleName Shmuelie.Node -Times 1 -Exactly -ParameterFilter {
                ($args -join '|') -ceq 'update|typescript'
            }
            Should -Invoke npm -ModuleName Shmuelie.Node -Times 1 -Exactly -ParameterFilter {
                ($args -join '|') -ceq 'install|-g|@scope/tool@latest'
            }
        }

        It 'preserves native failure in the existing result shape' {
            Mock npm -ModuleName Shmuelie.Node { $global:LASTEXITCODE = 7 }
            $result = Update-NpmPackage -Name typescript -Confirm:$false
            $result.PSTypeNames[0] | Should -BeExactly 'NpmUpdateResult'
            $result.Name | Should -BeExactly 'typescript'
            $result.Success | Should -BeFalse
        }

        It 'does not invoke npm or return update results under WhatIf' {
            @(Update-NpmPackage -Name '@scope/tool' -Global -WhatIf) | Should -HaveCount 0
            Should -Invoke npm -ModuleName Shmuelie.Node -Times 0 -Exactly
        }

        It 'validates names even under WhatIf' {
            { Update-NpmPackage -Name '--global' -WhatIf -ErrorAction Stop } | Should -Throw
            Should -Invoke npm -ModuleName Shmuelie.Node -Times 0 -Exactly
        }
    }

    Context 'Windows batch boundary' -Skip:(-not $IsWindows) {
        BeforeAll {
            $script:NpmBatchPath = Join-Path $TestDrive 'npm-echo-only.cmd'
            Set-Content -LiteralPath $script:NpmBatchPath -Encoding ascii -Value @(
                '@echo off'
                'echo FAKE_TOOL_REACHED'
                'exit /b 0'
            )
            $script:NpmBatchModule = Get-Module Shmuelie.Node
            & $script:NpmBatchModule {
                param($Path)
                $script:NpmBatchFixture = $Path
                function script:npm {
                    if ($args[0] -eq 'list') {
                        $global:LASTEXITCODE = 0
                        @{ dependencies = @{ $script:NpmBatchName = @{ version = '1.0.0' } } } | ConvertTo-Json -Depth 4 -Compress
                        return
                    }
                    $script:NpmBatchCalls++
                    & $script:NpmBatchFixture @args
                }
            } $script:NpmBatchPath

            function Invoke-TestNpmBatchUpdate {
                param([string]$Name, [bool]$Global, [bool]$Pipeline)
                & $script:NpmBatchModule { param($Name) $script:NpmBatchName = $Name } $Name
                if ($Pipeline) {
                    Get-NpmPackage -Global:$Global | Update-NpmPackage -Confirm:$false -Verbose -ErrorAction Stop
                } else {
                    Update-NpmPackage -Name $Name -Global:$Global -Confirm:$false -Verbose -ErrorAction Stop
                }
            }
        }

        BeforeEach {
            & $script:NpmBatchModule { $script:NpmBatchCalls = 0 }
        }

        AfterAll {
            & $script:NpmBatchModule {
                Remove-Item Function:\script:npm -ErrorAction Stop
                Remove-Variable NpmBatchFixture, NpmBatchName, NpmBatchCalls -Scope Script -ErrorAction Ignore
            }
            Remove-Item -LiteralPath $script:NpmBatchPath -Force -ErrorAction Stop
        }

        It 'reaches only the echo-only shim for <Name> via <Mode>' -ForEach @(
            foreach ($name in 'typescript', '@scope/tool') {
                foreach ($global in $false, $true) {
                    foreach ($pipeline in $false, $true) {
                        @{ Name = $name; Global = $global; Pipeline = $pipeline; Mode = "$(if ($global) { 'global' } else { 'local' }) $(if ($pipeline) { 'pipeline' } else { 'direct' })" }
                    }
                }
            }
        ) {
            $output = @(Invoke-TestNpmBatchUpdate -Name $Name -Global $Global -Pipeline $Pipeline 4>&1)
            @($output | Where-Object { $_ -is [System.Management.Automation.VerboseRecord] -and $_.Message -ceq 'FAKE_TOOL_REACHED' }) | Should -HaveCount 1
            $results = @($output | Where-Object { $_.PSTypeNames -contains 'NpmUpdateResult' })
            $results | Should -HaveCount 1
            $results[0].Name | Should -BeExactly $Name
            $results[0].Global | Should -Be $Global
            $results[0].Success | Should -BeTrue
            (& $script:NpmBatchModule { $script:NpmBatchCalls }) | Should -Be 1
        }

        It 'rejects the unspaced echo sentinel before reaching the shim via <Mode>' -ForEach @(
            foreach ($global in $false, $true) {
                foreach ($pipeline in $false, $true) {
                    @{ Global = $global; Pipeline = $pipeline; Mode = "$(if ($global) { 'global' } else { 'local' }) $(if ($pipeline) { 'pipeline' } else { 'direct' })" }
                }
            }
        ) {
            $seen = [System.Collections.Generic.List[object]]::new()
            {
                Invoke-TestNpmBatchUpdate -Name 'safe-package&echo.REVIEW_SENTINEL' -Global $Global -Pipeline $Pipeline 4>&1 |
                    ForEach-Object { $seen.Add($_) }
            } | Should -Throw
            @($seen | Where-Object { $_ -is [System.Management.Automation.VerboseRecord] -and $_.Message -clike 'REVIEW_SENTINEL*' }) | Should -HaveCount 0
            (& $script:NpmBatchModule { $script:NpmBatchCalls }) | Should -Be 0
        }
    }
}

Describe 'nvm wrapper cmdlets' {
    BeforeEach {
        $script:NvmOutput = $null
        Mock -CommandName Test-IsWindowsPlatform -ModuleName Shmuelie.Node -MockWith { $true }
        Mock -CommandName nvm -ModuleName Shmuelie.Node -MockWith { $script:NvmOutput }
    }

    It 'throws a Windows-only error before invoking nvm for <Name>' -ForEach @(
        @{ Name = 'Get-NodeVersion'; Command = 'Get-NodeVersion'; Parameters = @{} }
        @{ Name = 'Get-NodeVersion -Current'; Command = 'Get-NodeVersion'; Parameters = @{ Current = $true }; ExpectedCommand = 'Get-NodeVersion' }
        @{ Name = 'Get-NodeVersion -Available'; Command = 'Get-NodeVersion'; Parameters = @{ Available = $true }; ExpectedCommand = 'Get-NodeVersion' }
        @{ Name = 'Install-NodeVersion'; Command = 'Install-NodeVersion'; Parameters = @{ Version = '20.11.1'; Architecture = '64'; Confirm = $false } }
        @{ Name = 'Uninstall-NodeVersion'; Command = 'Uninstall-NodeVersion'; Parameters = @{ Version = '18.19.1'; Confirm = $false } }
        @{ Name = 'Set-NodeVersion'; Command = 'Set-NodeVersion'; Parameters = @{ Version = '20.11.1'; Architecture = '64'; Confirm = $false } }
        @{ Name = 'Set-NodeVersion -Latest'; Command = 'Set-NodeVersion'; Parameters = @{ Latest = $true; Confirm = $false }; ExpectedCommand = 'Set-NodeVersion' }
        @{ Name = 'Set-NodeAlias'; Command = 'Set-NodeAlias'; Parameters = @{ Name = 'default'; Version = '20.11.1'; Confirm = $false } }
        @{ Name = 'Remove-NodeAlias'; Command = 'Remove-NodeAlias'; Parameters = @{ Name = 'default'; Confirm = $false } }
        @{ Name = 'Enable-Nvm'; Command = 'Enable-Nvm'; Parameters = @{ Confirm = $false } }
        @{ Name = 'Disable-Nvm'; Command = 'Disable-Nvm'; Parameters = @{ Confirm = $false } }
        @{ Name = 'Set-NvmProxy'; Command = 'Set-NvmProxy'; Parameters = @{ Url = 'http://proxy.example:8080'; Confirm = $false } }
        @{ Name = 'Set-NvmProxy -Read'; Command = 'Set-NvmProxy'; Parameters = @{}; ExpectedCommand = 'Set-NvmProxy' }
        @{ Name = 'Set-NvmNodeMirror'; Command = 'Set-NvmNodeMirror'; Parameters = @{ Url = 'https://nodejs.example/dist/'; Confirm = $false } }
        @{ Name = 'Set-NvmNodeMirror -Read'; Command = 'Set-NvmNodeMirror'; Parameters = @{}; ExpectedCommand = 'Set-NvmNodeMirror' }
        @{ Name = 'Set-NvmNpmMirror'; Command = 'Set-NvmNpmMirror'; Parameters = @{ Url = 'https://npm.example/cli/'; Confirm = $false } }
        @{ Name = 'Set-NvmNpmMirror -Read'; Command = 'Set-NvmNpmMirror'; Parameters = @{}; ExpectedCommand = 'Set-NvmNpmMirror' }
        @{ Name = 'Get-NvmRoot'; Command = 'Get-NvmRoot'; Parameters = @{} }
        @{ Name = 'Get-NvmRoot -Path'; Command = 'Get-NvmRoot'; Parameters = @{ Path = 'C:\nvm'; Confirm = $false }; ExpectedCommand = 'Get-NvmRoot' }
        @{ Name = 'Get-NvmVersion'; Command = 'Get-NvmVersion'; Parameters = @{} }
        @{ Name = 'Test-NvmInstalled'; Command = 'Test-NvmInstalled'; Parameters = @{} }
    ) {
        $expectedCommand = if ($ExpectedCommand) { $ExpectedCommand } else { $Command }

        InModuleScope Shmuelie.Node -Parameters @{
            Command = $Command
            CommandParameters = $Parameters
            ExpectedCommand = $expectedCommand
        } {
            param($Command, $CommandParameters, $ExpectedCommand)

            Mock -CommandName Test-IsWindowsPlatform -MockWith { $false }
            Mock -CommandName nvm -MockWith { throw 'nvm should not be invoked' }
            Mock -CommandName Get-Command -MockWith { throw 'Get-Command should not be invoked' }

            { & $Command @CommandParameters } | Should -Throw -ExpectedMessage "$ExpectedCommand is only supported on Windows (nvm-windows)."

            Should -Invoke -CommandName nvm -Times 0 -Exactly
            Should -Invoke -CommandName Get-Command -Times 0 -Exactly
        }
    }

    It 'gets installed Node.js versions' {
        $script:NvmOutput = @('  * 20.11.1 (Currently using 64-bit executable)', '    18.19.1')

        Get-NodeVersion | Should -Be $script:NvmOutput

        Should -Invoke -CommandName nvm -ModuleName Shmuelie.Node -Times 1 -Exactly -ParameterFilter {
            $args.Count -eq 1 -and $args[0] -eq 'list'
        }
    }

    It 'gets the current Node.js version' {
        $script:NvmOutput = 'v20.11.1'

        Get-NodeVersion -Current | Should -BeExactly 'v20.11.1'

        Should -Invoke -CommandName nvm -ModuleName Shmuelie.Node -Times 1 -Exactly -ParameterFilter {
            $args.Count -eq 1 -and $args[0] -eq 'current'
        }
    }

    It 'gets available Node.js versions' {
        $script:NvmOutput = @('20.11.1', '18.19.1')

        Get-NodeVersion -Available | Should -Be $script:NvmOutput

        Should -Invoke -CommandName nvm -ModuleName Shmuelie.Node -Times 1 -Exactly -ParameterFilter {
            $args.Count -eq 2 -and $args[0] -eq 'list' -and $args[1] -eq 'available'
        }
    }

    It 'gets the nvm version' {
        $script:NvmOutput = '1.1.12'

        Get-NvmVersion | Should -BeExactly '1.1.12'

        Should -Invoke -CommandName nvm -ModuleName Shmuelie.Node -Times 1 -Exactly -ParameterFilter {
            $args.Count -eq 1 -and $args[0] -eq 'version'
        }
    }

    It 'reports that nvm is installed when the command is available' {
        Test-NvmInstalled | Should -BeTrue
    }

    It 'reports that nvm is not installed when the command is unavailable' {
        Mock -CommandName Get-Command -ModuleName Shmuelie.Node -MockWith {
            throw [System.Management.Automation.CommandNotFoundException]::new('nvm')
        }

        Test-NvmInstalled -WarningAction SilentlyContinue | Should -BeFalse
    }

    It 'invokes the expected nvm arguments for <Name>' -ForEach @(
        @{ Name = 'Install-NodeVersion'; Command = 'Install-NodeVersion'; Parameters = @{ Version = '20.11.1'; Architecture = '64'; Confirm = $false }; ExpectedArgs = @('install', '20.11.1', '64') }
        @{ Name = 'Uninstall-NodeVersion'; Command = 'Uninstall-NodeVersion'; Parameters = @{ Version = '18.19.1'; Confirm = $false }; ExpectedArgs = @('uninstall', '18.19.1') }
        @{ Name = 'Set-NodeVersion'; Command = 'Set-NodeVersion'; Parameters = @{ Version = '20.11.1'; Architecture = '64'; Confirm = $false }; ExpectedArgs = @('use', '20.11.1', '64') }
        @{ Name = 'Set-NodeVersion -Latest'; Command = 'Set-NodeVersion'; Parameters = @{ Latest = $true; Confirm = $false }; ExpectedArgs = @('use', 'newest') }
        @{ Name = 'Set-NodeAlias'; Command = 'Set-NodeAlias'; Parameters = @{ Name = 'default'; Version = '20.11.1'; Confirm = $false }; ExpectedArgs = @('alias', 'default', '20.11.1') }
        @{ Name = 'Remove-NodeAlias'; Command = 'Remove-NodeAlias'; Parameters = @{ Name = 'default'; Confirm = $false }; ExpectedArgs = @('unalias', 'default') }
        @{ Name = 'Enable-Nvm'; Command = 'Enable-Nvm'; Parameters = @{ Confirm = $false }; ExpectedArgs = @('on') }
        @{ Name = 'Disable-Nvm'; Command = 'Disable-Nvm'; Parameters = @{ Confirm = $false }; ExpectedArgs = @('off') }
        @{ Name = 'Set-NvmProxy'; Command = 'Set-NvmProxy'; Parameters = @{ Url = 'http://proxy.example:8080'; Confirm = $false }; ExpectedArgs = @('proxy', 'http://proxy.example:8080') }
        @{ Name = 'Set-NvmNodeMirror'; Command = 'Set-NvmNodeMirror'; Parameters = @{ Url = 'https://nodejs.example/dist/'; Confirm = $false }; ExpectedArgs = @('node_mirror', 'https://nodejs.example/dist/') }
        @{ Name = 'Set-NvmNpmMirror'; Command = 'Set-NvmNpmMirror'; Parameters = @{ Url = 'https://npm.example/cli/'; Confirm = $false }; ExpectedArgs = @('npm_mirror', 'https://npm.example/cli/') }
    ) {
        $expectedArgs = $ExpectedArgs

        & $Command @Parameters

        Should -Invoke -CommandName nvm -ModuleName Shmuelie.Node -Times 1 -Exactly -ParameterFilter {
            $args.Count -eq $expectedArgs.Count -and (Compare-Object -ReferenceObject $expectedArgs -DifferenceObject $args -SyncWindow 0).Count -eq 0
        }
    }

    It 'does not invoke nvm for WhatIf on <Name>' -ForEach @(
        @{ Name = 'Install-NodeVersion'; Command = 'Install-NodeVersion'; Parameters = @{ Version = '20.11.1'; WhatIf = $true } }
        @{ Name = 'Uninstall-NodeVersion'; Command = 'Uninstall-NodeVersion'; Parameters = @{ Version = '18.19.1'; WhatIf = $true } }
        @{ Name = 'Set-NodeVersion'; Command = 'Set-NodeVersion'; Parameters = @{ Version = '20.11.1'; WhatIf = $true } }
        @{ Name = 'Set-NodeVersion -Latest'; Command = 'Set-NodeVersion'; Parameters = @{ Latest = $true; WhatIf = $true } }
        @{ Name = 'Set-NodeAlias'; Command = 'Set-NodeAlias'; Parameters = @{ Name = 'default'; Version = '20.11.1'; WhatIf = $true } }
        @{ Name = 'Remove-NodeAlias'; Command = 'Remove-NodeAlias'; Parameters = @{ Name = 'default'; WhatIf = $true } }
        @{ Name = 'Enable-Nvm'; Command = 'Enable-Nvm'; Parameters = @{ WhatIf = $true } }
        @{ Name = 'Disable-Nvm'; Command = 'Disable-Nvm'; Parameters = @{ WhatIf = $true } }
        @{ Name = 'Set-NvmProxy'; Command = 'Set-NvmProxy'; Parameters = @{ Url = 'http://proxy.example:8080'; WhatIf = $true } }
        @{ Name = 'Set-NvmNodeMirror'; Command = 'Set-NvmNodeMirror'; Parameters = @{ Url = 'https://nodejs.example/dist/'; WhatIf = $true } }
        @{ Name = 'Set-NvmNpmMirror'; Command = 'Set-NvmNpmMirror'; Parameters = @{ Url = 'https://npm.example/cli/'; WhatIf = $true } }
    ) {
        & $Command @Parameters

        Should -Invoke -CommandName nvm -ModuleName Shmuelie.Node -Times 0 -Exactly
    }

    It 'reads nvm proxy and mirror values without ShouldProcess gating' -ForEach @(
        @{ Command = 'Set-NvmProxy'; ExpectedArgs = @('proxy'); Output = 'none' }
        @{ Command = 'Set-NvmNodeMirror'; ExpectedArgs = @('node_mirror'); Output = 'https://nodejs.org/dist/' }
        @{ Command = 'Set-NvmNpmMirror'; ExpectedArgs = @('npm_mirror'); Output = 'https://github.com/npm/cli/archive/' }
    ) {
        $script:NvmOutput = $Output
        $expectedArgs = $ExpectedArgs

        & $Command | Should -BeExactly $Output

        Should -Invoke -CommandName nvm -ModuleName Shmuelie.Node -Times 1 -Exactly -ParameterFilter {
            $args.Count -eq $expectedArgs.Count -and (Compare-Object -ReferenceObject $expectedArgs -DifferenceObject $args -SyncWindow 0).Count -eq 0
        }
    }
}

Describe 'Update-AdoNpmToken' {
    BeforeAll {
        function global:node { }
    }

    AfterAll {
        Remove-Item -Path Function:\node -ErrorAction SilentlyContinue
    }

    BeforeEach {
        $script:CredentialProviderRoot = Join-Path $TestDrive 'global-node-modules'
        $script:CredentialProviderBin = Join-Path $script:CredentialProviderRoot '@microsoft' 'artifacts-npm-credprovider' 'bin' 'index.js'
        $script:TokenTempDir = Join-Path $TestDrive 'ado-npm-temp'
        $script:NodeInvocationNpmrc = $null
        $script:NodeInvocationArgs = $null
        $env:ADO_NPM_TOKEN = $null
        $env:ADO_NPM_TOKEN_SECOND = $null

        Remove-Item -LiteralPath $script:TokenTempDir -Recurse -Force -ErrorAction SilentlyContinue
        New-Item -ItemType File -Path $script:CredentialProviderBin -Force | Out-Null

        Mock -CommandName npm -ModuleName Shmuelie.Node -MockWith {
            if ($args.Count -eq 2 -and $args[0] -eq 'root' -and $args[1] -eq '-g') {
                $script:CredentialProviderRoot
            }
        }

        Mock -CommandName New-Item -ModuleName Shmuelie.Node -MockWith {
            param(
                [string]$ItemType,
                [string]$Path,
                [switch]$Force
            )

            if ($ItemType -eq 'Directory' -and (Split-Path -Leaf $Path).StartsWith('ado-npm-')) {
                Microsoft.PowerShell.Management\New-Item -ItemType Directory -Path $script:TokenTempDir -Force
            }
            else {
                $parameters = @{ ItemType = $ItemType; Path = $Path }
                if ($Force) { $parameters.Force = $true }
                Microsoft.PowerShell.Management\New-Item @parameters
            }
        }

        Mock -CommandName node -ModuleName Shmuelie.Node -MockWith {
            $script:NodeInvocationArgs = @($args)
            $configIndex = [array]::IndexOf($script:NodeInvocationArgs, '-c')
            $script:NodeInvocationNpmrc = $script:NodeInvocationArgs[$configIndex + 1]

            $content = (Get-Content -LiteralPath $script:NodeInvocationNpmrc -Raw).TrimEnd()
            Set-Content -LiteralPath $script:NodeInvocationNpmrc -Value ($content + 'token-from-provider') -NoNewline
        }
    }

    It 'writes a token to the default environment variable and removes the plaintext npmrc' {
        Update-AdoNpmToken -Feed 'https://pkgs.dev.azure.com/example/_packaging/feed/npm/registry/' -Confirm:$false

        $env:ADO_NPM_TOKEN | Should -BeExactly 'token-from-provider'
        $script:NodeInvocationArgs | Should -Contain '-c'
        $script:NodeInvocationArgs | Should -Not -Contain '--force'
        $script:NodeInvocationNpmrc | Should -Not -BeNullOrEmpty
        Test-Path -LiteralPath $script:TokenTempDir | Should -BeFalse
        @(Get-ChildItem -LiteralPath $TestDrive -Filter '.npmrc' -Recurse -Force) | Should -HaveCount 0

        Should -Invoke -CommandName npm -ModuleName Shmuelie.Node -Times 1 -Exactly -ParameterFilter {
            $args.Count -eq 2 -and $args[0] -eq 'root' -and $args[1] -eq '-g'
        }
        Should -Invoke -CommandName node -ModuleName Shmuelie.Node -Times 1 -Exactly -ParameterFilter {
            $args.Count -eq 3 -and $args[0] -eq $script:CredentialProviderBin -and $args[1] -eq '-c' -and $args[2] -eq $script:NodeInvocationNpmrc
        }
    }

    It 'writes tokens for explicitly named feed variables' -ForEach @(
        @{ Feed = 'https://pkgs.dev.azure.com/example/_packaging/first/npm/registry/'; Name = 'ADO_NPM_TOKEN'; ExpectedToken = 'token-from-provider' }
        @{ Feed = 'https://pkgs.dev.azure.com/example/_packaging/second/npm/registry/'; Name = 'ADO_NPM_TOKEN_SECOND'; ExpectedToken = 'token-from-provider' }
    ) {
        Update-AdoNpmToken -Feed $Feed -Name $Name -Force -Confirm:$false

        [System.Environment]::GetEnvironmentVariable($Name, 'Process') | Should -BeExactly $ExpectedToken
        $script:NodeInvocationArgs | Should -Contain '--force'
        Test-Path -LiteralPath $script:TokenTempDir | Should -BeFalse
        @(Get-ChildItem -LiteralPath $TestDrive -Filter '.npmrc' -Recurse -Force) | Should -HaveCount 0
    }

    It 'does not create a temporary npmrc when WhatIf is specified' {
        Update-AdoNpmToken -Feed 'https://pkgs.dev.azure.com/example/_packaging/feed/npm/registry/' -WhatIf

        $env:ADO_NPM_TOKEN | Should -BeNullOrEmpty
        Test-Path -LiteralPath $script:TokenTempDir | Should -BeFalse
        @(Get-ChildItem -LiteralPath $TestDrive -Filter '.npmrc' -Recurse -Force) | Should -HaveCount 0
        Should -Invoke -CommandName node -ModuleName Shmuelie.Node -Times 0 -Exactly
        Should -Invoke -CommandName New-Item -ModuleName Shmuelie.Node -Times 0 -Exactly
    }

    It 'removes the temporary directory when directory ACL setup fails' {
        Mock -CommandName Set-AdoNpmTokenOwnerOnlyAcl -ModuleName Shmuelie.Node -MockWith {
            throw 'directory ACL failed'
        }

        { Update-AdoNpmToken -Feed 'https://pkgs.dev.azure.com/example/_packaging/feed/npm/registry/' -Confirm:$false } |
            Should -Throw '*directory ACL failed*'

        Test-Path -LiteralPath $script:TokenTempDir | Should -BeFalse
        Should -Invoke -CommandName node -ModuleName Shmuelie.Node -Times 0
    }

    It 'removes the temporary directory when npmrc creation fails' {
        Mock -CommandName New-Item -ModuleName Shmuelie.Node -MockWith {
            throw 'npmrc creation failed'
        } -ParameterFilter { $ItemType -eq 'File' -and $Path -like '*.npmrc' }

        { Update-AdoNpmToken -Feed 'https://pkgs.dev.azure.com/example/_packaging/feed/npm/registry/' -Confirm:$false } |
            Should -Throw '*npmrc creation failed*'

        Test-Path -LiteralPath $script:TokenTempDir | Should -BeFalse
        Should -Invoke -CommandName node -ModuleName Shmuelie.Node -Times 0
    }

    It 'removes the temporary directory when initial npmrc writing fails' {
        Mock -CommandName Set-Content -ModuleName Shmuelie.Node -MockWith {
            throw 'npmrc write failed'
        } -ParameterFilter { $Path -like '*.npmrc' }

        { Update-AdoNpmToken -Feed 'https://pkgs.dev.azure.com/example/_packaging/feed/npm/registry/' -Confirm:$false } |
            Should -Throw '*npmrc write failed*'

        Test-Path -LiteralPath $script:TokenTempDir | Should -BeFalse
        @(Get-ChildItem -LiteralPath $TestDrive -Filter '.npmrc' -Recurse -Force) | Should -HaveCount 0
        Should -Invoke -CommandName node -ModuleName Shmuelie.Node -Times 0
    }

    It 'restricts token scratch file ACLs to the current owner on Windows' -Skip:(-not $IsWindows) {
        InModuleScope Shmuelie.Node {
            $directory = Join-Path $TestDrive 'secure-token'
            $file = Join-Path $directory '.npmrc'
            New-Item -ItemType Directory -Path $directory | Out-Null
            New-Item -ItemType File -Path $file | Out-Null

            Set-AdoNpmTokenOwnerOnlyAcl -Path $directory -Directory
            Set-AdoNpmTokenOwnerOnlyAcl -Path $file

            $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
            # A file created by an elevated process (e.g. the CI runner) is owned by
            # BUILTIN\Administrators rather than the invoking user. The cmdlet locks down the
            # DACL (asserted below) and does not reassign the owner, so accept either trusted
            # owner and compare by SID to avoid NTAccount translation differences across hosts.
            $acceptableOwnerSids = @(
                $identity.Value
                [System.Security.Principal.SecurityIdentifier]::new([System.Security.Principal.WellKnownSidType]::BuiltinAdministratorsSid, $null).Value
            )
            foreach ($path in @($directory, $file)) {
                $acl = Get-Acl -LiteralPath $path
                $acl.GetOwner([System.Security.Principal.SecurityIdentifier]).Value | Should -BeIn $acceptableOwnerSids
                @($acl.Access) | Should -HaveCount 1
                $acl.Access[0].IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]).Value | Should -BeExactly $identity.Value
                $acl.Access[0].FileSystemRights.HasFlag([System.Security.AccessControl.FileSystemRights]::FullControl) | Should -BeTrue
                $acl.Access[0].AccessControlType | Should -Be ([System.Security.AccessControl.AccessControlType]::Allow)
            }
        }
    }
}
