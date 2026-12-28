#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
    $script:RepoRoot = Split-Path (Split-Path $PSCommandPath -Parent) -Parent
    $script:ModuleRoot = Join-Path $script:RepoRoot 'modules' 'Shmuelie.Tui.Spectre'
    $script:ModuleManifest = Join-Path $script:ModuleRoot 'Shmuelie.Tui.Spectre.psd1'

    $binDir = Join-Path $script:ModuleRoot 'bin'
    $libDir = Join-Path $binDir 'lib'
    $binlogRoot = Join-Path $script:RepoRoot 'artifacts' 'spectre-tests'
    New-Item -ItemType Directory -Path $libDir, $binlogRoot -Force | Out-Null

    $cmdletsProj = Join-Path $script:ModuleRoot 'Cmdlets' 'Shmuelie.Tui.Spectre.Cmdlets.csproj'
    $engineProj = Join-Path $script:ModuleRoot 'Engine' 'Shmuelie.Tui.Spectre.Engine.csproj'
    $testHostProj = Join-Path $script:RepoRoot 'tests' 'SpectreTestHost' 'SpectreTestHost.csproj'
    $testHostOut = Join-Path $binlogRoot 'test-host'

    dotnet build $cmdletsProj --configuration Release --output $binDir --nologo "-bl:$(Join-Path $binlogRoot "spectre-cmdlets-$([guid]::NewGuid()).binlog")"
    if ($LASTEXITCODE -ne 0) { throw 'Shmuelie.Tui.Spectre.Cmdlets build failed.' }

    dotnet publish $engineProj --configuration Release --output $libDir --nologo "-bl:$(Join-Path $binlogRoot "spectre-engine-$([guid]::NewGuid()).binlog")"
    if ($LASTEXITCODE -ne 0) { throw 'Shmuelie.Tui.Spectre.Engine publish failed.' }

    dotnet publish $testHostProj --configuration Release --output $testHostOut --nologo "-bl:$(Join-Path $binlogRoot "spectre-testhost-$([guid]::NewGuid()).binlog")"
    if ($LASTEXITCODE -ne 0) { throw 'SpectreTestHost publish failed.' }

    Import-Module $script:ModuleManifest -Force

    # Load Spectre.Console.Testing into Shmuelie.Tui.Spectre's isolated ALC so
    # TestConsole uses the exact same Spectre.Console assembly without leaking
    # Spectre.Console into AssemblyLoadContext.Default.
    $testingDll = Join-Path $testHostOut 'Spectre.Console.Testing.dll'
    $script:TestingAssembly = [Shmuelie.Tui.Spectre.SpectreModuleInitializer]::LoadAssemblyInSpectreContext($testingDll)
    $script:TestConsoleType = $script:TestingAssembly.GetType('Spectre.Console.Testing.TestConsole', $true)

    function New-SpectreTestConsole {
        param(
            [int]$Width = 100,
            [switch]$Interactive,
            [switch]$Color
        )
        $console = [Activator]::CreateInstance($script:TestConsoleType)
        $console.Profile.Width = $Width
        $console.Profile.Capabilities.Interactive = [bool]$Interactive
        if ($Color) {
            $console.Profile.Capabilities.Ansi = $true
            $console.Profile.Capabilities.ColorSystem = $console.Profile.Capabilities.ColorSystem.GetType().GetField('TrueColor').GetValue($null)
        }
        [Shmuelie.Tui.Spectre.SpectreModuleInitializer]::SetConsoleOverride($console)
        return $console
    }
}

AfterAll {
    [Shmuelie.Tui.Spectre.SpectreModuleInitializer]::SetConsoleOverride($null)
    Remove-Module Shmuelie.Tui.Spectre -Force -ErrorAction SilentlyContinue
}

Describe 'Shmuelie.Tui.Spectre module surface and ALC isolation' {
    It 'exports all 24 cmdlets with zero aliases, canonical HelpUri, and MAML XML help' {
        $manifest = Test-ModuleManifest $script:ModuleManifest
        $manifest.ExportedCmdlets.Count | Should -Be 24
        @($manifest.ExportedFunctions.Keys) | Should -HaveCount 0
        @($manifest.ExportedAliases.Keys) | Should -HaveCount 0

        foreach ($cmdName in $manifest.ExportedCmdlets.Keys) {
            $cmd = Get-Command $cmdName -Module Shmuelie.Tui.Spectre
            $cmd.HelpUri | Should -BeExactly "https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui.Spectre/$cmdName.html"
            $help = Get-Help "Shmuelie.Tui.Spectre\$cmdName"
            $help.Synopsis | Should -Not -BeNullOrEmpty
        }
    }

    It 'hosts Spectre.Console inside a private AssemblyLoadContext without polluting Default ALC' {
        [Shmuelie.Tui.Spectre.SpectreModuleInitializer]::GetEngineLoadContextName() | Should -BeExactly 'Shmuelie.Tui.Spectre'
        $defaultSpectre = @([System.Runtime.Loader.AssemblyLoadContext]::Default.Assemblies |
            Where-Object { $_.GetName().Name -like 'Spectre.Console*' })
        $defaultSpectre | Should -HaveCount 0
    }
}

Describe 'Markup, escaping, exception rendering, and capabilities' {
    AfterEach { [Shmuelie.Tui.Spectre.SpectreModuleInitializer]::SetConsoleOverride($null) }
    It 'escapes Spectre markup brackets and strips raw ANSI/VT sequences by default' {
        $raw = "`e[31m[bold]untrusted[/]`e[0m"
        (ConvertTo-SpectreEscapedMarkup $raw) | Should -BeExactly '[[bold]]untrusted[[/]]'
        $kept = ConvertTo-SpectreEscapedMarkup $raw -KeepAnsi
        $kept.Contains([char]27) | Should -BeTrue
        $kept | Should -Match '\[\[bold\]\]untrusted\[\[/\]\]'
    }

    It 'renders styled markup and escaped untrusted text to TestConsole' {
        $c = New-SpectreTestConsole
        Write-SpectreMarkup '[bold]Hello[/] ' -NoNewline
        Write-SpectreMarkup '[red]raw[/]' -Escape -Style 'yellow'
        $c.Output | Should -Match 'Hello \[red\]raw\[/\]'
    }

    It 'renders exceptions and PowerShell ErrorRecords via Write-SpectreException' {
        $c = New-SpectreTestConsole
        $ex = [System.InvalidOperationException]::new('Simulated failure')
        Write-SpectreException $ex -Format ShortenEverything
        $c.Output | Should -Match 'InvalidOperationException'
        $c.Output | Should -Match 'Simulated failure'

        $c2 = New-SpectreTestConsole
        try {
            throw [System.ArgumentException]::new('Bad arg')
        } catch {
            Write-SpectreException $_
        }
        $c2.Output | Should -Match 'Bad arg'
    }

    It 'reports terminal capabilities and honors NO_COLOR' {
        $c = New-SpectreTestConsole -Width 120 -Interactive -Color
        $prev = [System.Environment]::GetEnvironmentVariable('NO_COLOR')
        try {
            [System.Environment]::SetEnvironmentVariable('NO_COLOR', $null)
            $caps = Get-SpectreCapabilities
            $caps.Width | Should -Be 120
            $caps.Interactive | Should -BeTrue
            $caps.NoColor | Should -BeFalse

            [System.Environment]::SetEnvironmentVariable('NO_COLOR', '1')
            $noColorCaps = Get-SpectreCapabilities
            $noColorCaps.NoColor | Should -BeTrue
            $noColorCaps.ColorSystem | Should -BeExactly 'NoColors'
        } finally {
            [System.Environment]::SetEnvironmentVariable('NO_COLOR', $prev)
        }
    }
}

Describe 'Composable widgets and layout renderables' {
    AfterEach { [Shmuelie.Tui.Spectre.SpectreModuleInitializer]::SetConsoleOverride($null) }
    It 'builds a Table from piped objects, escapes untrusted cells by default, and composes inside a Panel' {
        $c = New-SpectreTestConsole -Width 90
        $rows = @(
            [pscustomobject]@{ Name = 'Alpha'; Note = '[red]literal[/]' }
            [pscustomobject]@{ Name = 'Beta';  Note = 'OK' }
        )
        $panel = $rows |
            New-SpectreTable -Title 'Inventory' -Border Rounded |
            New-SpectrePanel -Header 'Dashboard' -Border Rounded
        $panel | Should -BeOfType ([Shmuelie.Tui.Spectre.SpectreRenderable])
        $panel.Kind | Should -BeExactly 'Panel'

        $panel | Write-SpectreHost
        $c.Output | Should -Match 'Dashboard'
        $c.Output | Should -Match 'Inventory'
        $c.Output | Should -Match 'Alpha'
        $c.Output | Should -Match '\[red\]literal\[/\]'
    }

    It 'renders Rule, Tree, BarChart, BreakdownChart, Grid, Columns, Rows, FigletText, Calendar, and TextPath' {
        $c = New-SpectreTestConsole -Width 100

        $layout = @(
            (New-SpectreRule 'Overview' -Alignment Center),
            (New-SpectreTree 'Workspace' -Nodes @(
                @{ Label = 'src'; Nodes = @('Program.cs', 'Utils.cs') }
                'README.md'
            )),
            (New-SpectreBarChart -Label 'Metrics' -Width 50 -Items @(
                @{ Label = 'Build'; Value = 40; Color = 'green' }
                @{ Label = 'Test';  Value = 25; Color = 'blue' }
            )),
            (New-SpectreBreakdownChart -Width 50 -ShowPercentage -Items @(
                @{ Label = 'C#';  Value = 70; Color = 'green' }
                @{ Label = 'PS1'; Value = 30; Color = 'blue' }
            )),
            (New-SpectreGrid -Columns 2 -Rows @(@('Key', 'Value'), @('Mode', 'Release'))),
            (@((New-SpectrePanel 'Left'), (New-SpectrePanel 'Right')) | New-SpectreColumns),
            (New-SpectreFigletText 'HI'),
            (New-SpectreCalendar -Year 2026 -Month 12 -HighlightDate ([datetime]'2026-12-28')),
            (New-SpectreTextPath '/src/modules/app.ps1' -LeafColor green)
        ) | New-SpectreRows

        $layout | Write-SpectreHost
        $out = $c.Output
        $out | Should -Match 'Overview'
        $out | Should -Match 'Workspace'
        $out | Should -Match 'Program\.cs'
        $out | Should -Match 'Metrics'
        $out | Should -Match 'Release'
        $out | Should -Match 'Left'
        $out | Should -Match 'Right'
        $out | Should -Match 'December'
        $out | Should -Match 'app\.ps1'
    }
}

Describe 'Status, Progress, and Live displays' {
    AfterEach { [Shmuelie.Tui.Spectre.SpectreModuleInitializer]::SetConsoleOverride($null) }
    It 'runs Invoke-SpectreStatus on the pipeline thread and returns scriptblock output' {
        $c = New-SpectreTestConsole
        $callerThread = [System.Environment]::CurrentManagedThreadId

        $result = Invoke-SpectreStatus 'Loading...' -Spinner Dots -NoAutoRefresh -ScriptBlock {
            param($ctx)
            $ctx.SetStatus('Almost done...')
            [pscustomobject]@{
                ThreadId = [System.Environment]::CurrentManagedThreadId
                Value    = 'status-result'
            }
        }

        $result.Value | Should -BeExactly 'status-result'
        $result.ThreadId | Should -Be $callerThread
    }

    It 'runs Invoke-SpectreProgress with multi-task updates on the pipeline thread' {
        $c = New-SpectreTestConsole
        $callerThread = [System.Environment]::CurrentManagedThreadId

        $result = Invoke-SpectreProgress -AutoClear -ScriptBlock {
            param($ctx)
            $t1 = $ctx.AddTask('Compile', 100)
            $t2 = $ctx.AddTask('Package', 50)
            $t1.Increment(100)
            $t2.Increment(50)
            [pscustomobject]@{
                ThreadId = [System.Environment]::CurrentManagedThreadId
                Finished = @($t1.IsFinished, $t2.IsFinished)
            }
        }

        $result.ThreadId | Should -Be $callerThread
        @($result.Finished) | Should -Be @($true, $true)
    }

    It 'runs Invoke-SpectreLive, updates targets dynamically, and restores cleanly on error' {
        $c = New-SpectreTestConsole
        $val = Invoke-SpectreLive -InitialTarget (New-SpectrePanel 'Step 1') -ScriptBlock {
            param($ctx)
            $ctx.UpdateTarget((New-SpectrePanel 'Step 2'))
            $ctx.Refresh()
            'live-done'
        }
        $val | Should -BeExactly 'live-done'
        $c.Output | Should -Match 'Step 2'

        $err = $null
        $null = Invoke-SpectreLive -ScriptBlock { throw 'boom-inside-live' } -ErrorVariable err -ErrorAction SilentlyContinue
        $err | Should -HaveCount 1
    }
}

Describe 'Interactive prompts and fail-closed non-interactive behavior' {
    AfterEach { [Shmuelie.Tui.Spectre.SpectreModuleInitializer]::SetConsoleOverride($null) }
    It 'fails closed on all prompt cmdlets when the host is non-interactive' {
        $null = New-SpectreTestConsole -Interactive:$false
        { Read-SpectreText 'Name:' } | Should -Throw '*interactive terminal host*'
        { Read-SpectreConfirm 'Continue?' } | Should -Throw '*interactive terminal host*'
        { Read-SpectreSelection 'Pick:' @('A', 'B') } | Should -Throw '*interactive terminal host*'
        { Read-SpectreMultiSelection 'Pick many:' @('A', 'B') } | Should -Throw '*interactive terminal host*'
    }

    It 'reads validated text and secret input via Read-SpectreText' {
        $c = New-SpectreTestConsole -Interactive
        $c.Input.PushTextWithEnter('bad')
        $c.Input.PushTextWithEnter('good-value')
        $val = Read-SpectreText 'Enter value:' -ValidateScript { param($v) $v -like 'good*' } -ValidationErrorMessage 'Must start with good'
        $val | Should -BeExactly 'good-value'

        $c2 = New-SpectreTestConsole -Interactive
        $c2.Input.PushTextWithEnter('s3cr3t')
        $secret = Read-SpectreText 'Token:' -Secret
        $secret | Should -BeExactly 's3cr3t'
        $c2.Output | Should -Not -Match 's3cr3t'
    }

    It 'reads boolean confirmation via Read-SpectreConfirm' {
        $c = New-SpectreTestConsole -Interactive
        $c.Input.PushTextWithEnter('n')
        (Read-SpectreConfirm 'Enable feature?' -DefaultValue $true) | Should -BeFalse
    }

    It 'preserves exact original PowerShell objects in Read-SpectreSelection and Read-SpectreMultiSelection' {
        $obj1 = [pscustomobject]@{ Id = 1; Label = 'First [alpha]' }
        $obj2 = [pscustomobject]@{ Id = 2; Label = 'Second' }
        $obj3 = [pscustomobject]@{ Id = 3; Label = 'Third' }

        $c1 = New-SpectreTestConsole -Interactive
        $c1.Input.PushKey([System.ConsoleKey]::DownArrow)
        $c1.Input.PushKey([System.ConsoleKey]::Enter)
        $picked = Read-SpectreSelection 'Choose one:' @($obj1, $obj2, $obj3) -DisplayProperty Label
        [object]::ReferenceEquals($picked, $obj2) | Should -BeTrue

        $c2 = New-SpectreTestConsole -Interactive
        $c2.Input.PushKey([System.ConsoleKey]::Spacebar)
        $c2.Input.PushKey([System.ConsoleKey]::DownArrow)
        $c2.Input.PushKey([System.ConsoleKey]::DownArrow)
        $c2.Input.PushKey([System.ConsoleKey]::Spacebar)
        $c2.Input.PushKey([System.ConsoleKey]::Enter)
        $multi = @(Read-SpectreMultiSelection 'Choose many:' @($obj1, $obj2, $obj3) -DisplayProperty Label)
        $multi | Should -HaveCount 2
        [object]::ReferenceEquals($multi[0], $obj1) | Should -BeTrue
        [object]::ReferenceEquals($multi[1], $obj3) | Should -BeTrue
    }
}
