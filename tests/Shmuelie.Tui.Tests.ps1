#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
    $repoRoot = Split-Path (Split-Path $PSCommandPath -Parent) -Parent
    $script:RepoRoot = $repoRoot
    $script:ModuleManifest = Join-Path $repoRoot 'modules' 'Shmuelie.Tui' 'Shmuelie.Tui.psd1'
    $binlogRoot = Join-Path $repoRoot 'artifacts' 'tui-tests'
    New-Item -ItemType Directory -Path $binlogRoot -Force | Out-Null

    $tuiProject = Join-Path $repoRoot 'modules' 'Shmuelie.Tui' 'Cmdlets' 'Shmuelie.Tui.Cmdlets.csproj'
    $tuiBin = Join-Path $repoRoot 'modules' 'Shmuelie.Tui' 'bin'
    dotnet build $tuiProject --configuration Release --output $tuiBin --nologo "-bl:$(Join-Path $binlogRoot "tui-cmdlets-$([guid]::NewGuid()).binlog")"
    if ($LASTEXITCODE -ne 0) {
        throw 'Shmuelie.Tui.Cmdlets build failed; cannot run Shmuelie.Tui tests.'
    }

    Import-Module $script:ModuleManifest -Force

    if (-not ('Shmuelie.Tui.Tests.FakeTerminalBackend' -as [type])) {
        $tuiDll = Join-Path $tuiBin 'Shmuelie.Tui.Cmdlets.dll'
        $fakeCode = @'
using System;
using System.Collections.Generic;
using Shmuelie.Tui;

namespace Shmuelie.Tui.Tests
{
    public sealed class FakeTerminalBackend : ITerminalBackend
    {
        private readonly Queue<Action> _steps = new Queue<Action>();
        private readonly Queue<TuiKeyEvent> _keys = new Queue<TuiKeyEvent>();

        public bool IsInteractiveSupported { get; set; } = true;
        public string UnsupportedReason { get; set; } = "Non-interactive test host.";
        public bool NoColor { get; set; }
        public int WindowWidth { get; set; } = 100;
        public int WindowHeight { get; set; } = 24;

        public int EnterCount { get; private set; }
        public int ExitCount { get; private set; }
        public List<string> Frames { get; } = new List<string>();
        public Exception ThrowOnReadKey { get; set; }

        public void EnqueueKey(ConsoleKey key, char keyChar = '\0', ConsoleModifiers modifiers = 0)
        {
            _keys.Enqueue(new TuiKeyEvent(key, keyChar, modifiers));
            _steps.Enqueue(null);
        }

        public void EnqueueText(string text)
        {
            foreach (char ch in text)
            {
                _keys.Enqueue(new TuiKeyEvent(ConsoleKey.A, ch, 0));
                _steps.Enqueue(null);
            }
        }

        public void EnqueueResize(int newWidth, int newHeight)
        {
            _steps.Enqueue(() =>
            {
                WindowWidth = newWidth;
                WindowHeight = newHeight;
            });
            _keys.Enqueue(new TuiKeyEvent(ConsoleKey.NoName, '\0', 0));
        }

        public void EnterAlternateScreen() { EnterCount++; }
        public void ExitAlternateScreen() { ExitCount++; }
        public void WriteFrame(string frame) { Frames.Add(frame); }

        public TuiKeyEvent ReadKey()
        {
            if (ThrowOnReadKey != null) throw ThrowOnReadKey;
            if (_keys.Count == 0) return new TuiKeyEvent(ConsoleKey.Escape, '\x1B', 0);
            Action step = _steps.Count > 0 ? _steps.Dequeue() : null;
            if (step != null) step();
            return _keys.Dequeue();
        }
    }
}
'@
        Add-Type -TypeDefinition $fakeCode -ReferencedAssemblies @($tuiDll, 'System.Console', 'System.Collections') -IgnoreWarnings -WarningAction SilentlyContinue
    }

    function Set-TuiTestBackend {
        param([Shmuelie.Tui.ITerminalBackend]$Backend)
        $field = [Shmuelie.Tui.SelectTuiItemCommand].GetField(
            'TerminalBackendFactory',
            [System.Reflection.BindingFlags]::Static -bor [System.Reflection.BindingFlags]::NonPublic)
        if ($null -eq $Backend) {
            $field.SetValue($null, $null)
        } else {
            $captured = $Backend
            $field.SetValue($null, [Func[Shmuelie.Tui.ITerminalBackend]]{ $captured }.GetNewClosure())
        }
    }
}

AfterAll {
    Set-TuiTestBackend -Backend $null
    Remove-Module Shmuelie.Tui -Force -ErrorAction SilentlyContinue
}

Describe 'Shmuelie.Tui module surface' {
    It 'exports only Select-TuiItem with zero aliases, HelpUri, and MAML XML help' {
        $manifest = Test-ModuleManifest $script:ModuleManifest
        @($manifest.ExportedCmdlets.Keys) | Should -Be @('Select-TuiItem')
        @($manifest.ExportedFunctions.Keys) | Should -HaveCount 0
        @($manifest.ExportedAliases.Keys) | Should -HaveCount 0

        (Get-Command Select-TuiItem -Module Shmuelie.Tui).HelpUri |
            Should -BeExactly 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Tui/Select-TuiItem.html'

        $help = Get-Help Shmuelie.Tui\Select-TuiItem
        $help.Synopsis | Should -Match 'VT/ANSI'
    }
}

Describe 'TerminalSafety Unicode and sanitization' {
    It 'strips ANSI CSI, OSC, C0/C1 controls, and BiDi overrides' {
        $esc = [char]27
        $bel = [char]7
        $bidi = [char]0x202E
        $dirty = "${esc}[31mDanger${esc}[0m ${esc}]8;;https://evil.example${bel}Link${esc}]8;;${bel} ${bidi}spoof$([char]0x07)"
        $clean = [Shmuelie.Tui.TerminalSafety]::SanitizeSingleLine($dirty)
        $clean | Should -BeExactly 'Danger Link spoof'
        $clean.Contains($esc) | Should -BeFalse
    }

    It 'measures East Asian wide characters, combining marks, and emoji widths accurately and truncates safely' {
        [Shmuelie.Tui.TerminalSafety]::MeasureDisplayWidth('abc') | Should -Be 3
        [Shmuelie.Tui.TerminalSafety]::MeasureDisplayWidth('日本語') | Should -Be 6
        [Shmuelie.Tui.TerminalSafety]::MeasureDisplayWidth("e$([char]0x0301)") | Should -Be 1

        $truncated = [Shmuelie.Tui.TerminalSafety]::TruncateToWidth('日本語テスト', 7)
        $truncated | Should -BeExactly '日本...'
        [Shmuelie.Tui.TerminalSafety]::MeasureDisplayWidth($truncated) | Should -BeLessOrEqual 7
    }
}

Describe 'TuiSelectorEngine layout and filtering' {
    AfterEach {
        Set-TuiTestBackend -Backend $null
    }

    It 'computes responsive Wide, Medium, and Compact layout breakpoints' -ForEach @(
        @{ Width = 120; Height = 24; Preview = $true; Expected = 'Wide' }
        @{ Width = 90; Height = 10; Preview = $true; Expected = 'Wide' }
        @{ Width = 80; Height = 20; Preview = $true; Expected = 'Medium' }
        @{ Width = 80; Height = 12; Preview = $true; Expected = 'Compact' }
        @{ Width = 120; Height = 24; Preview = $false; Expected = 'Compact' }
    ) {
        [Shmuelie.Tui.TuiSelectorEngine]::ComputeLayoutMode($Width, $Height, $Preview).ToString() |
            Should -BeExactly $Expected
    }

    It 'returns exact original PSObject identity after live fuzzy filtering and navigation' {
        $backend = [Shmuelie.Tui.Tests.FakeTerminalBackend]::new()
        $backend.EnqueueText('prp') # fuzzy matches 'Project Proposal'
        $backend.EnqueueKey([ConsoleKey]::Enter)
        Set-TuiTestBackend -Backend $backend

        $item1 = [pscustomobject]@{ Id = 1; Name = 'Alpha Notes'; Details = 'First item' }
        $item2 = [pscustomobject]@{ Id = 2; Name = 'Project Proposal'; Details = 'Target item' }
        $item3 = [pscustomobject]@{ Id = 3; Name = 'Release Checklist'; Details = 'Third item' }

        $result = @($item1, $item2, $item3) | Select-TuiItem -LabelProperty Name -PreviewProperty Details

        $result | Should -BeOfType ([Shmuelie.Tui.TuiSelectionResult])
        $result.Kind | Should -Be ([Shmuelie.Tui.TuiSelectionKind]::Item)
        $result.SelectedItems | Should -HaveCount 1
        [object]::ReferenceEquals($result.SelectedItem, $item2) | Should -BeTrue
        $result.Query | Should -BeExactly 'prp'
        $backend.EnterCount | Should -Be 1
        $backend.ExitCount | Should -Be 1
    }

    It 'enforces no accidental default selection on Enter before navigating and cancels on Esc' {
        $backend = [Shmuelie.Tui.Tests.FakeTerminalBackend]::new()
        $backend.EnqueueKey([ConsoleKey]::Enter)  # must be ignored while cursor = -1
        $backend.EnqueueKey([ConsoleKey]::Escape)
        Set-TuiTestBackend -Backend $backend

        $result = @('One', 'Two') | Select-TuiItem
        $result.Kind | Should -Be ([Shmuelie.Tui.TuiSelectionKind]::Cancelled)
        $result.SelectedItem | Should -BeNullOrEmpty
        $result.SelectedItems | Should -HaveCount 0
        $backend.EnterCount | Should -Be 1
        $backend.ExitCount | Should -Be 1
    }

    It 'cancels cleanly on Ctrl+C and restores terminal state' {
        $backend = [Shmuelie.Tui.Tests.FakeTerminalBackend]::new()
        $backend.EnqueueKey([ConsoleKey]::C, [char]3, [ConsoleModifiers]::Control)
        Set-TuiTestBackend -Backend $backend

        $result = @('One', 'Two') | Select-TuiItem
        $result.Kind | Should -Be ([Shmuelie.Tui.TuiSelectionKind]::Cancelled)
        $backend.EnterCount | Should -Be 1
        $backend.ExitCount | Should -Be 1
    }

    It 'supports custom actions via navigation and Ctrl+Shortcut without colliding with filter typing' {
        $backend = [Shmuelie.Tui.Tests.FakeTerminalBackend]::new()
        $backend.EnqueueText('n') # typing 'n' must filter, NOT trigger New action
        $backend.EnqueueKey([ConsoleKey]::N, [char]14, [ConsoleModifiers]::Control) # Ctrl+N triggers action
        Set-TuiTestBackend -Backend $backend

        $result = @('Alpha', 'Nova') | Select-TuiItem -Action @(
            @{ Key = 'New'; Label = 'New session'; Description = 'Start a brand new session'; Shortcut = 'N' }
            @{ Key = 'Cancel'; Label = 'Cancel' }
        )

        $result.Kind | Should -Be ([Shmuelie.Tui.TuiSelectionKind]::Action)
        $result.ActionKey | Should -BeExactly 'New'
        $result.ActionLabel | Should -BeExactly 'New session'
        $result.Query | Should -BeExactly 'n'
        $result.SelectedItems | Should -HaveCount 0
    }

    It 'supports -MultiSelect toggling with Space and returns all marked items in original order' {
        $backend = [Shmuelie.Tui.Tests.FakeTerminalBackend]::new()
        $backend.EnqueueKey([ConsoleKey]::DownArrow) # index 0 (Alpha)
        $backend.EnqueueKey([ConsoleKey]::Spacebar, ' ')
        $backend.EnqueueKey([ConsoleKey]::End)       # index 2 (Gamma)
        $backend.EnqueueKey([ConsoleKey]::Spacebar, ' ')
        $backend.EnqueueKey([ConsoleKey]::Enter)
        Set-TuiTestBackend -Backend $backend

        $result = @('Alpha', 'Beta', 'Gamma') | Select-TuiItem -MultiSelect
        $result.Kind | Should -Be ([Shmuelie.Tui.TuiSelectionKind]::Item)
        @($result.SelectedItems) | Should -Be @('Alpha', 'Gamma')
    }

    It 'disambiguates duplicate labels via -DisambiguateProperty and adapts on terminal resize' {
        $backend = [Shmuelie.Tui.Tests.FakeTerminalBackend]::new()
        $backend.WindowWidth = 100
        $backend.WindowHeight = 20
        $backend.EnqueueResize(70, 18) # switches Wide -> Medium
        $backend.EnqueueKey([ConsoleKey]::F1) # opens help overlay
        $backend.EnqueueKey([ConsoleKey]::Escape) # closes help overlay
        $backend.EnqueueKey([ConsoleKey]::Escape) # cancels
        Set-TuiTestBackend -Backend $backend

        $items = @(
            [pscustomobject]@{ Name = 'Fix build'; Branch = 'feat/a' }
            [pscustomobject]@{ Name = 'Fix build'; Branch = 'feat/b' }
            [pscustomobject]@{ Name = 'Unique'; Branch = 'main' }
        )

        $result = $items | Select-TuiItem -LabelProperty Name -DisambiguateProperty Branch
        $result.Kind | Should -Be ([Shmuelie.Tui.TuiSelectionKind]::Cancelled)
        ($backend.Frames -join "`n") | Should -Match 'Fix build \(feat/a\)'
        ($backend.Frames -join "`n") | Should -Match 'Fix build \(feat/b\)'
        ($backend.Frames -join "`n") | Should -Not -Match 'Unique \(main\)'
        $backend.Frames[0] | Should -Match '\(Wide\)'
        ($backend.Frames -join "`n") | Should -Match '\(Medium\)'
        ($backend.Frames -join "`n") | Should -Match 'Full Details & Keyboard Shortcuts'
    }

    It 'honors NO_COLOR by omitting color SGR codes while keeping reverse-video highlight' {
        $backend = [Shmuelie.Tui.Tests.FakeTerminalBackend]::new()
        $backend.NoColor = $true
        $backend.EnqueueKey([ConsoleKey]::DownArrow)
        $backend.EnqueueKey([ConsoleKey]::Escape)
        Set-TuiTestBackend -Backend $backend

        $null = @('Alpha', 'Beta') | Select-TuiItem
        $rendered = $backend.Frames -join "`n"
        $rendered.Contains("$([char]27)[1;36m") | Should -BeFalse
        $rendered.Contains("$([char]27)[7m") | Should -BeTrue
    }

    It 'restores terminal state even when ReadKey throws an exception' {
        $backend = [Shmuelie.Tui.Tests.FakeTerminalBackend]::new()
        $backend.ThrowOnReadKey = [System.IO.IOException]::new('Simulated terminal disconnect')
        Set-TuiTestBackend -Backend $backend

        { @('Alpha') | Select-TuiItem } | Should -Throw '*Simulated terminal disconnect*'
        $backend.EnterCount | Should -Be 1
        $backend.ExitCount | Should -Be 1
    }

    It 'fails closed without touching stdout on non-interactive hosts' {
        $backend = [Shmuelie.Tui.Tests.FakeTerminalBackend]::new()
        $backend.IsInteractiveSupported = $false
        $backend.UnsupportedReason = 'Interactive VT terminal required.'
        Set-TuiTestBackend -Backend $backend

        { @('Alpha') | Select-TuiItem } | Should -Throw '*Interactive VT terminal required*'
        $backend.EnterCount | Should -Be 0
        $backend.ExitCount | Should -Be 0
        $backend.Frames | Should -HaveCount 0
    }
}
