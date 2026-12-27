#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
    $repoRoot = Split-Path (Split-Path $PSCommandPath -Parent) -Parent
    Import-Module (Join-Path $repoRoot 'modules' 'Shmuelie.Copilot' 'Shmuelie.Copilot.psd1') -Force

    $script:OriginalUserProfile = $env:USERPROFILE
    $script:OriginalPath = $env:PATH
    $script:CopilotFixtureRoot = Join-Path (Split-Path $PSCommandPath -Parent) 'fixtures'

    function Get-CopilotFixtureText {
        param([Parameter(Mandatory)][string]$Name)

        Get-Content -LiteralPath (Join-Path $script:CopilotFixtureRoot $Name) -Raw
    }

    function Get-ExpectedCopilotPluginsFromJson {
        param([Parameter(Mandatory)][string]$Json)

        $entries = $Json | ConvertFrom-Json -AsHashtable -NoEnumerate
        if ($entries -isnot [System.Collections.IList]) {
            $entries = @($entries)
        }

        @(
            foreach ($entry in $entries) {
                [pscustomobject]@{
                    Name          = [string]$entry.name
                    FullName      = if ($entry.marketplace) { "$($entry.name)@$($entry.marketplace)" } else { [string]$entry.name }
                    Marketplace   = [string]$entry.marketplace
                    Version       = [string]$entry.version
                    Enabled       = [bool]$entry.enabled
                    Source        = [string]$entry.source
                    InstalledFrom = [string]$entry.installedFrom
                    Managed       = $entry.source -notin @('builtin', 'plugin-dir')
                }
            }
        )
    }

    function Add-FakeCopilot {
        param(
            [Parameter(Mandatory)][string]$Path,
            [int]$ExitCode = 0
        )

        New-Item -ItemType Directory -Path $Path -Force | Out-Null
        $pwsh = (Get-Process -Id $PID).Path -replace '"', '""'
        Set-Content -Path (Join-Path $Path 'copilot.cmd') -Value @(
            '@echo off'
            'if defined COPILOT_TEST_LOG echo %*>>"%COPILOT_TEST_LOG%"'
            "if defined COPILOT_TEST_STDOUT `"$pwsh`" -NoLogo -NoProfile -NonInteractive -Command `"[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new(`$false); [Console]::Out.Write(`$env:COPILOT_TEST_STDOUT)`""
            "exit /b $ExitCode"
        )
        $copilot = Join-Path $Path 'copilot'
        Set-Content -Path $copilot -Value @(
            '#!/usr/bin/env sh'
            'if [ -n "$COPILOT_TEST_LOG" ]; then printf "%s\n" "$*" >> "$COPILOT_TEST_LOG"; fi'
            'if [ -n "$COPILOT_TEST_STDOUT" ]; then printf "%s" "$COPILOT_TEST_STDOUT"; fi'
            "exit $ExitCode"
        )
        if (-not $IsWindows) { & chmod +x $copilot }
        $env:PATH = "$Path$([IO.Path]::PathSeparator)$script:OriginalPath"
    }

    function New-CopilotSessionState {
        param(
            [Parameter(Mandatory)][string]$SessionRoot,
            [Parameter(Mandatory)][string]$Id,
            [Parameter(Mandatory)][string]$Cwd,
            [Parameter(Mandatory)][string]$Summary,
            [string]$UpdatedAt = '2026-08-12T22:00:00.000Z'
        )

        $sessionDir = Join-Path $SessionRoot $Id
        New-Item -ItemType Directory -Path $sessionDir -Force | Out-Null
        Set-Content -Path (Join-Path $sessionDir 'workspace.yaml') -Value @(
            "id: $Id"
            "cwd: $Cwd"
            "updated_at: $UpdatedAt"
            "created_at: $UpdatedAt"
            "name: $Summary"
            "summary: $Summary"
            'summary_count: 1'
        )

        $sessionDir
    }

    function New-CopilotTestEventLine {
        param(
            [Parameter(Mandatory)][string]$Type,
            [Parameter(Mandatory)][string]$Id,
            [Parameter(Mandatory)][string]$Timestamp,
            [hashtable]$Data = @{}
        )

        [ordered]@{
            type      = $Type
            id        = $Id
            timestamp = $Timestamp
            data      = $Data
        } | ConvertTo-Json -Depth 10 -Compress
    }

    function Set-CopilotTestEvents {
        param(
            [Parameter(Mandatory)][string]$SessionPath,
            [Parameter(Mandatory)][string[]]$Lines
        )

        Set-Content -Path (Join-Path $SessionPath 'events.jsonl') -Value $Lines -Encoding UTF8
    }

    function New-CopilotTestConversationEvents {
        param(
            [Parameter(Mandatory)][string]$Prefix,
            [Parameter(Mandatory)][string]$SessionId,
            [Parameter(Mandatory)][int]$Count,
            [Parameter(Mandatory)][datetimeoffset]$Start
        )

        $lines = [System.Collections.Generic.List[string]]::new()
        $lines.Add((New-CopilotTestEventLine -Type 'session.start' -Id "$Prefix-start" -Timestamp $Start.ToString('o') -Data @{ sessionId = $SessionId }))
        for ($i = 1; $i -le $Count; $i++) {
            $timestamp = $Start.AddMinutes($i).ToString('o')
            $lines.Add((New-CopilotTestEventLine -Type 'user.message' -Id "$Prefix-user-$i" -Timestamp $timestamp -Data @{ content = "$Prefix user $i" }))
            $lines.Add((New-CopilotTestEventLine -Type 'assistant.message' -Id "$Prefix-assistant-$i" -Timestamp $Start.AddMinutes($i).AddSeconds(10).ToString('o') -Data @{
                content       = "$Prefix assistant $i"
                interactionId = "$Prefix-interaction-$i"
                model         = 'test-model'
            }))
            $lines.Add((New-CopilotTestEventLine -Type 'assistant.turn_end' -Id "$Prefix-end-$i" -Timestamp $Start.AddMinutes($i).AddSeconds(20).ToString('o') -Data @{}))
        }

        [string[]]$lines
    }

    function Set-CopilotTestSnapshotIndex {
        param(
            [Parameter(Mandatory)][string]$SessionPath,
            [object[]]$Snapshots = @()
        )

        $snapshotRoot = Join-Path $SessionPath 'rewind-snapshots'
        New-Item -ItemType Directory -Path $snapshotRoot -Force | Out-Null
        [ordered]@{
            version   = 1
            snapshots = @($Snapshots)
        } | ConvertTo-Json -Depth 10 | Set-Content -Path (Join-Path $snapshotRoot 'index.json') -Encoding UTF8
    }

    function Get-CopilotTestEventObjects {
        param([Parameter(Mandatory)][string]$SessionPath)

        Get-Content -Path (Join-Path $SessionPath 'events.jsonl') |
            Where-Object { $_.Trim() } |
            ForEach-Object { $_ | ConvertFrom-Json }
    }

    function Get-AtomicMergeSourceSnapshot {
        param([string[]]$Path)

        @(
            foreach ($source in $Path) {
                Get-Item -LiteralPath $source -ErrorAction Stop
                Get-ChildItem -LiteralPath $source -Recurse -Force -ErrorAction Stop
            }
        ) | Sort-Object FullName | ForEach-Object {
            [pscustomobject]@{
                Path = $_.FullName
                Directory = $_.PSIsContainer
                LinkTarget = $_.LinkTarget
                Hash = if (-not $_.PSIsContainer -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                    (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
                }
            }
        } | ConvertTo-Json -Depth 4 -Compress
    }
}

Describe 'Copilot CLI shim argument validation' {
    BeforeEach {
        $env:USERPROFILE = Join-Path $TestDrive 'home'
        $testHome = $env:USERPROFILE
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotHome -MockWith { $testHome }
        New-Item -ItemType Directory -Path $env:USERPROFILE -Force | Out-Null
        $script:CopilotTestLog = Join-Path $TestDrive 'copilot.log'
        Remove-Item $script:CopilotTestLog -Force -ErrorAction SilentlyContinue
        $env:COPILOT_TEST_LOG = $script:CopilotTestLog
        Add-FakeCopilot -Path (Join-Path $TestDrive 'bin')
    }

    AfterEach {
        Remove-Item Env:\COPILOT_TEST_LOG -ErrorAction SilentlyContinue
    }

    It 'rejects an unsafe marketplace source before invoking copilot' {
        { Register-CopilotMarketplace -Source 'owner/repo&echo-bad' -Confirm:$false } |
            Should -Throw '*Unsafe Source value*'
        Test-Path $script:CopilotTestLog | Should -BeFalse
    }

    It 'allows a normal plugin source through to copilot' {
        Install-CopilotPlugin -Source 'owner/repo' -Confirm:$false

        Get-Content $script:CopilotTestLog -Raw | Should -Match 'plugin install owner/repo'
    }

    It 'rejects unsafe marketplace-derived plugin names before invoking copilot' {
        $entry = [PSCustomObject]@{
            PSTypeName   = 'CopilotMarketplaceEntry'
            Name         = 'plugin&echo-bad'
            Marketplace  = 'safe-marketplace'
            Description  = 'test'
        }

        { $entry | Install-CopilotPlugin -Confirm:$false } | Should -Throw '*Unsafe InputObject.Name value*'
        Test-Path $script:CopilotTestLog | Should -BeFalse
    }

    It 'rejects unsafe MCP command arguments before invoking copilot' {
        { Register-CopilotMcpServer -Name 'safe-server' -Command 'node' -ArgumentList 'server&echo-bad' -Confirm:$false } |
            Should -Throw '*Unsafe ArgumentList value*'
        Test-Path $script:CopilotTestLog | Should -BeFalse
    }
}

Describe 'Merge-CopilotSession' {
    BeforeEach {
        $testHome = Join-Path $TestDrive 'home'
        $script:SessionRoot = Join-Path $testHome '.copilot' 'session-state'
        $script:Workspace = Join-Path $TestDrive 'workspace'
        New-Item -ItemType Directory -Path $script:SessionRoot, $script:Workspace -Force | Out-Null
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotHome -MockWith { $testHome }
    }

    It 'merges sessions by event chronology while tolerating missing optional files and empty snapshot indexes' {
        $laterSession = '11111111-1111-1111-1111-111111111111'
        $earlierSession = '22222222-2222-2222-2222-222222222222'
        $laterPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $laterSession -Cwd $script:Workspace -Summary 'Later first event' -UpdatedAt '2026-08-20T12:30:00.000Z'
        $earlierPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $earlierSession -Cwd $script:Workspace -Summary 'Earlier first event' -UpdatedAt '2026-08-20T12:00:00.000Z'

        Set-CopilotTestEvents -SessionPath $laterPath -Lines (New-CopilotTestConversationEvents -Prefix 'later' -SessionId $laterSession -Count 1 -Start ([datetimeoffset]'2026-08-20T12:10:00Z'))
        Set-CopilotTestEvents -SessionPath $earlierPath -Lines (New-CopilotTestConversationEvents -Prefix 'earlier' -SessionId $earlierSession -Count 1 -Start ([datetimeoffset]'2026-08-20T12:00:00Z'))
        Set-CopilotTestSnapshotIndex -SessionPath $laterPath -Snapshots @()

        New-Item -ItemType Directory -Path (Join-Path $earlierPath 'checkpoints') -Force | Out-Null
        Set-Content -Path (Join-Path $earlierPath 'checkpoints' 'index.md') -Value @(
            '# Checkpoint History'
            '| # | Title | File |'
            '|---|-------|------|'
            '| 9 | Older checkpoint | checkpoint-9.json |'
        )
        Set-Content -LiteralPath (Join-Path $earlierPath 'checkpoints' 'checkpoint-9.json') -Value '{"checkpoint":"older"}'

        $merged = Merge-CopilotSession -Id $laterSession, $earlierSession -Confirm:$false

        $merged | Should -Not -BeNullOrEmpty
        Test-Path (Join-Path $merged.Path 'events.jsonl') | Should -BeTrue
        Test-Path (Join-Path $merged.Path 'rewind-snapshots' 'index.json') | Should -BeTrue
        Test-Path (Join-Path $merged.Path 'files') | Should -BeTrue
        Test-Path (Join-Path $merged.Path 'research') | Should -BeTrue

        $events = @(Get-CopilotTestEventObjects -SessionPath $merged.Path)
        @($events | Where-Object type -EQ 'session.start') | Should -HaveCount 1
        @($events | Where-Object type -EQ 'user.message' | ForEach-Object { $_.data.content }) | Should -Be @('earlier user 1', 'later user 1')
        Get-Content (Join-Path $merged.Path 'checkpoints' 'index.md') | Should -Contain '| 1 | Older checkpoint | checkpoint-9.json |'

        $snapshotIndex = Get-Content (Join-Path $merged.Path 'rewind-snapshots' 'index.json') -Raw | ConvertFrom-Json
        @($snapshotIndex.snapshots) | Should -HaveCount 0
    }

    It 'honors WhatIf without creating a merged session or deleting sources' {
        $first = '33333333-3333-3333-3333-333333333333'
        $second = '44444444-4444-4444-4444-444444444444'
        $firstPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $first -Cwd $script:Workspace -Summary 'First'
        $secondPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $second -Cwd $script:Workspace -Summary 'Second'
        Set-CopilotTestEvents -SessionPath $firstPath -Lines (New-CopilotTestConversationEvents -Prefix 'first' -SessionId $first -Count 1 -Start ([datetimeoffset]'2026-08-20T13:00:00Z'))
        Set-CopilotTestEvents -SessionPath $secondPath -Lines (New-CopilotTestConversationEvents -Prefix 'second' -SessionId $second -Count 1 -Start ([datetimeoffset]'2026-08-20T13:10:00Z'))
        $beforeDirs = @(Get-ChildItem -Path $script:SessionRoot -Directory | Select-Object -ExpandProperty Name | Sort-Object)

        $result = Merge-CopilotSession -Id $first, $second -RemoveSource -WhatIf

        $result | Should -BeNullOrEmpty
        @(Get-ChildItem -Path $script:SessionRoot -Directory | Select-Object -ExpandProperty Name | Sort-Object) | Should -Be $beforeDirs
        Test-Path $firstPath | Should -BeTrue
        Test-Path $secondPath | Should -BeTrue
    }

    It 'removes source sessions only after a successful RemoveSource merge' {
        $first = '55555555-5555-5555-5555-555555555555'
        $second = '66666666-6666-6666-6666-666666666666'
        $firstPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $first -Cwd $script:Workspace -Summary 'First'
        $secondPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $second -Cwd $script:Workspace -Summary 'Second'
        Set-CopilotTestEvents -SessionPath $firstPath -Lines (New-CopilotTestConversationEvents -Prefix 'first' -SessionId $first -Count 1 -Start ([datetimeoffset]'2026-08-20T14:00:00Z'))
        Set-CopilotTestEvents -SessionPath $secondPath -Lines (New-CopilotTestConversationEvents -Prefix 'second' -SessionId $second -Count 1 -Start ([datetimeoffset]'2026-08-20T14:10:00Z'))

        $merged = Merge-CopilotSession -Id $first, $second -RemoveSource -Confirm:$false

        $merged | Should -Not -BeNullOrEmpty
        Test-Path $merged.Path | Should -BeTrue
        Test-Path $firstPath | Should -BeFalse
        Test-Path $secondPath | Should -BeFalse

        $third = '77777777-7777-7777-7777-777777777777'
        $fourth = '88888888-8888-8888-8888-888888888888'
        $thirdPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $third -Cwd $script:Workspace -Summary 'Third'
        $otherWorkspace = Join-Path $TestDrive 'other-workspace'
        New-Item -ItemType Directory -Path $otherWorkspace -Force | Out-Null
        $fourthPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $fourth -Cwd $otherWorkspace -Summary 'Fourth'

        $failed = Merge-CopilotSession -Id $third, $fourth -RemoveSource -Confirm:$false -ErrorAction SilentlyContinue

        $failed | Should -BeNullOrEmpty
        Test-Path $thirdPath | Should -BeTrue
        Test-Path $fourthPath | Should -BeTrue
    }

    It 'removes the partial destination and preserves sources when the merge fails mid-way' {
        $first = 'e1e1e1e1-e1e1-e1e1-e1e1-e1e1e1e1e1e1'
        $second = 'e2e2e2e2-e2e2-e2e2-e2e2-e2e2e2e2e2e2'
        $firstPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $first -Cwd $script:Workspace -Summary 'Fail first'
        $secondPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $second -Cwd $script:Workspace -Summary 'Fail second'
        Set-CopilotTestEvents -SessionPath $firstPath -Lines (New-CopilotTestConversationEvents -Prefix 'fail-first' -SessionId $first -Count 1 -Start ([datetimeoffset]'2026-08-20T20:00:00Z'))
        Set-CopilotTestEvents -SessionPath $secondPath -Lines (New-CopilotTestConversationEvents -Prefix 'fail-second' -SessionId $second -Count 1 -Start ([datetimeoffset]'2026-08-20T20:10:00Z'))

        # Force a deterministic failure once the destination directory already exists.
        Mock -ModuleName Shmuelie.Copilot -CommandName Repair-CopilotSessionEvents -MockWith { throw 'forced mid-merge failure' }

        $beforeDirs = @(Get-ChildItem -Path $script:SessionRoot -Directory | Select-Object -ExpandProperty Name | Sort-Object)

        { Merge-CopilotSession -Id $first, $second -Confirm:$false } | Should -Throw

        @(Get-ChildItem -Path $script:SessionRoot -Directory | Select-Object -ExpandProperty Name | Sort-Object) | Should -Be $beforeDirs
        Test-Path $firstPath | Should -BeTrue
        Test-Path $secondPath | Should -BeTrue
    }
}

Describe 'Merge-CopilotSession atomic failure handling' {
    BeforeAll {
        $script:AtomicOriginalFunctions = @{
            'Get-CopilotSession' = (Get-Command Shmuelie.Copilot\Get-CopilotSession).ScriptBlock
            'Repair-CopilotSessionEvents' = (Get-Command Shmuelie.Copilot\Repair-CopilotSessionEvents).ScriptBlock
        }

        function Set-AtomicMergeFailureCommand {
            param(
                [string]$Name,
                [string]$ErrorId = 'AtomicRequiredFailure',
                [string]$Message = 'Synthetic required operation failed.',
                [string]$Target = 'synthetic-required-operation',
                [ValidateSet('Always', 'FinalRepair', 'Discovery', 'Cleanup', 'Empty')]
                [string]$Mode = 'Always'
            )

            & (Get-Module Shmuelie.Copilot) {
                param($CommandName, $FailureId, $FailureMessage, $FailureTarget, $FailureMode, $Root, $Sessions)
                $script:AtomicFailures[$CommandName] = @{
                    Error = [System.Management.Automation.ErrorRecord]::new(
                        [IO.IOException]::new($FailureMessage), $FailureId,
                        [System.Management.Automation.ErrorCategory]::WriteError, $FailureTarget)
                    Mode = $FailureMode
                    Root = $Root
                    Sessions = $Sessions
                }
                # Real advanced functions inherit the merge's preference; Pester's
                # MockWith execution scope does not reproduce that cmdlet boundary.
                Microsoft.PowerShell.Management\Set-Item -Path "Function:script:$CommandName" -Value {
                    [CmdletBinding(SupportsShouldProcess, PositionalBinding = $false)]
                    param(
                        [Parameter(ValueFromPipeline)]$InputObject,
                        [Parameter(Position = 0)][string]$Path,
                        [string]$LiteralPath, [string]$Id, [switch]$SkipEventCount,
                        [string]$ItemType, [switch]$Force, [switch]$Recurse,
                        [switch]$Raw, [int]$TotalCount, [string]$Destination,
                        $Value, [string]$Encoding, [string]$Algorithm, [switch]$NoNewline,
                        [string[]]$EventLines, [switch]$NoBackup
                    )
                    process {
                        $failure = $script:AtomicFailures[$MyInvocation.MyCommand.Name]
                        if ($failure.Mode -eq 'Empty') { return }
                        if ($failure.Mode -eq 'FinalRepair' -and $PSBoundParameters.ContainsKey('EventLines')) {
                            $EventLines
                            return
                        }
                        if ($failure.Mode -eq 'Discovery') {
                            $existing = @($failure.Sessions | Where-Object Id -EQ $Id)
                            if ($existing.Count -eq 1) { $existing[0]; return }
                        }
                        if ($failure.Mode -eq 'Cleanup' -and
                            ([IO.Path]::GetDirectoryName($LiteralPath) -ne $failure.Root -or
                             [IO.Path]::GetFileName($LiteralPath) -in $failure.Sessions.Id)) {
                            throw 'Unexpected attempt to remove a source session.'
                        }
                        $PSCmdlet.WriteError($failure.Error)
                    }
                }
            } $Name $ErrorId $Message $Target $Mode $script:AtomicRoot $script:AtomicSessions
            $script:AtomicOverriddenCommands.Add($Name)
        }

    }

    BeforeEach {
        $script:AtomicOverriddenCommands = [System.Collections.Generic.List[string]]::new()
        & (Get-Module Shmuelie.Copilot) { $script:AtomicFailures = @{} }
        $testHome = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $script:AtomicRoot = Join-Path $testHome '.copilot' 'session-state'
        $workspace = Join-Path $testHome 'workspace'
        New-Item -ItemType Directory -Path $script:AtomicRoot, $workspace -Force -ErrorAction Stop | Out-Null
        Mock -ModuleName Shmuelie.Copilot Get-CopilotHome {
            if (-not $testHome -or -not [IO.Directory]::Exists($testHome)) {
                throw 'Synthetic Copilot home is unavailable.'
            }
            $testHome
        }
        Mock -ModuleName Shmuelie.Copilot Get-Command { throw 'Unexpected native command discovery.' }
        $script:AtomicIds = @('a1111111-1111-1111-1111-111111111111', 'b2222222-2222-2222-2222-222222222222')
        $script:AtomicPaths = @(
            for ($i = 0; $i -lt $script:AtomicIds.Count; $i++) {
                $path = New-CopilotSessionState -SessionRoot $script:AtomicRoot -Id $script:AtomicIds[$i] -Cwd $workspace -Summary "Atomic source $i"
                Set-CopilotTestEvents -SessionPath $path -Lines (New-CopilotTestConversationEvents -Prefix "atomic-$i" -SessionId $script:AtomicIds[$i] -Count 1 -Start ([datetimeoffset]'2026-08-20T20:00:00Z').AddMinutes($i))
                $files = Join-Path $path 'files'
                New-Item -ItemType Directory -Path $files -ErrorAction Stop | Out-Null
                Set-Content -LiteralPath (Join-Path $files "payload-$i.txt") -Value "Source payload $i" -ErrorAction Stop
                $path
            }
        )
        $script:AtomicSessions = @($script:AtomicIds | ForEach-Object { Get-CopilotSession -Id $_ -ErrorAction Stop })
        $script:AtomicBefore = Get-AtomicMergeSourceSnapshot -Path $script:AtomicPaths
    }

    AfterEach {
        foreach ($name in $script:AtomicOverriddenCommands) {
            & (Get-Module Shmuelie.Copilot) {
                param($Name, $Original)
                if ($Original) {
                    Microsoft.PowerShell.Management\Set-Item -Path "Function:script:$Name" -Value $Original
                } else {
                    Microsoft.PowerShell.Management\Remove-Item -Path "Function:$Name" -ErrorAction Stop
                }
            } $name $script:AtomicOriginalFunctions[$name]
        }
        & (Get-Module Shmuelie.Copilot) {
            Microsoft.PowerShell.Utility\Remove-Variable -Name AtomicFailures -Scope Script
        }
    }

    It 'aborts a real copy sharing violation without deleting any source files' -Skip:(-not $IsWindows) {
        $ErrorActionPreference = 'Continue'
        $beforePreference = $ErrorActionPreference
        $lockedPath = Join-Path $script:AtomicPaths[0] 'files' 'payload-0.txt'
        $handle = [IO.File]::Open($lockedPath, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        $failure = $null
        $result = $null
        try {
            try {
                $result = Merge-CopilotSession -Id $script:AtomicIds -RemoveSource -Confirm:$false -ErrorAction Continue
            } catch { $failure = $_ }
        } finally { $handle.Dispose() }

        $failure | Should -Not -BeNullOrEmpty
        $failure.FullyQualifiedErrorId | Should -Match 'Copy'
        $failure.TargetObject | Should -Match ([regex]::Escape('payload-0.txt'))
        $result | Should -BeNullOrEmpty
        $ErrorActionPreference | Should -Be $beforePreference
        Get-AtomicMergeSourceSnapshot -Path $script:AtomicPaths | Should -BeExactly $script:AtomicBefore
        @(Get-ChildItem -LiteralPath $script:AtomicRoot -Directory).Name | Sort-Object | Should -Be ($script:AtomicIds | Sort-Object)
    }

    It 'aborts a nonterminating <Operation> failure and retains its error identity' -ForEach @(
        @{ Operation = 'create'; Command = 'New-Item' }
        @{ Operation = 'read'; Command = 'Get-Content' }
        @{ Operation = 'enumerate'; Command = 'Get-ChildItem' }
        @{ Operation = 'hash'; Command = 'Get-FileHash' }
        @{ Operation = 'copy'; Command = 'Copy-Item' }
        @{ Operation = 'append'; Command = 'Add-Content' }
        @{ Operation = 'write'; Command = 'Set-Content' }
        @{ Operation = 'repair'; Command = 'Repair-CopilotSessionEvents' }
    ) {
        $ErrorActionPreference = 'Continue'
        $beforePreference = $ErrorActionPreference
        if ($Operation -eq 'hash') {
            Copy-Item -LiteralPath (Join-Path $script:AtomicPaths[0] 'files' 'payload-0.txt') -Destination (Join-Path $script:AtomicPaths[1] 'files' 'payload-0.txt') -ErrorAction Stop
            $script:AtomicBefore = Get-AtomicMergeSourceSnapshot -Path $script:AtomicPaths
        }
        Set-AtomicMergeFailureCommand -Name $Command

        $failure = $null
        $result = $null
        try {
            $result = $script:AtomicSessions | Merge-CopilotSession -RemoveSource -Confirm:$false -ErrorAction Continue
        } catch { $failure = $_ }

        $failure | Should -Not -BeNullOrEmpty
        $failure.FullyQualifiedErrorId | Should -Match 'AtomicRequiredFailure'
        $failure.CategoryInfo.Category | Should -Be ([System.Management.Automation.ErrorCategory]::WriteError)
        $failure.TargetObject | Should -Be 'synthetic-required-operation'
        $result | Should -BeNullOrEmpty
        $ErrorActionPreference | Should -Be $beforePreference
        Get-AtomicMergeSourceSnapshot -Path $script:AtomicPaths | Should -BeExactly $script:AtomicBefore
        @(Get-ChildItem -LiteralPath $script:AtomicRoot -Directory).Name | Sort-Object | Should -Be ($script:AtomicIds | Sort-Object)
    }

    It 'aborts a final repair error after materialization but before source deletion' {
        $ErrorActionPreference = 'Continue'
        Set-AtomicMergeFailureCommand -Name Repair-CopilotSessionEvents -Mode FinalRepair -ErrorId AtomicFinalRepairFailure

        $failure = $null
        try {
            $script:AtomicSessions | Merge-CopilotSession -RemoveSource -Confirm:$false -ErrorAction Continue | Out-Null
        } catch { $failure = $_ }

        $failure.FullyQualifiedErrorId | Should -Match 'AtomicFinalRepairFailure'
        Get-AtomicMergeSourceSnapshot -Path $script:AtomicPaths | Should -BeExactly $script:AtomicBefore
        @(Get-ChildItem -LiteralPath $script:AtomicRoot -Directory).Name | Sort-Object | Should -Be ($script:AtomicIds | Sort-Object)
    }

    It 'aborts source discovery errors without merging a previously collected prefix' {
        $ErrorActionPreference = 'Continue'
        Set-AtomicMergeFailureCommand -Name Get-CopilotSession -Mode Discovery -ErrorId AtomicDiscoveryFailure

        $failure = $null
        try {
            Merge-CopilotSession -Id ($script:AtomicIds + 'c3333333-3333-3333-3333-333333333333') -RemoveSource -Confirm:$false -ErrorAction Continue | Out-Null
        } catch { $failure = $_ }

        $failure.FullyQualifiedErrorId | Should -Match 'AtomicDiscoveryFailure'
        Get-AtomicMergeSourceSnapshot -Path $script:AtomicPaths | Should -BeExactly $script:AtomicBefore
        @(Get-ChildItem -LiteralPath $script:AtomicRoot -Directory).Name | Sort-Object | Should -Be ($script:AtomicIds | Sort-Object)
    }

    It 'aborts a missing source without merging a previously collected prefix' {
        $ErrorActionPreference = 'Continue'
        {
            Merge-CopilotSession -Id ($script:AtomicIds + 'c3333333-3333-3333-3333-333333333333') -RemoveSource -Confirm:$false -ErrorAction Continue
        } | Should -Throw '*not found*'

        Get-AtomicMergeSourceSnapshot -Path $script:AtomicPaths | Should -BeExactly $script:AtomicBefore
        @(Get-ChildItem -LiteralPath $script:AtomicRoot -Directory).Name | Sort-Object | Should -Be ($script:AtomicIds | Sort-Object)
    }

    It 'reads the completed destination before deleting any source sessions' {
        $ErrorActionPreference = 'Continue'
        Set-AtomicMergeFailureCommand -Name Get-CopilotSession -Mode Discovery -ErrorId AtomicDestinationReadFailure

        $failure = $null
        try {
            $script:AtomicSessions | Merge-CopilotSession -RemoveSource -Confirm:$false -ErrorAction Continue | Out-Null
        } catch { $failure = $_ }

        $failure.FullyQualifiedErrorId | Should -Match 'AtomicDestinationReadFailure'
        Get-AtomicMergeSourceSnapshot -Path $script:AtomicPaths | Should -BeExactly $script:AtomicBefore
        @(Get-ChildItem -LiteralPath $script:AtomicRoot -Directory).Name | Sort-Object | Should -Be ($script:AtomicIds | Sort-Object)
    }

    It 'reports cleanup failure without replacing the original required-operation error' {
        $ErrorActionPreference = 'Continue'
        Set-AtomicMergeFailureCommand -Name Repair-CopilotSessionEvents -ErrorId AtomicOriginalFailure -Target 'original-repair'
        Set-AtomicMergeFailureCommand -Name Remove-Item -Mode Cleanup -ErrorId AtomicCleanupFailure -Message 'Synthetic destination cleanup failure.'

        $failure = $null
        $cleanupWarnings = @()
        try {
            $script:AtomicSessions | Merge-CopilotSession -RemoveSource -Confirm:$false -ErrorAction Continue -WarningAction Stop -WarningVariable +cleanupWarnings | Out-Null
        } catch { $failure = $_ }

        $failure.FullyQualifiedErrorId | Should -Match 'AtomicOriginalFailure'
        $failure.TargetObject | Should -Be 'original-repair'
        @($cleanupWarnings) | Should -HaveCount 1
        $cleanupWarnings[0].Message | Should -Match 'Failed to clean up partial merged session.*Synthetic destination cleanup failure'
        Get-AtomicMergeSourceSnapshot -Path $script:AtomicPaths | Should -BeExactly $script:AtomicBefore
        $partial = @(Get-ChildItem -LiteralPath $script:AtomicRoot -Directory | Where-Object Name -NotIn $script:AtomicIds)
        $partial | Should -HaveCount 1
        $cleanupWarnings[0].Message | Should -Match ([regex]::Escape($partial[0].FullName))
        Microsoft.PowerShell.Management\Remove-Item -LiteralPath $partial[0].FullName -Recurse -Force -ErrorAction Stop
    }

    It 'rejects an empty destination read-back before deleting sources' {
        $ErrorActionPreference = 'Continue'
        Set-AtomicMergeFailureCommand -Name Get-CopilotSession -Mode Empty

        {
            $script:AtomicSessions | Merge-CopilotSession -RemoveSource -Confirm:$false -ErrorAction Continue
        } | Should -Throw '*could not be read*'

        Get-AtomicMergeSourceSnapshot -Path $script:AtomicPaths | Should -BeExactly $script:AtomicBefore
        @(Get-ChildItem -LiteralPath $script:AtomicRoot -Directory).Name | Sort-Object | Should -Be ($script:AtomicIds | Sort-Object)
    }

    It 'rejects an empty hash result rather than assuming identical contents' {
        Copy-Item -LiteralPath (Join-Path $script:AtomicPaths[0] 'files' 'payload-0.txt') -Destination (Join-Path $script:AtomicPaths[1] 'files' 'payload-0.txt') -ErrorAction Stop
        $before = Get-AtomicMergeSourceSnapshot -Path $script:AtomicPaths
        Set-AtomicMergeFailureCommand -Name Get-FileHash -Mode Empty

        {
            $script:AtomicSessions | Merge-CopilotSession -RemoveSource -Confirm:$false -ErrorAction Continue
        } | Should -Throw '*hashing did not return a valid result*'

        Get-AtomicMergeSourceSnapshot -Path $script:AtomicPaths | Should -BeExactly $before
        @(Get-ChildItem -LiteralPath $script:AtomicRoot -Directory).Name | Sort-Object | Should -Be ($script:AtomicIds | Sort-Object)
    }

    It 'does not leak error preferences after a successful RemoveSource merge' {
        $ErrorActionPreference = 'Continue'
        $beforePreference = $ErrorActionPreference

        $merged = Merge-CopilotSession -Id $script:AtomicIds -RemoveSource -Confirm:$false -ErrorAction Continue

        $merged | Should -Not -BeNullOrEmpty
        $ErrorActionPreference | Should -Be $beforePreference
        foreach ($path in $script:AtomicPaths) { Test-Path -LiteralPath $path | Should -BeFalse }
        @(Get-ChildItem -LiteralPath $script:AtomicRoot -Directory).Name | Should -Be $merged.Id
    }
}

Describe 'Merge-CopilotSession artifact collisions' {
    BeforeEach {
        $testHome = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $script:CollisionRoot = Join-Path $testHome '.copilot' 'session-state'
        $workspace = Join-Path $testHome 'workspace'
        New-Item -ItemType Directory -Path $script:CollisionRoot, $workspace -Force -ErrorAction Stop | Out-Null
        Mock -ModuleName Shmuelie.Copilot Get-CopilotHome {
            if (-not $testHome -or -not [IO.Directory]::Exists($testHome)) { throw 'Synthetic Copilot home is unavailable.' }
            $testHome
        }
        Mock -ModuleName Shmuelie.Copilot Get-Command { throw 'Unexpected native command discovery.' }
        $script:CollisionIds = @('c1111111-1111-1111-1111-111111111111', 'd2222222-2222-2222-2222-222222222222')
        $script:CollisionPaths = @(
            for ($i = 0; $i -lt $script:CollisionIds.Count; $i++) {
                $path = New-CopilotSessionState -SessionRoot $script:CollisionRoot -Id $script:CollisionIds[$i] -Cwd $workspace -Summary "Collision source $i"
                Set-CopilotTestEvents -SessionPath $path -Lines (New-CopilotTestConversationEvents -Prefix "collision-$i" -SessionId $script:CollisionIds[$i] -Count 1 -Start ([datetimeoffset]'2026-08-20T20:00:00Z').AddMinutes($i))
                $path
            }
        )
    }

    It 'rejects <Kind> in <Area> without changing any source' -ForEach @(
        foreach ($area in 'files', 'research', (Join-Path 'rewind-snapshots' 'backups')) {
            foreach ($kind in 'different contents', 'file then directory', 'directory then file', 'nested file', 'case-only file', 'hidden file') {
                @{ Area = $area; Kind = $kind }
            }
        }
    ) {
        $ErrorActionPreference = 'Continue'
        $relative = if ($Kind -eq 'nested file') { Join-Path 'shared' 'report[1].txt' } elseif ($Kind -eq 'hidden file') { '.report[1].txt' } else { 'report[1].txt' }
        for ($i = 0; $i -lt 2; $i++) {
            $name = if ($Kind -eq 'case-only file' -and $i -eq 1) { 'REPORT[1].TXT' } else { $relative }
            $path = Join-Path $script:CollisionPaths[$i] $Area $name
            $isDirectory = ($Kind -eq 'file then directory' -and $i -eq 1) -or ($Kind -eq 'directory then file' -and $i -eq 0)
            if ($isDirectory) { $path = Join-Path $path 'child.txt' }
            New-Item -ItemType Directory -Path (Split-Path $path -Parent) -Force -ErrorAction Stop | Out-Null
            Set-Content -LiteralPath $path -Value "Distinct source $i" -ErrorAction Stop
            if ($Kind -eq 'hidden file' -and $IsWindows) {
                [IO.File]::SetAttributes($path, [IO.File]::GetAttributes($path) -bor [IO.FileAttributes]::Hidden)
            }
        }
        $before = Get-AtomicMergeSourceSnapshot -Path $script:CollisionPaths
        Mock -ModuleName Shmuelie.Copilot New-Item { throw 'Destination creation started before conflict validation.' }

        $failure = $null
        $result = $null
        try {
            $result = Merge-CopilotSession -Id $script:CollisionIds -RemoveSource -Confirm:$false -ErrorAction Continue
        } catch { $failure = $_ }

        $failure.Exception.Message | Should -Match 'artifact.*conflict'
        $failure.Exception.Message | Should -Match ([regex]::Escape($Area))
        foreach ($id in $script:CollisionIds) { $failure.Exception.Message | Should -Match ([regex]::Escape($id)) }
        $result | Should -BeNullOrEmpty
        Get-AtomicMergeSourceSnapshot -Path $script:CollisionPaths | Should -BeExactly $before
        @(Get-ChildItem -LiteralPath $script:CollisionRoot -Directory).Name | Sort-Object | Should -Be ($script:CollisionIds | Sort-Object)
        $ErrorActionPreference | Should -Be 'Continue'
    }

    It 'preserves disjoint artifacts under shared directories and literal bracket names in <Area>' -ForEach @(
        @{ Area = 'files' }
        @{ Area = 'research' }
        @{ Area = (Join-Path 'rewind-snapshots' 'backups') }
    ) {
        foreach ($i in 0, 1) {
            $directory = Join-Path $script:CollisionPaths[$i] $Area 'shared[1]'
            New-Item -ItemType Directory -Path $directory -Force -ErrorAction Stop | Out-Null
            Set-Content -LiteralPath (Join-Path $directory "report-$i.txt") -Value "Distinct source $i" -ErrorAction Stop
        }

        $merged = Merge-CopilotSession -Id $script:CollisionIds -RemoveSource -Confirm:$false -ErrorAction Continue

        $merged | Should -Not -BeNullOrEmpty
        foreach ($i in 0, 1) {
            Get-Content -LiteralPath (Join-Path $merged.Path $Area 'shared[1]' "report-$i.txt") | Should -Be "Distinct source $i"
            Test-Path -LiteralPath $script:CollisionPaths[$i] | Should -BeFalse
        }
        $events = @(Get-CopilotTestEventObjects -SessionPath $merged.Path)
        @($events | Where-Object type -EQ 'user.message' | ForEach-Object { $_.data.content }) | Should -Be @('collision-0 user 1', 'collision-1 user 1')
    }

    It 'preserves identical <ContentKind> artifacts in <Area> with RemoveSource=<RemoveSources>' -ForEach @(
        foreach ($area in 'files', 'research', (Join-Path 'rewind-snapshots' 'backups')) {
            foreach ($kind in 'binary', 'empty') {
                foreach ($remove in $false, $true) {
                    @{ Area = $area; ContentKind = $kind; RemoveSources = $remove }
                }
            }
        }
    ) {
        $bytes = [byte[]]@()
        if ($ContentKind -eq 'binary') { $bytes = [byte[]]@(0, 1, 13, 10, 127, 128, 254, 255) }
        foreach ($i in 0, 1) {
            $directory = Join-Path $script:CollisionPaths[$i] $Area 'shared[1]'
            New-Item -ItemType Directory -Path $directory -Force -ErrorAction Stop | Out-Null
            [IO.File]::WriteAllBytes((Join-Path $directory 'identical[1].bin'), [byte[]]$bytes)
        }
        $before = Get-AtomicMergeSourceSnapshot -Path $script:CollisionPaths

        $merged = Merge-CopilotSession -Id $script:CollisionIds -RemoveSource:$RemoveSources -Confirm:$false -ErrorAction Continue

        [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $merged.Path $Area 'shared[1]' 'identical[1].bin'))) |
            Should -BeExactly ([Convert]::ToBase64String($bytes))
        if ($RemoveSources) {
            foreach ($path in $script:CollisionPaths) { Test-Path -LiteralPath $path | Should -BeFalse }
        } else {
            Get-AtomicMergeSourceSnapshot -Path $script:CollisionPaths | Should -BeExactly $before
        }
    }

    It 'aborts when identical artifact <LockedIndex> cannot be read for comparison' -Skip:(-not $IsWindows) -ForEach @(
        @{ LockedIndex = 0 }
        @{ LockedIndex = 1 }
    ) {
        $paths = @(
            foreach ($i in 0, 1) {
                $directory = Join-Path $script:CollisionPaths[$i] 'files'
                New-Item -ItemType Directory -Path $directory -ErrorAction Stop | Out-Null
                $path = Join-Path $directory 'identical.txt'
                Set-Content -LiteralPath $path -Value 'Identical bytes' -ErrorAction Stop
                $path
            }
        )
        $before = Get-AtomicMergeSourceSnapshot -Path $script:CollisionPaths
        $handle = [IO.File]::Open($paths[$LockedIndex], [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        $failure = $null
        try {
            try {
                Merge-CopilotSession -Id $script:CollisionIds -RemoveSource -Confirm:$false -ErrorAction Continue | Out-Null
            } catch { $failure = $_ }
        } finally { $handle.Dispose() }

        $failure | Should -Not -BeNullOrEmpty
        $failure.FullyQualifiedErrorId | Should -Match 'FileReadError|GetFileHash'
        Get-AtomicMergeSourceSnapshot -Path $script:CollisionPaths | Should -BeExactly $before
        @(Get-ChildItem -LiteralPath $script:CollisionRoot -Directory).Name | Sort-Object | Should -Be ($script:CollisionIds | Sort-Object)
    }

    It 'keeps same leaf names in different artifact namespaces independent' {
        $first = Join-Path $script:CollisionPaths[0] 'files'
        $second = Join-Path $script:CollisionPaths[1] 'research'
        New-Item -ItemType Directory -Path $first, $second -ErrorAction Stop | Out-Null
        Set-Content -LiteralPath (Join-Path $first 'report.txt') -Value 'File artifact' -ErrorAction Stop
        Set-Content -LiteralPath (Join-Path $second 'report.txt') -Value 'Research artifact' -ErrorAction Stop

        $merged = Merge-CopilotSession -Id $script:CollisionIds -RemoveSource -Confirm:$false

        Get-Content -LiteralPath (Join-Path $merged.Path 'files' 'report.txt') | Should -Be 'File artifact'
        Get-Content -LiteralPath (Join-Path $merged.Path 'research' 'report.txt') | Should -Be 'Research artifact'
    }

    It 'also rejects conflicting pipeline input when RemoveSource is not requested' {
        foreach ($i in 0, 1) {
            $directory = Join-Path $script:CollisionPaths[$i] 'files'
            New-Item -ItemType Directory -Path $directory -ErrorAction Stop | Out-Null
            Set-Content -LiteralPath (Join-Path $directory 'shared.txt') -Value "Source $i" -ErrorAction Stop
        }
        $sessions = @($script:CollisionIds | ForEach-Object { Get-CopilotSession -Id $_ -ErrorAction Stop })
        $before = Get-AtomicMergeSourceSnapshot -Path $script:CollisionPaths

        { $sessions | Merge-CopilotSession -Confirm:$false -ErrorAction Continue } |
            Should -Throw '*artifact path conflict*'

        Get-AtomicMergeSourceSnapshot -Path $script:CollisionPaths | Should -BeExactly $before
        @(Get-ChildItem -LiteralPath $script:CollisionRoot -Directory).Name | Sort-Object | Should -Be ($script:CollisionIds | Sort-Object)
    }

    It 'preserves nonconflicting hidden artifacts in <Area>' -ForEach @(
        @{ Area = 'files' }
        @{ Area = 'research' }
        @{ Area = (Join-Path 'rewind-snapshots' 'backups') }
    ) {
        foreach ($i in 0, 1) {
            $directory = Join-Path $script:CollisionPaths[$i] $Area
            New-Item -ItemType Directory -Path $directory -Force -ErrorAction Stop | Out-Null
            $path = Join-Path $directory ".hidden-$i.txt"
            Set-Content -LiteralPath $path -Value "Hidden source $i" -ErrorAction Stop
            if ($IsWindows) {
                [IO.File]::SetAttributes($path, [IO.File]::GetAttributes($path) -bor [IO.FileAttributes]::Hidden)
            }
        }

        $merged = Merge-CopilotSession -Id $script:CollisionIds -RemoveSource -Confirm:$false

        foreach ($i in 0, 1) {
            Get-Content -LiteralPath (Join-Path $merged.Path $Area ".hidden-$i.txt") | Should -Be "Hidden source $i"
            Test-Path -LiteralPath $script:CollisionPaths[$i] | Should -BeFalse
        }
    }

    It 'does not inspect or copy artifacts during WhatIf' {
        Mock -ModuleName Shmuelie.Copilot Get-ChildItem { throw 'Unexpected artifact inspection.' }
        $before = Get-AtomicMergeSourceSnapshot -Path $script:CollisionPaths

        $result = Merge-CopilotSession -Id $script:CollisionIds -RemoveSource -WhatIf

        $result | Should -BeNullOrEmpty
        Get-AtomicMergeSourceSnapshot -Path $script:CollisionPaths | Should -BeExactly $before
        Should -Invoke -ModuleName Shmuelie.Copilot Get-ChildItem -Times 0 -Exactly
        @(Get-ChildItem -LiteralPath $script:CollisionRoot -Directory).Name | Sort-Object | Should -Be ($script:CollisionIds | Sort-Object)
    }

    It 'does not report missing optional artifact directories as errors' {
        $observedErrors = @()

        $merged = Merge-CopilotSession -Id $script:CollisionIds -Confirm:$false -ErrorAction Continue -ErrorVariable +observedErrors

        $merged | Should -Not -BeNullOrEmpty
        @($observedErrors) | Should -HaveCount 0
    }

    It 'refuses artifact links at <Location> without following their targets' -ForEach @(
        @{ Location = 'root' }
        @{ Location = 'dangling root' }
        @{ Location = 'nested directory' }
        @{ Location = 'nested file' }
        @{ Location = 'intermediate rewind directory' }
    ) {
        $canary = Join-Path $testHome 'canary'
        New-Item -ItemType Directory -Path (Join-Path $canary 'backups') -Force -ErrorAction Stop | Out-Null
        $canaryFile = Join-Path $canary 'backups' 'untouched.txt'
        Set-Content -LiteralPath $canaryFile -Value 'Synthetic canary' -ErrorAction Stop
        $target = $canary
        $link = switch ($Location) {
            'root' { Join-Path $script:CollisionPaths[0] 'files' }
            'dangling root' {
                $target = Join-Path $testHome 'missing-target'
                Join-Path $script:CollisionPaths[0] 'files'
            }
            'nested directory' {
                $files = Join-Path $script:CollisionPaths[0] 'files'
                New-Item -ItemType Directory -Path $files -ErrorAction Stop | Out-Null
                Join-Path $files 'linked'
            }
            'nested file' {
                $files = Join-Path $script:CollisionPaths[0] 'files'
                New-Item -ItemType Directory -Path $files -ErrorAction Stop | Out-Null
                $target = $canaryFile
                Join-Path $files 'linked.txt'
            }
            'intermediate rewind directory' { Join-Path $script:CollisionPaths[0] 'rewind-snapshots' }
        }
        if ($Location -eq 'nested file') {
            [IO.File]::CreateSymbolicLink($link, $target) | Out-Null
        } else {
            [IO.Directory]::CreateSymbolicLink($link, $target) | Out-Null
        }
        $before = Get-AtomicMergeSourceSnapshot -Path $script:CollisionPaths

        { Merge-CopilotSession -Id $script:CollisionIds -RemoveSource -Confirm:$false -ErrorAction Continue } |
            Should -Throw '*artifact*reparse point*'

        Get-AtomicMergeSourceSnapshot -Path $script:CollisionPaths | Should -BeExactly $before
        Get-Content -LiteralPath $canaryFile | Should -Be 'Synthetic canary'
        (Get-Item -LiteralPath $link -Force -ErrorAction Stop).LinkTarget | Should -BeExactly $target
        @(Get-ChildItem -LiteralPath $script:CollisionRoot -Directory).Name | Sort-Object | Should -Be ($script:CollisionIds | Sort-Object)
    }
}

Describe 'Merge-CopilotSession checkpoint bodies' {
    BeforeAll {
        function Set-CheckpointBodyFixture {
            param([int]$Source, [string]$FileName, [string]$Content, [int]$Number = 9)
            $directory = Join-Path $script:CheckpointPaths[$Source] 'checkpoints'
            $body = Join-Path $directory $FileName
            New-Item -ItemType Directory -Path (Split-Path $body -Parent) -Force -ErrorAction Stop | Out-Null
            Set-Content -LiteralPath $body -Value $Content -NoNewline -ErrorAction Stop
            Set-Content -LiteralPath (Join-Path $directory 'index.md') -Value @(
                '# Checkpoint History'
                '| # | Title | File |'
                '|---|-------|------|'
                "| $Number | Checkpoint $Source | $FileName |"
            ) -ErrorAction Stop
        }
    }

    BeforeEach {
        $testHome = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $script:CheckpointRoot = Join-Path $testHome '.copilot' 'session-state'
        $workspace = Join-Path $testHome 'workspace'
        New-Item -ItemType Directory -Path $script:CheckpointRoot, $workspace -Force -ErrorAction Stop | Out-Null
        Mock -ModuleName Shmuelie.Copilot Get-CopilotHome {
            if (-not $testHome -or -not [IO.Directory]::Exists($testHome)) { throw 'Synthetic Copilot home is unavailable.' }
            $testHome
        }
        Mock -ModuleName Shmuelie.Copilot Get-Command { throw 'Unexpected native command discovery.' }
        $script:CheckpointIds = @('e1111111-1111-1111-1111-111111111111', 'f2222222-2222-2222-2222-222222222222')
        $script:CheckpointPaths = @(
            foreach ($i in 0, 1) {
                $start = ([datetimeoffset]'2026-08-20T20:00:00Z').AddMinutes($i)
                $path = New-CopilotSessionState -SessionRoot $script:CheckpointRoot -Id $script:CheckpointIds[$i] -Cwd $workspace -Summary "Checkpoint source $i" -UpdatedAt $start.ToString('o')
                Set-CopilotTestEvents -SessionPath $path -Lines (New-CopilotTestConversationEvents -Prefix "checkpoint-$i" -SessionId $script:CheckpointIds[$i] -Count 1 -Start $start)
                $path
            }
        )
        Set-CheckpointBodyFixture -Source 0 -FileName 'checkpoint-a.md' -Content 'First checkpoint payload' -Number 9
        Set-CheckpointBodyFixture -Source 1 -FileName 'checkpoint-b.json' -Content '{"checkpoint":"second"}' -Number 3
    }

    It 'copies bodies and preserves renumbered references with RemoveSource=<RemoveSources>' -ForEach @(
        @{ RemoveSources = $false }
        @{ RemoveSources = $true }
    ) {
        $before = Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths
        $expected = @(
            @{ Name = 'checkpoint-a.md'; Hash = (Get-FileHash -LiteralPath (Join-Path $script:CheckpointPaths[0] 'checkpoints' 'checkpoint-a.md')).Hash }
            @{ Name = 'checkpoint-b.json'; Hash = (Get-FileHash -LiteralPath (Join-Path $script:CheckpointPaths[1] 'checkpoints' 'checkpoint-b.json')).Hash }
        )

        $merged = Merge-CopilotSession -Id $script:CheckpointIds -RemoveSource:$RemoveSources -Confirm:$false -ErrorAction Continue

        $index = @(Get-Content -LiteralPath (Join-Path $merged.Path 'checkpoints' 'index.md'))
        $index | Should -Contain '| 1 | Checkpoint 0 | checkpoint-a.md |'
        $index | Should -Contain '| 2 | Checkpoint 1 | checkpoint-b.json |'
        foreach ($body in $expected) {
            (Get-FileHash -LiteralPath (Join-Path $merged.Path 'checkpoints' $body.Name)).Hash | Should -BeExactly $body.Hash
        }
        if ($RemoveSources) {
            foreach ($path in $script:CheckpointPaths) { Test-Path -LiteralPath $path | Should -BeFalse }
        } else {
            Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths | Should -BeExactly $before
        }
    }

    It 'preserves identical bodies without treating differing indexes as collisions' {
        foreach ($i in 0, 1) { Set-CheckpointBodyFixture -Source $i -FileName 'shared.md' -Content 'Identical payload' -Number (9 - $i) }

        $merged = Merge-CopilotSession -Id $script:CheckpointIds -RemoveSource -Confirm:$false

        Get-Content -LiteralPath (Join-Path $merged.Path 'checkpoints' 'shared.md') -Raw | Should -BeExactly 'Identical payload'
        $index = @(Get-Content -LiteralPath (Join-Path $merged.Path 'checkpoints' 'index.md'))
        $index | Should -Contain '| 1 | Checkpoint 0 | shared.md |'
        $index | Should -Contain '| 2 | Checkpoint 1 | shared.md |'
        Test-Path -LiteralPath (Join-Path $merged.Path 'checkpoints' 'checkpoint-a.md') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $merged.Path 'checkpoints' 'checkpoint-b.json') | Should -BeTrue
    }

    It 'rejects checkpoint <Kind> conflicts with sources intact' -ForEach @(
        @{ Kind = 'different body contents' }
        @{ Kind = 'file then directory' }
        @{ Kind = 'directory then file' }
        @{ Kind = 'nested index body contents' }
    ) {
        $name = if ($Kind -eq 'nested index body contents') { Join-Path 'nested' 'index.md' } else { 'shared.md' }
        foreach ($i in 0, 1) { Set-CheckpointBodyFixture -Source $i -FileName $name -Content "Source $i" }
        if ($Kind -in 'file then directory', 'directory then file') {
            $directorySource = if ($Kind -eq 'file then directory') { 1 } else { 0 }
            $path = Join-Path $script:CheckpointPaths[$directorySource] 'checkpoints' $name
            Remove-Item -LiteralPath $path -ErrorAction Stop
            New-Item -ItemType Directory -Path $path -ErrorAction Stop | Out-Null
            Set-Content -LiteralPath (Join-Path $path 'child.txt') -Value 'Directory payload' -ErrorAction Stop
        }
        $before = Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths

        { Merge-CopilotSession -Id $script:CheckpointIds -RemoveSource -Confirm:$false -ErrorAction Continue } |
            Should -Throw '*artifact path conflict*'

        Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths | Should -BeExactly $before
        @(Get-ChildItem -LiteralPath $script:CheckpointRoot -Directory).Name | Sort-Object | Should -Be ($script:CheckpointIds | Sort-Object)
    }

    It 'preserves literal nested file references without rewriting them' {
        Set-CheckpointBodyFixture -Source 0 -FileName 'nested/checkpoint[1].md' -Content 'Literal nested payload'

        $merged = Merge-CopilotSession -Id $script:CheckpointIds -RemoveSource -Confirm:$false

        @(Get-Content -LiteralPath (Join-Path $merged.Path 'checkpoints' 'index.md')) |
            Should -Contain '| 1 | Checkpoint 0 | nested/checkpoint[1].md |'
        Get-Content -LiteralPath (Join-Path $merged.Path 'checkpoints' 'nested' 'checkpoint[1].md') -Raw |
            Should -BeExactly 'Literal nested payload'
    }

    It 'rejects a missing indexed body and removes only the partial destination' {
        Remove-Item -LiteralPath (Join-Path $script:CheckpointPaths[1] 'checkpoints' 'checkpoint-b.json') -ErrorAction Stop
        $before = Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths

        { Merge-CopilotSession -Id $script:CheckpointIds -RemoveSource -Confirm:$false -ErrorAction Continue } |
            Should -Throw '*Checkpoint body*not found*'

        Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths | Should -BeExactly $before
        @(Get-ChildItem -LiteralPath $script:CheckpointRoot -Directory).Name | Sort-Object | Should -Be ($script:CheckpointIds | Sort-Object)
    }

    It 'rejects unsupported reference <Reference> without reading outside the fixture' -ForEach @(
        @{ Reference = '../escape.md' }
        @{ Reference = '..\escape.md' }
        @{ Reference = '.. \escape.md' }
        @{ Reference = 'nested.\body.md' }
        @{ Reference = '/outside.md' }
        @{ Reference = 'C:\outside.md' }
        @{ Reference = 'body.md:stream' }
        @{ Reference = 'index.md' }
        @{ Reference = '[body](body.md)' }
    ) {
        Set-Content -LiteralPath (Join-Path $script:CheckpointPaths[0] 'checkpoints' 'index.md') -Value "| 1 | Unsupported | $Reference |" -ErrorAction Stop
        $before = Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths

        { Merge-CopilotSession -Id $script:CheckpointIds -RemoveSource -Confirm:$false -ErrorAction Continue } |
            Should -Throw '*Unsupported checkpoint body reference*'

        Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths | Should -BeExactly $before
        @(Get-ChildItem -LiteralPath $script:CheckpointRoot -Directory).Name | Sort-Object | Should -Be ($script:CheckpointIds | Sort-Object)
    }

    It 'rejects unsupported index format <Content>' -ForEach @(
        @{ Content = '| 1 | Missing file column |' }
        @{ Content = '| 1 | Empty file column |   |' }
        @{ Content = '| # | Title | Different format |' }
        @{ Content = '{"checkpoints":[]}' }
    ) {
        Set-Content -LiteralPath (Join-Path $script:CheckpointPaths[0] 'checkpoints' 'index.md') -Value $Content -ErrorAction Stop
        $before = Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths

        { Merge-CopilotSession -Id $script:CheckpointIds -RemoveSource -Confirm:$false -ErrorAction Continue } |
            Should -Throw '*Unsupported checkpoint index*'

        Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths | Should -BeExactly $before
        @(Get-ChildItem -LiteralPath $script:CheckpointRoot -Directory).Name | Sort-Object | Should -Be ($script:CheckpointIds | Sort-Object)
    }

    It 'rejects a checkpoint <Entry> link, including the collision-excluded index' -ForEach @(
        @{ Entry = 'checkpoint-a.md' }
        @{ Entry = 'index.md' }
    ) {
        $canary = Join-Path $testHome 'canary.txt'
        Set-Content -LiteralPath $canary -Value 'Synthetic canary' -ErrorAction Stop
        $link = Join-Path $script:CheckpointPaths[0] 'checkpoints' $Entry
        Remove-Item -LiteralPath $link -ErrorAction Stop
        [IO.File]::CreateSymbolicLink($link, $canary) | Out-Null
        $before = Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths

        { Merge-CopilotSession -Id $script:CheckpointIds -RemoveSource -Confirm:$false -ErrorAction Continue } |
            Should -Throw '*reparse point*'

        Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths | Should -BeExactly $before
        Get-Content -LiteralPath $canary | Should -Be 'Synthetic canary'
    }

    It 'aborts a real checkpoint-body copy failure before any source removal' -Skip:(-not $IsWindows) {
        $before = Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths
        $locked = Join-Path $script:CheckpointPaths[0] 'checkpoints' 'checkpoint-a.md'
        $handle = [IO.File]::Open($locked, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        $failure = $null
        try {
            try { Merge-CopilotSession -Id $script:CheckpointIds -RemoveSource -Confirm:$false -ErrorAction Continue | Out-Null }
            catch { $failure = $_ }
        } finally { $handle.Dispose() }

        $failure.FullyQualifiedErrorId | Should -Match 'Copy'
        Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths | Should -BeExactly $before
        @(Get-ChildItem -LiteralPath $script:CheckpointRoot -Directory).Name | Sort-Object | Should -Be ($script:CheckpointIds | Sort-Object)
    }

    It 'rejects a successful-looking <CopyResult> checkpoint copy' -ForEach @(
        @{ CopyResult = 'missing'; Message = '*Checkpoint body*not found*' }
        @{ CopyResult = 'corrupt'; Message = '*artifact path conflict*' }
    ) {
        $before = Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths
        Mock -ModuleName Shmuelie.Copilot Copy-Item {
            if (-not $Destination.StartsWith($script:CheckpointRoot + [IO.Path]::DirectorySeparatorChar)) { throw 'Unexpected copy destination.' }
            if ($CopyResult -eq 'corrupt') {
                Microsoft.PowerShell.Management\Set-Content -LiteralPath (Join-Path $Destination 'checkpoint-a.md') -Value 'Corrupt body'
                Microsoft.PowerShell.Management\Set-Content -LiteralPath (Join-Path $Destination 'checkpoint-b.json') -Value 'Corrupt body'
            }
        } -ParameterFilter { [IO.Path]::GetFileName($Destination) -eq 'checkpoints' }

        { Merge-CopilotSession -Id $script:CheckpointIds -RemoveSource -Confirm:$false -ErrorAction Continue } | Should -Throw $Message

        Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths | Should -BeExactly $before
        @(Get-ChildItem -LiteralPath $script:CheckpointRoot -Directory).Name | Sort-Object | Should -Be ($script:CheckpointIds | Sort-Object)
    }

    It 'validates the generated index read-back before source deletion' {
        $before = Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths
        Mock -ModuleName Shmuelie.Copilot Set-Content {
            if (-not $LiteralPath.StartsWith($script:CheckpointRoot + [IO.Path]::DirectorySeparatorChar)) { throw 'Unexpected index destination.' }
            Microsoft.PowerShell.Management\Set-Content -LiteralPath $LiteralPath -Value '| 1 | Changed | absent.md |'
        } -ParameterFilter { [IO.Path]::GetFileName($LiteralPath) -eq 'index.md' }

        { Merge-CopilotSession -Id $script:CheckpointIds -RemoveSource -Confirm:$false -ErrorAction Continue } |
            Should -Throw '*checkpoint index*read-back validation*'

        Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths | Should -BeExactly $before
        @(Get-ChildItem -LiteralPath $script:CheckpointRoot -Directory).Name | Sort-Object | Should -Be ($script:CheckpointIds | Sort-Object)
    }

    It 'rejects an incomplete copy even when only an unindexed body is missing' {
        Set-Content -LiteralPath (Join-Path $script:CheckpointPaths[0] 'checkpoints' 'unindexed.md') -Value 'Unindexed payload' -ErrorAction Stop
        $before = Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths
        Mock -ModuleName Shmuelie.Copilot Copy-Item {
            if (-not $Destination.StartsWith($script:CheckpointRoot + [IO.Path]::DirectorySeparatorChar)) { throw 'Unexpected copy destination.' }
            Microsoft.PowerShell.Management\Copy-Item -LiteralPath (Join-Path $script:CheckpointPaths[0] 'checkpoints' 'checkpoint-a.md') -Destination $Destination -Force -ErrorAction Stop
            Microsoft.PowerShell.Management\Copy-Item -LiteralPath (Join-Path $script:CheckpointPaths[1] 'checkpoints' 'checkpoint-b.json') -Destination $Destination -Force -ErrorAction Stop
        } -ParameterFilter { [IO.Path]::GetFileName($Destination) -eq 'checkpoints' }

        { Merge-CopilotSession -Id $script:CheckpointIds -RemoveSource -Confirm:$false -ErrorAction Continue } |
            Should -Throw '*Merged artifact*unindexed.md*missing*'

        Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths | Should -BeExactly $before
        @(Get-ChildItem -LiteralPath $script:CheckpointRoot -Directory).Name | Sort-Object | Should -Be ($script:CheckpointIds | Sort-Object)
    }

    It 'does not copy or modify checkpoints during WhatIf' {
        $before = Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths
        Mock -ModuleName Shmuelie.Copilot Copy-Item { throw 'Unexpected checkpoint copy.' }

        $result = Merge-CopilotSession -Id $script:CheckpointIds -RemoveSource -WhatIf

        $result | Should -BeNullOrEmpty
        Should -Invoke -ModuleName Shmuelie.Copilot Copy-Item -Times 0 -Exactly
        Get-AtomicMergeSourceSnapshot -Path $script:CheckpointPaths | Should -BeExactly $before
        @(Get-ChildItem -LiteralPath $script:CheckpointRoot -Directory).Name | Sort-Object | Should -Be ($script:CheckpointIds | Sort-Object)
    }
}

Describe 'Compress-CopilotSession' {
    BeforeEach {
        $testHome = Join-Path $TestDrive 'home'
        $script:SessionRoot = Join-Path $testHome '.copilot' 'session-state'
        $script:Workspace = Join-Path $TestDrive 'workspace'
        New-Item -ItemType Directory -Path $script:SessionRoot, $script:Workspace -Force | Out-Null
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotHome -MockWith { $testHome }
    }

    It 'compacts to the requested recent conversations without requiring snapshot metadata' {
        $sessionId = '99999999-9999-9999-9999-999999999999'
        $sessionPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $sessionId -Cwd $script:Workspace -Summary 'Compact me'
        Set-CopilotTestEvents -SessionPath $sessionPath -Lines (New-CopilotTestConversationEvents -Prefix 'compact' -SessionId $sessionId -Count 4 -Start ([datetimeoffset]'2026-08-20T15:00:00Z'))

        Compress-CopilotSession -Id $sessionId -Keep 2 -NoBackup -Confirm:$false

        $events = @(Get-CopilotTestEventObjects -SessionPath $sessionPath)
        @($events | Where-Object type -EQ 'session.start') | Should -HaveCount 1
        @($events | Where-Object type -EQ 'user.message' | ForEach-Object { $_.data.content }) | Should -Be @('compact user 3', 'compact user 4')
        Test-Path (Join-Path $sessionPath 'events.jsonl.bak') | Should -BeFalse
    }

    It 'honors WhatIf without rewriting events, creating backups, or pruning empty snapshot indexes' {
        $sessionId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
        $sessionPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $sessionId -Cwd $script:Workspace -Summary 'WhatIf compact'
        Set-CopilotTestEvents -SessionPath $sessionPath -Lines (New-CopilotTestConversationEvents -Prefix 'whatif' -SessionId $sessionId -Count 3 -Start ([datetimeoffset]'2026-08-20T16:00:00Z'))
        Set-CopilotTestSnapshotIndex -SessionPath $sessionPath -Snapshots @()
        $eventsFile = Join-Path $sessionPath 'events.jsonl'
        $snapshotFile = Join-Path $sessionPath 'rewind-snapshots' 'index.json'
        $beforeEvents = Get-Content $eventsFile -Raw
        $beforeSnapshots = Get-Content $snapshotFile -Raw

        Compress-CopilotSession -Id $sessionId -Keep 1 -WhatIf

        Get-Content $eventsFile -Raw | Should -Be $beforeEvents
        Get-Content $snapshotFile -Raw | Should -Be $beforeSnapshots
        Test-Path (Join-Path $sessionPath 'events.jsonl.bak') | Should -BeFalse
    }
}

Describe 'Repair-CopilotSessionEvents' {
    BeforeEach {
        $testHome = Join-Path $TestDrive 'home'
        $script:SessionRoot = Join-Path $testHome '.copilot' 'session-state'
        $script:Workspace = Join-Path $TestDrive 'workspace'
        New-Item -ItemType Directory -Path $script:SessionRoot, $script:Workspace -Force | Out-Null
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotHome -MockWith { $testHome }
    }

    It 'relocates out-of-order tool events, removes warnings, and synthesizes missing completions' {
        $lines = @(
            (New-CopilotTestEventLine -Type 'session.start' -Id 'repair-start' -Timestamp '2026-08-20T17:00:00Z' -Data @{ sessionId = 'repair-session' })
            (New-CopilotTestEventLine -Type 'tool.execution_complete' -Id 'complete-before-request' -Timestamp '2026-08-20T17:00:01Z' -Data @{ toolCallId = 'tool-1'; model = 'test-model'; interactionId = 'repair-1'; success = $true; result = @{ content = 'done' } })
            (New-CopilotTestEventLine -Type 'session.warning' -Id 'warning' -Timestamp '2026-08-20T17:00:02Z' -Data @{ message = 'remove me' })
            (New-CopilotTestEventLine -Type 'assistant.message' -Id 'assistant-tool-1' -Timestamp '2026-08-20T17:00:03Z' -Data @{ interactionId = 'repair-1'; model = 'test-model'; toolRequests = @(@{ toolCallId = 'tool-1' }) })
            (New-CopilotTestEventLine -Type 'assistant.message' -Id 'assistant-tool-2' -Timestamp '2026-08-20T17:00:04Z' -Data @{ interactionId = 'repair-2'; model = 'test-model'; toolRequests = @(@{ toolCallId = 'tool-2' }) })
            (New-CopilotTestEventLine -Type 'assistant.turn_end' -Id 'turn-end' -Timestamp '2026-08-20T17:00:05Z' -Data @{})
        )

        $repaired = @(Repair-CopilotSessionEvents -EventLines $lines)
        $events = @($repaired | ForEach-Object { $_ | ConvertFrom-Json })

        $events.type | Should -Not -Contain 'session.warning'
        [array]::IndexOf($events.id, 'assistant-tool-1') | Should -BeLessThan ([array]::IndexOf($events.id, 'complete-before-request'))
        @($events | Where-Object { $_.type -eq 'tool.execution_complete' -and $_.data.toolCallId -eq 'tool-2' }) | Should -HaveCount 1
    }

    It 'honors WhatIf without rewriting or backing up file-backed repairs' {
        $sessionId = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
        $sessionPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $sessionId -Cwd $script:Workspace -Summary 'Repair WhatIf'
        Set-CopilotTestEvents -SessionPath $sessionPath -Lines @(
            (New-CopilotTestEventLine -Type 'session.start' -Id 'whatif-repair-start' -Timestamp '2026-08-20T18:00:00Z' -Data @{ sessionId = $sessionId })
            (New-CopilotTestEventLine -Type 'session.warning' -Id 'whatif-warning' -Timestamp '2026-08-20T18:00:01Z' -Data @{ message = 'would be removed' })
        )
        $eventsFile = Join-Path $sessionPath 'events.jsonl'
        $before = Get-Content $eventsFile -Raw

        Repair-CopilotSessionEvents -Path $sessionPath -WhatIf

        Get-Content $eventsFile -Raw | Should -Be $before
        Test-Path (Join-Path $sessionPath 'events.jsonl.bak') | Should -BeFalse
    }
}

Describe 'Repair-CopilotSessionEvents event validity' {
    BeforeAll {
        $script:MalformedRepairFixture = @(
            '{"type":"session.start","id":"start","timestamp":"2026-09-01T12:00:00Z","data":{"sessionId":"synthetic"}}'
            '{"type":"tool.execution_complete","id":"","timestamp":"2026-09-01T12:00:00Z","data":{"toolCallId":"tool-1","model":"unknown"}}'
            '{"type":"assistant.message","id":"assistant-1","timestamp":"2026-09-01T12:00:01Z","data":{"toolRequests":[{"toolCallId":"tool-1"}],"model":"test-model"}}'
            '{"type":"assistant.turn_end","id":"end-1","timestamp":"2026-09-01T12:00:02Z","data":{}}'
        )
    }

    BeforeEach {
        Mock -ModuleName Shmuelie.Copilot Get-CopilotHome { throw 'Unexpected session discovery in isolated repair tests.' }
        Mock -ModuleName Shmuelie.Copilot Get-Command { throw 'Unexpected native command discovery.' }
    }

    It 'replaces the malformed relocated completion from the four-line regression fixture and is idempotent' {
        $records = @(Repair-CopilotSessionEvents -EventLines $script:MalformedRepairFixture -Verbose 4>&1)
        $fixed = @($records | Where-Object { $_ -is [string] })
        $events = @($fixed | ForEach-Object { $_ | ConvertFrom-Json })
        $completions = @($events | Where-Object type -EQ 'tool.execution_complete')

        $fixed | Should -HaveCount 4
        $fixed[0] | Should -BeExactly $script:MalformedRepairFixture[0]
        $fixed[1] | Should -BeExactly $script:MalformedRepairFixture[2]
        $fixed[3] | Should -BeExactly $script:MalformedRepairFixture[3]
        $completions | Should -HaveCount 1
        $completions[0].id | Should -Not -BeNullOrEmpty
        { [guid]::Parse($completions[0].id) } | Should -Not -Throw
        $completions[0].timestamp | Should -Be $events[-1].timestamp
        $completions[0].data.toolCallId | Should -Be 'tool-1'
        $completions[0].data.model | Should -Be 'test-model'
        $completions[0].data.success | Should -BeTrue
        $completions[0].data.result.content | Should -Be '[Session repair: tool execution data unavailable]'
        @($records | Where-Object { $_ -is [System.Management.Automation.VerboseRecord] }).Message |
            Should -Contain 'Repaired: relocated 0 orphaned tool events, removed 1 error/malformed events, synthesized 1 missing completions'
        $again = @(Repair-CopilotSessionEvents -EventLines $fixed)
        [string]::Join("`n", $again) | Should -BeExactly ([string]::Join("`n", $fixed))
    }

    It 'replaces a completion with <Defect> appearing <Position> its request' -ForEach @(
        foreach ($defect in 'empty ID', 'unknown model') {
            foreach ($position in 'before', 'after') {
                @{ Defect = $defect; Position = $position }
            }
        }
    ) {
        $completion = if ($Defect -eq 'empty ID') {
            $script:MalformedRepairFixture[1].Replace('"model":"unknown"', '"model":"test-model"')
        } else {
            $script:MalformedRepairFixture[1].Replace('"id":""', '"id":"malformed-completion"')
        }
        $request = $script:MalformedRepairFixture[2].Replace('"model":"test-model"', '"model":"test-model","interactionId":"interaction-1"')
        $lines = @(
            $script:MalformedRepairFixture[0]
            if ($Position -eq 'before') { $completion }
            $request
            if ($Position -eq 'after') { $completion }
            $script:MalformedRepairFixture[3]
        )

        $fixed = @(Repair-CopilotSessionEvents -EventLines $lines)
        $events = @($fixed | ForEach-Object { $_ | ConvertFrom-Json })
        $completions = @($events | Where-Object type -EQ 'tool.execution_complete')

        $completions | Should -HaveCount 1
        $completions[0].id | Should -Not -BeNullOrEmpty
        $completions[0].id | Should -Not -Be 'malformed-completion'
        $completions[0].data.model | Should -Be 'test-model'
        $completions[0].data.interactionId | Should -Be 'interaction-1'
        $events.type | Should -Be @('session.start', 'assistant.message', 'tool.execution_complete', 'assistant.turn_end')
        $fixed | Should -Not -Contain $completion
        $again = @(Repair-CopilotSessionEvents -EventLines $fixed)
        [string]::Join("`n", $again) | Should -BeExactly ([string]::Join("`n", $fixed))
    }

    It 'preserves valid raw tool pairs with events <Position> their request' -ForEach @(
        @{ Position = 'before' }
        @{ Position = 'after' }
    ) {
        $start = '{ "type": "tool.execution_start", "id": "tool-start", "timestamp": "2026-09-01T12:00:00Z", "data": { "toolCallId": "tool-1", "extra": "preserved" } }'
        $complete = '{ "type": "tool.execution_complete", "id": "tool-complete", "timestamp": "2026-09-01T12:00:00Z", "data": { "toolCallId": "tool-1", "model": "test-model", "success": false, "result": { "content": "original result" }, "extra": [1, 2] } }'
        $lines = @(
            $script:MalformedRepairFixture[0]
            if ($Position -eq 'before') { $start; $complete }
            $script:MalformedRepairFixture[2]
            if ($Position -eq 'after') { $start; $complete }
            $script:MalformedRepairFixture[3]
        )
        $expected = @($script:MalformedRepairFixture[0], $script:MalformedRepairFixture[2], $start, $complete, $script:MalformedRepairFixture[3])

        $fixed = @(Repair-CopilotSessionEvents -EventLines $lines)

        [string]::Join("`n", $fixed) | Should -BeExactly ([string]::Join("`n", $expected))
        $again = @(Repair-CopilotSessionEvents -EventLines $fixed)
        [string]::Join("`n", $again) | Should -BeExactly ([string]::Join("`n", $fixed))
    }

    It 'does not synthesize a duplicate when a valid completion is <Position> its request beside a malformed one' -ForEach @(
        @{ Position = 'before' }
        @{ Position = 'after' }
    ) {
        $valid = $script:MalformedRepairFixture[1].Replace('"id":""', '"id":"valid-completion"').Replace('"model":"unknown"', '"model":"test-model"')
        $lines = @(
            $script:MalformedRepairFixture[0]
            $script:MalformedRepairFixture[1]
            if ($Position -eq 'before') { $valid }
            $script:MalformedRepairFixture[2]
            if ($Position -eq 'after') { $valid }
            $script:MalformedRepairFixture[3]
        )

        $fixed = @(Repair-CopilotSessionEvents -EventLines $lines)
        $completions = @($fixed | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object type -EQ 'tool.execution_complete')

        $completions | Should -HaveCount 1
        $completions[0].id | Should -Be 'valid-completion'
        $fixed | Should -Contain $valid
        $fixed | Should -Not -Contain $script:MalformedRepairFixture[1]
    }

    It 'drops an empty-ID relocated start without discarding the valid completion' {
        $start = $script:MalformedRepairFixture[1].Replace('tool.execution_complete', 'tool.execution_start')
        $complete = $script:MalformedRepairFixture[1].Replace('"id":""', '"id":"valid-completion"').Replace('"model":"unknown"', '"model":"test-model"')
        $lines = @($script:MalformedRepairFixture[0], $start, $complete, $script:MalformedRepairFixture[2], $script:MalformedRepairFixture[3])

        $fixed = @(Repair-CopilotSessionEvents -EventLines $lines)

        $expected = @($script:MalformedRepairFixture[0], $script:MalformedRepairFixture[2], $complete, $script:MalformedRepairFixture[3])
        [string]::Join("`n", $fixed) | Should -BeExactly ([string]::Join("`n", $expected))
    }

    It 'handles filtering down to <Retained> retained events' -ForEach @(
        @{ Retained = 0 }
        @{ Retained = 1 }
    ) {
        $lines = @(
            $script:MalformedRepairFixture[1]
            '{"type":"session.warning","id":"warning","data":{"message":"synthetic"}}'
            '{"type":"session.error","id":"error","data":{"message":"synthetic"}}'
            if ($Retained -eq 1) { $script:MalformedRepairFixture[0] }
        )

        $fixed = @(Repair-CopilotSessionEvents -EventLines $lines)

        $fixed | Should -HaveCount $Retained
        if ($Retained -eq 1) { $fixed[0] | Should -BeExactly $script:MalformedRepairFixture[0] }
    }

    It 'retains the existing replacement model policy when the request model is <Model>' -ForEach @(
        @{ Model = 'unknown' }
        @{ Model = '' }
    ) {
        $lines = @($script:MalformedRepairFixture)
        $lines[2] = $lines[2].Replace('"model":"test-model"', "`"model`":`"$Model`"")

        $fixed = @(Repair-CopilotSessionEvents -EventLines $lines)
        $completions = @($fixed | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object type -EQ 'tool.execution_complete')

        $completions | Should -HaveCount 1
        $completions[0].data.model | Should -Be 'claude-sonnet-4'
        $completions[0].id | Should -Not -BeNullOrEmpty
    }

    It 'repairs synthetic pipeline sessions with NoBackup=<NoBackup> while preserving backup policy' -ForEach @(
        @{ NoBackup = $false }
        @{ NoBackup = $true }
    ) {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $sessions = @(
            foreach ($id in 'first', 'second') {
                $path = New-CopilotSessionState -SessionRoot $root -Id $id -Cwd $root -Summary 'Synthetic repair'
                Set-CopilotTestEvents -SessionPath $path -Lines $script:MalformedRepairFixture
                [pscustomobject]@{
                    Path = $path
                    OriginalHash = (Get-FileHash -LiteralPath (Join-Path $path 'events.jsonl')).Hash
                }
            }
        )

        $output = @($sessions | Repair-CopilotSessionEvents -NoBackup:$NoBackup -Confirm:$false)

        $output | Should -HaveCount 0
        foreach ($session in $sessions) {
            $eventsFile = Join-Path $session.Path 'events.jsonl'
            $events = @(Get-CopilotTestEventObjects -SessionPath $session.Path)
            $completions = @($events | Where-Object type -EQ 'tool.execution_complete')
            $completions | Should -HaveCount 1
            $completions[0].id | Should -Not -BeNullOrEmpty
            $completions[0].data.model | Should -Be 'test-model'
            if ($NoBackup) {
                Test-Path -LiteralPath "$eventsFile.bak" | Should -BeFalse
            } else {
                (Get-FileHash -LiteralPath "$eventsFile.bak").Hash | Should -BeExactly $session.OriginalHash
            }
        }
    }
}

Describe 'Copilot required backup safety' {
    Context '<Command>' -ForEach @(
        @{ Command = 'Compress-CopilotSession'; Options = @{ Keep = 1 } }
        @{ Command = 'Repair-CopilotSessionEvents'; Options = @{} }
    ) {
        BeforeEach {
            $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $id = [guid]::NewGuid().ToString()
            $sessionPath = New-CopilotSessionState -SessionRoot $root -Id $id -Cwd $root -Summary 'Backup fixture'
            $lines = @(New-CopilotTestConversationEvents -Prefix 'backup' -SessionId $id -Count 2 -Start ([datetimeoffset]'2026-09-01T12:00:00Z'))
            $lines += New-CopilotTestEventLine -Type 'session.warning' -Id 'remove-warning' -Timestamp '2026-09-01T12:03:00Z' -Data @{ message = 'Synthetic warning' }
            Set-CopilotTestEvents -SessionPath $sessionPath -Lines $lines
            Set-CopilotTestSnapshotIndex -SessionPath $sessionPath -Snapshots @(
                @{ eventId = 'backup-user-1'; backupPath = 'retained-fixture' }
            )
            $backupSession = [pscustomobject]@{ Id = $id; Path = $sessionPath; Summary = 'Backup fixture' }
            $eventsFile = Join-Path $sessionPath 'events.jsonl'
            $backupFile = "$eventsFile.bak"
            $snapshotFile = Join-Path $sessionPath 'rewind-snapshots' 'index.json'
            Set-Content -LiteralPath $backupFile -Value 'Previous backup, not the current event stream'
            $beforeEvents = (Get-FileHash -LiteralPath $eventsFile).Hash
            $beforeBackup = (Get-FileHash -LiteralPath $backupFile).Hash
            $beforeSnapshots = (Get-FileHash -LiteralPath $snapshotFile).Hash
        }

        It 'does not rewrite events or prune snapshots when a required backup fails under Continue' -Skip:(-not $IsWindows) {
            $handle = [IO.File]::Open($backupFile, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
            try {
                { & $Command -InputObject $backupSession @Options -Confirm:$false -ErrorAction Continue } |
                    Should -Throw
                (Get-FileHash -LiteralPath $eventsFile).Hash | Should -BeExactly $beforeEvents
                (Get-FileHash -LiteralPath $snapshotFile).Hash | Should -BeExactly $beforeSnapshots
            } finally {
                $handle.Dispose()
            }
            (Get-FileHash -LiteralPath $backupFile).Hash | Should -BeExactly $beforeBackup
        }

        It 'retains explicit NoBackup behavior even when an old backup is locked' -Skip:(-not $IsWindows) {
            $handle = [IO.File]::Open($backupFile, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
            try {
                & $Command -InputObject $backupSession @Options -NoBackup -Confirm:$false -ErrorAction Stop
                (Get-FileHash -LiteralPath $eventsFile).Hash | Should -Not -Be $beforeEvents
            } finally {
                $handle.Dispose()
            }
            (Get-FileHash -LiteralPath $backupFile).Hash | Should -BeExactly $beforeBackup
        }

        It 'preserves the exact original event bytes in a successful required backup' {
            & $Command -InputObject $backupSession @Options -Confirm:$false -ErrorAction Stop
            (Get-FileHash -LiteralPath $backupFile).Hash | Should -BeExactly $beforeEvents
            (Get-FileHash -LiteralPath $eventsFile).Hash | Should -Not -Be $beforeEvents
        }

        It 'preserves the previous backup and originals when staging a backup fails' {
            Mock -ModuleName Shmuelie.Copilot Copy-Item {
                param($Destination)
                Set-Content -LiteralPath $Destination -Value 'Synthetic partial backup'
                throw [IO.IOException]::new('Synthetic backup copy failure.')
            }
            { & $Command -InputObject $backupSession @Options -Confirm:$false -ErrorAction Continue } |
                Should -Throw '*Synthetic backup copy failure*'
            (Get-FileHash -LiteralPath $eventsFile).Hash | Should -BeExactly $beforeEvents
            (Get-FileHash -LiteralPath $backupFile).Hash | Should -BeExactly $beforeBackup
            (Get-FileHash -LiteralPath $snapshotFile).Hash | Should -BeExactly $beforeSnapshots
            @(Get-ChildItem -LiteralPath $sessionPath -Filter 'events.jsonl.bak.*.tmp') | Should -HaveCount 0
            Should -Invoke -ModuleName Shmuelie.Copilot Copy-Item -Times 1 -Exactly
        }
    }
}

Describe 'Copilot session maintenance round trip' {
    BeforeEach {
        $testHome = Join-Path $TestDrive 'home'
        $script:SessionRoot = Join-Path $testHome '.copilot' 'session-state'
        $script:Workspace = Join-Path $TestDrive 'workspace'
        New-Item -ItemType Directory -Path $script:SessionRoot, $script:Workspace -Force | Out-Null
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotHome -MockWith { $testHome }
    }

    It 'keeps events.jsonl as valid line-delimited JSON after merge, compact, and repair' {
        $first = 'cccccccc-cccc-cccc-cccc-cccccccccccc'
        $second = 'dddddddd-dddd-dddd-dddd-dddddddddddd'
        $firstPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $first -Cwd $script:Workspace -Summary 'Round trip first'
        $secondPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $second -Cwd $script:Workspace -Summary 'Round trip second'
        Set-CopilotTestEvents -SessionPath $firstPath -Lines (New-CopilotTestConversationEvents -Prefix 'round-first' -SessionId $first -Count 2 -Start ([datetimeoffset]'2026-08-20T19:00:00Z'))
        Set-CopilotTestEvents -SessionPath $secondPath -Lines (New-CopilotTestConversationEvents -Prefix 'round-second' -SessionId $second -Count 2 -Start ([datetimeoffset]'2026-08-20T19:10:00Z'))

        $merged = Merge-CopilotSession -Id $first, $second -Confirm:$false
        Compress-CopilotSession -InputObject $merged -Keep 2 -NoBackup -Confirm:$false
        Repair-CopilotSessionEvents -InputObject $merged -NoBackup -Confirm:$false

        $lines = @(Get-Content (Join-Path $merged.Path 'events.jsonl') | Where-Object { $_.Trim() })
        $lines | Should -Not -BeNullOrEmpty
        foreach ($line in $lines) {
            { $line | ConvertFrom-Json } | Should -Not -Throw
        }
    }
}

AfterAll {
    $env:USERPROFILE = $script:OriginalUserProfile
    $env:PATH = $script:OriginalPath
    Remove-Module Shmuelie.Copilot -Force -ErrorAction SilentlyContinue
}

Describe 'Get-CopilotHome' {
    It 'returns the current home directory' {
        $result = InModuleScope Shmuelie.Copilot { Get-CopilotHome }

        $result | Should -Be $HOME
        $result | Should -Not -BeNullOrEmpty
        Test-Path $result | Should -BeTrue
    }
}

Describe 'Shmuelie.Copilot source' {
    It 'does not reference the Windows-only USERPROFILE environment variable' {
        $moduleRoot = Join-Path $repoRoot 'modules' 'Shmuelie.Copilot'
        $matches = @(Get-ChildItem -Path $moduleRoot -Recurse -Include *.ps1, *.psm1 | Select-String -Pattern '\$env:USERPROFILE')

        $matches.Count | Should -Be 0
    }
}

Describe 'Invoke-WithUtf8Console' {
    It 'sets UTF-8 while running the script block and restores the previous encoding' {
        $originalEncoding = [Console]::OutputEncoding
        $legacyEncoding = [System.Text.Encoding]::GetEncoding(28591)

        try {
            [Console]::OutputEncoding = $legacyEncoding

            $insideCodePage = InModuleScope Shmuelie.Copilot {
                Invoke-WithUtf8Console { [Console]::OutputEncoding.CodePage }
            }

            $insideCodePage | Should -Be 65001
            [Console]::OutputEncoding.CodePage | Should -Be $legacyEncoding.CodePage
        } finally {
            [Console]::OutputEncoding = $originalEncoding
        }
    }

    It 'restores the previous encoding when the script block throws' {
        $originalEncoding = [Console]::OutputEncoding
        $legacyEncoding = [System.Text.Encoding]::GetEncoding(28591)

        try {
            [Console]::OutputEncoding = $legacyEncoding

            {
                InModuleScope Shmuelie.Copilot {
                    Invoke-WithUtf8Console { throw 'intentional failure' }
                }
            } | Should -Throw '*intentional failure*'

            [Console]::OutputEncoding.CodePage | Should -Be $legacyEncoding.CodePage
        } finally {
            [Console]::OutputEncoding = $originalEncoding
        }
    }
}

Describe 'Copilot CLI UTF-8 output parsing' {
    BeforeEach {
        $script:OriginalOutputEncoding = [Console]::OutputEncoding
        [Console]::OutputEncoding = [System.Text.Encoding]::GetEncoding(28591)
        $env:USERPROFILE = Join-Path $TestDrive 'home'
        New-Item -ItemType Directory -Path $env:USERPROFILE -Force | Out-Null
        $script:CopilotTestLog = Join-Path $TestDrive 'copilot.log'
        Remove-Item $script:CopilotTestLog -Force -ErrorAction SilentlyContinue
        $env:COPILOT_TEST_LOG = $script:CopilotTestLog
        Add-FakeCopilot -Path (Join-Path $TestDrive 'bin')
    }

    AfterEach {
        [Console]::OutputEncoding = $script:OriginalOutputEncoding
        Remove-Item Env:\COPILOT_TEST_LOG -ErrorAction SilentlyContinue
        Remove-Item Env:\COPILOT_TEST_STDOUT -ErrorAction SilentlyContinue
    }

    It 'parses plugin list output emitted as UTF-8 while the console starts non-UTF-8' {
        $env:COPILOT_TEST_STDOUT = Get-CopilotFixtureText -Name 'CopilotPluginList.Mixed.json'
        $expected = Get-ExpectedCopilotPluginsFromJson -Json $env:COPILOT_TEST_STDOUT

        $plugins = @(Get-CopilotPlugin)
        $actual = @($plugins | Select-Object Name, FullName, Marketplace, Version, Enabled, Source, InstalledFrom, Managed)

        $plugins | Should -HaveCount 4
        (ConvertTo-Json -InputObject $actual -Depth 4 -Compress) |
            Should -Be (ConvertTo-Json -InputObject $expected -Depth 4 -Compress)
    }

    It 'parses marketplace list output emitted as UTF-8 while the console starts non-UTF-8' {
        $env:COPILOT_TEST_STDOUT = '[{"name":"curated","source":"GitHub: github/copilot","isDefault":true},{"name":"local","source":"URL: https://example.test/marketplace.json","isDefault":false}]'

        $marketplaces = @(Get-CopilotMarketplace)

        $marketplaces | Should -HaveCount 2
        $marketplaces[0].Name | Should -Be 'curated'
        $marketplaces[0].Repository | Should -Be 'github/copilot'
        $marketplaces[0].IsDefault | Should -BeTrue
        $marketplaces[1].Name | Should -Be 'local'
        $marketplaces[1].Repository | Should -Be 'https://example.test/marketplace.json'
        $marketplaces[1].IsDefault | Should -BeFalse
    }

    It 'parses marketplace plugin output emitted as UTF-8 while the console starts non-UTF-8' {
        $env:COPILOT_TEST_STDOUT = '[{"name":"dotnet-test","description":"Generate deterministic .NET tests — UTF-8","marketplace":"curated"}]'

        $entries = @(Get-CopilotMarketplacePlugin -Name 'curated')

        $entries | Should -HaveCount 1
        $entries[0].Name | Should -Be 'dotnet-test'
        $entries[0].Description | Should -Be 'Generate deterministic .NET tests — UTF-8'
        $entries[0].Marketplace | Should -Be 'curated'
    }
}

Describe 'Copilot discovery native status' -Tag 'CopilotDiscovery' {
    BeforeAll {
        $script:DiscoveryRoot = Join-Path $TestDrive 'discovery-native'
        New-Item -ItemType Directory -Path $script:DiscoveryRoot -Force | Out-Null
        $script:DiscoveryControl = Join-Path $script:DiscoveryRoot 'responses.json'
        $script:DiscoveryLog = Join-Path $script:DiscoveryRoot 'calls.log'
        $handler = Join-Path $script:DiscoveryRoot 'discovery.ps1'
        Set-Content -LiteralPath $handler -Value @'
$ErrorActionPreference = 'Stop'
$command = $args -join ' '
[IO.File]::AppendAllText((Join-Path $PSScriptRoot 'calls.log'), $command + [Environment]::NewLine)
$responses = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'responses.json') -Raw | ConvertFrom-Json -AsHashtable
if (-not $responses.ContainsKey($command)) {
    [Console]::Error.WriteLine("Unexpected native invocation: $command")
    exit 97
}
$response = $responses[$command]
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
[Console]::Out.Write([string]$response.Output)
[Console]::Error.Write([string]$response.Diagnostics)
exit $response.ExitCode
'@
        $pwsh = (Get-Process -Id $PID).Path
        if ($IsWindows) {
            $script:DiscoveryExe = Join-Path $script:DiscoveryRoot 'copilot.cmd'
            Set-Content -LiteralPath $script:DiscoveryExe -Value @(
                '@echo off'
                "`"$($pwsh -replace '"', '""')`" -NoLogo -NoProfile -NonInteractive -File `"$($handler -replace '"', '""')`" %*"
                'exit /b %ERRORLEVEL%'
            )
        } else {
            $script:DiscoveryExe = Join-Path $script:DiscoveryRoot 'copilot'
            Set-Content -LiteralPath $script:DiscoveryExe -Value @(
                '#!/usr/bin/env sh'
                "exec '$($pwsh -replace '''', '''\''''')' -NoLogo -NoProfile -NonInteractive -File '$($handler -replace '''', '''\''''')' `"`$@`""
            )
            & chmod +x $script:DiscoveryExe
            if ($LASTEXITCODE -ne 0) { throw 'Unable to make the isolated native stub executable.' }
        }

        function Set-DiscoveryResponses {
            param([hashtable]$Responses)
            $Responses | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $script:DiscoveryControl
        }
    }

    BeforeEach {
        $script:DiscoveryPreviousExit = Get-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore
        $script:DiscoveryPreviousExitValue = if ($script:DiscoveryPreviousExit) { $script:DiscoveryPreviousExit.Value }
        $script:DiscoveryPreviousNativePreference = $global:PSNativeCommandUseErrorActionPreference
        $script:DiscoveryPreviousEncoding = [Console]::OutputEncoding
        $global:LASTEXITCODE = 123
        $global:PSNativeCommandUseErrorActionPreference = $false
        [Console]::OutputEncoding = [Text.Encoding]::GetEncoding(28591)
        Remove-Item -LiteralPath $script:DiscoveryLog -Force -ErrorAction SilentlyContinue
        Set-DiscoveryResponses @{}
        Mock -ModuleName Shmuelie.Copilot Resolve-CliExe { $script:DiscoveryExe } -ParameterFilter { $Name -eq 'copilot' }
        Mock -ModuleName Shmuelie.Copilot Get-CopilotHome { throw 'Discovery must not inspect user configuration.' }
    }

    AfterEach {
        [Console]::OutputEncoding = $script:DiscoveryPreviousEncoding
        $global:PSNativeCommandUseErrorActionPreference = $script:DiscoveryPreviousNativePreference
        if ($script:DiscoveryPreviousExit) {
            $global:LASTEXITCODE = $script:DiscoveryPreviousExitValue
        } else {
            Remove-Variable LASTEXITCODE -Scope Global -WhatIf:$false -Confirm:$false -ErrorAction SilentlyContinue
        }
    }

    Context '<Reader>' -ForEach @(
        @{
            Reader = 'Get-CopilotPlugin'; ReaderParameters = @{}; NativeArguments = 'plugin list --json'
            Fixture = 'CopilotPluginList.SingleMarketed.json'; ResultType = 'CopilotPlugin'
        }
        @{
            Reader = 'Get-CopilotMarketplace'; ReaderParameters = @{}; NativeArguments = 'plugin marketplace list --json'
            Listing = '[{"name":"synthetic","source":"GitHub: example/marketplace","isDefault":false}]'; ResultType = 'CopilotMarketplace'
        }
        @{
            Reader = 'Get-CopilotMarketplacePlugin'; ReaderParameters = @{ Name = 'curated' }; NativeArguments = 'plugin marketplace browse curated --json'
            Listing = '[{"name":"synthetic","description":"Synthetic description","marketplace":"curated"}]'; ResultType = 'CopilotMarketplaceEntry'
        }
    ) {
        It 'reports failure before parsing with native error preference <NativePreference>' -ForEach @(
            @{ NativePreference = $false }
            @{ NativePreference = $true }
        ) {
            $global:PSNativeCommandUseErrorActionPreference = $NativePreference
            $listingText = if ($Fixture) { Get-CopilotFixtureText -Name $Fixture } else { $Listing }
            Set-DiscoveryResponses @{ $NativeArguments = @{
                ExitCode = 17; Output = $listingText + "synthetic stdout diagnostic`n"; Diagnostics = "synthetic stderr diagnostic`n"
            } }
            $discoveryErrors = @()

            $results = @(& $Reader @ReaderParameters -ErrorAction Continue -ErrorVariable discoveryErrors 2>$null)

            $results | Should -HaveCount 0
            $discoveryErrors | Should -HaveCount 1
            $discoveryErrors[0].FullyQualifiedErrorId | Should -BeLike 'CopilotDiscoveryFailed,*'
            $discoveryErrors[0].Exception.Message | Should -Match ([regex]::Escape("copilot $NativeArguments failed with exit code 17"))
            $discoveryErrors[0].Exception.Message | Should -Match 'synthetic stdout diagnostic'
            $discoveryErrors[0].Exception.Message | Should -Match 'synthetic stderr diagnostic'
            $discoveryErrors[0].TargetObject.ExitCode | Should -Be 17
            $global:LASTEXITCODE | Should -Be 123
            $global:PSNativeCommandUseErrorActionPreference | Should -Be $NativePreference
            [Console]::OutputEncoding.CodePage | Should -Be 28591
            @(Get-Content -LiteralPath $script:DiscoveryLog) | Should -Be @($NativeArguments)
        }

        It 'honors ErrorAction Stop with native error preference <NativePreference>' -ForEach @(
            @{ NativePreference = $false }
            @{ NativePreference = $true }
        ) {
            $global:PSNativeCommandUseErrorActionPreference = $NativePreference
            $listingText = if ($Fixture) { Get-CopilotFixtureText -Name $Fixture } else { $Listing }
            Set-DiscoveryResponses @{ $NativeArguments = @{ ExitCode = 17; Output = $listingText; Diagnostics = 'synthetic failure' } }

            { & $Reader @ReaderParameters -ErrorAction Stop } | Should -Throw '*exit code 17*synthetic failure*'

            $global:LASTEXITCODE | Should -Be 123
            $global:PSNativeCommandUseErrorActionPreference | Should -Be $NativePreference
            [Console]::OutputEncoding.CodePage | Should -Be 28591
            @(Get-Content -LiteralPath $script:DiscoveryLog) | Should -Be @($NativeArguments)
        }

        It 'keeps successful empty output error-free: <OutputKind>' -ForEach @(
            @{ OutputKind = 'no output'; EmptyOutput = '' }
            @{ OutputKind = 'empty-list message'; EmptyOutput = '[]' }
        ) {
            Set-DiscoveryResponses @{ $NativeArguments = @{ ExitCode = 0; Output = $EmptyOutput } }
            $discoveryErrors = @()

            $results = @(& $Reader @ReaderParameters -ErrorAction Stop -ErrorVariable discoveryErrors)

            $results | Should -HaveCount 0
            $discoveryErrors | Should -HaveCount 0
            $global:LASTEXITCODE | Should -Be 123
            [Console]::OutputEncoding.CodePage | Should -Be 28591
            @(Get-Content -LiteralPath $script:DiscoveryLog) | Should -Be @($NativeArguments)
        }

        It 'preserves successful typed UTF-8 parsing and the caller exit code' {
            $listingText = if ($Fixture) { Get-CopilotFixtureText -Name $Fixture } else { $Listing }
            Set-DiscoveryResponses @{ $NativeArguments = @{ ExitCode = 0; Output = $listingText } }

            $results = @(& $Reader @ReaderParameters -ErrorAction Stop)

            $results | Should -HaveCount 1
            $results[0].PSTypeNames | Should -Contain $ResultType
            $results[0].Name | Should -Be 'synthetic'
            switch ($Reader) {
                'Get-CopilotPlugin' {
                    $results[0].FullName | Should -Be 'synthetic@curated'
                    $results[0].Marketplace | Should -Be 'curated'
                    $results[0].Version | Should -Be '1.2.3'
                    $results[0].Enabled | Should -BeTrue
                    $results[0].Source | Should -Be 'marketplace'
                    $results[0].InstalledFrom | Should -Be 'synthetic@curated'
                    $results[0].Managed | Should -BeTrue
                }
                'Get-CopilotMarketplace' { $results[0].Repository | Should -Be 'example/marketplace' }
                'Get-CopilotMarketplacePlugin' {
                    $results[0].Description | Should -Be 'Synthetic description'
                    $results[0].Marketplace | Should -Be 'curated'
                }
            }
            $global:LASTEXITCODE | Should -Be 123
            [Console]::OutputEncoding.CodePage | Should -Be 28591
        }

        It 'restores an absent global exit code under inherited WhatIf after exit <ExitCode> with <Action>' -ForEach @(
            @{ ExitCode = 0; Action = 'Continue' }
            @{ ExitCode = 17; Action = 'Continue' }
            @{ ExitCode = 0; Action = 'Stop' }
            @{ ExitCode = 17; Action = 'Stop' }
        ) {
            $response = if ($ExitCode -eq 0) {
                @{ ExitCode = 0; Output = '[]' }
            } else {
                @{ ExitCode = $ExitCode; Diagnostics = 'synthetic diagnostic' }
            }
            Set-DiscoveryResponses @{ $NativeArguments = $response }
            Remove-Variable LASTEXITCODE -Scope Global -WhatIf:$false -Confirm:$false

            $invoke = {
                $WhatIfPreference = $true
                $discoveryErrors = @()
                & $Reader @ReaderParameters -ErrorAction $Action -ErrorVariable discoveryErrors 2>$null
                $discoveryErrors | Should -HaveCount $(if ($ExitCode -eq 0) { 0 } else { 1 })
            }
            if ($ExitCode -ne 0 -and $Action -eq 'Stop') {
                $invoke | Should -Throw '*exit code 17*synthetic diagnostic*'
            } else {
                & $invoke
            }

            Get-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore | Should -BeNullOrEmpty
            [Console]::OutputEncoding.CodePage | Should -Be 28591
            @(Get-Content -LiteralPath $script:DiscoveryLog) | Should -Be @($NativeArguments)
        }

        It 'reports failures without diagnostics using the exit code' {
            Set-DiscoveryResponses @{ $NativeArguments = @{ ExitCode = 17 } }

            { & $Reader @ReaderParameters -ErrorAction Stop } | Should -Throw '*failed with exit code 17.*'

            $global:LASTEXITCODE | Should -Be 123
        }

        It 'rejects <StatusKind> completion evidence before parsing' -ForEach @(
            @{ StatusKind = 'missing'; NativeStatus = $null }
            @{ StatusKind = 'string zero'; NativeStatus = '0' }
            @{ StatusKind = 'Boolean false'; NativeStatus = $false }
        ) {
            $listingText = if ($Fixture) { Get-CopilotFixtureText -Name $Fixture } else { $Listing }
            Mock -ModuleName Shmuelie.Copilot Invoke-WithUtf8Console {
                [pscustomobject]@{ ExitCode = $NativeStatus; Output = @($listingText, 'synthetic completion diagnostic') }
            }
            $discoveryErrors = @()

            @(& $Reader @ReaderParameters -ErrorAction Continue -ErrorVariable discoveryErrors 2>$null) |
                Should -HaveCount 0
            $discoveryErrors | Should -HaveCount 1
            $discoveryErrors[0].FullyQualifiedErrorId | Should -BeLike 'CopilotDiscoveryFailed,*'
            $discoveryErrors[0].Exception.Message | Should -Match 'unknown native exit status.*'
            { & $Reader @ReaderParameters -ErrorAction Stop } |
                Should -Throw '*unknown native exit status*synthetic completion diagnostic*'

            $global:LASTEXITCODE | Should -Be 123
            Test-Path -LiteralPath $script:DiscoveryLog | Should -BeFalse
        }

        It 'fails closed and restores state when the resolved executable is missing' {
            Mock -ModuleName Shmuelie.Copilot Resolve-CliExe {
                Join-Path $script:DiscoveryRoot 'missing-copilot.exe'
            } -ParameterFilter { $Name -eq 'copilot' }

            { & $Reader @ReaderParameters -ErrorAction Continue } | Should -Throw '*missing-copilot.exe*'

            $global:LASTEXITCODE | Should -Be 123
            [Console]::OutputEncoding.CodePage | Should -Be 28591
            Test-Path -LiteralPath $script:DiscoveryLog | Should -BeFalse
        }

        It 'restores a present null global exit code without removing the variable' {
            Set-DiscoveryResponses @{ $NativeArguments = @{ ExitCode = 0 } }
            $global:LASTEXITCODE = $null

            & $Reader @ReaderParameters -ErrorAction Stop

            $variable = Get-Variable LASTEXITCODE -Scope Global -ErrorAction Stop
            $variable.Value | Should -BeNullOrEmpty
        }

        It 'does not confuse a caller-local success status with the native global failure' {
            Set-DiscoveryResponses @{ $NativeArguments = @{ ExitCode = 17; Diagnostics = 'synthetic failure' } }

            {
                InModuleScope Shmuelie.Copilot -Parameters @{ Reader = $Reader; ReaderParameters = $ReaderParameters } {
                    $LASTEXITCODE = 0
                    & $Reader @ReaderParameters -ErrorAction Stop
                }
            } | Should -Throw '*exit code 17*synthetic failure*'

            $global:LASTEXITCODE | Should -Be 123
        }
    }

    It 'resets a stale global exit code before invoking the discovery boundary' {
        Mock -ModuleName Shmuelie.Copilot Invoke-WithUtf8Console {
            if ($null -ne $global:LASTEXITCODE) { throw 'Discovery did not clear the stale exit code.' }
            [pscustomobject]@{ ExitCode = 0; Output = @() }
        }

        @(Get-CopilotPlugin -ErrorAction Stop) | Should -HaveCount 0

        $global:LASTEXITCODE | Should -Be 123
        Test-Path -LiteralPath $script:DiscoveryLog | Should -BeFalse
        Should -Invoke -ModuleName Shmuelie.Copilot Invoke-WithUtf8Console -Times 1 -Exactly
    }

    It 'restores an absent exit code on invocation exceptions under inherited WhatIf' {
        Mock -ModuleName Shmuelie.Copilot Resolve-CliExe {
            Join-Path $script:DiscoveryRoot 'missing-copilot.exe'
        } -ParameterFilter { $Name -eq 'copilot' }
        Remove-Variable LASTEXITCODE -Scope Global -WhatIf:$false -Confirm:$false

        {
            $WhatIfPreference = $true
            Get-CopilotPlugin -ErrorAction Continue
        } | Should -Throw '*missing-copilot.exe*'

        Get-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore | Should -BeNullOrEmpty
        [Console]::OutputEncoding.CodePage | Should -Be 28591
        Test-Path -LiteralPath $script:DiscoveryLog | Should -BeFalse
    }

    It 'keeps successful discovery-to-update pipelines working' {
        Set-DiscoveryResponses @{
            'plugin list --json' = @{ ExitCode = 0; Output = (Get-CopilotFixtureText -Name 'CopilotPluginList.SingleMarketed.json') }
            'plugin update synthetic@curated' = @{ ExitCode = 0 }
        }

        $results = @(Get-CopilotPlugin -ErrorAction Stop | Update-CopilotPlugin -Confirm:$false -ErrorAction Stop)

        $results | Should -HaveCount 1
        $results[0].Name | Should -Be 'synthetic@curated'
        $results[0].Success | Should -BeTrue
        @(Get-Content -LiteralPath $script:DiscoveryLog) | Should -Be @('plugin list --json', 'plugin update synthetic@curated')
    }

    It 'keeps successful marketplace-to-install pipelines working' {
        Set-DiscoveryResponses @{
            'plugin marketplace list --json' = @{ ExitCode = 0; Output = '[{"name":"curated","source":"GitHub: example/marketplace","isDefault":false}]' }
            'plugin marketplace browse curated --json' = @{ ExitCode = 0; Output = '[{"name":"synthetic","description":"Synthetic description","marketplace":"curated"}]' }
            'plugin list --json' = @{ ExitCode = 0; Output = '[]' }
            'plugin install synthetic@curated' = @{ ExitCode = 0 }
        }

        Get-CopilotMarketplace -ErrorAction Stop |
            Get-CopilotMarketplacePlugin -ErrorAction Stop |
            Install-CopilotPlugin -Confirm:$false -ErrorAction Stop

        @(Get-Content -LiteralPath $script:DiscoveryLog) | Should -Be @(
            'plugin marketplace list --json', 'plugin marketplace browse curated --json', 'plugin list --json', 'plugin install synthetic@curated'
        )
    }

    It 'never exports its private discovery helper' {
        (Get-Module Shmuelie.Copilot).ExportedCommands.Keys | Should -Not -Contain 'Invoke-CopilotDiscovery'
    }

    It 'does not invoke <Consumer> after <Reader> fails' -ForEach @(
        @{
            Reader = 'Get-CopilotPlugin'; ReaderParameters = @{}; NativeArguments = 'plugin list --json'
            Fixture = 'CopilotPluginList.SingleMarketed.json'
            Consumer = 'Update-CopilotPlugin'; ConsumerParameters = @{ Confirm = $false }
        }
        @{
            Reader = 'Get-CopilotPlugin'; ReaderParameters = @{}; NativeArguments = 'plugin list --json'
            Fixture = 'CopilotPluginList.SingleMarketed.json'
            Consumer = 'Uninstall-CopilotPlugin'; ConsumerParameters = @{ Confirm = $false }
        }
        @{
            Reader = 'Get-CopilotMarketplace'; ReaderParameters = @{}; NativeArguments = 'plugin marketplace list --json'
            Listing = '[{"name":"synthetic","source":"GitHub: example/marketplace","isDefault":false}]'
            Consumer = 'Get-CopilotMarketplacePlugin'; ConsumerParameters = @{}
        }
        @{
            Reader = 'Get-CopilotMarketplace'; ReaderParameters = @{}; NativeArguments = 'plugin marketplace list --json'
            Listing = '[{"name":"synthetic","source":"GitHub: example/marketplace","isDefault":false}]'
            Consumer = 'Unregister-CopilotMarketplace'; ConsumerParameters = @{ Confirm = $false }
        }
        @{
            Reader = 'Get-CopilotMarketplacePlugin'; ReaderParameters = @{ Name = 'curated' }; NativeArguments = 'plugin marketplace browse curated --json'
            Listing = '[{"name":"synthetic","description":"Synthetic description","marketplace":"curated"}]'
            Consumer = 'Install-CopilotPlugin'; ConsumerParameters = @{ Confirm = $false }
        }
    ) {
        $listingText = if ($Fixture) { Get-CopilotFixtureText -Name $Fixture } else { $Listing }
        Set-DiscoveryResponses @{ $NativeArguments = @{ ExitCode = 17; Output = $listingText; Diagnostics = 'synthetic failure' } }
        $discoveryErrors = @()

        $results = @(& $Reader @ReaderParameters -ErrorAction Continue -ErrorVariable discoveryErrors 2>$null |
            & $Consumer @ConsumerParameters)

        $results | Should -HaveCount 0
        $discoveryErrors | Should -HaveCount 1
        @(Get-Content -LiteralPath $script:DiscoveryLog) | Should -Be @($NativeArguments)
    }

    Context '<Mutation> existence precheck' -ForEach @(
        @{ Mutation = 'Install-CopilotPlugin'; Discovery = 'plugin list --json'; NativeMutation = 'plugin install example/marketplace'; Existing = '[]' }
        @{ Mutation = 'Register-CopilotMarketplace'; Discovery = 'plugin marketplace list --json'; NativeMutation = 'plugin marketplace add example/marketplace'; Existing = '[{"name":"synthetic","source":"GitHub: example/marketplace","isDefault":false}]' }
    ) {
        It 'terminates on discovery failure even with ErrorAction Continue' {
            Set-DiscoveryResponses @{ $Discovery = @{ ExitCode = 17; Diagnostics = 'synthetic precheck failure' } }

            { & $Mutation -Source 'example/marketplace' -Confirm:$false -ErrorAction Continue } |
                Should -Throw '*exit code 17*synthetic precheck failure*'

            @(Get-Content -LiteralPath $script:DiscoveryLog) | Should -Be @($Discovery)
        }

        It 'still mutates after successful empty discovery' {
            Set-DiscoveryResponses @{
                $Discovery = @{ ExitCode = 0 }
                $NativeMutation = @{ ExitCode = 0 }
            }

            & $Mutation -Source 'example/marketplace' -Confirm:$false -ErrorAction Stop

            @(Get-Content -LiteralPath $script:DiscoveryLog) | Should -Be @($Discovery, $NativeMutation)
        }

        It 'still skips an already-present item' {
            $existingOutput = if ($Mutation -eq 'Install-CopilotPlugin') { Get-CopilotFixtureText -Name 'CopilotPluginList.SingleMarketed.json' } else { $Existing }
            Set-DiscoveryResponses @{ $Discovery = @{ ExitCode = 0; Output = $existingOutput } }

            & $Mutation -Source $(if ($Mutation -eq 'Install-CopilotPlugin') { 'synthetic@curated' } else { 'example/marketplace' }) -Confirm:$false -ErrorAction Stop

            @(Get-Content -LiteralPath $script:DiscoveryLog) | Should -Be @($Discovery)
        }

        It 'does not discover or mutate under WhatIf' {
            & $Mutation -Source 'example/marketplace' -WhatIf -ErrorAction Stop

            Test-Path -LiteralPath $script:DiscoveryLog | Should -BeFalse
        }
    }

    It 'fails closed when plugin JSON discovery returns invalid schema' {
        Set-DiscoveryResponses @{
            'plugin list --json' = @{ ExitCode = 0; Output = (Get-CopilotFixtureText -Name 'CopilotPluginList.InvalidSchema.json') }
        }
        $discoveryErrors = @()

        $results = @(Get-CopilotPlugin -ErrorAction Continue -ErrorVariable discoveryErrors 2>$null)

        $results | Should -HaveCount 0
        $discoveryErrors | Should -Not -BeNullOrEmpty
        $discoveryErrors[-1].FullyQualifiedErrorId | Should -BeLike 'CopilotDiscoveryInvalidResult,*'
        $discoveryErrors[-1].Exception.Message | Should -Match "Property 'enabled' must be a Boolean"
        @(Get-Content -LiteralPath $script:DiscoveryLog) | Should -Be @('plugin list --json')
    }

    It 'does not confuse another marketplace with the requested plugin identity' {
        Set-DiscoveryResponses @{
            'plugin list --json' = @{ ExitCode = 0; Output = (Get-CopilotFixtureText -Name 'CopilotPluginList.SingleMarketed.json') }
            'plugin install synthetic@other-curated' = @{ ExitCode = 0 }
        }

        Install-CopilotPlugin -Source 'synthetic@other-curated' -Confirm:$false -ErrorAction Stop

        @(Get-Content -LiteralPath $script:DiscoveryLog) | Should -Be @('plugin list --json', 'plugin install synthetic@other-curated')
    }

    It 'does not confuse a plugin-dir mount with a managed install target' {
        Set-DiscoveryResponses @{
            'plugin list --json' = @{ ExitCode = 0; Output = (Get-CopilotFixtureText -Name 'CopilotPluginList.Mixed.json') }
            'plugin install local-plugin@curated' = @{ ExitCode = 0 }
        }

        Install-CopilotPlugin -Source 'local-plugin@curated' -Confirm:$false -ErrorAction Stop

        @(Get-Content -LiteralPath $script:DiscoveryLog) | Should -Be @('plugin list --json', 'plugin install local-plugin@curated')
    }

    It 'skips an exact direct-source match reported by installedFrom' {
        Set-DiscoveryResponses @{
            'plugin list --json' = @{ ExitCode = 0; Output = (Get-CopilotFixtureText -Name 'CopilotPluginList.Mixed.json') }
        }

        Install-CopilotPlugin -Source 'https://example.test/plugins/direct-plugin.zip' -Confirm:$false -ErrorAction Stop

        @(Get-Content -LiteralPath $script:DiscoveryLog) | Should -Be @('plugin list --json')
    }
}

Describe 'Get-CopilotLaunchPlan' {
    BeforeEach {
        $testHome = Join-Path $TestDrive 'home'
        $env:USERPROFILE = Join-Path $TestDrive 'legacy-userprofile'
        New-Item -ItemType Directory -Path $testHome -Force | Out-Null
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotHome -MockWith { $testHome }
        Add-FakeCopilot -Path (Join-Path $TestDrive 'bin')
    }
    It 'auto-resumes a single matching session when SessionId is omitted' {
        $cwd = Join-Path $TestDrive 'workspace'
        New-Item -ItemType Directory -Path $cwd -Force | Out-Null
        $sessionRoot = Join-Path $testHome '.copilot' 'session-state'
        $existingSessionId = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
        New-CopilotSessionState `
            -SessionRoot $sessionRoot `
            -Id $existingSessionId `
            -Cwd $cwd `
            -Summary 'Existing session'

        Push-Location $cwd
        try {
            $plan = Get-CopilotLaunchPlan
        } finally {
            Pop-Location
        }

        $resumeArg = [array]::IndexOf($plan.Args, '--resume')
        $resumeArg | Should -BeGreaterOrEqual 0
        $plan.Args[$resumeArg + 1] | Should -Be $existingSessionId
    }

    It 'maps SessionId to --session-id without adding an auto-resume argument' {
        $cwd = Join-Path $TestDrive 'workspace'
        New-Item -ItemType Directory -Path $cwd -Force | Out-Null
        $sessionRoot = Join-Path $testHome '.copilot' 'session-state'
        New-CopilotSessionState `
            -SessionRoot $sessionRoot `
            -Id 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee' `
            -Cwd $cwd `
            -Summary 'Existing session'

        $sessionId = '11111111-2222-3333-4444-555555555555'
        Push-Location $cwd
        try {
            $plan = Get-CopilotLaunchPlan -SessionId $sessionId
        } finally {
            Pop-Location
        }

        $sessionIdArg = [array]::IndexOf($plan.Args, '--session-id')
        $sessionIdArg | Should -BeGreaterOrEqual 0
        $plan.Args[$sessionIdArg + 1] | Should -Be $sessionId
        $plan.Args | Should -Not -Contain '--resume'
    }

    It 'maps SessionId to --session-id without invoking the multi-session picker' {
        $cwd = Join-Path $TestDrive 'workspace'
        New-Item -ItemType Directory -Path $cwd -Force | Out-Null
        $sessionRoot = Join-Path $testHome '.copilot' 'session-state'
        New-CopilotSessionState `
            -SessionRoot $sessionRoot `
            -Id 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee' `
            -Cwd $cwd `
            -Summary 'First existing session'
        New-CopilotSessionState `
            -SessionRoot $sessionRoot `
            -Id 'ffffffff-1111-2222-3333-444444444444' `
            -Cwd $cwd `
            -Summary 'Second existing session'

        $sessionId = '11111111-2222-3333-4444-555555555555'
        Push-Location $cwd
        try {
            $plan = Get-CopilotLaunchPlan -SessionId $sessionId
        } finally {
            Pop-Location
        }

        $sessionIdArg = [array]::IndexOf($plan.Args, '--session-id')
        $sessionIdArg | Should -BeGreaterOrEqual 0
        $plan.Args[$sessionIdArg + 1] | Should -Be $sessionId
        $plan.Args | Should -Not -Contain '--resume'
    }
}

Describe 'Copilot effective launch directory' -Tag 'EffectiveLaunchDirectory' {
    BeforeAll {
        $script:DirectoryPlanCommand = Get-Command 'Shmuelie.Copilot\Get-CopilotLaunchPlan' -ListImported -ErrorAction Stop
        & (Get-Module Shmuelie.Copilot) {
            function script:Invoke-CopilotDirectoryTestEngine {
                $script:DirectoryNativeCalls.Add([pscustomobject]@{
                    Args = @($args | ForEach-Object { $_ })
                    Cwd = (Get-Location).Path
                })
                if ($script:DirectoryEngineFailure) { throw 'Synthetic launch failure.' }
                $global:LASTEXITCODE = 0
            }
        }

        function Invoke-DirectoryTestPlan {
            param([string]$Entry, [hashtable]$Options)
            if ($Entry -eq 'Start-Copilot') {
                Start-Copilot -PassThru @Options
            } else {
                Get-CopilotLaunchPlan @Options
            }
        }
    }

    BeforeEach {
        $caseRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $testHome = Join-Path $caseRoot 'home'
        $directoryA = Join-Path $caseRoot 'A'
        $relativeB = 'B [target]'
        $directoryB = Join-Path $directoryA $relativeB
        $sessionRoot = Join-Path $testHome '.copilot' 'session-state'
        New-Item -ItemType Directory -Path $directoryB -Force -ErrorAction Stop | Out-Null
        $null = New-CopilotSessionState -SessionRoot $sessionRoot -Id 'session-a' -Cwd $directoryA -Summary 'Session A'
        $sessionB = New-CopilotSessionState -SessionRoot $sessionRoot -Id 'session-b' -Cwd $directoryB -Summary 'Session B'
        $otherB = New-CopilotSessionState -SessionRoot $sessionRoot -Id 'other-b' -Cwd $directoryB -Summary 'Other branch B' -UpdatedAt '2026-08-13T22:00:00Z'
        Add-Content -LiteralPath (Join-Path $sessionRoot 'session-a' 'workspace.yaml') -Value 'branch: branch-a'
        Add-Content -LiteralPath (Join-Path $sessionB 'workspace.yaml') -Value 'branch: branch-b'
        Add-Content -LiteralPath (Join-Path $otherB 'workspace.yaml') -Value 'branch: branch-a'
        $mcpPath = Join-Path $testHome '.copilot' 'mcp-config.json'
        @{
            mcpServers = @{
                'only-a' = @{ autoConnect = @([WildcardPattern]::Escape($directoryA)) }
                'only-b' = @{ autoConnect = @([WildcardPattern]::Escape($directoryB) + '*') }
                'lazy' = @{ autoConnect = $false }
                'always' = @{ autoConnect = $true }
            }
        } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $mcpPath
        $originalMcp = Get-Content -LiteralPath $mcpPath -Raw
        $script:DirectoryGitLocations = [System.Collections.Generic.List[string]]::new()
        $script:DirectoryDiscoveryLocations = [System.Collections.Generic.List[string]]::new()
        Mock -ModuleName Shmuelie.Copilot Get-CopilotHome { $testHome }
        Mock -ModuleName Shmuelie.Copilot Get-Command { throw "Unexpected discovery: $Name" }
        Mock -ModuleName Shmuelie.Copilot Get-Command {
            $script:DirectoryDiscoveryLocations.Add((Get-Location).Path)
            [pscustomobject]@{ Source = 'Invoke-CopilotDirectoryTestEngine' }
        } -ParameterFilter { $Name.Count -eq 1 -and $Name[0] -eq 'copilot' -and $CommandType -eq 'Application' }
        Mock -ModuleName Shmuelie.Copilot Get-Command {
            $script:DirectoryPlanCommand
        } -ParameterFilter { $Name.Count -eq 1 -and $Name[0] -eq 'Get-CopilotLaunchPlan' }
        Mock -ModuleName Shmuelie.Copilot git {
            $script:DirectoryGitLocations.Add((Get-Location).Path)
            if (($args -join ' ') -eq 'config --get-all remote.origin.url') { return }
            if (($args -join ' ') -ne 'symbolic-ref --short HEAD') { throw 'Unexpected git arguments.' }
            if ((Get-Location).Path -eq $directoryB) { 'branch-b' }
            elseif ((Get-Location).Path -eq $directoryA) { 'branch-a' }
            else { throw 'Unexpected git directory.' }
        }
        Mock -ModuleName Shmuelie.Copilot Invoke-CopilotSessionChoice { throw 'Unexpected host input.' }
        Mock -ModuleName Shmuelie.Copilot Read-Host { throw 'Unexpected console input.' }
        & (Get-Module Shmuelie.Copilot) {
            $script:DirectoryNativeCalls = [System.Collections.Generic.List[object]]::new()
            $script:DirectoryEngineFailure = $false
        }
        $callerLocation = Get-Location
        Set-Location -LiteralPath $directoryA
    }

    AfterEach {
        try {
            (Get-Location).Path | Should -Be $directoryA
            Get-Content -LiteralPath $mcpPath -Raw | Should -BeExactly $originalMcp
            Should -Invoke -ModuleName Shmuelie.Copilot Invoke-CopilotSessionChoice -Times 0 -Exactly
            Should -Invoke -ModuleName Shmuelie.Copilot Read-Host -Times 0 -Exactly
        } finally {
            Set-Location -LiteralPath $callerLocation.Path
        }
    }

    AfterAll {
        & (Get-Module Shmuelie.Copilot) {
            Remove-Item -LiteralPath Function:Invoke-CopilotDirectoryTestEngine
            Remove-Variable -Name DirectoryNativeCalls, DirectoryEngineFailure -Scope Script
        }
    }

    Context '<Entry>' -ForEach @(
        @{ Entry = 'Get-CopilotLaunchPlan' }
        @{ Entry = 'Start-Copilot' }
    ) {
        It 'uses B for discovery, branch preference and MCP globs with <Kind>' -ForEach @(
            @{ Kind = 'absolute ChangeDir'; Relative = $false; Alias = $false }
            @{ Kind = 'relative ChangeDir'; Relative = $true; Alias = $false }
            @{ Kind = 'absolute C alias'; Relative = $false; Alias = $true }
            @{ Kind = 'relative C alias'; Relative = $true; Alias = $true }
        ) {
            $options = @{ SessionSelector = { throw 'Branch preference should leave one candidate.' } }
            $options[$(if ($Alias) { 'C' } else { 'ChangeDir' })] = if ($Relative) { $relativeB } else { $directoryB }
            $plan = Invoke-DirectoryTestPlan -Entry $Entry -Options $options
            $plan.Args[[array]::IndexOf($plan.Args, '--resume') + 1] | Should -Be 'session-b'
            $plan.Args[[array]::IndexOf($plan.Args, '-C') + 1] | Should -Be $directoryB
            @($plan.Args | Where-Object { $_ -eq '-C' }) | Should -HaveCount 1
            $plan.Args | Should -Contain 'only-a'
            $plan.Args | Should -Not -Contain 'only-b'
            $plan.Args | Should -Not -Contain 'lazy'
            $plan.Args | Should -Not -Contain 'always'
            Should -Invoke -ModuleName Shmuelie.Copilot git -Times 2 -Exactly
            $script:DirectoryGitLocations.ToArray() | Should -Be @($directoryB, $directoryB)
            Should -Invoke -ModuleName Shmuelie.Copilot Get-Command -Times 1 -Exactly -ParameterFilter {
                $Name[0] -eq 'copilot'
            }
            $script:DirectoryDiscoveryLocations.ToArray() | Should -Be @($directoryB)
        }

        It 'keeps current-directory behavior when ChangeDir is omitted' {
            $plan = Invoke-DirectoryTestPlan -Entry $Entry -Options @{}
            $plan.Args[[array]::IndexOf($plan.Args, '--resume') + 1] | Should -Be 'session-a'
            $plan.Args | Should -Not -Contain '-C'
            $plan.Args | Should -Contain 'only-b'
            $plan.Args | Should -Not -Contain 'only-a'
        }

        It 'runs a forced selector in B with canonical candidates and preserves arguments' {
            $options = @{
                ChangeDir = $relativeB
                NoAutoResume = $true
                Model = 'test-model'
                Prompt = 'test prompt'
                AddDir = './extra'
                AdditionalMcpConfig = '@./extra-mcp.json'
                RemainingArgs = @('--custom-flag', 'literal value')
                EnableMcpServer = 'only-a'
                DisableMcpServer = 'only-b'
                SessionSelector = {
                    param([object[]]$Sessions)
                    (Get-Location).Path | Should -Be $directoryB
                    $Sessions | Should -HaveCount 1
                    $Sessions[0].Id | Should -Be 'session-b'
                    $Sessions[0].Cwd | Should -Be $directoryB
                    $Sessions[0].Cwd = 'ignored metadata'
                    $Sessions[0]
                }
            }
            $plan = Invoke-DirectoryTestPlan -Entry $Entry -Options $options
            $options.Remove('NoAutoResume')
            $options.Remove('SessionSelector')
            $options.ResumeSession = 'session-b'
            $baseline = Invoke-DirectoryTestPlan -Entry $Entry -Options $options
            $plan.Args | Should -Be $baseline.Args
            $plan.Args[[array]::IndexOf($plan.Args, '--add-dir') + 1] | Should -Be './extra'
            $plan.Args[[array]::IndexOf($plan.Args, '--additional-mcp-config') + 1] | Should -Be '@./extra-mcp.json'
            $plan.Args[-2..-1] | Should -Be @('--custom-flag', 'literal value')
        }

        It 'preserves <Kind> without calling the selector' -ForEach @(
            @{ Kind = 'explicit resume'; Options = @{ ResumeSession = 'explicit session' }; Resume = 'explicit session' }
            @{ Kind = 'explicit resume with deferred selection'; Options = @{ ResumeSession = 'explicit session'; DeferResume = $true }; Resume = 'explicit session' }
            @{ Kind = 'NoResume'; Options = @{ NoResume = $true }; Resume = $null }
            @{ Kind = 'DeferResume'; Options = @{ DeferResume = $true }; Resume = $null }
            @{ Kind = 'SessionId'; Options = @{ SessionId = 'assigned-id' }; Resume = $null }
            @{ Kind = 'ResumeLatest'; Options = @{ ResumeLatest = $true }; Resume = 'session-b' }
        ) {
            $options = $Options.Clone()
            $options.ChangeDir = $relativeB
            $options.SessionSelector = { throw 'Unexpected selector.' }
            $plan = Invoke-DirectoryTestPlan -Entry $Entry -Options $options
            if ($Resume) { $plan.Args[[array]::IndexOf($plan.Args, '--resume') + 1] | Should -Be $Resume }
            else { $plan.Args | Should -Not -Contain '--resume' }
            $plan.Args | Should -Contain 'only-a'
            $plan.Args | Should -Not -Contain 'only-b'
        }

        It 'preserves <Prompt> passthrough arguments' -ForEach @(
            @{ Prompt = 'help' }
            @{ Prompt = 'update' }
        ) {
            $plan = Invoke-DirectoryTestPlan -Entry $Entry -Options @{
                ChangeDir = $relativeB; Prompt = $Prompt; RemainingArgs = @('--native-option', 'value')
                SessionSelector = { throw 'Unexpected selector.' }
            }
            $plan.Passthrough | Should -BeTrue
            $plan.Args | Should -Be @($Prompt, '--native-option', 'value')
            Should -Invoke -ModuleName Shmuelie.Copilot git -Times 0 -Exactly
        }

        It 'preserves null selector new-session semantics and restores the location' {
            $plan = Invoke-DirectoryTestPlan -Entry $Entry -Options @{
                ChangeDir = $relativeB; NoAutoResume = $true; Name = 'New session'
                SessionSelector = { (Get-Location).Path | Should -Be $directoryB; $null }
            }
            $plan.Args | Should -Not -Contain '--resume'
            $plan.Args[[array]::IndexOf($plan.Args, '--name') + 1] | Should -Be 'New session'
        }

        It 'retains B candidates in newest-first order when no branch matches' {
            Mock -ModuleName Shmuelie.Copilot git { 'unmatched-branch' }
            $plan = Invoke-DirectoryTestPlan -Entry $Entry -Options @{
                ChangeDir = $relativeB
                SessionSelector = {
                    param([object[]]$Sessions)
                    (Get-Location).Path | Should -Be $directoryB
                    $Sessions.Id | Should -Be @('other-b', 'session-b')
                    $Sessions[1]
                }
            }
            $plan.Args[[array]::IndexOf($plan.Args, '--resume') + 1] | Should -Be 'session-b'
        }

        It 'restores the location after <Kind> selection failure under Continue' -ForEach @(
            @{ Kind = 'exception'; Selector = { throw 'Selector failure.' } }
            @{ Kind = 'invalid result'; Selector = { 'not a candidate' } }
            @{ Kind = 'nonterminating error'; Selector = { Write-Error 'Selector failure.' -ErrorAction Continue } }
        ) {
            { Invoke-DirectoryTestPlan -Entry $Entry -Options @{
                ChangeDir = $relativeB; NoAutoResume = $true; SessionSelector = $Selector; ErrorAction = 'Continue'
            } } | Should -Throw
            @(& (Get-Module Shmuelie.Copilot) { $script:DirectoryNativeCalls.ToArray() }) | Should -HaveCount 0
        }

        It 'restores the location after executable discovery fails' {
            Mock -ModuleName Shmuelie.Copilot Get-Command { throw 'Synthetic discovery failure.' } -ParameterFilter { $Name[0] -eq 'copilot' }
            { Invoke-DirectoryTestPlan -Entry $Entry -Options @{ ChangeDir = $relativeB; ErrorAction = 'Continue' } } |
                Should -Throw '*Synthetic discovery failure*'
        }

        It 'restores the location after MCP configuration reading fails' {
            Mock -ModuleName Shmuelie.Copilot Get-Content { throw 'Synthetic MCP read failure.' } -ParameterFilter { $Path -eq $mcpPath }
            { Invoke-DirectoryTestPlan -Entry $Entry -Options @{ ChangeDir = $relativeB; ErrorAction = 'Continue' } } |
                Should -Throw '*Synthetic MCP read failure*'
        }
    }

    It 'rejects <Kind> before planning or launching under Continue' -ForEach @(
        @{ Kind = 'missing directory'; Target = 'missing' }
        @{ Kind = 'file'; Target = 'file' }
        @{ Kind = 'provider path'; Target = 'provider' }
        @{ Kind = 'empty path'; Target = 'empty' }
        @{ Kind = 'null path'; Target = 'null' }
    ) {
        $invalidPath = switch ($Target) {
            missing { Join-Path $directoryA 'missing' }
            file { $mcpPath }
            provider { 'Env:' }
            empty { '' }
            null { $null }
        }
        foreach ($entry in 'Get-CopilotLaunchPlan', 'Start-Copilot') {
            { & $entry -ChangeDir $invalidPath -ErrorAction Continue } | Should -Throw
        }
        Should -Invoke -ModuleName Shmuelie.Copilot Get-CopilotHome -Times 0 -Exactly
        Should -Invoke -ModuleName Shmuelie.Copilot Get-Command -Times 0 -Exactly -ParameterFilter { $Name[0] -eq 'copilot' }
        @(& (Get-Module Shmuelie.Copilot) { $script:DirectoryNativeCalls.ToArray() }) | Should -HaveCount 0
    }

    It 'keeps WhatIf noninteractive while applying B MCP policy' {
        $plan = Start-Copilot -C $relativeB -WhatIf -PassThru -NoAutoResume -SessionSelector { throw 'Unexpected selector.' }
        $plan.Args | Should -Not -Contain '--resume'
        $plan.Args | Should -Contain 'only-a'
        $plan.Args | Should -Not -Contain 'only-b'
        $explicit = Start-Copilot -C $relativeB -WhatIf -PassThru -ResumeSession 'explicit-id'
        $explicit.Args[[array]::IndexOf($explicit.Args, '--resume') + 1] | Should -Be 'explicit-id'
        Start-Copilot -C $relativeB -WhatIf -NoAutoResume -SessionSelector { throw 'Unexpected selector.' }
        Should -Invoke -ModuleName Shmuelie.Copilot git -Times 0 -Exactly
        @(& (Get-Module Shmuelie.Copilot) { $script:DirectoryNativeCalls.ToArray() }) | Should -HaveCount 0
    }

    It 'launches only the capture helper with one absolute C on <Outcome>' -ForEach @(
        @{ Outcome = 'success'; Failure = $false }
        @{ Outcome = 'error'; Failure = $true }
    ) {
        & (Get-Module Shmuelie.Copilot) { param($Failure) $script:DirectoryEngineFailure = $Failure } $Failure
        if ($Failure) {
            { Start-Copilot -C $relativeB -Confirm:$false } | Should -Throw '*Synthetic launch failure*'
        } else {
            Start-Copilot -C $relativeB -Confirm:$false
        }
        $calls = @(& (Get-Module Shmuelie.Copilot) { $script:DirectoryNativeCalls.ToArray() })
        $calls | Should -HaveCount 1
        $calls[0].Cwd | Should -Be $directoryA
        $calls[0].Args[[array]::IndexOf($calls[0].Args, '--resume') + 1] | Should -Be 'session-b'
        @($calls[0].Args | Where-Object { $_ -eq '-C' }) | Should -HaveCount 1
        $nativeDirectory = $calls[0].Args[[array]::IndexOf($calls[0].Args, '-C') + 1]
        [IO.Path]::IsPathFullyQualified($nativeDirectory) | Should -BeTrue
        [IO.Path]::GetFullPath($nativeDirectory, $calls[0].Cwd) | Should -Be $directoryB
    }
}

Describe 'Copilot pluggable session selector' {
    BeforeAll {
        $script:SelectorLaunchPlanCommand = Get-Command 'Shmuelie.Copilot\Get-CopilotLaunchPlan' -ListImported -ErrorAction Stop
    }

    BeforeEach {
        $testHome = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $workspace = Join-Path $testHome 'workspace'
        $sessionRoot = Join-Path $testHome '.copilot' 'session-state'
        New-Item -ItemType Directory -Path $workspace -Force -ErrorAction Stop | Out-Null
        Mock -ModuleName Shmuelie.Copilot Get-CopilotHome { $testHome }
        Mock -ModuleName Shmuelie.Copilot Get-Command {
            [pscustomobject]@{ Source = 'unused-copilot' }
        } -ParameterFilter { $Name -eq 'copilot' }
        Mock -ModuleName Shmuelie.Copilot Get-Command {
            $script:SelectorLaunchPlanCommand
        } -ParameterFilter { $Name.Count -eq 1 -and $Name[0] -eq 'Get-CopilotLaunchPlan' }
        Mock -ModuleName Shmuelie.Copilot git { 'test-branch' }
        Mock -ModuleName Shmuelie.Copilot Invoke-CopilotSessionChoice { throw 'Unexpected native picker.' }
        Mock -ModuleName Shmuelie.Copilot Read-Host { throw 'Unexpected console read.' }
        Mock -ModuleName Shmuelie.Copilot Invoke-CopilotSessionPicker { throw 'Unexpected default picker.' }
        Mock -ModuleName Shmuelie.Copilot Resume-CopilotSession {}
        $recentId = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
        $olderId = 'ffffffff-1111-2222-3333-444444444444'
        $recentPath = New-CopilotSessionState -SessionRoot $sessionRoot -Id $recentId -Cwd $workspace -Summary 'Recent session'
        $olderPath = New-CopilotSessionState -SessionRoot $sessionRoot -Id $olderId -Cwd $workspace -Summary 'Older session' -UpdatedAt '2026-08-11T22:00:00Z'
        Push-Location -LiteralPath $workspace
    }

    AfterEach {
        Pop-Location
        Should -Invoke -ModuleName Shmuelie.Copilot Read-Host -Times 0 -Exactly
        Should -Invoke -ModuleName Shmuelie.Copilot Invoke-CopilotSessionChoice -Times 0 -Exactly
        Should -Invoke -ModuleName Shmuelie.Copilot Invoke-CopilotSessionPicker -Times 0 -Exactly
    }

    It 'receives one array of typed metadata and changes only the resume argument' {
        $options = @{
            Model = 'gpt-5.4'
            Prompt = 'continue work'
            AdditionalMcpConfig = '{"mcpServers":{}}'
            EnableMcpServer = 'enabled'
            DisableMcpServer = 'disabled'
            DenyTool = 'shell(example)'
            AllowTool = 'read'
            Version = '1.0.55'
            RemainingArgs = @('--custom-flag', 'custom-value')
        }
        $baseline = Get-CopilotLaunchPlan @options -ResumeSession $olderId
        $plan = Get-CopilotLaunchPlan @options -SessionSelector {
            param([object[]]$Sessions)
            $args.Count | Should -Be 0
            $Sessions | Should -HaveCount 2
            foreach ($session in $Sessions) {
                $session.PSObject.TypeNames | Should -Contain 'CopilotSession'
                $session.Name | Should -Not -BeNullOrEmpty
                $session.Summary | Should -Not -BeNullOrEmpty
                $session.UpdatedAt | Should -BeOfType ([DateTimeOffset])
                $session.PSObject.Properties.Name | Should -Contain 'Branch'
                $session.Cwd | Should -Be (Get-Location).Path
            }
            $Sessions[1]
        }
        $plan.Args | Should -Be $baseline.Args
        $plan.Exe | Should -Be $baseline.Exe
        $plan.Passthrough | Should -Be $baseline.Passthrough
    }

    It 'forwards the callback through Start-Copilot PassThru without launching' {
        $plan = Start-Copilot -PassThru -SessionSelector { param($Sessions) $Sessions[1] } -Model 'gpt-5.4'
        $plan.Args[([array]::IndexOf($plan.Args, '--resume') + 1)] | Should -Be $olderId
        $plan.Args | Should -Contain 'gpt-5.4'
        Should -Invoke -ModuleName Shmuelie.Copilot Get-Command -Times 1 -Exactly -ParameterFilter {
            $Name.Count -eq 1 -and $Name[0] -eq 'Get-CopilotLaunchPlan'
        }
    }

    It 'bypasses the callback with <Label>' -ForEach @(
        @{ Label = 'NoResume'; Options = @{ NoResume = $true } }
        @{ Label = 'ResumeLatest'; Options = @{ ResumeLatest = $true } }
        @{ Label = 'ResumeSession'; Options = @{ ResumeSession = 'explicit-name' } }
        @{ Label = 'SessionId'; Options = @{ SessionId = 'assigned-id' } }
        @{ Label = 'DeferResume'; Options = @{ DeferResume = $true } }
        @{ Label = 'help passthrough'; Options = @{ Prompt = 'help'; RemainingArgs = @('--custom') } }
        @{ Label = 'update passthrough'; Options = @{ Prompt = 'update'; RemainingArgs = @('--custom') } }
    ) {
        $baseline = Get-CopilotLaunchPlan @Options
        $plan = Get-CopilotLaunchPlan @Options -SessionSelector { throw 'Selector must be bypassed.' }
        $plan.Args | Should -Be $baseline.Args
        $plan.Passthrough | Should -Be $baseline.Passthrough
    }

    It 'never calls the selector during WhatIf even with NoAutoResume' {
        $plan = Start-Copilot -PassThru -WhatIf -NoAutoResume -SessionSelector { throw 'Unexpected selector.' }
        $plan.Args | Should -Not -Contain '--resume'
    }

    It 'preserves single-session resume but lets NoAutoResume force the selector' {
        Remove-Item -LiteralPath $olderPath -Recurse -Force -ErrorAction Stop
        $plan = Get-CopilotLaunchPlan -SessionSelector { throw 'Unexpected selector.' }
        $plan.Args | Should -Contain $recentId
        $fresh = Get-CopilotLaunchPlan -NoAutoResume -SessionSelector {
            param([object[]]$Sessions)
            $Sessions | Should -HaveCount 1
            $null
        }
        $fresh.Args | Should -Not -Contain '--resume'
    }

    It 'preserves lone-named preference regardless of IncludeUnnamed' {
        Set-Content -LiteralPath (Join-Path $olderPath 'workspace.yaml') -Value @(
            "cwd: $workspace"
            'updated_at: 2026-08-13T22:00:00Z'
        ) -ErrorAction Stop
        $plan = Get-CopilotLaunchPlan -IncludeUnnamed -SessionSelector { throw 'Unexpected selector.' }
        $plan.Args | Should -Contain $recentId
        $latest = Get-CopilotLaunchPlan -ResumeLatest -SessionSelector { throw 'Unexpected selector.' }
        $latest.Args | Should -Contain $olderId
    }

    It 'filters unnamed stubs only for picker candidates unless IncludeUnnamed is set' {
        Set-Content -LiteralPath (Join-Path $olderPath 'workspace.yaml') -Value @(
            "cwd: $workspace"
            'updated_at: 2026-08-13T22:00:00Z'
        ) -ErrorAction Stop
        Get-CopilotLaunchPlan -NoAutoResume -SessionSelector {
            param([object[]]$Sessions)
            $Sessions | Should -HaveCount 1
            $Sessions[0].Summary | Should -Be 'Recent session'
            $null
        } | Out-Null
        $plan = Get-CopilotLaunchPlan -NoAutoResume -IncludeUnnamed -SessionSelector {
            param([object[]]$Sessions)
            $Sessions | Should -HaveCount 2
            $Sessions[0].Summary | Should -Be '(no summary)'
            $Sessions[0]
        }
        $plan.Args | Should -Contain $olderId
    }

    It 'returns a new-session plan for <Label>' -ForEach @(
        @{ Label = 'null'; Selector = { $null } }
        @{ Label = 'no output'; Selector = {} }
    ) {
        $plan = Get-CopilotLaunchPlan -SessionSelector $Selector -Name 'New work' -Model 'gpt-5.4'
        $plan.Args | Should -Not -Contain '--resume'
        $plan.Args | Should -Contain '--name'
        $plan.Args | Should -Contain 'New work'
        $plan.Args | Should -Contain 'gpt-5.4'
    }

    It 'does not call the selector for zero candidates' {
        Remove-Item -LiteralPath $sessionRoot -Recurse -Force -ErrorAction Stop
        $plan = Get-CopilotLaunchPlan -NoAutoResume -SessionSelector { throw 'Unexpected selector.' }
        $plan.Args | Should -Not -Contain '--resume'
        { Select-CopilotSession -SessionSelector { throw 'Unexpected selector.' } -ErrorAction Stop } |
            Should -Throw '*No Copilot sessions matched*'
    }

    It 'terminates rather than falling back for <Label>' -ForEach @(
        @{ Label = 'multiple sessions'; Selector = { param($Sessions) $Sessions }; Message = '*exactly one*' }
        @{ Label = 'an ID string'; Selector = { param($Sessions) $Sessions[0].Id }; Message = '*exactly one*' }
        @{ Label = 'untyped object'; Selector = { param($Sessions) [pscustomobject]@{ Id = $Sessions[0].Id } }; Message = '*exactly one*' }
        @{ Label = 'empty ID'; Selector = { param($Sessions) $Sessions[0].Id = ''; $Sessions[0] }; Message = '*exactly one*' }
        @{ Label = 'nonstring ID'; Selector = { param($Sessions) $Sessions[0].Id = 42; $Sessions[0] }; Message = '*exactly one*' }
        @{ Label = 'noncandidate'; Selector = { param($Sessions) $Sessions[0].Id = 'not-a-candidate'; $Sessions[0] }; Message = '*not a candidate*' }
        @{ Label = 'traversal ID'; Selector = { param($Sessions) $Sessions[0].Id = '../outside'; $Sessions[0] }; Message = '*not a candidate*' }
        @{ Label = 'extra output'; Selector = { param($Sessions) 'diagnostic'; $Sessions[0] }; Message = '*exactly one*' }
        @{ Label = 'exception'; Selector = { throw 'selector failed' }; Message = '*selector failed*' }
        @{ Label = 'nonterminating error'; Selector = { param($Sessions) Write-Error 'selector failed' -ErrorAction Continue; $Sessions[0] }; Message = '*selector failed*' }
    ) {
        { Start-Copilot -SessionSelector $Selector -Confirm:$false } | Should -Throw $Message
        { Select-CopilotSession -SessionSelector $Selector -Confirm:$false } | Should -Throw $Message
        Should -Invoke -ModuleName Shmuelie.Copilot Resume-CopilotSession -Times 0 -Exactly
    }

    It 'ignores selector changes to canonical metadata and preserves resume arguments' {
        Select-CopilotSession -SessionSelector {
            param($Sessions)
            $Sessions[1].Cwd = 'nonexistent-workspace'
            $Sessions[1].Path = 'untrusted-path'
            $Sessions[1]
        } -Prompt 'continue' -RemainingArgs '--model', 'gpt-5.4' -Confirm:$false
        Should -Invoke -ModuleName Shmuelie.Copilot Resume-CopilotSession -Times 1 -Exactly -ParameterFilter {
            $Id -eq $olderId -and $Prompt -eq 'continue' -and
            ($RemainingArgs -join ' ') -eq '--model gpt-5.4' -and
            (Get-Location).Path -eq $workspace
        }
    }

    It 'accepts a typed copy while retaining the exact original ID' {
        $plan = Get-CopilotLaunchPlan -SessionSelector {
            param($Sessions)
            $Sessions[1].PSObject.Copy()
        }
        $plan.Args | Should -Contain $olderId
    }

    It 'cancels Select without launching when the callback returns null' {
        Select-CopilotSession -SessionSelector { $null } -Confirm:$false
        Should -Invoke -ModuleName Shmuelie.Copilot Resume-CopilotSession -Times 0 -Exactly
    }

    It 'preserves Select single-match and WhatIf bypass behavior' {
        Select-CopilotSession -Id $recentId -SessionSelector { throw 'Unexpected selector.' } -WhatIf
        { Select-CopilotSession -SessionSelector { throw 'Unexpected selector.' } -WhatIf -ErrorAction Stop } |
            Should -Throw '*Multiple Copilot sessions matched*'
        Select-CopilotSession -Id $recentId -SessionSelector { throw 'Unexpected selector.' } -Confirm:$false
        Should -Invoke -ModuleName Shmuelie.Copilot Resume-CopilotSession -Times 1 -Exactly
    }

    It 'applies shared metadata and age filters before invoking a custom selector' {
        New-CopilotSessionState -SessionRoot $sessionRoot -Id 'future-session' -Cwd $workspace `
            -Summary 'Future session' -UpdatedAt '2026-08-14T22:00:00Z' | Out-Null
        New-CopilotSessionState -SessionRoot $sessionRoot -Id 'unrelated-session' -Cwd $workspace `
            -Summary 'Unrelated' -UpdatedAt '2026-08-10T22:00:00Z' | Out-Null

        Select-CopilotSession -Summary '*session' -Cwd ([WildcardPattern]::Escape($workspace)) `
            -UpdatedBefore '2026-08-13T00:00:00Z' -SessionSelector {
                param([object[]]$Sessions)
                $Sessions | Should -HaveCount 2
                $Sessions.Id | Should -Not -Contain 'future-session'
                $Sessions.Id | Should -Not -Contain 'unrelated-session'
                $Sessions[0].UpdatedAt | Should -BeGreaterThan $Sessions[1].UpdatedAt
                $Sessions[1]
            } -StayInDirectory -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Copilot Resume-CopilotSession -Times 1 -Exactly `
            -ParameterFilter { $Id -eq $olderId }
    }

    It 'revalidates the selected session after the callback' {
        $selector = {
            param($Sessions)
            Remove-Item -LiteralPath $recentPath -Recurse -Force -ErrorAction Stop
            $Sessions[0]
        }.GetNewClosure()
        { Get-CopilotLaunchPlan -SessionSelector $selector } | Should -Throw '*no longer exists*'
    }

    It 'keeps the complete unnamed list when no named candidates exist' {
        foreach ($path in @($recentPath, $olderPath)) {
            $content = Get-Content -LiteralPath (Join-Path $path 'workspace.yaml') -Raw
            $content = $content -replace '(?m)^(name|summary):.*\r?\n', ''
            Set-Content -LiteralPath (Join-Path $path 'workspace.yaml') -Value $content -ErrorAction Stop
        }
        Get-CopilotLaunchPlan -SessionSelector {
            param($Sessions)
            $Sessions | Should -HaveCount 2
            $Sessions[0].Summary | Should -Be '(no summary)'
            $Sessions[1].Summary | Should -Be '(no summary)'
            $null
        } | Out-Null
    }

    It 'applies branch preference before rendering and falls back when no branch matches' {
        Add-Content -LiteralPath (Join-Path $olderPath 'workspace.yaml') -Value 'branch: test-branch' -ErrorAction Stop
        $preferred = Get-CopilotLaunchPlan -SessionSelector { throw 'Unexpected selector.' }
        $preferred.Args | Should -Contain $olderId
        Mock -ModuleName Shmuelie.Copilot git { 'unmatched-branch' }
        Get-CopilotLaunchPlan -SessionSelector {
            param($Sessions)
            $Sessions | Should -HaveCount 2
            $null
        } | Out-Null
    }

    It 'keeps discovery reusable without rendering and preserves raw-name maintenance exclusion' {
        Set-Content -LiteralPath (Join-Path $recentPath 'workspace.yaml') -Value @(
            "cwd: $workspace"
            'updated_at: 2026-08-13T22:00:00Z'
            'summary: Session File Path:'
        ) -ErrorAction Stop
        Set-Content -LiteralPath (Join-Path $olderPath 'workspace.yaml') -Value @(
            "cwd: $workspace"
            'updated_at: 2026-08-12T22:00:00Z'
            'name: Session File Path:'
        ) -ErrorAction Stop
        $candidates = @(& (Get-Module Shmuelie.Copilot) { Get-CopilotResumeCandidate })
        $candidates | Should -HaveCount 1
        $candidates[0].Id | Should -Be $recentId
        Get-CopilotSession | Should -HaveCount 2
    }

    It 'retains only current-folder candidates with an update timestamp' {
        $content = Get-Content -LiteralPath (Join-Path $olderPath 'workspace.yaml') -Raw
        Set-Content -LiteralPath (Join-Path $olderPath 'workspace.yaml') -Value ($content -replace '(?m)^updated_at:.*\r?\n', '') -ErrorAction Stop
        $otherWorkspace = Join-Path $testHome 'other'
        New-Item -ItemType Directory -Path $otherWorkspace -ErrorAction Stop | Out-Null
        New-CopilotSessionState -SessionRoot $sessionRoot -Id 'other-session' -Cwd $otherWorkspace -Summary 'Other' | Out-Null
        $candidates = @(& (Get-Module Shmuelie.Copilot) { Get-CopilotResumeCandidate })
        $candidates | Should -HaveCount 1
        $candidates[0].Id | Should -Be $recentId
    }

    It 'rejects an unsafe candidate ID before invoking the custom selector' {
        $candidate = [pscustomobject]@{
            PSTypeName = 'CopilotSession'
            Id = '../outside'
        }
        { & (Get-Module Shmuelie.Copilot) {
            param($Candidate)
            Invoke-CopilotSessionSelector -Sessions @($Candidate) -SessionSelector { throw 'Unexpected selector.' }
        } $candidate } | Should -Throw '*Invalid Copilot session ID*'
    }
}

Describe 'Copilot native host selection' -Tag 'NativeHostSelection' {
    BeforeAll {
        if (-not ('CopilotPromptTestHost' -as [type])) {
            Add-Type -Path (Join-Path $repoRoot 'tests' 'fixtures' 'CopilotPromptTestHost.cs')
        }

        function Invoke-CopilotPromptCase {
            param(
                [scriptblock]$Command,
                [object[]]$Candidates = $script:PromptCandidates,
                [int[]]$Answers = @(),
                [Exception]$Failure,
                [int]$FailureAfterCalls = 0,
                [switch]$MissingUI
            )

            $hostStub = [CopilotPromptTestHost]::new()
            $hostStub.MissingUI = $MissingUI
            $hostStub.TestUI.Failure = $Failure
            $hostStub.TestUI.FailureAfterCalls = $FailureAfterCalls
            foreach ($answer in $Answers) { $hostStub.TestUI.Answers.Enqueue($answer) }
            $runspace = [runspacefactory]::CreateRunspace($hostStub)
            $pipeline = [powershell]::Create()
            try {
                $runspace.Open()
                $pipeline.Runspace = $runspace
                $null = $pipeline.AddScript({
                    param($Root, $Scratch, $Candidates, $CommandText)
                    $ErrorActionPreference = 'Stop'
                    $PSModuleAutoLoadingPreference = 'None'
                    Set-Location -LiteralPath $Scratch
                    Import-Module (Join-Path $Root 'modules' 'Shmuelie.Copilot' 'Shmuelie.Copilot.psd1') -Force
                    $module = Get-Module Shmuelie.Copilot
                    & $module {
                        param($Candidates, $Scratch)
                        $script:PromptCandidates = $Candidates
                        $script:PromptScratch = $Scratch
                        $script:NativeCalls = [System.Collections.Generic.List[object]]::new()
                        # Capture real metadata before installing fail-closed discovery.
                        $script:PromptPlanCommand = Get-Command Get-CopilotLaunchPlan
                        function script:Get-Command {
                            [CmdletBinding()]
                            param([string[]]$Name, $CommandType)
                            if ($Name.Count -ne 1) { throw 'Unexpected command discovery.' }
                            switch -Exact ($Name[0]) {
                                'Get-CopilotLaunchPlan' { return $script:PromptPlanCommand }
                                'copilot' { return [pscustomobject]@{ Source = 'Invoke-CopilotPromptTestEngine' } }
                                default { throw "Unexpected command discovery: $Name" }
                            }
                        }
                        function script:Get-CopilotHome { $script:PromptScratch }
                        function script:Get-Date {
                            [CmdletBinding()]
                            param([switch]$AsUTC)
                            if (-not $AsUTC) { throw 'Unexpected clock request.' }
                            [datetime]::new(2026, 8, 22, 0, 0, 0, [DateTimeKind]::Utc)
                        }
                        function script:Get-CopilotResumeCandidate { $script:PromptCandidates }
                        function script:Get-CopilotSession {
                            [CmdletBinding()]
                            param(
                                [switch]$All,
                                [string]$Id,
                                [string]$Repository,
                                [string]$Branch,
                                [string]$Cwd,
                                [string]$Summary,
                                [datetimeoffset]$UpdatedBefore,
                                [timespan]$OlderThan,
                                [switch]$SkipEventCount
                            )
                            if ($All) { return $script:PromptCandidates }
                            if ($Id) { return $script:PromptCandidates | Where-Object Id -CEQ $Id }
                            throw 'Unexpected session discovery.'
                        }
                        function script:Resolve-CopilotSessionPath {
                            [CmdletBinding()]
                            param([string]$Id)
                            if ($Id -cnotin $script:PromptCandidates.Id) { throw 'Unexpected session path access.' }
                            Join-Path $script:PromptScratch $Id
                        }
                        function script:Invoke-CopilotPromptTestEngine {
                            $script:NativeCalls.Add([pscustomobject]@{
                                Args = @($args | ForEach-Object { $_ })
                                Cwd = (Get-Location).Path
                            })
                            throw 'Native execution blocked by fixture.'
                        }
                        function script:git { throw 'Unexpected native git call.' }
                        function script:Read-Host { throw 'Unexpected Read-Host call.' }
                        function script:Out-GridView { throw 'Unexpected grid picker.' }
                        function script:Out-ConsoleGridView { throw 'Unexpected console grid picker.' }
                    } $Candidates $Scratch
                    $ErrorActionPreference = 'Continue'
                    $caught = $null
                    $output = @()
                    try { $output = @(& ([scriptblock]::Create($CommandText))) } catch { $caught = $_ }
                    [pscustomobject]@{
                        Output = $output
                        Error = $caught
                        NativeCalls = @(& $module { $script:NativeCalls.ToArray() })
                        Preference = $ErrorActionPreference
                        Location = (Get-Location).Path
                    }
                }.ToString()).AddArgument($repoRoot).AddArgument($TestDrive).
                    AddArgument($Candidates).AddArgument($Command.ToString())
                $result = @($pipeline.Invoke())
                if ($pipeline.Streams.Error.Count -gt 0) { throw ($pipeline.Streams.Error -join "`n") }
                if ($result.Count -ne 1) { throw 'Unexpected fixture result count.' }
                $result[0] | Add-Member -NotePropertyName HostUI -NotePropertyValue $hostStub.TestUI -PassThru
            } finally {
                $pipeline.Dispose()
                $runspace.Dispose()
            }
        }

        function New-CopilotPromptCandidates {
            param([int]$Count)

            foreach ($i in 1..$Count) {
                $candidate = $script:PromptCandidates[0].PSObject.Copy()
                $candidate.Id = "id-$i"
                $candidate.Name = $candidate.Summary = "Session $i"
                $candidate.UpdatedAt = $candidate.UpdatedAt.AddMinutes(-$i)
                $candidate
            }
        }

        function Get-CopilotNativeChoiceLabels {
            param($Choices)

            # Exercise PowerShell's own parser, not a test reimplementation.
            $helper = [psobject].Assembly.GetType('System.Management.Automation.Host.HostUIHelperMethods')
            $method = $helper.GetMethod('BuildHotkeysAndPlainLabels', [Reflection.BindingFlags]'Static,NonPublic')
            $arguments = [object[]]@($Choices, $null)
            $null = $method.Invoke($null, $arguments)
            for ($i = 0; $i -lt $Choices.Count; $i++) {
                [pscustomobject]@{ Key = $arguments[1][0, $i]; Label = $arguments[1][1, $i] }
            }
        }
    }

    BeforeEach {
        $script:PromptCandidates = @(
            [pscustomobject]@{
                PSTypeName = 'CopilotSession'; Id = 'recent-id'; Name = 'Same & name [x]; $(not-code)'
                Summary = 'Same & name [x]; $(not-code)'; Repository = 'owner/repo'; Branch = 'topic&branch'
                Cwd = $TestDrive; UpdatedAt = [datetimeoffset]'2026-08-20T11:00:00Z'; EventCount = 8
            }
            [pscustomobject]@{
                PSTypeName = 'CopilotSession'; Id = 'older-id'; Name = 'Same & name [x]; $(not-code)'
                Summary = 'Same & name [x]; $(not-code)'; Repository = 'owner/repo'; Branch = 'other'
                Cwd = $TestDrive; UpdatedAt = [datetimeoffset]'2026-08-19T11:00:00Z'; EventCount = 4
            }
        )
    }

    It 'uses a nonconsole native host with literal candidate help and no implicit default' {
        $result = Invoke-CopilotPromptCase -Answers 1 -Command { Get-CopilotLaunchPlan -Name 'new work' -Model 'gpt-5.4' }
        $result.Error | Should -BeNullOrEmpty
        $result.Output | Should -HaveCount 1
        $result.Output[0].PSObject.TypeNames | Should -Contain 'CopilotLaunchPlan'
        $result.Output[0].Args | Should -Contain 'older-id'
        $result.Output[0].Args | Should -Contain 'gpt-5.4'
        $result.Output[0].Args | Should -Not -Contain '--name'
        $result.HostUI.Calls | Should -HaveCount 1
        $call = $result.HostUI.Calls[0]
        $call.Caption | Should -Be 'Choose Copilot session'
        $call.Message | Should -Match 'current folder'
        $call.DefaultChoice | Should -Be -1
        $call.Choices.Label | Should -Be @(
            '&A - Same & name [x]; $(not-code) (topic&branch)'
            '&B - Same & name [x]; $(not-code) (other)'
            '&New session'
        )
        $call.Message | Should -Match 'Sessions 1-2 of 2 \(page 1 of 1\)'
        $call.Message | Should -Not -Match 'Same & name'
        foreach ($i in 0, 1) {
            foreach ($value in $script:PromptCandidates[$i].Id, $script:PromptCandidates[$i].Summary, $TestDrive, 'owner/repo') {
                $call.Choices[$i].HelpMessage | Should -Match ([regex]::Escape($value))
            }
        }
        $call.Choices[0].HelpMessage | Should -Match 'Branch: topic&branch'
        $call.Choices[0].HelpMessage | Should -Match 'Updated: 2026-08-20T11:00:00'
        $call.Choices[0].HelpMessage | Should -Match 'Events: 8'
        $result.HostUI.OtherInputCalls | Should -Be 0
        $result.NativeCalls | Should -HaveCount 0
    }

    It 'keeps every one of 120 candidates reachable as the exact original object' {
        $candidates = @(New-CopilotPromptCandidates -Count 120)
        foreach ($candidate in $candidates) { $candidate.Summary = 'Same & name' }
        $answers = @(foreach ($i in 0..119) {
            $page = [int][Math]::Floor($i / 22)
            if ($page -gt 0) {
                22
                for ($j = 1; $j -lt $page; $j++) { 23 }
            }
            $i % 22
        })
        $result = Invoke-CopilotPromptCase -Candidates $candidates -Answers $answers -Command {
            & (Get-Module Shmuelie.Copilot) {
                for ($i = 0; $i -lt $script:PromptCandidates.Count; $i++) {
                    $selected = Invoke-CopilotSessionPicker -Sessions $script:PromptCandidates
                    if (-not [object]::ReferenceEquals($selected, $script:PromptCandidates[$i])) {
                        throw "Incorrect mapping for candidate $i."
                    }
                    $selected.Id
                }
            }
        }
        $result.Error | Should -BeNullOrEmpty
        $result.Output | Should -Be $candidates.Id
        $result.HostUI.Calls | Should -HaveCount 390
        @($result.HostUI.Calls | Where-Object { $_.Choices.Count -gt 25 -or $_.DefaultChoice -ne -1 }) |
            Should -HaveCount 0
        $last = $result.HostUI.Calls[-1]
        $last.Message | Should -Match 'Sessions 111-120 of 120 \(page 6 of 6\)'
        $last.Choices[9].Label | Should -Be '&K - Same & name (topic&branch)'
        $last.Choices[9].HelpMessage | Should -Match '(?m)^Id: id-120$'
        $last.Choices[-1].Label | Should -Be '&Cancel'
        $result.NativeCalls | Should -HaveCount 0
        $result.HostUI.OtherInputCalls | Should -Be 0
    }

    It 'selects the last of <Count> sessions with complete bounded pages' -ForEach @(
        @{ Count = 9; Answers = @(8) }
        @{ Count = 10; Answers = @(9) }
        @{ Count = 22; Answers = @(21) }
        @{ Count = 23; Answers = @(22, 0) }
        @{ Count = 44; Answers = @(22, 21) }
        @{ Count = 45; Answers = @(22, 23, 0) }
        @{ Count = 120; Answers = @(22, 23, 23, 23, 23, 9) }
    ) {
        $candidates = @(New-CopilotPromptCandidates -Count $Count)
        $result = Invoke-CopilotPromptCase -Candidates $candidates -Answers $Answers -Command {
            Get-CopilotLaunchPlan -NoAutoResume
        }
        $result.Error | Should -BeNullOrEmpty
        $result.Output[0].Args | Should -Contain "id-$Count"
        $result.HostUI.Calls | Should -HaveCount $Answers.Count
        $expectedKeys = @([char[]]'ABDEFGHIJKLOQRSTUVWXYZ' | ForEach-Object { "$_" })
        for ($page = 0; $page -lt $result.HostUI.Calls.Count; $page++) {
            $call = $result.HostUI.Calls[$page]
            $start = 22 * $page
            $length = [Math]::Min(22, $Count - $start)
            $call.Message | Should -Match "Sessions $($start + 1)-$($start + $length) of $Count \(page $($page + 1) of $($Answers.Count)\)"
            $call.DefaultChoice | Should -Be -1
            $call.Choices[0].HelpMessage | Should -Match "(?m)^Id: id-$($start + 1)$"
            $call.Choices[$length - 1].HelpMessage | Should -Match "(?m)^Id: id-$($start + $length)$"
            $call.Choices[-1].Label | Should -Be '&New session'
            $labels = @(Get-CopilotNativeChoiceLabels -Choices $call.Choices)
            $labels[0..($length - 1)].Key | Should -Be $expectedKeys[0..($length - 1)]
            @($labels.Key | Select-Object -Unique) | Should -HaveCount $call.Choices.Count
            if ($page -gt 0) { $labels.Key | Should -Contain 'P' } else { $labels.Key | Should -Not -Contain 'P' }
            if ($page -lt $Answers.Count - 1) { $labels.Key | Should -Contain 'M' } else { $labels.Key | Should -Not -Contain 'M' }
            $call.Message | Should -Not -Match 'Session \d+'
        }
        $result.NativeCalls | Should -HaveCount 0
        $result.HostUI.OtherInputCalls | Should -Be 0
    }

    It 'restores original labels and mappings when navigating back across two pages' {
        $result = Invoke-CopilotPromptCase -Candidates @(New-CopilotPromptCandidates -Count 45) `
            -Answers 22, 23, 1, 22, 1 -Command { Get-CopilotLaunchPlan }
        $result.Error | Should -BeNullOrEmpty
        $result.Output[0].Args | Should -Contain 'id-2'
        $result.HostUI.Calls | Should -HaveCount 5
        $result.HostUI.Calls[0].Choices.Label | Should -Be $result.HostUI.Calls[4].Choices.Label
        $result.HostUI.Calls[1].Choices.Label | Should -Be $result.HostUI.Calls[3].Choices.Label
        $result.HostUI.Calls[4].Choices[1].HelpMessage | Should -Match '(?m)^Id: id-2$'
        $result.NativeCalls | Should -HaveCount 0
    }

    It 'disambiguates <Kind> across pages without shortening help or changing candidates' -ForEach @(
        @{ Kind = 'duplicates'; First = 'Shared & name'; Second = 'Shared & name'; Display = 'Shared & name' }
        @{ Kind = 'truncation collisions'; First = ('a' * 80) + 'first'; Second = ('a' * 80) + 'second'; Display = ('a' * 77) + '...' }
        @{ Kind = 'sanitization collisions'; First = "shared`tname"; Second = "shared`nname"; Display = 'shared name' }
        @{ Kind = 'unnamed sessions'; First = '(no summary)'; Second = '(no summary)'; Display = '(no summary)' }
    ) {
        $candidates = @(New-CopilotPromptCandidates -Count 23)
        $candidates[0].Summary = $First
        $candidates[22].Summary = $Second
        $candidates[0].Branch = 'first&branch'
        $candidates[22].Branch = 'second&branch'
        $result = Invoke-CopilotPromptCase -Candidates $candidates -Answers 22, 0 -Command {
            Get-CopilotLaunchPlan -IncludeUnnamed -NoAutoResume
        }
        $result.Error | Should -BeNullOrEmpty
        $result.Output[0].Args | Should -Contain 'id-23'
        $result.HostUI.Calls[0].Choices[0].Label | Should -BeExactly "&A - $Display (first&branch)"
        $result.HostUI.Calls[1].Choices[0].Label | Should -BeExactly "&A - $Display (second&branch)"
        $result.HostUI.Calls[0].Choices[1].Label | Should -BeExactly '&B - Session 2'
        $safeFirst = $First -replace '[\p{Cc}\p{Zl}\p{Zp}]', ' '
        $safeSecond = $Second -replace '[\p{Cc}\p{Zl}\p{Zp}]', ' '
        $result.HostUI.Calls[0].Choices[0].HelpMessage | Should -Match ([regex]::Escape("Name: $safeFirst`n"))
        $result.HostUI.Calls[1].Choices[0].HelpMessage | Should -Match ([regex]::Escape("Name: $safeSecond`n"))
        $candidates[0].Summary | Should -BeExactly $First
        $candidates[22].Summary | Should -BeExactly $Second
    }

    It 'reserves navigation and exit keys even when session names resemble actions' {
        $candidates = @(New-CopilotPromptCandidates -Count 45)
        foreach ($candidate in $candidates) {
            $candidate.Summary = '&Next &Previous &New &Cancel &? &&'
            $candidate.Branch = 'same&branch'
        }
        $result = Invoke-CopilotPromptCase -Candidates $candidates -Answers 22, 23, 0 -Command {
            Get-CopilotLaunchPlan
        }
        $result.Error | Should -BeNullOrEmpty
        $result.Output[0].Args | Should -Contain 'id-45'
        $expected = @(
            ,@('A', 'B', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'O', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z', 'M', 'N')
            ,@('A', 'B', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'O', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z', 'P', 'M', 'N')
            ,@('A', 'P', 'N')
        )
        foreach ($page in 0..2) {
            $nativeLabels = @(Get-CopilotNativeChoiceLabels -Choices $result.HostUI.Calls[$page].Choices)
            $nativeLabels.Key | Should -Be $expected[$page]
            $nativeLabels[0].Label | Should -BeExactly 'A - &Next &Previous &New &Cancel &? && (same&branch)'
        }
    }

    It 'keeps Cancel and New session available on the <Page> page' -ForEach @(
        @{ Page = 'first'; Answers = @(23) }
        @{ Page = 'middle'; Answers = @(22, 24) }
        @{ Page = 'last'; Answers = @(22, 23, 2) }
    ) {
        $candidates = @(New-CopilotPromptCandidates -Count 45)
        $cancel = Invoke-CopilotPromptCase -Candidates $candidates -Answers $Answers -Command {
            Select-CopilotSession -Confirm:$false
        }
        $cancel.Error | Should -BeNullOrEmpty
        $cancel.Output | Should -HaveCount 0
        $cancel.NativeCalls | Should -HaveCount 0
        $cancel.HostUI.Calls | Should -HaveCount $Answers.Count
        $cancel.HostUI.Calls[-1].Choices[-1].Label | Should -Be '&Cancel'
        $fresh = Invoke-CopilotPromptCase -Candidates $candidates -Answers $Answers -Command {
            Start-Copilot -PassThru -Name 'new work'
        }
        $fresh.Error | Should -BeNullOrEmpty
        $fresh.Output[0].Args | Should -Not -Contain '--resume'
        $fresh.Output[0].Args | Should -Contain 'new work'
        $fresh.NativeCalls | Should -HaveCount 0
        $fresh.HostUI.Calls | Should -HaveCount $Answers.Count
        $fresh.HostUI.Calls[-1].Choices[-1].Label | Should -Be '&New session'
    }

    It 'resumes a later global page in the exact selected workspace' {
        $candidates = @(New-CopilotPromptCandidates -Count 45)
        $workspace = Join-Path $TestDrive 'last-page-workspace'
        $null = New-Item -ItemType Directory -Path $workspace
        $candidates[44].Cwd = $workspace
        $result = Invoke-CopilotPromptCase -Candidates $candidates -Answers 22, 23, 0 -Command {
            Select-CopilotSession -Confirm:$false
        }
        $result.Error.Exception.Message | Should -Be 'Native execution blocked by fixture.'
        $result.NativeCalls | Should -HaveCount 1
        $result.NativeCalls[0].Args | Should -Contain 'id-45'
        $result.NativeCalls[0].Cwd | Should -Be $workspace
        $result.Location | Should -Be $TestDrive
        $result.HostUI.Calls | Should -HaveCount 3
    }

    It 'keeps standard confirmation separate from pagination for <Kind>' -ForEach @(
        @{
            Kind = 'approved launch'; Answers = @(0, 22, 23, 0); NativeCount = 1
            Command = { Start-Copilot -Confirm }
        }
        @{
            Kind = 'declined global resume'; Answers = @(22, 23, 0, 2); NativeCount = 0
            Command = { Select-CopilotSession -Confirm }
        }
    ) {
        $result = Invoke-CopilotPromptCase -Candidates @(New-CopilotPromptCandidates -Count 45) `
            -Answers $Answers -Command $Command
        $result.HostUI.Calls | Should -HaveCount 4
        $confirmation = @($result.HostUI.Calls | Where-Object { $_.Choices.Label -contains '&Yes' })
        $confirmation | Should -HaveCount 1
        $result.NativeCalls | Should -HaveCount $NativeCount
        if ($NativeCount) {
            $result.Error.Exception.Message | Should -Be 'Native execution blocked by fixture.'
            $result.NativeCalls[0].Args | Should -Contain 'id-45'
        } else {
            $result.Error | Should -BeNullOrEmpty
        }
    }

    It 'does not paginate candidates passed to an explicit selector' {
        $result = Invoke-CopilotPromptCase -Candidates @(New-CopilotPromptCandidates -Count 120) -Command {
            Start-Copilot -PassThru -SessionSelector {
                param([object[]]$Sessions)
                if ($Sessions.Count -ne 120) { throw 'Incomplete selector input.' }
                $Sessions[119]
            }
        }
        $result.Error | Should -BeNullOrEmpty
        $result.Output[0].Args | Should -Contain 'id-120'
        $result.HostUI.Calls | Should -HaveCount 0
        $result.NativeCalls | Should -HaveCount 0
    }

    It 'rejects an invalid response after navigation: <Label>' -ForEach @(
        @{ Label = 'middle page upper bound'; Answers = @(22, 25) }
        @{ Label = 'last page upper bound'; Answers = @(22, 23, 3) }
        @{ Label = 'negative index'; Answers = @(22, 23, -1) }
        @{ Label = 'maximum index'; Answers = @(22, 23, [int]::MaxValue) }
    ) {
        foreach ($command in @(
            { Start-Copilot -Confirm:$false -ErrorAction Continue },
            { Select-CopilotSession -Confirm:$false -ErrorAction Continue }
        )) {
            $result = Invoke-CopilotPromptCase -Candidates @(New-CopilotPromptCandidates -Count 45) `
                -Answers $Answers -Command $command
            $result.Error.Exception.Message | Should -Match 'invalid session choice'
            $result.HostUI.Calls | Should -HaveCount $Answers.Count
            $result.Output | Should -HaveCount 0
            $result.NativeCalls | Should -HaveCount 0
            $result.Preference | Should -Be 'Continue'
        }
    }

    It 'fails closed after navigation when the host <Kind>' -ForEach @(
        @{ Kind = 'does not support input'; Failure = [NotSupportedException]::new('No later-page input.'); After = 1; Answers = @(22) }
        @{ Kind = 'cancels'; Failure = [OperationCanceledException]::new('Later-page cancellation.'); After = 2; Answers = @(22, 23) }
        @{ Kind = 'reaches EOF'; Failure = [IO.EndOfStreamException]::new('Later-page EOF.'); After = 2; Answers = @(22, 23) }
    ) {
        foreach ($command in @(
            { Start-Copilot -Confirm:$false -ErrorAction Continue },
            { Select-CopilotSession -Confirm:$false -ErrorAction Continue }
        )) {
            $result = Invoke-CopilotPromptCase -Candidates @(New-CopilotPromptCandidates -Count 45) `
                -Answers $Answers -Failure $Failure -FailureAfterCalls $After -Command $command
            $result.Error.Exception.Message | Should -Match 'PromptForChoice.*SessionSelector'
            $result.Error.Exception.ToString() | Should -Match ([regex]::Escape($Failure.Message))
            $result.HostUI.Calls | Should -HaveCount ($After + 1)
            $result.Output | Should -HaveCount 0
            $result.NativeCalls | Should -HaveCount 0
            $result.Preference | Should -Be 'Continue'
        }
    }

    It 'shows normalized names with the <Kind> <Length>-text-element boundary in actual labels' -ForEach @(
        foreach ($elementCase in @(
            @{ Kind = 'ASCII'; Element = 'a' }
            @{ Kind = 'ordinary Unicode'; Element = "`u{5B57}" }
            @{ Kind = 'astral'; Element = "`u{1F680}" }
            @{ Kind = 'combining'; Element = "e`u{0301}" }
            @{ Kind = 'joined emoji'; Element = "`u{1F469}`u{200D}`u{1F4BB}" }
        )) {
            foreach ($length in 79, 80, 81) {
                @{ Kind = $elementCase.Kind; Element = $elementCase.Element; Length = $length }
            }
        }
    ) {
        $candidate = $script:PromptCandidates[0]
        $candidate.Name = 'Not the normalized display name'
        $candidate.Summary = $Element * $Length
        $candidate.Branch = 'not-needed-for-unique-name'
        $expected = if ($Length -gt 80) { ($Element * 77) + '...' } else { $candidate.Summary }
        $result = Invoke-CopilotPromptCase -Candidates @($candidate) -Answers 0 -Command {
            Get-CopilotLaunchPlan -NoAutoResume
        }
        $result.Error | Should -BeNullOrEmpty
        $call = $result.HostUI.Calls[0]
        $call.Choices[0].Label | Should -BeExactly "&A - $expected"
        [System.Globalization.StringInfo]::new($call.Choices[0].Label.Substring(5)).LengthInTextElements |
            Should -Be ([Math]::Min($Length, 80))
        $call.Choices[0].Label | Should -Not -Match 'not-needed-for-unique-name|Not the normalized display name'
        $call.Message | Should -Not -Match ([regex]::Escape($expected))
        $call.Choices[0].HelpMessage | Should -Match ([regex]::Escape("Name: $($candidate.Summary)`n"))
        $call.Choices[0].HelpMessage | Should -Match 'Branch: not-needed-for-unique-name'
        $result.Output[0].Args | Should -Contain $candidate.Id
    }

    It 'appends branches only for final duplicated names including <Kind>' -ForEach @(
        @{ Kind = 'exact duplicates'; First = 'shared'; Second = 'shared'; Display = 'shared' }
        @{ Kind = 'truncation collisions'; First = ('a' * 80) + 'first'; Second = ('a' * 80) + 'second'; Display = ('a' * 77) + '...' }
        @{ Kind = 'sanitization collisions'; First = "shared`tname"; Second = "shared`nname"; Display = 'shared name' }
    ) {
        $script:PromptCandidates[0].Summary = $First
        $script:PromptCandidates[1].Summary = $Second
        $script:PromptCandidates[0].Branch = 'first-branch'
        $script:PromptCandidates[1].Branch = 'second-branch'
        $unique = $script:PromptCandidates[0].PSObject.Copy()
        $unique.Id = 'unique-id'; $unique.Summary = 'unique'; $unique.Branch = 'hidden-branch'
        $result = Invoke-CopilotPromptCase -Candidates @($script:PromptCandidates + $unique) -Answers 1 -Command {
            Get-CopilotLaunchPlan
        }
        $result.Error | Should -BeNullOrEmpty
        $labels = $result.HostUI.Calls[0].Choices[0..2].Label
        $labels | Should -Be @("&A - $Display (first-branch)", "&B - $Display (second-branch)", '&D - unique')
        $labels -join "`n" | Should -Not -Match 'hidden-branch'
        $result.Output[0].Args | Should -Contain 'older-id'
        $result.HostUI.Calls[0].Choices[1].HelpMessage | Should -Match 'Id: older-id'
    }

    It 'keeps identical or unavailable branches disambiguated by keys and full help' {
        $branches = @('same-branch', 'same-branch', $null, '', '   ', "`t`e")
        $candidates = @(for ($i = 0; $i -lt $branches.Count; $i++) {
            $candidate = $script:PromptCandidates[0].PSObject.Copy()
            $candidate.Id = "duplicate-$i"
            $candidate.Summary = 'same'
            $candidate.Branch = $branches[$i]
            $candidate
        })
        $result = Invoke-CopilotPromptCase -Candidates $candidates -Answers 4 -Command { Get-CopilotLaunchPlan }
        $result.Error | Should -BeNullOrEmpty
        $result.HostUI.Calls[0].Choices[0..5].Label | Should -Be @(
            '&A - same (same-branch)', '&B - same (same-branch)', '&D - same', '&E - same', '&F - same', '&G - same'
        )
        $result.Output[0].Args | Should -Contain 'duplicate-4'
        foreach ($i in 0..5) {
            $result.HostUI.Calls[0].Choices[$i].HelpMessage | Should -Match "Id: duplicate-$i"
        }
    }

    It 'treats names that remain distinct after truncation as unique' {
        $script:PromptCandidates[0].Summary = ('a' * 80) + 'one'
        $script:PromptCandidates[1].Summary = ('b' * 80) + 'two'
        $result = Invoke-CopilotPromptCase -Answers 0 -Command { Get-CopilotLaunchPlan }
        $result.Error | Should -BeNullOrEmpty
        $labels = $result.HostUI.Calls[0].Choices[0..1].Label
        $labels | Should -Be @("&A - $('a' * 77)...", "&B - $('b' * 77)...")
        $labels -join "`n" | Should -Not -Match 'topic&branch|\(other\)'
    }

    It 'sanitizes terminal controls in names and branches but preserves Unicode and ampersands' {
        $name = "A&B`u{201C}quotes`u{201D}`u{5B57}`u{1F680}e`u{0301}`0`t`r`n`e[31m`a`b`u{007F}`u{0085}`u{009B}31m`u{2028}`u{2029}"
        $safeName = "A&B`u{201C}quotes`u{201D}`u{5B57}`u{1F680}e`u{0301}" + (' ' * 5) + '[31m' + (' ' * 5) + '31m' + (' ' * 2)
        $branch = "feature&`u{5B57}`e]0;title`a`tbranch"
        $safeBranch = "feature&`u{5B57} ]0;title  branch"
        foreach ($candidate in $script:PromptCandidates) {
            $candidate.Summary = $name
            $candidate.Branch = $branch
        }
        $result = Invoke-CopilotPromptCase -Answers 1 -Command { Get-CopilotLaunchPlan }
        $result.Error | Should -BeNullOrEmpty
        $call = $result.HostUI.Calls[0]
        $labels = $call.Choices[0..1].Label
        $labels | Should -Be @("&A - $safeName ($safeBranch)", "&B - $safeName ($safeBranch)")
        foreach ($label in $labels) { $label | Should -Not -Match '[\p{Cc}\p{Zl}\p{Zp}]' }
        foreach ($choice in $call.Choices[0..1]) {
            $choice.HelpMessage | Should -Match ([regex]::Escape("Name: $safeName`n"))
            $choice.HelpMessage | Should -Match ([regex]::Escape("Branch: $safeBranch`n"))
            ($choice.HelpMessage -replace "`n", '') | Should -Not -Match '[\p{Cc}\p{Zl}\p{Zp}]'
        }
        $nativeLabels = @(Get-CopilotNativeChoiceLabels -Choices $call.Choices)
        $nativeLabels.Key | Should -Be @('A', 'B', 'N')
        $nativeLabels[0].Label | Should -BeExactly "A - $safeName ($safeBranch)"
        $nativeLabels[1].Label | Should -BeExactly "B - $safeName ($safeBranch)"
        $script:PromptCandidates[0].Summary | Should -BeExactly $name
        $script:PromptCandidates[1].Branch | Should -BeExactly $branch
        $result.Output[0].Args | Should -Contain 'older-id'
    }

    It 'keeps global Cancel distinct from launch New session' {
        $cancel = Invoke-CopilotPromptCase -Answers 2 -Command { Select-CopilotSession -Confirm:$false }
        $cancel.Error | Should -BeNullOrEmpty
        $cancel.Output | Should -HaveCount 0
        $cancel.NativeCalls | Should -HaveCount 0
        $cancel.HostUI.Calls[0].Caption | Should -Be 'Select Copilot session to resume'
        $cancel.HostUI.Calls[0].Choices[2].Label | Should -Be '&Cancel'
        $fresh = Invoke-CopilotPromptCase -Answers 2 -Command { Start-Copilot -PassThru -Name 'new work' }
        $fresh.Error | Should -BeNullOrEmpty
        $fresh.Output[0].Args | Should -Not -Contain '--resume'
        $fresh.Output[0].Args | Should -Contain 'new work'
        $fresh.NativeCalls | Should -HaveCount 0
    }

    It 'filters and sorts global candidates then resumes the exact choice from its Cwd' {
        $workspace = Join-Path $TestDrive 'selected-workspace'
        $null = New-Item -ItemType Directory -Path $workspace -Force
        $script:PromptCandidates[1].Cwd = $workspace
        $excluded = $script:PromptCandidates[0].PSObject.Copy()
        $excluded.Id = 'excluded'; $excluded.Repository = 'other/repo'
        $result = Invoke-CopilotPromptCase -Candidates @($script:PromptCandidates[1], $excluded, $script:PromptCandidates[0]) -Answers 1 -Command {
            Select-CopilotSession -Id '*-id' -Repository 'OWNER/*' -Branch '*' -Cwd '*' -Summary 'Same*' `
                -UpdatedBefore '2026-08-21T00:00:00Z' -OlderThan ([timespan]::FromDays(1)) -First 2 `
                -Prompt 'continue' -RemainingArgs '--model', 'gpt-5.4' -Confirm:$false
        }
        $result.Error.Exception.Message | Should -Be 'Native execution blocked by fixture.'
        $result.NativeCalls | Should -HaveCount 1
        $result.NativeCalls[0].Args | Should -Contain 'older-id'
        $result.NativeCalls[0].Args | Should -Contain 'continue'
        $result.NativeCalls[0].Args | Should -Contain 'gpt-5.4'
        $result.NativeCalls[0].Cwd | Should -Be $workspace
        $result.Location | Should -Be $TestDrive
        $result.HostUI.Calls[0].Choices[0].HelpMessage | Should -Match 'Id: recent-id'
        $result.HostUI.Calls[0].Choices | Should -HaveCount 3
    }

    It 'rejects invalid host response <Answer> without output or execution under Continue' -ForEach @(
        @{ Answer = -1 }, @{ Answer = -2 }, @{ Answer = 3 }, @{ Answer = [int]::MaxValue }
    ) {
        foreach ($command in @(
            { Start-Copilot -Confirm:$false -ErrorAction Continue },
            { Select-CopilotSession -Confirm:$false -ErrorAction Continue }
        )) {
            $result = Invoke-CopilotPromptCase -Answers $Answer -Command $command
            $result.Error.Exception.Message | Should -Match 'invalid session choice'
            $result.Output | Should -HaveCount 0
            $result.NativeCalls | Should -HaveCount 0
            $result.HostUI.Calls | Should -HaveCount 1
            $result.Preference | Should -Be 'Continue'
        }
    }

    It 'preserves underlying host <Kind> failures and offers explicit alternatives' -ForEach @(
        @{ Kind = 'unsupported'; Failure = [NotSupportedException]::new('Host cannot prompt.') }
        @{ Kind = 'unimplemented'; Failure = [NotImplementedException]::new('Method not implemented.') }
        @{ Kind = 'EOF'; Failure = [IO.EndOfStreamException]::new('Input ended.') }
    ) {
        foreach ($command in @({ Start-Copilot -Confirm:$false }, { Select-CopilotSession -Confirm:$false })) {
            $result = Invoke-CopilotPromptCase -Failure $Failure -Command $command
            $result.Error.Exception.Message | Should -Match 'PromptForChoice.*SessionSelector'
            $result.Error.Exception.ToString() | Should -Match ([regex]::Escape($Failure.Message))
            $result.Error.Exception.InnerException | Should -Not -BeNullOrEmpty
            $result.NativeCalls | Should -HaveCount 0
            $result.Output | Should -HaveCount 0
            $result.HostUI.Calls | Should -HaveCount 1
        }
    }

    It 'fails closed when input is unavailable' {
        $result = Invoke-CopilotPromptCase -Command { Start-Copilot -Confirm:$false }
        $result.Error.Exception.Message | Should -Match 'No prompt input is available'
        $result.Output | Should -HaveCount 0
        $result.NativeCalls | Should -HaveCount 0
    }

    It 'fails closed when the host has no user interface' {
        $result = Invoke-CopilotPromptCase -MissingUI -Command { Start-Copilot -Confirm:$false }
        $result.Error | Should -Not -BeNullOrEmpty
        $result.Output | Should -HaveCount 0
        $result.NativeCalls | Should -HaveCount 0
    }

    It 'has no prompt for zero candidates and preserves the global no-match error' {
        $launch = Invoke-CopilotPromptCase -Candidates @() -Command {
            Get-CopilotLaunchPlan -NoAutoResume -SessionSelector { throw 'Unexpected selector.' }
        }
        $launch.Error | Should -BeNullOrEmpty
        $launch.Output[0].Args | Should -Not -Contain '--resume'
        $launch.HostUI.Calls | Should -HaveCount 0
        $globalSelection = Invoke-CopilotPromptCase -Candidates @() -Command {
            Select-CopilotSession -SessionSelector { throw 'Unexpected selector.' } -ErrorAction Stop
        }
        $globalSelection.Error.Exception.Message | Should -Match 'No Copilot sessions matched'
        $globalSelection.HostUI.Calls | Should -HaveCount 0
        $globalSelection.NativeCalls | Should -HaveCount 0
    }

    It 'preserves empty metadata and all-unnamed candidates in native help' {
        foreach ($candidate in $script:PromptCandidates) {
            $candidate.Summary = '(no summary)'
            $candidate.Name = $null
            $candidate.UpdatedAt = $null
            $candidate.Repository = $null
            $candidate.Branch = $null
            $candidate.EventCount = $null
        }
        $result = Invoke-CopilotPromptCase -Answers 1 -Command { Get-CopilotLaunchPlan }
        $result.Error | Should -BeNullOrEmpty
        $result.Output[0].Args | Should -Contain 'older-id'
        $result.HostUI.Calls[0].Choices | Should -HaveCount 3
        $result.HostUI.Calls[0].Choices[0].HelpMessage | Should -Match 'Updated: \(unknown\)'
        $result.HostUI.Calls[0].Choices[0].Label | Should -Be '&A - (no summary)'
        $result.HostUI.Calls[0].Choices[1].Label | Should -Be '&B - (no summary)'
    }

    It 'bypasses host prompting with <Label>' -ForEach @(
        @{ Label = 'NoResume'; Command = { Get-CopilotLaunchPlan -NoResume } }
        @{ Label = 'ResumeLatest'; Command = { Get-CopilotLaunchPlan -ResumeLatest } }
        @{ Label = 'explicit resume'; Command = { Get-CopilotLaunchPlan -ResumeSession 'explicit' } }
        @{ Label = 'SessionId'; Command = { Get-CopilotLaunchPlan -SessionId 'assigned' } }
        @{ Label = 'DeferResume'; Command = { Get-CopilotLaunchPlan -DeferResume } }
        @{ Label = 'help'; Command = { Get-CopilotLaunchPlan -Prompt help } }
        @{ Label = 'update'; Command = { Get-CopilotLaunchPlan -Prompt update } }
    ) {
        $result = Invoke-CopilotPromptCase -Command $Command
        $result.Error | Should -BeNullOrEmpty
        $result.Output | Should -HaveCount 1
        $result.HostUI.Calls | Should -HaveCount 0
        $result.NativeCalls | Should -HaveCount 0
    }

    It 'auto-resumes a single session but NoAutoResume forces the host even for one' {
        $single = @($script:PromptCandidates[0])
        $auto = Invoke-CopilotPromptCase -Candidates $single -Command { Get-CopilotLaunchPlan }
        $auto.Output[0].Args | Should -Contain 'recent-id'
        $auto.HostUI.Calls | Should -HaveCount 0
        $forced = Invoke-CopilotPromptCase -Candidates $single -Answers 1 -Command { Get-CopilotLaunchPlan -NoAutoResume }
        $forced.Error | Should -BeNullOrEmpty
        $forced.Output[0].Args | Should -Not -Contain '--resume'
        $forced.HostUI.Calls[0].Choices | Should -HaveCount 2
    }

    It 'preserves lone-named preference and IncludeUnnamed picker filtering' {
        $script:PromptCandidates[0].Summary = '(no summary)'
        $auto = Invoke-CopilotPromptCase -Command { Get-CopilotLaunchPlan -IncludeUnnamed }
        $auto.Output[0].Args | Should -Contain 'older-id'
        $auto.HostUI.Calls | Should -HaveCount 0
        $filtered = Invoke-CopilotPromptCase -Answers 0 -Command { Get-CopilotLaunchPlan -NoAutoResume }
        $filtered.Output[0].Args | Should -Contain 'older-id'
        $filtered.HostUI.Calls[0].Choices | Should -HaveCount 2
        $all = Invoke-CopilotPromptCase -Answers 0 -Command { Get-CopilotLaunchPlan -NoAutoResume -IncludeUnnamed }
        $all.Output[0].Args | Should -Contain 'recent-id'
        $all.HostUI.Calls[0].Choices | Should -HaveCount 3
    }

    It 'skips the host for First and exact single-match selection' {
        foreach ($command in @(
            { Select-CopilotSession -First 1 -StayInDirectory -Confirm:$false },
            { Select-CopilotSession -Id 'recent-id' -StayInDirectory -Confirm:$false }
        )) {
            $result = Invoke-CopilotPromptCase -Command $command
            $result.Error.Exception.Message | Should -Be 'Native execution blocked by fixture.'
            $result.NativeCalls[0].Args | Should -Contain 'recent-id'
            $result.HostUI.Calls | Should -HaveCount 0
        }
    }

    It 'never prompts or executes for WhatIf' {
        foreach ($command in @(
            { Start-Copilot -NoAutoResume -WhatIf },
            { Start-Copilot -NoAutoResume -PassThru -WhatIf },
            { Select-CopilotSession -First 1 -WhatIf },
            { Select-CopilotSession -WhatIf -ErrorAction Stop },
            { Start-Copilot -WhatIf -NoAutoResume -SessionSelector { throw 'Unexpected selector.' } },
            { Select-CopilotSession -WhatIf -First 1 -SessionSelector { throw 'Unexpected selector.' } }
        )) {
            $result = Invoke-CopilotPromptCase -Command $command
            $result.HostUI.Calls | Should -HaveCount 0
            $result.NativeCalls | Should -HaveCount 0
            if ($result.Error) {
                $result.Error.Exception.Message | Should -Match '^Multiple Copilot sessions matched'
            }
        }
    }

    It 'keeps the native choice helper private and public confirmation metadata unchanged' {
        $module = Get-Module Shmuelie.Copilot
        $module.ExportedFunctions.Keys | Should -Not -Contain 'Invoke-CopilotSessionChoice'
        $module.ExportedFunctions.Keys | Should -Not -Contain 'ConvertTo-CopilotSessionDisplayText'
        foreach ($name in 'Start-Copilot', 'Select-CopilotSession') {
            $command = $module.ExportedFunctions[$name]
            $binding = $command.ScriptBlock.Attributes |
                Where-Object { $_ -is [System.Management.Automation.CmdletBindingAttribute] }
            $binding.SupportsShouldProcess | Should -BeTrue
            $binding.ConfirmImpact | Should -Be 'Medium'
            $command.Parameters.Keys | Should -Contain 'Confirm'
            $command.Parameters.Keys | Should -Contain 'WhatIf'
            $command.Parameters.Keys | Should -Contain 'SessionSelector'
        }
    }

    It 'keeps caller selectors and canonical identity without using the host' {
        $result = Invoke-CopilotPromptCase -Command {
            Start-Copilot -PassThru -SessionSelector {
                param([object[]]$Sessions)
                if ($args.Count -ne 0 -or $Sessions.Count -ne 2) { throw 'Invalid callback input.' }
                $Sessions[1].Cwd = 'not-the-original-path'
                $Sessions[1]
            }
        }
        $result.Error | Should -BeNullOrEmpty
        $result.Output[0].Args | Should -Contain 'older-id'
        $result.HostUI.Calls | Should -HaveCount 0
        $result.NativeCalls | Should -HaveCount 0
        $cancel = Invoke-CopilotPromptCase -Command { Select-CopilotSession -SessionSelector { $null } -Confirm:$false }
        $cancel.Error | Should -BeNullOrEmpty
        $cancel.Output | Should -HaveCount 0
        $cancel.NativeCalls | Should -HaveCount 0
        $cancel.HostUI.Calls | Should -HaveCount 0
    }

    It 'retains canonical resume metadata when a custom selector changes its copy' {
        $result = Invoke-CopilotPromptCase -Command {
            Select-CopilotSession -SessionSelector {
                param($Sessions)
                $Sessions[1].Cwd = 'not-an-existing-workspace'
                $Sessions[1].PSObject.Copy()
            } -Confirm:$false
        }
        $result.Error.Exception.Message | Should -Be 'Native execution blocked by fixture.'
        $result.NativeCalls | Should -HaveCount 1
        $result.NativeCalls[0].Args | Should -Contain 'older-id'
        $result.NativeCalls[0].Cwd | Should -Be $TestDrive
        $result.HostUI.Calls | Should -HaveCount 0
    }

    It 'retains custom-selector new-session semantics for null and no output' {
        foreach ($command in @(
            { Start-Copilot -PassThru -Name 'new work' -SessionSelector { $null } },
            { Get-CopilotLaunchPlan -Name 'new work' -SessionSelector {} }
        )) {
            $result = Invoke-CopilotPromptCase -Command $command
            $result.Error | Should -BeNullOrEmpty
            $result.Output[0].Args | Should -Not -Contain '--resume'
            $result.Output[0].Args | Should -Contain 'new work'
            $result.HostUI.Calls | Should -HaveCount 0
            $result.NativeCalls | Should -HaveCount 0
        }
    }

    It 'retains selector contract rejection without host fallback for <Label>' -ForEach @(
        @{ Label = 'extra output'; Selector = "param(`$Sessions) 'extra'; `$Sessions[0]" }
        @{ Label = 'noncandidate'; Selector = "param(`$Sessions) `$Sessions[0].Id = 'OTHER'; `$Sessions[0]" }
        @{ Label = 'case-mismatched identity'; Selector = "param(`$Sessions) `$Sessions[0].Id = 'RECENT-ID'; `$Sessions[0]" }
        @{ Label = 'multiple candidates'; Selector = "param(`$Sessions) `$Sessions" }
        @{ Label = 'untyped result'; Selector = "param(`$Sessions) [pscustomobject]@{ Id = `$Sessions[0].Id }" }
        @{ Label = 'throw'; Selector = "throw 'selector failure'" }
        @{ Label = 'error'; Selector = "param(`$Sessions) Write-Error 'selector failure' -ErrorAction Continue; `$Sessions[0]" }
    ) {
        foreach ($entry in 'Start-Copilot', 'Select-CopilotSession') {
            $command = [scriptblock]::Create("$entry -SessionSelector { $Selector } -Confirm:`$false")
            $result = Invoke-CopilotPromptCase -Command $command
            $result.Error | Should -Not -BeNullOrEmpty
            $result.Output | Should -HaveCount 0
            $result.HostUI.Calls | Should -HaveCount 0
            $result.NativeCalls | Should -HaveCount 0
        }
    }

    It 'leaves standard confirmation to ShouldProcess with <Label>' -ForEach @(
        @{ Label = 'explicit Confirm'; Command = { Start-Copilot -Confirm }; Answers = @(2); ExpectedCalls = 1; NativeCount = 0 }
        @{ Label = 'ConfirmPreference'; Command = { $global:ConfirmPreference = 'Medium'; Start-Copilot }; Answers = @(2); ExpectedCalls = 1; NativeCount = 0 }
        @{ Label = 'approved launch'; Command = { Start-Copilot -Confirm }; Answers = @(0, 1); ExpectedCalls = 2; NativeCount = 1 }
        @{ Label = 'selected but declined resume'; Command = { Select-CopilotSession -Confirm }; Answers = @(1, 2); ExpectedCalls = 2; NativeCount = 0 }
    ) {
        $result = Invoke-CopilotPromptCase -Answers $Answers -Command $Command
        $result.HostUI.Calls | Should -HaveCount $ExpectedCalls
        $result.NativeCalls | Should -HaveCount $NativeCount
        if ($NativeCount) {
            $result.Error.Exception.Message | Should -Be 'Native execution blocked by fixture.'
            $result.NativeCalls[0].Args | Should -Contain 'older-id'
        } else {
            $result.Error | Should -BeNullOrEmpty
        }
        $confirmation = @($result.HostUI.Calls | Where-Object { $_.Choices.Label -contains '&Yes' })
        $confirmation | Should -HaveCount 1
        $confirmation[0].Choices.Label | Should -Contain '&No'
        $confirmation[0].Message | Should -Match 'Execute|Resume Copilot'
    }

    It 'restores ChangeDir after host <Label> in both planning entrypoints' -ForEach @(
        @{ Label = 'new session'; Answers = @(2); Failure = $null; ExpectedError = $false }
        @{ Label = 'invalid choice'; Answers = @(-1); Failure = $null; ExpectedError = $true }
        @{ Label = 'unavailable input'; Answers = @(); Failure = $null; ExpectedError = $true }
        @{ Label = 'cancellation'; Answers = @(); Failure = [OperationCanceledException]::new('Synthetic cancellation.'); ExpectedError = $true }
    ) {
        foreach ($command in @(
            {
                $destination = Join-Path $Scratch 'child [folder]'
                $null = [IO.Directory]::CreateDirectory($destination)
                Get-CopilotLaunchPlan -C 'child [folder]' -NoAutoResume -ErrorAction Continue
            },
            {
                $destination = Join-Path $Scratch 'child [folder]'
                $null = [IO.Directory]::CreateDirectory($destination)
                Start-Copilot -PassThru -C 'child [folder]' -NoAutoResume -ErrorAction Continue
            }
        )) {
            $result = Invoke-CopilotPromptCase -Command $command -Answers $Answers -Failure $Failure
            $result.Location | Should -Be $TestDrive
            $result.NativeCalls | Should -HaveCount 0
            $result.HostUI.Calls | Should -HaveCount 1
            $result.HostUI.OtherInputCalls | Should -Be 0
            if ($ExpectedError) {
                $result.Error | Should -Not -BeNullOrEmpty
                $result.Output | Should -HaveCount 0
            } else {
                $result.Error | Should -BeNullOrEmpty
                $result.Output[0].Args | Should -Not -Contain '--resume'
                $result.Output[0].Args[[array]::IndexOf($result.Output[0].Args, '-C') + 1] |
                    Should -Be (Join-Path $TestDrive 'child [folder]')
            }
        }
    }

    It 'restores ChangeDir around <Label> confirmation and replanning' -ForEach @(
        @{ Label = 'declined'; Answers = @(2); ExpectedCalls = 1; NativeCount = 0 }
        @{ Label = 'approved'; Answers = @(0, 1); ExpectedCalls = 2; NativeCount = 1 }
    ) {
        $result = Invoke-CopilotPromptCase -Answers $Answers -Command {
            $destination = Join-Path $Scratch 'child [folder]'
            $null = [IO.Directory]::CreateDirectory($destination)
            Start-Copilot -C 'child [folder]' -Confirm
        }
        $result.Location | Should -Be $TestDrive
        $result.HostUI.Calls | Should -HaveCount $ExpectedCalls
        $result.HostUI.Calls[0].Choices.Label | Should -Contain '&Yes'
        $result.NativeCalls | Should -HaveCount $NativeCount
        if ($NativeCount) {
            $result.Error.Exception.Message | Should -Be 'Native execution blocked by fixture.'
            $result.NativeCalls[0].Cwd | Should -Be $TestDrive
            $result.NativeCalls[0].Args | Should -Contain 'older-id'
            $result.NativeCalls[0].Args[[array]::IndexOf($result.NativeCalls[0].Args, '-C') + 1] |
                Should -Be (Join-Path $TestDrive 'child [folder]')
        } else {
            $result.Error | Should -BeNullOrEmpty
        }
    }
}

Describe 'Copilot ConsoleHost key acceptance' -Tag 'NativeHostSelection' {
    BeforeAll {
        function Invoke-CopilotConsoleCase {
            param(
                [hashtable]$Case,
                [string[]]$InputLines
            )

            $casePath = Join-Path $TestDrive "$([guid]::NewGuid()).case.json"
            $resultPath = Join-Path $TestDrive "$([guid]::NewGuid()).result.json"
            $Case | ConvertTo-Json | Set-Content -LiteralPath $casePath -Encoding utf8
            $start = [Diagnostics.ProcessStartInfo]::new()
            $start.FileName = Join-Path $PSHOME $(if ($IsWindows) { 'pwsh.exe' } else { 'pwsh' })
            $start.UseShellExecute = $false
            $start.CreateNoWindow = $true
            $start.RedirectStandardInput = $true
            $start.RedirectStandardOutput = $true
            $start.RedirectStandardError = $true
            $start.StandardInputEncoding = [Text.UTF8Encoding]::new($false)
            $start.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
            foreach ($argument in @(
                '-NoLogo', '-NoProfile', '-File',
                (Join-Path $repoRoot 'tests' 'fixtures' 'Invoke-CopilotNativePrompt.ps1'),
                '-CasePath', $casePath, '-ResultPath', $resultPath
            )) {
                $start.ArgumentList.Add($argument)
            }
            $process = [Diagnostics.Process]::new()
            $process.StartInfo = $start
            $started = $false
            try {
                $started = $process.Start()
                if (-not $started) { throw 'Unable to start synthetic ConsoleHost.' }
                $stdoutTask = $process.StandardOutput.ReadToEndAsync()
                $stderrTask = $process.StandardError.ReadToEndAsync()
                foreach ($line in $InputLines) { $process.StandardInput.WriteLine($line) }
                $process.StandardInput.Close()
                if (-not $process.WaitForExit(30000)) { throw 'Synthetic ConsoleHost input timed out.' }
                $stdout = $stdoutTask.GetAwaiter().GetResult()
                $stderr = $stderrTask.GetAwaiter().GetResult()
                if ($process.ExitCode -ne 0 -or $stderr) {
                    throw "Synthetic ConsoleHost failed (exit $($process.ExitCode)): $stderr`n$stdout"
                }
                $result = Get-Content -LiteralPath $resultPath -Raw | ConvertFrom-Json
                if ($result.ProcessId -ne $process.Id) { throw 'Unexpected native result identity.' }
                $result | Add-Member -NotePropertyName Exited -NotePropertyValue $process.HasExited -PassThru
            } finally {
                try {
                    if ($started -and -not $process.HasExited) {
                        Stop-Process -Id $process.Id -Force -ErrorAction Stop
                        if (-not $process.WaitForExit(5000)) { throw 'Synthetic ConsoleHost did not stop.' }
                    }
                } finally {
                    $process.Dispose()
                }
            }
        }
    }

    It 'accepts real native input for <Label>' -ForEach @(
        @{ Label = 'ninth session'; Count = 9; Keys = @('J'); Index = 8; ExitLabel = '&Cancel' }
        @{ Label = 'tenth session'; Count = 10; Keys = @('K'); Index = 9; ExitLabel = '&Cancel' }
        @{ Label = '22-session boundary'; Count = 22; Keys = @('Z'); Index = 21; ExitLabel = '&Cancel' }
        @{ Label = '23rd session'; Count = 23; Keys = @('M', 'A'); Index = 22; ExitLabel = '&Cancel' }
        @{ Label = 'full last page'; Count = 44; Keys = @('M', 'Z'); Index = 43; ExitLabel = '&Cancel' }
        @{ Label = 'partial third page'; Count = 45; Keys = @('M', 'M', 'A'); Index = 44; ExitLabel = '&Cancel' }
        @{ Label = '120th session'; Count = 120; Keys = @('M', 'M', 'M', 'M', 'M', 'K'); Index = 119; ExitLabel = '&Cancel' }
        @{ Label = 'back navigation'; Count = 45; Keys = @('M', 'M', 'P', 'P', 'B'); Index = 1; ExitLabel = '&Cancel' }
        @{ Label = 'last-page Cancel'; Count = 45; Keys = @('M', 'M', 'C'); Index = -1; ExitLabel = '&Cancel' }
        @{ Label = 'last-page New session'; Count = 45; Keys = @('M', 'M', 'N'); Index = -1; ExitLabel = '&New session' }
        @{ Label = 'blank input and native help'; Count = 23; Keys = @('', '?', 'M', 'A'); Index = 22; ExitLabel = '&Cancel' }
        @{ Label = 'rejected numeric prefix'; Count = 23; Keys = @('23', 'M', 'A'); Index = 22; ExitLabel = '&Cancel' }
        @{ Label = 'unavailable Previous and wrong exit key'; Count = 23; Keys = @('P', 'N', 'M', 'A'); Index = 22; ExitLabel = '&Cancel' }
        @{ Label = 'unavailable Next on final page'; Count = 23; Keys = @('M', 'M', 'A'); Index = 22; ExitLabel = '&Cancel' }
        @{
            Label = 'literal ampersands and action-looking data'; Count = 23
            Keys = @('&', 'M', 'A'); Index = 22; ExitLabel = '&New session'
            Summary = '&New &Cancel &Previous &Next &? &&'
        }
        @{
            Label = 'Unicode quotes, controls, and graphemes'; Count = 23
            Keys = @('M', 'A'); Index = 22; ExitLabel = '&Cancel'
            Summary = "R&D `u{201C}quoted`u{201D} `u{5B57} e`u{0301} `u{1F469}`u{200D}`u{1F4BB}`t`e`u{2028}"
        }
    ) {
        $case = @{ Count = $Count; ExitLabel = $ExitLabel }
        if ($Summary) { $case.Summary = $Summary }
        $result = Invoke-CopilotConsoleCase -Case $case -InputLines $Keys
        $result.SelectedIndex | Should -Be $Index
        if ($Index -eq -1) {
            $result.SelectedId | Should -BeNullOrEmpty
        } else {
            $result.SelectedId | Should -Be "id-$($Index + 1)"
        }
        $result.Exited | Should -BeTrue
    }
}

Describe 'Start-Copilot' {
    BeforeEach {
        $testHome = Join-Path $TestDrive 'home'
        $env:USERPROFILE = Join-Path $TestDrive 'legacy-userprofile'
        New-Item -ItemType Directory -Path $testHome -Force | Out-Null
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotHome -MockWith { $testHome }

        $script:CopilotTestLog = Join-Path $TestDrive 'copilot.log'
        Remove-Item $script:CopilotTestLog -Force -ErrorAction SilentlyContinue
        $env:COPILOT_TEST_LOG = $script:CopilotTestLog
        Add-FakeCopilot -Path (Join-Path $TestDrive 'bin')
        $script:FakeCopilotExe = (Get-Command copilot -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source

        $script:ObservedDeferResume = @()
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotLaunchPlan -MockWith {
            param([string]$Model, [switch]$DeferResume)

            $script:ObservedDeferResume += [bool]$DeferResume
            [pscustomobject]@{
                PSTypeName  = 'CopilotLaunchPlan'
                Exe         = $script:FakeCopilotExe
                Args        = @('--model', $Model)
                Passthrough = $false
            }
        }
    }

    AfterEach {
        Remove-Item Env:\COPILOT_TEST_LOG -ErrorAction SilentlyContinue
    }

    It 'defers resume while rendering WhatIf output without invoking copilot' {
        $transcriptPath = Join-Path $TestDrive 'whatif-transcript.txt'
        Start-Transcript -Path $transcriptPath | Out-Null
        try {
            Start-Copilot -Model 'gpt-5.4' -WhatIf
        } finally {
            Stop-Transcript | Out-Null
        }

        Should -Invoke -ModuleName Shmuelie.Copilot -CommandName Get-CopilotLaunchPlan -Exactly -Times 1
        $script:ObservedDeferResume | Should -HaveCount 1
        $script:ObservedDeferResume[0] | Should -BeTrue
        Test-Path $script:CopilotTestLog | Should -BeFalse

        $renderedOutput = Get-Content $transcriptPath -Raw
        $renderedOutput | Should -Match ([regex]::Escape($script:FakeCopilotExe))
        $renderedOutput | Should -Match ([regex]::Escape('--model gpt-5.4'))
    }

    It 'keeps normal launches interactive by not deferring resume by default' {
        Start-Copilot -Model 'gpt-5.4' -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Copilot -CommandName Get-CopilotLaunchPlan -Exactly -Times 1
        $script:ObservedDeferResume | Should -HaveCount 1
        $script:ObservedDeferResume[0] | Should -BeFalse
        Get-Content $script:CopilotTestLog -Raw | Should -Match ([regex]::Escape('--model gpt-5.4'))
    }
}

Describe 'Copilot workspace.yaml helpers' {
    It 'bulk reads the same first scalar values with <Case> newlines' -ForEach @(
        @{ Case = 'LF'; Newline = "`n" }
        @{ Case = 'CRLF'; Newline = "`r`n" }
        @{ Case = 'CR'; Newline = "`r" }
    ) {
        $content = @(
            'NAME: "first\nsecond" # comment'
            'name: duplicate'
            "summary: 'It''s # literal'"
            'branch: feature/topic # ignored'
            'cwd: "/fictional/quoted\\path"'
            'repository: ACME/Project/widget'
            'updated_at: ""'
            'UPDATED_AT: must-not-replace-empty'
        ) -join $Newline
        InModuleScope Shmuelie.Copilot -Parameters @{ Content = $content } {
            $expected = @{
                name = "first`nsecond"; summary = "It's # literal"
                branch = 'feature/topic'; cwd = '/fictional/quoted\path'
                repository = 'ACME/Project/widget'; updated_at = ''
            }
            $actual = Get-CopilotWorkspaceFields -Content $Content -Fields @($expected.Keys + 'absent')
            $actual.Count | Should -Be 6
            foreach ($field in $expected.Keys) {
                $actual[$field] | Should -BeExactly $expected[$field]
                $actual[$field] | Should -BeExactly (Get-CopilotWorkspaceField -Content $Content -Field $field)
            }
            $actual.ContainsKey('absent') | Should -BeFalse
        }
    }

    It 'bulk skips block bodies and decodes requested blocks for <Style> with <Ending>' -ForEach @(
        foreach ($style in @(
            @{ Case = 'literal'; Header = '|'; Text = "first`nsecond`n" }
            @{ Case = 'literal clipped'; Header = '|-'; Text = "first`nsecond" }
            @{ Case = 'literal keep'; Header = '|+'; Text = "first`nsecond`n" }
            @{ Case = 'folded'; Header = '>'; Text = "first second`n" }
            @{ Case = 'folded clipped'; Header = '>-'; Text = 'first second' }
            @{ Case = 'folded keep'; Header = '>+'; Text = "first second`n" }
        )) {
            foreach ($ending in @(
                @{ Case = 'LF'; Value = "`n" }
                @{ Case = 'CRLF'; Value = "`r`n" }
                @{ Case = 'CR'; Value = "`r" }
            )) {
                @{ Style = $style.Case; Header = $style.Header; Text = $style.Text; Ending = $ending.Case; Newline = $ending.Value }
            }
        }
    ) {
        $content = @(
            "notes: $Header # unknown block still hides fake fields"
            '  repository: other/Project/widget'
            '  name: fake'
            ''
            "  branch: wrong"
            "name: $Header"
            '  first'
            '  second'
            'branch: feature/topic'
            'summary: "|-"'
            'cwd: /fictional/old'
            'repository: acme/Project/widget'
        ) -join $Newline
        InModuleScope Shmuelie.Copilot -Parameters @{ Content = $content; Text = $Text } {
            $actual = Get-CopilotWorkspaceFields -Content $Content -Fields @('name', 'summary', 'branch', 'cwd', 'repository', 'updated_at')
            $expected = @{ name = $Text; summary = '|-'; branch = 'feature/topic'; cwd = '/fictional/old'; repository = 'acme/Project/widget' }
            $actual.Count | Should -Be 5
            foreach ($field in $expected.Keys) {
                $actual[$field] | Should -BeExactly $expected[$field]
                $actual[$field] | Should -BeExactly (Get-CopilotWorkspaceField -Content $Content -Field $field)
            }
            $actual.ContainsKey('updated_at') | Should -BeFalse
        }
    }

    It 'bulk preserves plain indicator text, indentation, absent and empty fields' {
        $content = "notes: |suffix`n`tbranch: feature/topic`n  name:   `nsummary: text >-`ncwd: '/fictional/It''s here'"
        InModuleScope Shmuelie.Copilot -Parameters @{ Content = $content } {
            $actual = Get-CopilotWorkspaceFields -Content $Content -Fields @('branch', 'name', 'summary', 'cwd', 'repository')
            $actual['branch'] | Should -BeExactly 'feature/topic'
            $actual['name'] | Should -BeExactly ''
            $actual['summary'] | Should -BeExactly 'text >-'
            $actual['cwd'] | Should -BeExactly "/fictional/It's here"
            $actual.ContainsKey('repository') | Should -BeFalse
            (Get-CopilotWorkspaceFields -Content '' -Fields @('name')).Count | Should -Be 0
            (Get-CopilotWorkspaceFields -Content $null -Fields @('name')).Count | Should -Be 0
            $nullText = Get-CopilotWorkspaceFields -Content "name: null`nbranch:   " -Fields @('name', 'branch')
            $nullText.Count | Should -Be 2
            $nullText['name'] | Should -BeExactly 'null'
            $nullText['branch'] | Should -BeExactly ''
        }
    }

    It 'bulk preserves invariant-culture first-field matching for <Case>' -ForEach @(
        @{ Case = 'case variant'; Key = 'NAME' }
        @{ Case = 'soft hyphen'; Key = ('na' + [char]0x00ad + 'me') }
        @{ Case = 'zero width space'; Key = ('na' + [char]0x200b + 'me') }
    ) {
        $content = "${Key}: first`nname: second"
        InModuleScope Shmuelie.Copilot -Parameters @{ Content = $content } {
            $actual = Get-CopilotWorkspaceFields -Content $Content -Fields @('name')
            $actual.Count | Should -Be 1
            $actual['name'] | Should -BeExactly 'first'
            $actual['name'] | Should -BeExactly (Get-CopilotWorkspaceField -Content $Content -Field 'name')
        }
    }

    It 'skips block content for exact reads and replacements: <Header>, <Ending>, <IndentName>' -ForEach @(
        foreach ($header in '|', '|-', '|+', '>', '>-', '>+') {
            foreach ($ending in @(
                @{ Name = 'LF'; Value = "`n" }
                @{ Name = 'CRLF'; Value = "`r`n" }
                @{ Name = 'CR'; Value = "`r" }
            )) {
                foreach ($indent in @(
                    @{ Name = 'none'; Value = '' }
                    @{ Name = 'spaces'; Value = '   ' }
                    @{ Name = 'tab'; Value = "`t" }
                )) {
                    @{
                        Header = $header; NewLine = $ending.Value; Ending = $ending.Name
                        Indent = $indent.Value; IndentName = $indent.Name
                    }
                }
            }
        }
    ) {
        $fields = [ordered]@{
            name = 'Real name'
            summary = 'Real summary'
            branch = 'main'
            cwd = '/synthetic/workspace'
            created_at = '2026-09-01T12:00:00Z'
            updated_at = '2026-09-02T12:00:00Z'
            summary_count = '1'
        }
        $lines = @(
            "${Indent}notes: $Header # block header comment"
            ''
            "${Indent}    branch: invented"
            "${Indent}    cwd: /invented"
            "${Indent}    name: |-"
            "${Indent}      summary: invented"
            "${Indent}    "
            "${Indent}    created_at: not-a-date"
            "${Indent}    updated_at: not-a-date"
            "${Indent}    summary_count: 999"
            "${Indent}    absent: not-metadata"
            ''
            foreach ($field in $fields.Keys) { "${Indent}${field}: $($fields[$field])" }
            ''
        )
        $content = $lines -join $NewLine

        InModuleScope Shmuelie.Copilot -Parameters @{
            Content = $content; Fields = $fields; Indent = $Indent; NewLine = $NewLine
        } {
            foreach ($field in $Fields.Keys) {
                Get-CopilotWorkspaceField -Content $Content -Field $field | Should -BeExactly $Fields[$field]
                $updated = Set-CopilotWorkspaceField -Content $Content -Field $field -Value 'updated'
                $updated | Should -BeExactly $Content.Replace("${Indent}${field}: $($Fields[$field])", "${Indent}${field}: updated")
                Get-CopilotWorkspaceField -Content $updated -Field $field | Should -BeExactly 'updated'
            }
            Get-CopilotWorkspaceField -Content $Content -Field 'absent' | Should -BeNullOrEmpty
            Set-CopilotWorkspaceField -Content $Content -Field 'absent' -Value 'new' | Should -BeExactly $Content

            $multiline = "First line`nbranch: still text`n`nsummary: 'literal quotes'"
            $updated = Set-CopilotWorkspaceField -Content $Content -Field 'name' -Value $multiline
            $expectedBlock = @(
                "${Indent}name: |-"
                "${Indent}  First line"
                "${Indent}  branch: still text"
                "${Indent}  "
                "${Indent}  summary: 'literal quotes'"
            ) -join $NewLine
            $updated | Should -BeExactly $Content.Replace("${Indent}name: Real name", $expectedBlock)
            Get-CopilotWorkspaceField -Content $updated -Field 'name' | Should -BeExactly $multiline
            Get-CopilotWorkspaceField -Content $updated -Field 'summary' | Should -BeExactly 'Real summary'
            Get-CopilotWorkspaceField -Content $updated -Field 'branch' | Should -BeExactly 'main'
            Set-CopilotWorkspaceField -Content $updated -Field 'name' -Value 'Real name' | Should -BeExactly $Content
        }
    }

    It 'replaces only the actual <Header> field after a preceding block' -ForEach @(
        @{ Header = '|' }
        @{ Header = '|-' }
        @{ Header = '|+' }
        @{ Header = '>' }
        @{ Header = '>-' }
        @{ Header = '>+' }
    ) {
        $prefix = "notes: >-`n  name: leave this alone`n`n"
        $content = "${prefix}name: $Header # comment`n`n  old name`n  summary: also old name`n`nsummary: keep`n"
        InModuleScope Shmuelie.Copilot -Parameters @{ Content = $content; Prefix = $prefix; Header = $Header } {
            Set-CopilotWorkspaceField -Content $Content -Field 'name' -Value 'new' |
                Should -BeExactly "${Prefix}name: new`nsummary: keep`n"

            $lastBlock = "notes: $Header`n`n  branch: only text`n"
            Get-CopilotWorkspaceField -Content $lastBlock -Field 'branch' | Should -BeNullOrEmpty
            Set-CopilotWorkspaceField -Content $lastBlock -Field 'branch' -Value 'new' | Should -BeExactly $lastBlock

            $emptyBlock = "notes: $Header`n`nbranch: main"
            Get-CopilotWorkspaceField -Content $emptyBlock -Field 'branch' | Should -BeExactly 'main'
        }
    }

    It 'does not treat quoted, plain, or commented scalar indicators as blocks: <Line>' -ForEach @(
        @{ Line = 'notes: "|-"' }
        @{ Line = "notes: '>-'" }
        @{ Line = 'notes: text |-' }
        @{ Line = '# notes: |-' }
        @{ Line = 'notes: |suffix' }
    ) {
        $content = "$Line`n   branch: main`nsummary: keep"
        InModuleScope Shmuelie.Copilot -Parameters @{ Content = $content } {
            Get-CopilotWorkspaceField -Content $Content -Field 'branch' | Should -BeExactly 'main'
            Set-CopilotWorkspaceField -Content $Content -Field 'branch' -Value 'new' |
                Should -BeExactly $Content.Replace('   branch: main', '   branch: new')
            Set-CopilotWorkspaceField -Content $Content -Field 'notes' -Value 'new' |
                Should -Match ([regex]::Escape("`n   branch: main`nsummary: keep"))
        }
    }

    It 'reads quoted and plain flow scalars with varied indentation and line endings' -ForEach @(
        @{ Content = 'name: "quoted value"'; Field = 'name'; Expected = 'quoted value' }
        @{ Content = "name: 'It''s fine'"; Field = 'name'; Expected = "It's fine" }
        @{ Content = '   branch: user/test-workspace-yaml-parser'; Field = 'branch'; Expected = 'user/test-workspace-yaml-parser' }
        @{ Content = "cwd: C:\Work\Repo`r`nsummary: Plain summary"; Field = 'summary'; Expected = 'Plain summary' }
        @{ Content = "cwd: /work/repo`nsummary: LF summary"; Field = 'summary'; Expected = 'LF summary' }
    ) {
        InModuleScope Shmuelie.Copilot -Parameters @{ Content = $Content; Field = $Field } {
            Get-CopilotWorkspaceField -Content $Content -Field $Field
        } | Should -Be $Expected
    }

    It 'reads literal and folded block scalars' -ForEach @(
        @{ Content = "name: |`n  first line`n  second line`nsummary: next"; Expected = "first line`nsecond line`n" }
        @{ Content = "name: |-`n  first line`n  second line`nsummary: next"; Expected = "first line`nsecond line" }
        @{ Content = "name: >`n  first line`n  second line`nsummary: next"; Expected = "first line second line`n" }
        @{ Content = "name: >-`n  first line`n  second line`nsummary: next"; Expected = 'first line second line' }
        @{ Content = "  name: |-`n     odd indent`n  summary: next"; Expected = 'odd indent' }
        @{ Content = "name: |-`r`n  crlf one`r`n  crlf two`r`nsummary: next"; Expected = "crlf one`ncrlf two" }
    ) {
        InModuleScope Shmuelie.Copilot -Parameters @{ Content = $Content } {
            Get-CopilotWorkspaceField -Content $Content -Field 'name'
        } | Should -Be $Expected
    }

    It 'rewrites fields so read-after-write round trips simple, block, and special-character values' -ForEach @(
        @{ Value = 'Merged session'; Original = "name: old`nsummary: keep" }
        @{ Value = "Line one`nLine two"; Original = "name: |-`n  old line`n  removed line`nsummary: keep" }
        @{ Value = 'Needs: quoting # and "quotes"'; Original = "name: old`nsummary: keep" }
    ) {
        $updated = InModuleScope Shmuelie.Copilot -Parameters @{ Original = $Original; Value = $Value } {
            Set-CopilotWorkspaceField -Content $Original -Field 'name' -Value $Value
        }

        InModuleScope Shmuelie.Copilot -Parameters @{ Updated = $updated } {
            Get-CopilotWorkspaceField -Content $Updated -Field 'name'
        } | Should -Be $Value
        $updated | Should -Match 'summary: keep'
        $updated | Should -Not -Match 'removed line'
    }

    It 'preserves CRLF when rewriting content and supports path-based reads and writes' {
        $workspaceYaml = Join-Path $TestDrive 'workspace.yaml'
        Set-Content -Path $workspaceYaml -Value "name: old`r`nsummary: keep`r`n" -NoNewline

        $updated = InModuleScope Shmuelie.Copilot -Parameters @{ Path = $workspaceYaml } {
            Set-CopilotWorkspaceField -Path $Path -Field 'name' -Value 'new value'
        }

        $updated | Should -Match "new value`r`nsummary"
        InModuleScope Shmuelie.Copilot -Parameters @{ Path = $workspaceYaml } {
            Get-CopilotWorkspaceField -Path $Path -Field 'name'
        } | Should -Be 'new value'
    }
}

Describe 'Copilot maintenance-session auto-resume exclusion' {
    BeforeEach {
        $testHome = Join-Path $TestDrive 'home'
        $env:USERPROFILE = Join-Path $TestDrive 'legacy-userprofile'
        New-Item -ItemType Directory -Path $testHome -Force | Out-Null
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotHome -MockWith { $testHome }
        Add-FakeCopilot -Path (Join-Path $TestDrive 'bin')
    }

    It 'keeps known generated maintenance sessions out of ResumeLatest candidates' -ForEach @(
        @{
            MaintenanceName = 'Apply context_board add/prune updates for this session. End the turn with a 2-3 sentence summary of the changes you made to the context_board.'
            AsBlock = $false
        }
        @{
            MaintenanceName = 'Analyze the session file and write the session insights result to the specified output file as described in the instructions.'
            AsBlock = $false
        }
        @{
            MaintenanceName = "Session File Path:`nC:\Users\example\.copilot\session-state\session\events.jsonl"
            AsBlock = $true
        }
    ) {
        $cwd = Join-Path $TestDrive 'workspace'
        New-Item -ItemType Directory -Path $cwd -Force | Out-Null
        $sessionRoot = Join-Path $testHome '.copilot' 'session-state'
        $regularSessionId = '11111111-1111-1111-1111-111111111111'
        $maintenanceSessionId = '22222222-2222-2222-2222-222222222222'
        New-CopilotSessionState -SessionRoot $sessionRoot -Id $regularSessionId -Cwd $cwd -Summary 'Real work' -UpdatedAt '2026-08-20T10:00:00.000Z' | Out-Null
        $maintenancePath = New-CopilotSessionState -SessionRoot $sessionRoot -Id $maintenanceSessionId -Cwd $cwd -Summary 'generated maintenance' -UpdatedAt '2026-08-20T11:00:00.000Z'

        $workspaceYaml = Join-Path $maintenancePath 'workspace.yaml'
        $content = Get-Content $workspaceYaml -Raw
        if ($AsBlock) {
            $blockLines = $MaintenanceName -split '\r?\n'
            $replacement = "name: |-$([Environment]::NewLine)  $($blockLines -join "$([Environment]::NewLine)  ")"
            $content = $content -replace '(?m)^name:\s*.+$', $replacement
        } else {
            $content = InModuleScope Shmuelie.Copilot -Parameters @{ Content = $content; MaintenanceName = $MaintenanceName } {
                Set-CopilotWorkspaceField -Content $Content -Field 'name' -Value $MaintenanceName
            }
        }
        Set-Content -Path $workspaceYaml -Value $content -Encoding UTF8 -NoNewline

        Push-Location $cwd
        try {
            $plan = Get-CopilotLaunchPlan -ResumeLatest
        } finally {
            Pop-Location
        }

        $resumeArg = [array]::IndexOf($plan.Args, '--resume')
        $resumeArg | Should -BeGreaterOrEqual 0
        $plan.Args[$resumeArg + 1] | Should -Be $regularSessionId -Because 'the auto-resume exclusion still relies on these generated maintenance prompt names; update the exclusion and this regression test together if Copilot CLI changes that shape'
    }
}

Describe 'Copilot model completion' {
    BeforeEach {
        $testHome = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        New-Item -ItemType Directory -Path $testHome -Force | Out-Null
        Mock -ModuleName Shmuelie.Copilot Get-CopilotHome { $testHome }
        Add-FakeCopilot -Path (Join-Path $TestDrive 'model-completion-bin')
        $script:ModelOriginalTestLog = $env:COPILOT_TEST_LOG
        $env:COPILOT_TEST_LOG = Join-Path $TestDrive 'model-completion.log'
    }

    AfterEach {
        $env:PATH = $script:OriginalPath
        $env:COPILOT_TEST_LOG = $script:ModelOriginalTestLog
    }

    It 'suggests auto and filters common models for <Command>' -ForEach @(
        @{ Command = 'Get-CopilotLaunchPlan' }
        @{ Command = 'Start-Copilot' }
    ) {
        $autoInput = "$Command -Model au"
        $auto = [System.Management.Automation.CommandCompletion]::CompleteInput($autoInput, $autoInput.Length, $null)
        @($auto.CompletionMatches.CompletionText) | Should -Be @('auto')

        $modelInput = "$Command -Model gpt-5.4"
        $models = [System.Management.Automation.CommandCompletion]::CompleteInput($modelInput, $modelInput.Length, $null)
        @($models.CompletionMatches.CompletionText) | Should -Contain 'gpt-5.4'
        @($models.CompletionMatches.CompletionText) | Should -Contain 'gpt-5.4-mini'

        $unknownInput = "$Command -Model no-such-model"
        $unknown = [System.Management.Automation.CommandCompletion]::CompleteInput($unknownInput, $unknownInput.Length, $null)
        @($unknown.CompletionMatches) | Should -HaveCount 0
    }

    It 'passes auto and custom model strings through without rewriting them' {
        $auto = Get-CopilotLaunchPlan -NoResume -Model auto
        $custom = Start-Copilot -PassThru -NoResume -Model 'custom-model-not-in-suggestions'

        $auto.Args[[array]::IndexOf($auto.Args, '--model') + 1] | Should -Be 'auto'
        $custom.Args[[array]::IndexOf($custom.Args, '--model') + 1] | Should -Be 'custom-model-not-in-suggestions'
        Test-Path -LiteralPath $env:COPILOT_TEST_LOG | Should -BeFalse
    }
}

Describe 'Copilot predictor' {
    It 'passes the isolated predictor fixture' {
        $repoRoot = Split-Path (Split-Path $PSCommandPath -Parent) -Parent
        $predictorProject = Join-Path $repoRoot 'modules' 'Shmuelie.Copilot' 'Predictor' 'CopilotPredictor.csproj'
        $predictorBuild = Join-Path $TestDrive 'copilot-predictor-bin'
        $fixtureScript = Join-Path $repoRoot 'tests' 'fixtures' 'Test-CopilotPrediction.ps1'
        $fixtureHome = Join-Path $TestDrive 'copilot-predictor-home'

        & dotnet build $predictorProject --configuration Release --output $predictorBuild --nologo
        if ($LASTEXITCODE -ne 0) {
            throw 'Copilot predictor build failed.'
        }

        $assemblyPath = Join-Path $predictorBuild 'CopilotPredictor.dll'
        Test-Path -LiteralPath $assemblyPath | Should -BeTrue

        $json = & pwsh -NoLogo -NoProfile -NonInteractive -File $fixtureScript -AssemblyPath $assemblyPath -HomePath $fixtureHome
        $result = $json | ConvertFrom-Json
        $result.Failed | Should -Be 0
        $result.Passed | Should -BeGreaterThan 0
    }

    It 'does not subscribe to PowerShell OnIdle events' {
        $repoRoot = Split-Path (Split-Path $PSCommandPath -Parent) -Parent
        $predictorSource = Join-Path $repoRoot 'modules' 'Shmuelie.Copilot' 'Predictor' 'CopilotPredictor.cs'
        $moduleSource = Join-Path $repoRoot 'modules' 'Shmuelie.Copilot' 'Shmuelie.Copilot.psm1'

        (Get-Content -LiteralPath $predictorSource -Raw) | Should -Not -Match 'OnIdle'
        (Get-Content -LiteralPath $moduleSource -Raw) | Should -Not -Match 'OnIdle'
    }
}

Describe 'Copilot predictor cache invalidation' {
    BeforeAll {
        $script:PredictorOriginalUserProfile = $env:USERPROFILE
    }

    BeforeEach {
        $script:PredictorTestHome = Join-Path $TestDrive ("home-" + [guid]::NewGuid().ToString())
        $env:USERPROFILE = $script:PredictorTestHome
        New-Item -ItemType Directory -Path $script:PredictorTestHome -Force | Out-Null
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotHome -MockWith { $script:PredictorTestHome }

        $script:CacheInvalidationLog = Join-Path $TestDrive 'copilot-cache-invalidation.log'
        Remove-Item -LiteralPath $script:CacheInvalidationLog -ErrorAction SilentlyContinue
        $env:COPILOT_TEST_LOG = $script:CacheInvalidationLog
        Add-FakeCopilot -Path (Join-Path $TestDrive 'cache-invalidation-bin')
    }

    AfterEach {
        Remove-Item Env:\COPILOT_TEST_LOG -ErrorAction SilentlyContinue
    }

    AfterAll {
        $env:USERPROFILE = $script:PredictorOriginalUserProfile
    }

    It 'invalidates predictor cache after successful session/plugin/marketplace/MCP mutations' {
        $sessionRoot = Join-Path $script:PredictorTestHome '.copilot' 'session-state'
        $copilotDir = Join-Path $script:PredictorTestHome '.copilot'
        $workspace = Join-Path $TestDrive 'workspace'
        New-Item -ItemType Directory -Path $copilotDir, $sessionRoot, $workspace -Force | Out-Null
        $sessionId = 'c0ffee00-cafe-4000-8000-000000000001'
        New-CopilotSessionState -SessionRoot $sessionRoot -Id $sessionId -Cwd $workspace -Summary 'Invalidate me' | Out-Null
        Set-Content -LiteralPath (Join-Path $copilotDir 'mcp-config.json') -Encoding UTF8 -Value @'
{
  "mcpServers": {
    "test-server": { "type": "stdio", "command": "node" }
  }
}
'@

        Mock -ModuleName Shmuelie.Copilot -CommandName Invoke-CopilotPredictorCacheInvalidation {}

        Remove-CopilotSession -Id $sessionId -Confirm:$false
        Uninstall-CopilotPlugin -Name 'dotnet@test-market' -Confirm:$false
        Unregister-CopilotMarketplace -Name 'test-marketplace' -Confirm:$false
        Unregister-CopilotMcpServer -Name 'test-server' -Confirm:$false

        Should -Invoke -ModuleName Shmuelie.Copilot -CommandName Invoke-CopilotPredictorCacheInvalidation -Times 4 -Exactly
    }

    It 'does not invalidate predictor cache when plugin uninstall fails' {
        Add-FakeCopilot -Path (Join-Path $TestDrive 'cache-invalidation-fail-bin') -ExitCode 1
        Mock -ModuleName Shmuelie.Copilot -CommandName Invoke-CopilotPredictorCacheInvalidation {}

        $uninstallErrors = @()
        Uninstall-CopilotPlugin -Name 'dotnet@test-market' -Confirm:$false -ErrorAction SilentlyContinue -ErrorVariable uninstallErrors | Out-Null

        $uninstallErrors | Should -HaveCount 1
        Should -Invoke -ModuleName Shmuelie.Copilot -CommandName Invoke-CopilotPredictorCacheInvalidation -Times 0
    }
}

Describe 'Copilot repository and branch session scope' -Tag 'StableSessionScope' {
    BeforeAll {
        $script:ScopePlanCommand = Get-Command Shmuelie.Copilot\Get-CopilotLaunchPlan -ErrorAction Stop

        function Add-ScopeSession {
            param(
                [string]$Id, [string]$Cwd, [string]$Repository, [string]$Branch,
                [string]$UpdatedAt = '2026-08-12T22:00:00Z'
            )
            $path = New-CopilotSessionState -SessionRoot $script:ScopeSessionRoot -Id $Id -Cwd $Cwd -Summary $Id -UpdatedAt $UpdatedAt
            if ($Repository) { Add-Content -LiteralPath (Join-Path $path 'workspace.yaml') -Value "repository: $Repository" }
            if ($Branch) { Add-Content -LiteralPath (Join-Path $path 'workspace.yaml') -Value "branch: $Branch" }
        }

        function New-ScopeRepository {
            param([string]$Path, [string]$Remote)
            & git init -q -b main $Path
            if ($LASTEXITCODE -ne 0) { throw 'Could not initialize test repository.' }
            & git -C $Path -c user.name=Test -c user.email=test@example.test commit -q --allow-empty -m initial
            if ($LASTEXITCODE -ne 0) { throw 'Could not commit in test repository.' }
            & git -C $Path remote add origin $Remote
            if ($LASTEXITCODE -ne 0) { throw 'Could not add test remote.' }
        }
    }

    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $testHome = Join-Path $root 'home'
        $script:ScopeSessionRoot = Join-Path $testHome '.copilot' 'session-state'
        $script:ScopeOriginal = Join-Path $root 'original [topic]'
        $script:ScopeMoved = Join-Path $root 'moved [topic]'
        $script:ScopeOtherBranch = Join-Path $root 'other-branch'
        $script:ScopeOtherRepo = Join-Path $root 'same-branch-other-repo'
        $script:ScopePlain = Join-Path $root 'plain'
        New-Item -ItemType Directory -Path $script:ScopePlain -Force | Out-Null
        $repoA = Join-Path $root 'repo-a'
        $repoB = Join-Path $root 'repo-b'
        New-ScopeRepository -Path $repoA -Remote 'git@github.com:owner/repo-a.git'
        New-ScopeRepository -Path $repoB -Remote 'https://github.com/other/repo-b.git'
        & git -C $repoA worktree add -q -b feature/topic $script:ScopeOriginal
        if ($LASTEXITCODE -ne 0) { throw 'Could not add topic worktree.' }
        & git -C $repoA worktree add -q -b feature/other $script:ScopeOtherBranch
        if ($LASTEXITCODE -ne 0) { throw 'Could not add other-branch worktree.' }
        & git -C $repoB worktree add -q -b feature/topic $script:ScopeOtherRepo
        if ($LASTEXITCODE -ne 0) { throw 'Could not add other-repo worktree.' }
        & git -C $repoA worktree move $script:ScopeOriginal $script:ScopeMoved
        if ($LASTEXITCODE -ne 0) { throw 'Could not move topic worktree.' }
        Mock -ModuleName Shmuelie.Copilot Get-CopilotHome { $testHome }
        Mock -ModuleName Shmuelie.Copilot Get-Command { [pscustomobject]@{ Source = 'unused-copilot' } } -ParameterFilter {
            $Name.Count -eq 1 -and $Name[0] -eq 'copilot'
        }
        Mock -ModuleName Shmuelie.Copilot Get-Command { $script:ScopePlanCommand } -ParameterFilter {
            $Name.Count -eq 1 -and $Name[0] -eq 'Get-CopilotLaunchPlan'
        }
        Mock -ModuleName Shmuelie.Copilot Invoke-CopilotSessionChoice { throw 'Unexpected session picker.' }
        $script:ScopeCaller = Get-Location
        Set-Location -LiteralPath $script:ScopeMoved
    }

    AfterEach {
        Set-Location -LiteralPath $script:ScopeCaller.Path
    }

    It 'finds moved worktree sessions by both identity fields and keeps newest order and multiple candidates' {
        Add-ScopeSession -Id older -Cwd $script:ScopeOriginal -Repository 'OWNER/REPO-A' -Branch feature/topic -UpdatedAt '2026-08-11T22:00:00Z'
        Add-ScopeSession -Id newest -Cwd $script:ScopeOriginal -Repository owner/repo-a -Branch feature/topic -UpdatedAt '2026-08-13T22:00:00Z'
        Add-ScopeSession -Id wrong-branch -Cwd $script:ScopeMoved -Repository owner/repo-a -Branch feature/other -UpdatedAt '2026-08-14T22:00:00Z'
        Add-ScopeSession -Id wrong-repo -Cwd $script:ScopeMoved -Repository other/repo-b -Branch feature/topic
        @(Get-CopilotSession).Id | Should -Be @('newest', 'older')
        @(& (Get-Module Shmuelie.Copilot) { Get-CopilotResumeCandidate }).Id | Should -Be @('newest', 'older')
        $latest = Get-CopilotLaunchPlan -ResumeLatest
        $latest.Args[[array]::IndexOf($latest.Args, '--resume') + 1] | Should -Be 'newest'
        $plan = Get-CopilotLaunchPlan -SessionSelector {
            param($Sessions)
            $Sessions.Id | Should -Be @('newest', 'older')
            $Sessions[1]
        }
        $plan.Args[[array]::IndexOf($plan.Args, '--resume') + 1] | Should -Be 'older'
    }

    It 'isolates worktrees on different branches and distinct repositories with the same branch' {
        Add-ScopeSession -Id first -Cwd $script:ScopeOriginal -Repository owner/repo-a -Branch feature/topic
        Add-ScopeSession -Id second -Cwd $script:ScopeOtherBranch -Repository owner/repo-a -Branch feature/other
        Add-ScopeSession -Id third -Cwd $script:ScopeOtherRepo -Repository other/repo-b -Branch feature/topic
        @(Get-CopilotSession).Id | Should -Be @('first')
        Set-Location -LiteralPath $script:ScopeOtherBranch
        @(Get-CopilotSession).Id | Should -Be @('second')
        Set-Location -LiteralPath $script:ScopeOtherRepo
        @(Get-CopilotSession).Id | Should -Be @('third')
    }

    It 'falls back only for incomplete metadata at the same path with no conflicting known field' {
        Add-ScopeSession -Id exact -Cwd $script:ScopeOriginal -Repository owner/repo-a -Branch feature/topic
        Add-ScopeSession -Id legacy -Cwd $script:ScopeMoved
        Add-ScopeSession -Id partial -Cwd $script:ScopeMoved -Repository owner/repo-a
        Add-ScopeSession -Id conflicting-repo -Cwd $script:ScopeMoved -Repository other/repo-b
        Add-ScopeSession -Id conflicting-branch -Cwd $script:ScopeMoved -Branch feature/other
        Add-ScopeSession -Id old-path-legacy -Cwd $script:ScopeOriginal
        @(Get-CopilotSession).Id | Should -Contain 'exact'
        @(Get-CopilotSession).Id | Should -Contain 'legacy'
        @(Get-CopilotSession).Id | Should -Contain 'partial'
        @(Get-CopilotSession).Id | Should -Not -Contain 'conflicting-repo'
        @(Get-CopilotSession).Id | Should -Not -Contain 'conflicting-branch'
        @(Get-CopilotSession).Id | Should -Not -Contain 'old-path-legacy'
        (Get-CopilotLaunchPlan -SessionSelector { throw 'Full identity must win over legacy candidates.' }).Args |
            Should -Contain 'exact'
        @(Get-CopilotSession -All).Id | Should -Contain 'conflicting-repo'
        @(Get-CopilotSession -Cwd ([WildcardPattern]::Escape($script:ScopeMoved))).Id | Should -Contain 'conflicting-repo'
        (Get-CopilotSession -Id old-path-legacy).Id | Should -Be 'old-path-legacy'
    }

    It 'uses exact directory fallback outside Git and does not conflate matching branch names' {
        Add-ScopeSession -Id local -Cwd $script:ScopePlain -Repository owner/repo-a -Branch feature/other
        Add-ScopeSession -Id distant -Cwd $script:ScopeOriginal -Repository owner/repo-a -Branch feature/topic
        Set-Location -LiteralPath $script:ScopePlain
        @(Get-CopilotSession).Id | Should -Be @('local')
        (Get-CopilotLaunchPlan).Args | Should -Contain 'local'
    }

    It 'does not use a folder name or an ambiguous origin as a repository identity' {
        Add-ScopeSession -Id local -Cwd $script:ScopeMoved -Repository other/repo-b -Branch feature/topic
        Add-ScopeSession -Id distant -Cwd $script:ScopeOriginal -Repository owner/repo-a -Branch feature/topic
        & git -C $script:ScopeMoved config --add remote.origin.url https://github.com/third/repo-c.git
        if ($LASTEXITCODE -ne 0) { throw 'Could not add ambiguous remote.' }
        @(Get-CopilotSession).Id | Should -Be @('local')
    }

    It 'resolves ChangeDir before matching for both launch entrypoints' -ForEach @(
        @{ Entry = 'Get-CopilotLaunchPlan' }
        @{ Entry = 'Start-Copilot' }
    ) {
        Add-ScopeSession -Id topic -Cwd $script:ScopeOriginal -Repository owner/repo-a -Branch feature/topic
        Add-ScopeSession -Id other -Cwd $script:ScopeOriginal -Repository owner/repo-a -Branch feature/other
        $entrypoint = Get-Command "Shmuelie.Copilot\$Entry"
        $options = @{ ChangeDir = $script:ScopeOtherBranch; ResumeLatest = $true; ErrorAction = 'Stop' }
        if ($Entry -eq 'Start-Copilot') { $options.PassThru = $true }
        $plan = & $entrypoint @options
        $plan.Args[[array]::IndexOf($plan.Args, '--resume') + 1] | Should -Be 'other'
        (Get-Location).Path | Should -Be $script:ScopeMoved
    }

    It 'completes only scoped IDs for both entrypoints including ChangeDir' -ForEach @(
        @{ Entry = 'Get-CopilotLaunchPlan' }
        @{ Entry = 'Start-Copilot' }
    ) {
        Add-ScopeSession -Id topic -Cwd $script:ScopeOriginal -Repository owner/repo-a -Branch feature/topic
        Add-ScopeSession -Id other -Cwd $script:ScopeOriginal -Repository owner/repo-a -Branch feature/other
        Add-ScopeSession -Id legacy -Cwd $script:ScopeMoved
        $attribute = (Get-Command "Shmuelie.Copilot\$Entry").Parameters['ResumeSession'].Attributes |
            Where-Object { $_ -is [System.Management.Automation.ArgumentCompleterAttribute] }
        $results = @(& $attribute.ScriptBlock $Entry 'ResumeSession' '' $null @{}).CompletionText
        $results | Should -Contain 'topic'
        $results | Should -Contain 'legacy'
        $results | Should -Not -Contain 'other'
        $results = @(& $attribute.ScriptBlock $Entry 'ResumeSession' '' $null @{ ChangeDir = $script:ScopeOtherBranch }).CompletionText
        $results | Should -Contain 'other'
        $results | Should -Not -Contain 'topic'
        $results | Should -Not -Contain 'legacy'
    }

    It 'matches moved ADO sessions for <Remote>' -ForEach @(
        @{ Remote = 'https://dev.azure.com/acme/Project%20Name/_git/widget' }
        @{ Remote = 'https://dev.azure.com/AcMe/Project%20Name/_git/widget.git' }
        @{ Remote = 'https://dev.azure.com/acme/DefaultCollection/Project%20Name/_git/widget.git' }
        @{ Remote = 'git@ssh.dev.azure.com:v3/acme/Project%20Name/widget' }
        @{ Remote = 'ssh://git@ssh.dev.azure.com/v3/acme/Project%20Name/widget%2Egit' }
        @{ Remote = 'https://acme.visualstudio.com/Project%20Name/_git/widget' }
        @{ Remote = 'https://acme.visualstudio.com/DefaultCollection/Project%20Name/_git/widget.git' }
    ) {
        & git -C $script:ScopeMoved remote set-url origin $Remote
        if ($LASTEXITCODE -ne 0) { throw 'Could not set ADO test remote.' }
        Add-ScopeSession -Id moved -Cwd $script:ScopeOriginal -Repository 'ACME/Project Name/widget' -Branch feature/topic
        Add-ScopeSession -Id wrong-repo -Cwd $script:ScopeMoved -Repository acme/Other/widget -Branch feature/topic
        Add-ScopeSession -Id wrong-branch -Cwd $script:ScopeMoved -Repository 'acme/Project Name/widget' -Branch feature/other
        Add-ScopeSession -Id old-legacy -Cwd $script:ScopeOriginal
        @(Get-CopilotSession).Id | Should -Be @('moved')
        @(& (Get-Module Shmuelie.Copilot) { Get-CopilotResumeCandidate }).Id | Should -Be @('moved')
        (Get-CopilotLaunchPlan).Args | Should -Contain 'moved'
    }

    It 'uses ADO identity for automatic resume, selectors, ResumeLatest, completion and ChangeDir' {
        & git -C $script:ScopeMoved remote set-url origin 'https://dev.azure.com/acme/Project%20Name/_git/widget.git'
        if ($LASTEXITCODE -ne 0) { throw 'Could not set ADO test remote.' }
        Add-ScopeSession -Id older -Cwd $script:ScopeOriginal -Repository 'acme/Project Name/widget' -Branch feature/topic -UpdatedAt '2026-08-11T22:00:00Z'
        Add-ScopeSession -Id newer -Cwd $script:ScopeOriginal -Repository 'acme/Project Name/widget' -Branch feature/topic -UpdatedAt '2026-08-13T22:00:00Z'
        Add-ScopeSession -Id different -Cwd $script:ScopeMoved -Repository 'acme/Project Name/widget' -Branch feature/other
        Add-ScopeSession -Id local-legacy -Cwd $script:ScopeMoved -UpdatedAt '2026-08-10T22:00:00Z'
        Add-ScopeSession -Id distant-legacy -Cwd $script:ScopeOriginal
        @(Get-CopilotSession).Id | Should -Be @('newer', 'older', 'local-legacy')
        $latest = Get-CopilotLaunchPlan -ResumeLatest
        $latest.Args[[array]::IndexOf($latest.Args, '--resume') + 1] | Should -Be 'newer'
        $selected = Get-CopilotLaunchPlan -SessionSelector {
            param($Sessions)
            $Sessions.Id | Should -Be @('newer', 'older')
            $Sessions[1]
        }
        $selected.Args[[array]::IndexOf($selected.Args, '--resume') + 1] | Should -Be 'older'
        foreach ($entry in 'Get-CopilotLaunchPlan', 'Start-Copilot') {
            $attribute = (Get-Command "Shmuelie.Copilot\$entry").Parameters['ResumeSession'].Attributes |
                Where-Object { $_ -is [System.Management.Automation.ArgumentCompleterAttribute] }
            $completions = @(& $attribute.ScriptBlock $entry 'ResumeSession' '' $null @{}).CompletionText
            $completions | Should -Contain 'newer'
            $completions | Should -Contain 'older'
            $completions | Should -Contain 'local-legacy'
            $completions | Should -Not -Contain 'different'
            $completions | Should -Not -Contain 'distant-legacy'
        }

        Set-Location -LiteralPath $script:ScopePlain
        @(Get-CopilotSession).Count | Should -Be 0
        $fromOtherDirectory = Get-CopilotLaunchPlan -ChangeDir $script:ScopeMoved -ResumeLatest
        $fromOtherDirectory.Args[[array]::IndexOf($fromOtherDirectory.Args, '--resume') + 1] | Should -Be 'newer'
        $startPlan = Start-Copilot -ChangeDir $script:ScopeMoved -ResumeLatest -PassThru
        $startPlan.Args[[array]::IndexOf($startPlan.Args, '--resume') + 1] | Should -Be 'newer'
        foreach ($entry in 'Get-CopilotLaunchPlan', 'Start-Copilot') {
            $attribute = (Get-Command "Shmuelie.Copilot\$entry").Parameters['ResumeSession'].Attributes |
                Where-Object { $_ -is [System.Management.Automation.ArgumentCompleterAttribute] }
            $changeDirResults = @(& $attribute.ScriptBlock $entry 'ResumeSession' '' $null @{ ChangeDir = $script:ScopeMoved }).CompletionText
            $changeDirResults | Should -Contain 'older'
            $changeDirResults | Should -Not -Contain 'different'
        }
        (Get-Location).Path | Should -Be $script:ScopePlain
    }

    It 'keeps ADO legacy fallback at the exact directory only when known fields agree' {
        & git -C $script:ScopeMoved remote set-url origin 'git@ssh.dev.azure.com:v3/acme/Project%20Name/widget'
        if ($LASTEXITCODE -ne 0) { throw 'Could not set ADO test remote.' }
        Add-ScopeSession -Id legacy -Cwd $script:ScopeMoved
        Add-ScopeSession -Id partial-repo -Cwd $script:ScopeMoved -Repository 'acme/Project Name/widget' -UpdatedAt '2026-08-11T22:00:00Z'
        Add-ScopeSession -Id partial-branch -Cwd $script:ScopeMoved -Branch feature/topic -UpdatedAt '2026-08-10T22:00:00Z'
        Add-ScopeSession -Id conflicting-repo -Cwd $script:ScopeMoved -Repository acme/Other/widget
        Add-ScopeSession -Id conflicting-branch -Cwd $script:ScopeMoved -Branch feature/other
        Add-ScopeSession -Id complete-wrong -Cwd $script:ScopeMoved -Repository acme/Other/widget -Branch feature/topic
        Add-ScopeSession -Id moved-legacy -Cwd $script:ScopeOriginal
        @(Get-CopilotSession).Id | Should -Be @('legacy', 'partial-repo', 'partial-branch')
        @(Get-CopilotSession -All).Id | Should -Contain 'complete-wrong'
        @(Get-CopilotSession -Cwd ([WildcardPattern]::Escape($script:ScopeMoved))).Id | Should -Contain 'conflicting-repo'
        (Get-CopilotSession -Id moved-legacy).Id | Should -Be 'moved-legacy'
    }

    It 'does not widen ADO scope for <Remote>' -ForEach @(
        @{ Remote = 'https://dev.azure.com/acme/Project%2FName/_git/widget' }
        @{ Remote = 'https://dev.azure.com/acme/Project%ZZName/_git/widget' }
        @{ Remote = 'https://dev.azure.com/acme/Project Name/_git/widget' }
        @{ Remote = 'https://dev.azure.com/acme/Project%20Name/_git/widget/extra' }
        @{ Remote = 'https://dev.azure.com/acme/Project%20Name/_git/widget?extra=1' }
        @{ Remote = 'https://@dev.azure.com/acme/Project%20Name/_git/widget' }
        @{ Remote = 'https://dev.azure.com/acme/Project%20Name/_git/%2Egit' }
        @{ Remote = 'git@ssh.dev.azure.com:v3/acme/Project%20Name/widget/extra' }
        @{ Remote = 'ssh://other@ssh.dev.azure.com/v3/acme/Project%20Name/widget' }
        @{ Remote = 'https://acme.visualstudio.com/DefaultCollection/Project%20Name/_git/widget#fragment' }
    ) {
        & git -C $script:ScopeMoved remote set-url origin $Remote
        if ($LASTEXITCODE -ne 0) { throw 'Could not set ADO test remote.' }
        Add-ScopeSession -Id distant -Cwd $script:ScopeOriginal -Repository 'acme/Project Name/widget' -Branch feature/topic
        Add-ScopeSession -Id local -Cwd $script:ScopeMoved
        @(Get-CopilotSession).Id | Should -Be @('local')
        (Get-CopilotLaunchPlan -ResumeLatest).Args | Should -Contain 'local'
    }

    It 'treats multiple origin URLs as ambiguous even when both encode the same ADO identity' {
        & git -C $script:ScopeMoved remote set-url origin 'https://dev.azure.com/acme/Project%20Name/_git/widget'
        & git -C $script:ScopeMoved config --add remote.origin.url 'git@ssh.dev.azure.com:v3/acme/Project%20Name/widget'
        if ($LASTEXITCODE -ne 0) { throw 'Could not add ambiguous ADO origin.' }
        Add-ScopeSession -Id distant -Cwd $script:ScopeOriginal -Repository 'acme/Project Name/widget' -Branch feature/topic
        Add-ScopeSession -Id local -Cwd $script:ScopeMoved
        @(Get-CopilotSession).Id | Should -Be @('local')
    }

    It 'completes matching IDs without opening unrelated locked metadata or event histories for <Entry>' -ForEach @(
        @{ Entry = 'Get-CopilotLaunchPlan' }
        @{ Entry = 'Start-Copilot' }
    ) {
        Add-ScopeSession -Id topic -Cwd $script:ScopeOriginal -Repository owner/repo-a -Branch feature/topic
        Add-ScopeSession -Id other -Cwd $script:ScopeOriginal -Repository owner/repo-a -Branch feature/other
        Add-ScopeSession -Id locked-topic -Cwd $script:ScopeOriginal -Repository owner/repo-a -Branch feature/topic
        Add-ScopeSession -Id locked-other -Cwd $script:ScopeOriginal -Repository owner/repo-a -Branch feature/other
        Mock -ModuleName Shmuelie.Copilot Get-CopilotSession { throw 'Completion must not enumerate session event histories.' }
        $attribute = (Get-Command "Shmuelie.Copilot\$Entry").Parameters['ResumeSession'].Attributes |
            Where-Object { $_ -is [System.Management.Automation.ArgumentCompleterAttribute] }
        $locks = [System.Collections.Generic.List[IO.FileStream]]::new()
        try {
            foreach ($id in 'topic', 'other', 'locked-topic', 'locked-other') {
                $events = Join-Path $script:ScopeSessionRoot $id 'events.jsonl'
                Set-Content -LiteralPath $events -Value '{"type":"synthetic"}'
                $locks.Add([IO.File]::Open($events, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None))
            }
            foreach ($id in 'locked-topic', 'locked-other') {
                $workspace = Join-Path $script:ScopeSessionRoot $id 'workspace.yaml'
                $locks.Add([IO.File]::Open($workspace, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None))
            }

            $results = @(& $attribute.ScriptBlock $Entry 'ResumeSession' 'top' $null @{}).CompletionText
            $results | Should -Be @('topic')
            $results = @(& $attribute.ScriptBlock $Entry 'ResumeSession' 'oth' $null @{ ChangeDir = $script:ScopeOtherBranch }).CompletionText
            $results | Should -Be @('other')
            $results = @(& $attribute.ScriptBlock $Entry 'ResumeSession' 'oth' $null @{ C = $script:ScopeOtherBranch }).CompletionText
            $results | Should -Be @('other')
            (Get-Location).Path | Should -Be $script:ScopeMoved
        } finally {
            foreach ($lock in $locks) { $lock.Dispose() }
        }
        Should -Invoke -ModuleName Shmuelie.Copilot Get-CopilotSession -Times 0 -Exactly
    }
}

Describe 'Copilot read-only session identity recovery' -Tag 'SessionIdentity' {
    BeforeAll {
        $script:RecoveryPlanCommand = Get-Command Shmuelie.Copilot\Get-CopilotLaunchPlan -ErrorAction Stop
        $script:RecoveryJsonCommand = Get-Command ConvertFrom-Json -ErrorAction Stop

        function Add-RecoveryConversation {
            param([string]$SessionPath, [int]$Megabytes = 9)

            $writer = [IO.File]::AppendText((Join-Path $SessionPath 'events.jsonl'))
            try {
                $writer.Write('{"data":{"content":"')
                $block = 'x' * 1MB
                for ($i = 0; $i -lt $Megabytes; $i++) { $writer.Write($block) }
                $writer.WriteLine('","type":"session.resume"},"type":"assistant.message"}')
            } finally {
                $writer.Dispose()
            }
        }

        function Add-RecoverySession {
            param(
                [string]$Id = 'recovered', [string]$Cwd = $script:RecoveryOld,
                [string]$Repository, [string]$Branch, [object[]]$Contexts,
                [string]$UpdatedAt = '2026-08-13T22:00:00Z'
            )
            $path = Join-Path $script:RecoverySessionRoot $Id
            New-Item -ItemType Directory -Path $path -Force | Out-Null
            $lines = @("name: $Id", "updated_at: $UpdatedAt")
            if ($Cwd) { $lines += "cwd: $Cwd" }
            if ($Repository) { $lines += "repository: $Repository" }
            if ($Branch) { $lines += "branch: $Branch" }
            Set-Content -LiteralPath (Join-Path $path 'workspace.yaml') -Value $lines
            if ($null -ne $Contexts) {
                $index = 0
                $events = @(foreach ($context in $Contexts) {
                    New-CopilotTestEventLine -Type $(if ($index++ -eq 0) { 'session.start' } else { 'session.resume' }) `
                        -Id "$Id-$index" -Timestamp '2026-08-13T22:00:00Z' -Data @{ sessionId = $Id; context = $context }
                })
                Set-Content -LiteralPath (Join-Path $path 'events.jsonl') -Value $events
            }
            return $path
        }

        function New-RecoveryContext {
            param(
                [string]$Repository = 'acme/Project/widget', [string]$Branch = 'feature/topic',
                [string]$Cwd = $script:RecoveryOld, [string]$HostName, [string]$GitRoot
            )
            $context = @{ repository = $Repository; branch = $Branch; cwd = $Cwd }
            if ($HostName) { $context.repositoryHost = $HostName; $context.hostType = 'ado' }
            if ($GitRoot) { $context.gitRoot = $GitRoot }
            return $context
        }
    }

    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $script:RecoveryHome = Join-Path $root 'home'
        $script:RecoverySessionRoot = Join-Path $script:RecoveryHome '.copilot' 'session-state'
        $script:RecoveryOld = Join-Path $root 'unavailable [old]'
        $script:RecoveryCurrent = Join-Path $root 'current [topic]'
        $script:RecoveryOther = Join-Path $root 'other branch'
        New-Item -ItemType Directory -Path $script:RecoveryCurrent, $script:RecoveryOther -Force | Out-Null
        $script:RecoveryOrigins = @{}
        Mock -ModuleName Shmuelie.Copilot Get-CopilotHome { $script:RecoveryHome }
        Mock -ModuleName Shmuelie.Copilot Get-CopilotSessionScope {
            [pscustomobject]@{
                Cwd = (Get-Location).Path
                Repository = 'acme/Project/widget'
                Branch = if ((Get-Location).Path -eq $script:RecoveryOther) { 'feature/other' } else { 'feature/topic' }
            }
        }
        Mock -ModuleName Shmuelie.Copilot git {
            if ($args.Count -ne 4 -or $args[0] -cne '-C' -or -not $script:RecoveryOrigins.ContainsKey($args[1])) {
                throw "Unexpected Git identity probe: $args"
            }
            $global:LASTEXITCODE = 0
            if ($args[2] -ceq 'rev-parse' -and $args[3] -ceq '--is-inside-work-tree') { return 'true' }
            throw "Unexpected Git identity arguments: $args"
        }
        # All native boundaries fail closed; the only allowed commands read synthetic origins.
        Mock -ModuleName Shmuelie.Copilot git {
            $global:LASTEXITCODE = 0
            $script:RecoveryOrigins[$args[1]]
        } -ParameterFilter {
            $args.Count -eq 5 -and $args[0] -ceq '-C' -and $args[2] -ceq 'config' -and
            $args[3] -ceq '--get-all' -and $args[4] -ceq 'remote.origin.url' -and
            $script:RecoveryOrigins.ContainsKey($args[1])
        }
        Mock -ModuleName Shmuelie.Copilot Get-Command { throw "Unexpected discovery: $Name" }
        Mock -ModuleName Shmuelie.Copilot Get-Command { [pscustomobject]@{ Source = 'unused-copilot' } } -ParameterFilter {
            $Name.Count -eq 1 -and $Name[0] -eq 'copilot' -and $CommandType -eq 'Application'
        }
        Mock -ModuleName Shmuelie.Copilot Get-Command { $script:RecoveryPlanCommand } -ParameterFilter {
            $Name.Count -eq 1 -and $Name[0] -eq 'Get-CopilotLaunchPlan'
        }
        Mock -ModuleName Shmuelie.Copilot Invoke-CopilotSessionChoice { throw 'Unexpected interactive selection.' }
        $script:RecoveryCaller = Get-Location
        Set-Location -LiteralPath $script:RecoveryCurrent
    }

    AfterEach { Set-Location -LiteralPath $script:RecoveryCaller.Path }

    It 'recovers absent fields from lifecycle without changing recorded metadata - <Case>' -ForEach @(
        @{ Case = 'repository'; Repository = ''; Branch = 'feature/topic'; MissingCwd = $false }
        @{ Case = 'branch'; Repository = 'acme/Project/widget'; Branch = ''; MissingCwd = $false }
        @{ Case = 'both'; Repository = ''; Branch = ''; MissingCwd = $false }
        @{ Case = 'directory too'; Repository = ''; Branch = ''; MissingCwd = $true }
    ) {
        $cwd = if ($MissingCwd) { '' } else { $script:RecoveryOld }
        $path = Add-RecoverySession -Cwd $cwd -Repository $Repository -Branch $Branch -Contexts (New-RecoveryContext)
        $before = Get-AtomicMergeSourceSnapshot -Path $path
        $session = Get-CopilotSession -ErrorAction Stop
        $session.Id | Should -Be 'recovered'
        $session.Repository | Should -Be $(if ($Repository) { $Repository } else { $null })
        $session.Branch | Should -Be $(if ($Branch) { $Branch } else { $null })
        $session.Cwd | Should -Be $(if ($cwd) { $cwd } else { $null })
        $candidate = & (Get-Module Shmuelie.Copilot) { Get-CopilotResumeCandidate }
        $candidate.Repository | Should -Be 'acme/Project/widget'
        $candidate.Branch | Should -Be 'feature/topic'
        $candidate.Cwd | Should -Be $script:RecoveryOld
        @(Get-CopilotSession -Repository '*' -Branch '*' -ErrorAction Stop) | Should -HaveCount 0
        Get-AtomicMergeSourceSnapshot -Path $path | Should -Be $before
    }

    It 'normalizes legacy identity only with independent hostname evidence - <Case>' -ForEach @(
        @{ Case = 'collection'; Repository = 'DefaultCollection/Project/widget'; HostOnly = $false }
        @{ Case = 'organization-less'; Repository = 'Project/widget'; HostOnly = $false }
        @{ Case = 'hostname only'; Repository = 'DefaultCollection/Project/widget'; HostOnly = $true }
    ) {
        $context = New-RecoveryContext -Repository $(if ($HostOnly) { '' } else { $Repository }) -HostName 'AcMe.visualstudio.com'
        $path = Add-RecoverySession -Repository $Repository -Branch feature/topic -Contexts $context
        $before = Get-AtomicMergeSourceSnapshot -Path $path
        @(Get-CopilotSession -ErrorAction Stop).Id | Should -Be @('recovered')
        (Get-CopilotLaunchPlan).Args | Should -Contain 'recovered'
        Get-AtomicMergeSourceSnapshot -Path $path | Should -Be $before
    }

    It 'does not infer an organization from current scope, suffixes or unavailable paths - <Case>' -ForEach @(
        @{ Case = 'no journal'; Contexts = $null }
        @{ Case = 'legacy context only'; Contexts = @(@{ repository = 'DefaultCollection/Project/widget'; branch = 'feature/topic' }) }
        @{ Case = 'organization-less context only'; Contexts = @(@{ repository = 'Project/widget'; branch = 'feature/topic' }) }
    ) {
        Add-RecoverySession -Repository 'DefaultCollection/Project/widget' -Branch feature/topic -Contexts $Contexts | Out-Null
        @(Get-CopilotSession -ErrorAction Stop) | Should -HaveCount 0
        @(& (Get-Module Shmuelie.Copilot) { Get-CopilotResumeCandidate }) | Should -HaveCount 0
    }

    It 'uses the latest lifecycle snapshot rather than an earlier matching context - <Case>' -ForEach @(
        @{ Case = 'resume'; Type = 'session.resume'; Latest = @{ repository = 'acme/Project/widget'; branch = 'feature/other' }; Expected = 'recovered' }
        @{ Case = 'context change'; Type = 'session.context_changed'; Latest = @{ repository = 'acme/Project/widget'; branch = 'feature/other' }; Expected = 'recovered' }
        @{ Case = 'other organization'; Type = 'session.resume'; Latest = @{ repository = 'other/Project/widget'; branch = 'feature/other' }; Expected = $null }
        @{ Case = 'missing new context'; Type = 'session.resume'; Latest = $null; Expected = $null }
        @{ Case = 'partial new context'; Type = 'session.context_changed'; Latest = @{ branch = 'feature/other' }; Expected = $null }
    ) {
        $path = Add-RecoverySession -Contexts (New-RecoveryContext)
        Add-Content -LiteralPath (Join-Path $path 'events.jsonl') -Value (
            New-CopilotTestEventLine -Type $Type -Id later -Timestamp '2026-08-14T22:00:00Z' -Data @{ context = $Latest })
        Set-Location -LiteralPath $script:RecoveryOther
        $actual = @(Get-CopilotSession -ErrorAction Stop)
        if ($Expected) { $actual.Id | Should -Be @($Expected) } else { $actual | Should -HaveCount 0 }
    }

    It 'never overwrites conflicting known metadata or borrows unrelated directory context - <Case>' -ForEach @(
        @{ Case = 'known repository'; Repository = 'other/Project/widget'; Branch = ''; ContextRepository = 'acme/Project/widget'; ContextBranch = 'feature/topic'; DifferentCwd = $false }
        @{ Case = 'conflicting context repository'; Repository = 'acme/Project/widget'; Branch = ''; ContextRepository = 'other/Project/widget'; ContextBranch = 'feature/topic'; DifferentCwd = $false }
        @{ Case = 'known branch'; Repository = ''; Branch = 'feature/other'; ContextRepository = 'acme/Project/widget'; ContextBranch = 'feature/topic'; DifferentCwd = $false }
        @{ Case = 'conflicting context branch'; Repository = ''; Branch = 'feature/topic'; ContextRepository = 'acme/Project/widget'; ContextBranch = 'feature/other'; DifferentCwd = $false }
        @{ Case = 'branch case'; Repository = ''; Branch = 'Feature/topic'; ContextRepository = 'acme/Project/widget'; ContextBranch = 'feature/topic'; DifferentCwd = $false }
        @{ Case = 'different directory'; Repository = ''; Branch = ''; ContextRepository = 'acme/Project/widget'; ContextBranch = 'feature/topic'; DifferentCwd = $true }
    ) {
        $context = New-RecoveryContext -Repository $ContextRepository -Branch $ContextBranch -Cwd $(if ($DifferentCwd) { $script:RecoveryOther } else { $script:RecoveryOld })
        Add-RecoverySession -Repository $Repository -Branch $Branch -Contexts $context | Out-Null
        @(Get-CopilotSession -ErrorAction Stop) | Should -HaveCount 0
        @(& (Get-Module Shmuelie.Copilot) { Get-CopilotResumeCandidate }) | Should -HaveCount 0
    }

    It 'accepts an applicable lifecycle git root without replacing the recorded directory' {
        $context = New-RecoveryContext -Cwd (Join-Path $script:RecoveryOld 'subdirectory') -GitRoot $script:RecoveryOld
        Add-RecoverySession -Contexts $context | Out-Null
        $session = Get-CopilotSession -ErrorAction Stop
        $session.Id | Should -Be 'recovered'
        $session.Cwd | Should -Be $script:RecoveryOld
        (Get-CopilotLaunchPlan -ErrorAction Stop).Args | Should -Contain 'recovered'
    }

    It 'rejects a conflicting lifecycle git root when no context cwd is available' {
        Add-RecoverySession -Contexts (
            New-RecoveryContext -Cwd '' -GitRoot $script:RecoveryOther) | Out-Null
        @(Get-CopilotSession -ErrorAction Stop) | Should -HaveCount 0
        @(& (Get-Module Shmuelie.Copilot) { Get-CopilotResumeCandidate }) | Should -HaveCount 0
    }

    It 'rejects identical project and repository names in another verified organization' {
        Add-RecoverySession -Repository 'DefaultCollection/Project/widget' -Branch feature/topic -Contexts (
            New-RecoveryContext -Repository 'DefaultCollection/Project/widget' -HostName 'other.visualstudio.com') | Out-Null
        @(Get-CopilotSession -ErrorAction Stop) | Should -HaveCount 0
        (Get-CopilotSession -Id recovered).Repository | Should -Be 'DefaultCollection/Project/widget'
    }

    It 'validates lifecycle host evidence without borrowing organization from a modern host - <Case>' -ForEach @(
        @{ Case = 'modern canonical'; HostName = 'dev.azure.com'; Repository = 'acme/Project/widget'; HostType = 'ado'; Expected = $true }
        @{ Case = 'SSH canonical'; HostName = 'ssh.dev.azure.com'; Repository = 'acme/Project/widget'; HostType = 'azure-devops'; Expected = $true }
        @{ Case = 'modern legacy unresolved'; HostName = 'dev.azure.com'; Repository = 'Project/widget'; HostType = 'ado'; Expected = $false }
        @{ Case = 'hostname conflicts with organization'; HostName = 'other.visualstudio.com'; Repository = 'acme/Project/widget'; HostType = 'ado'; Expected = $false }
        @{ Case = 'hostname conflicts with provider'; HostName = 'acme.visualstudio.com'; Repository = 'Project/widget'; HostType = 'github'; Expected = $false }
        @{ Case = 'GitHub host conflicts with ADO'; HostName = 'github.com'; Repository = 'acme/Project/widget'; HostType = 'github'; Expected = $false }
    ) {
        $context = New-RecoveryContext -Repository $Repository -HostName $HostName
        $context.hostType = $HostType
        Add-RecoverySession -Contexts $context | Out-Null
        $sessions = @(Get-CopilotSession -ErrorAction Stop)
        if ($Expected) { $sessions.Id | Should -Be @('recovered') }
        else { $sessions | Should -HaveCount 0 }
    }

    It 'recognizes lifecycle envelopes independently of JSON property order and escaping - <Case>' -ForEach @(
        @{ Case = 'data before type'; EscapedType = $false; FullyEscaped = $false }
        @{ Case = 'escaped type'; EscapedType = $true; FullyEscaped = $false }
        @{ Case = 'fully escaped type'; EscapedType = $true; FullyEscaped = $true }
    ) {
        $path = Add-RecoverySession
        $line = [ordered]@{ data = @{ context = (New-RecoveryContext) }; id = 'ordered'; type = 'session.start' } |
            ConvertTo-Json -Depth 10 -Compress
        if ($EscapedType) { $line = $line.Replace('"type":"session.start"', '"ty\u0070e":"session\u002estart"') }
        if ($FullyEscaped) {
            $escaped = -join ('session.start'.ToCharArray() | ForEach-Object { '\u{0:x4}' -f [int]$_ })
            $line = $line.Replace('session\u002estart', $escaped)
        }
        Set-Content -LiteralPath (Join-Path $path 'events.jsonl') -Value $line
        @(Get-CopilotSession -ErrorAction Stop).Id | Should -Be @('recovered')
    }

    It 'recovers from one surviving recorded origin without reading its present branch - <Case>' -ForEach @(
        @{ Case = 'missing repository'; Repository = ''; Journal = $false }
        @{ Case = 'legacy collection'; Repository = 'DefaultCollection/Project/widget'; Journal = $false }
        @{ Case = 'organization-less'; Repository = 'Project/widget'; Journal = $false }
        @{ Case = 'context git root'; Repository = 'DefaultCollection/Project/widget'; Journal = $true }
    ) {
        $surviving = if ($Journal) { Join-Path $TestDrive 'surviving git root' } else { $script:RecoveryOld }
        New-Item -ItemType Directory -Path $surviving -Force | Out-Null
        $script:RecoveryOrigins[$surviving] = @('https://dev.azure.com/acme/Project/_git/widget')
        $contexts = if ($Journal) { @(New-RecoveryContext -Repository $Repository -GitRoot $surviving) } else { $null }
        Add-RecoverySession -Repository $Repository -Branch feature/topic -Contexts $contexts | Out-Null
        @(Get-CopilotSession -ErrorAction Stop).Id | Should -Be @('recovered')
        Should -Invoke -ModuleName Shmuelie.Copilot git -Times 0 -ParameterFilter {
            $args -contains 'HEAD' -or $args -contains 'symbolic-ref' -or $args -contains '--show-current'
        }
    }

    It 'does not replace a missing historical branch with the current recorded worktree branch' {
        New-Item -ItemType Directory -Path $script:RecoveryOld -Force | Out-Null
        $script:RecoveryOrigins[$script:RecoveryOld] = @('https://dev.azure.com/acme/Project/_git/widget')
        Add-RecoverySession | Out-Null
        @(Get-CopilotSession -ErrorAction Stop) | Should -HaveCount 0
        @(& (Get-Module Shmuelie.Copilot) { Get-CopilotResumeCandidate }) | Should -HaveCount 0
        Should -Invoke -ModuleName Shmuelie.Copilot git -Times 0 -ParameterFilter { $args -contains 'symbolic-ref' }
    }

    It 'does not recover from incompatible or conflicting surviving origins - <Case>' -ForEach @(
        @{ Case = 'different organization'; Origin = @('https://dev.azure.com/other/Project/_git/widget'); Second = $null; Diagnostic = $false }
        @{ Case = 'different repository'; Origin = @('https://dev.azure.com/acme/Project/_git/other'); Second = $null; Diagnostic = $false }
        @{ Case = 'ambiguous equivalent URLs'; Origin = @('https://dev.azure.com/acme/Project/_git/widget', 'git@ssh.dev.azure.com:v3/acme/Project/widget'); Second = $null; Diagnostic = $true }
        @{ Case = 'missing origin'; Origin = @(); Second = $null; Diagnostic = $true }
        @{ Case = 'unrecognized origin'; Origin = @('https://example.test/Project/widget'); Second = $null; Diagnostic = $true }
        @{ Case = 'conflicting recorded paths'; Origin = @('https://dev.azure.com/acme/Project/_git/widget'); Second = 'https://dev.azure.com/other/Project/_git/widget'; Diagnostic = $false }
    ) {
        New-Item -ItemType Directory -Path $script:RecoveryOld -Force | Out-Null
        $script:RecoveryOrigins[$script:RecoveryOld] = $Origin
        $contexts = if ($Second) {
            $gitRoot = Join-Path $TestDrive 'second recorded root'
            New-Item -ItemType Directory -Path $gitRoot -Force | Out-Null
            $script:RecoveryOrigins[$gitRoot] = @($Second)
            @(New-RecoveryContext -Repository 'DefaultCollection/Project/widget' -GitRoot $gitRoot)
        } else { $null }
        Add-RecoverySession -Repository 'DefaultCollection/Project/widget' -Branch feature/topic -Contexts $contexts | Out-Null
        $errors = @()
        @(Get-CopilotSession -ErrorAction SilentlyContinue -ErrorVariable errors) | Should -HaveCount 0
        if ($Diagnostic) {
            $errors.Count | Should -BeGreaterThan 0
            $errors[-1].FullyQualifiedErrorId | Should -BeLike 'InvalidCopilotSessionIdentity*'
        } else { $errors | Should -HaveCount 0 }
    }

    It 'puts recovered sessions in canonical preference across all launch and completion surfaces - <Entry>' -ForEach @(
        @{ Entry = 'Get-CopilotLaunchPlan' }
        @{ Entry = 'Start-Copilot' }
    ) {
        $path = Add-RecoverySession -Contexts (New-RecoveryContext)
        Add-RecoveryConversation -SessionPath $path
        Add-RecoverySession -Id canonical -Repository acme/Project/widget -Branch feature/topic -UpdatedAt '2026-08-12T22:00:00Z' | Out-Null
        Add-RecoverySession -Id unresolved -Cwd $script:RecoveryCurrent -UpdatedAt '2026-08-14T22:00:00Z' | Out-Null
        $script:RecoveryOrigins[$script:RecoveryCurrent] = @('https://dev.azure.com/acme/Project/_git/widget')
        @(Get-CopilotSession).Id | Should -Be @('unresolved', 'recovered', 'canonical')
        @(& (Get-Module Shmuelie.Copilot) { Get-CopilotResumeCandidate }).Id | Should -Be @('recovered', 'canonical')
        $entrypoint = Get-Command "Shmuelie.Copilot\$Entry"
        $options = @{ ChangeDir = $script:RecoveryCurrent; ResumeLatest = $true }
        if ($Entry -eq 'Start-Copilot') { $options.PassThru = $true }
        Set-Location -LiteralPath $script:RecoveryOther
        $plan = & $entrypoint @options
        $plan.Args[[array]::IndexOf($plan.Args, '--resume') + 1] | Should -Be 'recovered'
        $options.Remove('ResumeLatest')
        $options.SessionSelector = {
            param($Sessions)
            $Sessions.Id | Should -Be @('recovered', 'canonical')
            $Sessions[0].Repository | Should -Be 'acme/Project/widget'
            $Sessions[0]
        }
        $plan = & $entrypoint @options
        $plan.Args[[array]::IndexOf($plan.Args, '--resume') + 1] | Should -Be 'recovered'
        $attribute = $entrypoint.Parameters['ResumeSession'].Attributes |
            Where-Object { $_ -is [System.Management.Automation.ArgumentCompleterAttribute] }
        @(& $attribute.ScriptBlock $Entry 'ResumeSession' '' $null @{ C = $script:RecoveryCurrent }).CompletionText |
            Should -Be @('unresolved', 'recovered', 'canonical')
        (Get-Location).Path | Should -Be $script:RecoveryOther
    }

    It 'automatically resumes the lone recovered identity instead of a newer unresolved fallback' {
        Add-RecoverySession -Contexts (New-RecoveryContext) | Out-Null
        Add-RecoverySession -Id unresolved -Cwd $script:RecoveryCurrent -UpdatedAt '2026-08-14T22:00:00Z' | Out-Null
        $script:RecoveryOrigins[$script:RecoveryCurrent] = @('https://dev.azure.com/acme/Project/_git/widget')
        $plan = Get-CopilotLaunchPlan -SessionSelector { throw 'Recovered canonical identity must win.' }
        $plan.Args[[array]::IndexOf($plan.Args, '--resume') + 1] | Should -Be 'recovered'
    }

    It 'retains conservative same-directory fallback and explicit ID, All and Cwd semantics' {
        Add-RecoverySession -Id fallback -Cwd $script:RecoveryCurrent -Branch feature/topic | Out-Null
        $script:RecoveryOrigins[$script:RecoveryCurrent] = @('https://dev.azure.com/acme/Project/_git/widget')
        $path = Add-RecoverySession -Repository 'other/Project/widget' -Branch feature/other
        Set-Content -LiteralPath (Join-Path $path 'events.jsonl') -Value '{"type":"session.start","data":{"context":42}}'
        @(Get-CopilotSession -ErrorAction Stop).Id | Should -Be @('fallback')
        Mock -ModuleName Shmuelie.Copilot Resolve-CopilotSessionIdentity { throw 'Explicit scope must not perform recovery.' }
        @(Get-CopilotSession -All -ErrorAction Stop).Count | Should -Be 2
        (Get-CopilotSession -Id recovered -ErrorAction Stop).Repository | Should -Be 'other/Project/widget'
        @(Get-CopilotSession -Cwd ([WildcardPattern]::Escape($script:RecoveryOld)) -ErrorAction Stop).Id | Should -Be @('recovered')
        (Get-CopilotLaunchPlan -ResumeSession recovered).Args | Should -Contain 'recovered'
    }

    It 'diagnoses malformed recovery evidence and supports ErrorAction Stop - <Case>' -ForEach @(
        @{ Case = 'invalid JSON'; Journal = '{"type":"session.start","data":' }
        @{ Case = 'invalid data'; Journal = '{"type":"session.start","data":[]}' }
        @{ Case = 'invalid context'; Journal = '{"type":"session.start","data":{"context":42}}' }
        @{ Case = 'invalid field'; Journal = '{"type":"session.start","data":{"context":{"repository":42}}}' }
        @{ Case = 'wrong session ID'; Journal = '{"type":"session.start","data":{"sessionId":"someone-else","context":{}}}' }
        @{ Case = 'host suffix attack'; Journal = '{"type":"session.start","data":{"context":{"repository":"Project/widget","branch":"feature/topic","repositoryHost":"acme.visualstudio.com.evil.test"}}}' }
        @{ Case = 'host with path'; Journal = '{"type":"session.start","data":{"context":{"repository":"Project/widget","branch":"feature/topic","repositoryHost":"acme.visualstudio.com/DefaultCollection"}}}' }
    ) {
        $path = Add-RecoverySession
        Set-Content -LiteralPath (Join-Path $path 'events.jsonl') -Value $Journal
        $errors = @()
        @(Get-CopilotSession -ErrorAction SilentlyContinue -ErrorVariable errors) | Should -HaveCount 0
        $errors[-1].FullyQualifiedErrorId | Should -BeLike 'InvalidCopilotSessionIdentity*'
        $errors[-1].Exception.Message | Should -BeLike '*recovered*'
        { Get-CopilotSession -ErrorAction Stop } | Should -Throw '*identity recovery evidence*'
        { Get-CopilotLaunchPlan -ErrorAction Stop } | Should -Throw '*identity recovery evidence*'
        { & (Get-Module Shmuelie.Copilot) { Complete-CopilotResumeSession -WordToComplete rec -ErrorAction Stop } } |
            Should -Throw '*identity recovery evidence*'
    }

    It 'recovers on both sides of former journal scan limits - <Case>' -ForEach @(
        @{ Case = 'line before'; ByteLimit = $false; Size = 8191 }
        @{ Case = 'line at'; ByteLimit = $false; Size = 8192 }
        @{ Case = 'line after'; ByteLimit = $false; Size = 8193 }
        @{ Case = 'byte before'; ByteLimit = $true; Size = (8MB - 1) }
        @{ Case = 'byte at'; ByteLimit = $true; Size = 8MB }
        @{ Case = 'byte after'; ByteLimit = $true; Size = (8MB + 1) }
    ) {
        $path = Add-RecoverySession -Contexts (New-RecoveryContext)
        $journal = Join-Path $path 'events.jsonl'
        if ($ByteLimit) {
            $original = [IO.File]::ReadAllText($journal)
            $padding = $Size - [Text.Encoding]::UTF8.GetByteCount($original)
            [IO.File]::WriteAllText($journal, ($original + (' ' * $padding)), [Text.UTF8Encoding]::new($false))
        } else {
            Add-Content -LiteralPath $journal -Value (@(' ') * ($Size - 1))
        }
        $errors = @()
        $sessions = @(Get-CopilotSession -ErrorAction SilentlyContinue -ErrorVariable errors)
        $sessions.Id | Should -Be @('recovered')
        $errors | Should -HaveCount 0
    }

    It 'uses only the latest lifecycle beyond a large conversation record - <Case>' -ForEach @(
        @{ Case = 'new branch'; Context = @{ repository = 'acme/Project/widget'; branch = 'feature/other' }; Expected = $true }
        @{ Case = 'missing context'; Context = $null; Expected = $false }
        @{ Case = 'partial context'; Context = @{ branch = 'feature/other' }; Expected = $false }
        @{ Case = 'other repository'; Context = @{ repository = 'other/Project/widget'; branch = 'feature/other' }; Expected = $false }
    ) {
        $path = Add-RecoverySession -Contexts (New-RecoveryContext)
        Add-RecoveryConversation -SessionPath $path
        Add-Content -LiteralPath (Join-Path $path 'events.jsonl') -Value (
            New-CopilotTestEventLine -Type session.context_changed -Id latest -Timestamp '2026-08-14T22:00:00Z' -Data @{ context = $Context })
        Set-Location -LiteralPath $script:RecoveryOther
        $before = Get-AtomicMergeSourceSnapshot -Path $path
        $sessions = @(Get-CopilotSession -ErrorAction Stop)
        if ($Expected) { $sessions.Id | Should -Be @('recovered') }
        else { $sessions | Should -HaveCount 0 }
        Get-AtomicMergeSourceSnapshot -Path $path | Should -Be $before
    }

    It 'skips a large conversation line without allocating its payload' {
        $path = Add-RecoverySession -Contexts (New-RecoveryContext)
        Add-RecoveryConversation -SessionPath $path -Megabytes 16
        @(Get-CopilotSession -ErrorAction Stop).Id | Should -Be @('recovered')
        $before = [GC]::GetAllocatedBytesForCurrentThread()
        $records = [Shmuelie.Copilot.SessionIdentityJournal]::Read((Join-Path $path 'events.jsonl'))
        try {
            $records.MoveNext() | Should -BeTrue
            $records.Current.Json | Should -BeLike '*session.start*'
            $records.MoveNext() | Should -BeFalse
        } finally {
            $records.Dispose()
        }
        ([GC]::GetAllocatedBytesForCurrentThread() - $before) | Should -BeLessThan 2MB
    }

    It 'finds lifecycle changes beyond the former line limit - <Case>' -ForEach @(
        @{ Case = 'later branch'; Context = @{ repository = 'acme/Project/widget'; branch = 'feature/other' }; Expected = $true }
        @{ Case = 'later missing context'; Context = $null; Expected = $false }
    ) {
        $path = Add-RecoverySession -Contexts (New-RecoveryContext)
        $journal = Join-Path $path 'events.jsonl'
        $conversation = New-CopilotTestEventLine -Type assistant.message -Id filler -Timestamp '2026-08-14T22:00:00Z' -Data @{ content = 'not lifecycle context' }
        $writer = [IO.File]::AppendText($journal)
        try {
            for ($i = 0; $i -lt 9000; $i++) { $writer.WriteLine($conversation) }
        } finally {
            $writer.Dispose()
        }
        Add-Content -LiteralPath $journal -Value (
            New-CopilotTestEventLine -Type session.resume -Id latest -Timestamp '2026-08-14T22:00:00Z' -Data @{ context = $Context })
        Set-Location -LiteralPath $script:RecoveryOther
        $sessions = @(Get-CopilotSession -ErrorAction Stop)
        if ($Expected) { $sessions.Id | Should -Be @('recovered') }
        else { $sessions | Should -HaveCount 0 }
    }

    It 'preserves Unicode and physical record boundaries - <Case>' -ForEach @(
        @{ Case = 'UTF-8 with BOM and CRLF'; Encoding = [Text.UTF8Encoding]::new($true); Newline = "`r`n" }
        @{ Case = 'UTF-16 little endian and LF'; Encoding = [Text.Encoding]::Unicode; Newline = "`n" }
        @{ Case = 'UTF-16 big endian and CR'; Encoding = [Text.Encoding]::BigEndianUnicode; Newline = "`r" }
    ) {
        $path = Add-RecoverySession
        $context = New-RecoveryContext
        $context.cwd = $script:RecoveryOld
        $lifecycle = New-CopilotTestEventLine -Type session.start -Id unicode -Timestamp '2026-08-14T22:00:00Z' -Data @{ context = $context }
        $payload = ([string][char]0x03bb * 16383) + '\"}\\'
        $conversation = '{"data":{"content":"' + $payload + '"},"type":"assistant.message"}'
        [IO.File]::WriteAllText((Join-Path $path 'events.jsonl'),
            $conversation + $Newline + $lifecycle + $Newline, $Encoding)
        @(Get-CopilotSession -ErrorAction Stop).Id | Should -Be @('recovered')
    }

    It 'leaves incomplete recovery unresolved with verbose-only diagnostics - <Case>' -ForEach @(
        @{ Case = 'lifecycle'; Tail = '{"type":"session.resume","data":{"context":'; SameDirectory = $false }
        @{ Case = 'conversation'; Tail = '{"type":"assistant.message","data":{"content":"unfinished'; SameDirectory = $false }
        @{ Case = 'unknown envelope'; Tail = '{"data":{"context":'; SameDirectory = $false }
        @{ Case = 'recorded fallback'; Tail = '{"type":"session.resume","data":'; SameDirectory = $true }
    ) {
        $cwd = if ($SameDirectory) { $script:RecoveryCurrent } else { $script:RecoveryOld }
        $path = Add-RecoverySession -Cwd $cwd -Branch feature/topic -Contexts (New-RecoveryContext -Cwd $cwd)
        [IO.File]::AppendAllText((Join-Path $path 'events.jsonl'), $Tail)
        $before = Get-AtomicMergeSourceSnapshot -Path $path
        $errors = @()
        $warnings = @()
        $output = @(Get-CopilotSession -Verbose -ErrorAction Stop -ErrorVariable errors -WarningVariable warnings 4>&1)
        @($output | Where-Object { $_ -is [System.Management.Automation.VerboseRecord] }).Message |
            Should -Contain "Identity recovery unavailable for Copilot session 'recovered': Identity recovery journal has an incomplete trailing record."
        $sessions = @($output | Where-Object { $_ -isnot [System.Management.Automation.VerboseRecord] })
        $candidates = @(& (Get-Module Shmuelie.Copilot) { Get-CopilotResumeCandidate -ErrorAction Stop })
        if ($SameDirectory) {
            $sessions.Id | Should -Be @('recovered')
            $candidates.Id | Should -Be @('recovered')
            $candidates[0].Repository | Should -BeNullOrEmpty
            $candidates[0].Branch | Should -Be 'feature/topic'
        } else {
            $sessions | Should -HaveCount 0
            $candidates | Should -HaveCount 0
            (Get-CopilotLaunchPlan -ErrorAction Stop).Args | Should -Not -Contain 'recovered'
        }
        $errors | Should -HaveCount 0
        $warnings | Should -HaveCount 0
        Get-AtomicMergeSourceSnapshot -Path $path | Should -Be $before
    }

    It 'accepts a complete final lifecycle record without a newline' {
        $path = Add-RecoverySession
        $line = New-CopilotTestEventLine -Type session.start -Id complete -Timestamp '2026-08-14T22:00:00Z' -Data @{
            context = (New-RecoveryContext)
        }
        [IO.File]::WriteAllText((Join-Path $path 'events.jsonl'), $line)
        @(Get-CopilotSession -ErrorAction Stop).Id | Should -Be @('recovered')
    }

    It 'closes journal readers after lifecycle validation fails' {
        $path = Add-RecoverySession
        $journal = Join-Path $path 'events.jsonl'
        Set-Content -LiteralPath $journal -Value '{"type":"session.start","data":[]}'
        { Get-CopilotSession -ErrorAction Stop } | Should -Throw '*identity recovery evidence*'
        $exclusive = [IO.File]::Open($journal, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        $exclusive.Dispose()
    }

    It 'discards recovery when a journal changes during the scan - <Case>' -ForEach @(
        @{ Case = 'appended'; Delete = $false }
        @{ Case = 'removed'; Delete = $true }
    ) {
        $path = Add-RecoverySession -Contexts (New-RecoveryContext)
        $script:ChangingRecoveryJournal = Join-Path $path 'events.jsonl'
        $script:DeleteRecoveryJournal = $Delete
        Mock -ModuleName Shmuelie.Copilot ConvertFrom-Json {
            if ($script:DeleteRecoveryJournal) { [IO.File]::Delete($script:ChangingRecoveryJournal) }
            else { [IO.File]::AppendAllText($script:ChangingRecoveryJournal, "`n") }
            & $script:RecoveryJsonCommand -InputObject $InputObject -AsHashtable -ErrorAction Stop
        } -ParameterFilter { $AsHashtable }
        $output = @(Get-CopilotSession -Verbose -ErrorAction Stop 4>&1)
        @($output | Where-Object { $_ -isnot [System.Management.Automation.VerboseRecord] }) | Should -HaveCount 0
        @($output | Where-Object { $_ -is [System.Management.Automation.VerboseRecord] }).Message |
            Should -Contain "Identity recovery unavailable for Copilot session 'recovered': Identity recovery journal changed while being read."
    }

    It 'retains errors for unreadable recovery journals' {
        $path = Add-RecoverySession -Contexts (New-RecoveryContext)
        $locked = [IO.File]::Open((Join-Path $path 'events.jsonl'), [IO.FileMode]::Open,
            [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        try {
            { Get-CopilotSession -ErrorAction Stop } | Should -Throw '*identity recovery evidence*'
        } finally {
            $locked.Dispose()
        }
    }

    It 'does not parse conversation payloads or read complete and unrelated identity journals' {
        $path = Add-RecoverySession -Contexts (New-RecoveryContext)
        $nestedConversation = [ordered]@{
            data = @{ content = @{ type = 'session.resume'; data = @{ context = (New-RecoveryContext -Branch feature/other) } } }
            type = 'assistant.message'
        } | ConvertTo-Json -Depth 10 -Compress
        Add-Content -LiteralPath (Join-Path $path 'events.jsonl') -Value $nestedConversation
        Add-Content -LiteralPath (Join-Path $path 'events.jsonl') -Value '{"type":"assistant.message", intentionally not valid lifecycle JSON'
        @(Get-CopilotSession -ErrorAction Stop).Id | Should -Be @('recovered')
        Add-RecoverySession -Id complete -Repository acme/Project/widget -Branch feature/topic | Out-Null
        Add-RecoverySession -Id unrelated -Branch feature/other | Out-Null
        foreach ($id in 'complete', 'unrelated') {
            Set-Content -LiteralPath (Join-Path $script:RecoverySessionRoot $id 'events.jsonl') -Value '{"type":"session.start","data":{"context":42}}'
        }
        @(Get-CopilotSession -ErrorAction Stop).Id | Should -Contain 'complete'
        @(& (Get-Module Shmuelie.Copilot) { Get-CopilotResumeCandidate }).Id | Should -Contain 'recovered'
    }
}

Describe 'Get-CopilotSession' {
    BeforeEach {
        $testHome = Join-Path $TestDrive 'home'
        Remove-Item -LiteralPath $testHome -Recurse -Force -ErrorAction SilentlyContinue
        $script:SessionRoot = Join-Path $testHome '.copilot' 'session-state'
        $script:Workspace = Join-Path $TestDrive 'workspace'
        $script:OtherWorkspace = Join-Path $TestDrive 'other-workspace'
        New-Item -ItemType Directory -Path $script:SessionRoot, $script:Workspace, $script:OtherWorkspace -Force | Out-Null
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotHome -MockWith { $testHome }
    }

    It 'parses workspace metadata and counts optional events when present' {
        $sessionId = '11111111-2222-3333-4444-555555555555'
        $sessionPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $sessionId -Cwd $script:Workspace -Summary 'Investigate CLI helpers' -UpdatedAt '2026-08-20T18:00:00.000Z'
        Add-Content -Path (Join-Path $sessionPath 'workspace.yaml') -Value @(
            'branch: user/test-session'
            'repository: shmuelie/powershell-modules'
        )
        Set-CopilotTestEvents -SessionPath $sessionPath -Lines @(
            (New-CopilotTestEventLine -Type 'session.start' -Id 'start' -Timestamp '2026-08-20T18:00:00Z' -Data @{ sessionId = $sessionId })
            (New-CopilotTestEventLine -Type 'user.message' -Id 'user' -Timestamp '2026-08-20T18:01:00Z' -Data @{ content = 'hello' })
        )

        Push-Location $script:Workspace
        try {
            $sessions = @(Get-CopilotSession)
        } finally {
            Pop-Location
        }

        $sessions | Should -HaveCount 1
        $sessions[0].Id | Should -Be $sessionId
        $sessions[0].Name | Should -Be 'Investigate CLI helpers'
        $sessions[0].Summary | Should -Be 'Investigate CLI helpers'
        $sessions[0].Cwd | Should -Be $script:Workspace
        $sessions[0].Branch | Should -Be 'user/test-session'
        $sessions[0].Repository | Should -Be 'shmuelie/powershell-modules'
        $sessions[0].UpdatedAt | Should -Be ([DateTimeOffset]::Parse('2026-08-20T18:00:00.000Z'))
        $sessions[0].EventCount | Should -Be 2
        $sessions[0].EventSize | Should -BeGreaterThan 0
        $sessions[0].Path | Should -Be $sessionPath
    }

    It 'tolerates missing optional files and filters by cwd, All, and Id' {
        $matchingId = 'aaaaaaaa-0000-0000-0000-000000000000'
        $otherId = 'bbbbbbbb-0000-0000-0000-000000000000'
        New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $matchingId -Cwd $script:Workspace -Summary 'Current workspace' | Out-Null
        $otherPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $otherId -Cwd $script:OtherWorkspace -Summary 'Other workspace'
        Remove-Item -LiteralPath (Join-Path $otherPath 'events.jsonl') -Force -ErrorAction SilentlyContinue

        Push-Location $script:Workspace
        try {
            $currentSessions = @(Get-CopilotSession)
            $allSessions = @(Get-CopilotSession -All)
            $specificSession = Get-CopilotSession -Id $otherId
        } finally {
            Pop-Location
        }

        $currentSessions.Id | Should -Be @($matchingId)
        @($allSessions.Id | Sort-Object) | Should -Be @($matchingId, $otherId)
        $specificSession.Id | Should -Be $otherId
        $specificSession.EventCount | Should -Be 0
        $specificSession.EventSize | Should -Be 0
    }

    It 'skips reading events.jsonl when SkipEventCount is supplied while still populating EventSize' {
        $sessionId = 'cccccccc-0000-0000-0000-000000000000'
        $sessionPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $sessionId -Cwd $script:Workspace -Summary 'Locked events skipped'
        $eventsPath = Join-Path $sessionPath 'events.jsonl'
        Set-CopilotTestEvents -SessionPath $sessionPath -Lines @('{"type":"session.start"}', '{"type":"user.message"}')

        $locked = [System.IO.FileStream]::new($eventsPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        try {
            $all = @(Get-CopilotSession -All -SkipEventCount -ErrorAction Stop)
            $byId = Get-CopilotSession -Id $sessionId -SkipEventCount -ErrorAction Stop
        } finally {
            $locked.Dispose()
        }

        $all | Should -HaveCount 1
        $all[0].EventCount | Should -Be 0
        $all[0].EventSize | Should -BeGreaterThan 0
        $byId.EventCount | Should -Be 0
        $byId.EventSize | Should -Be $all[0].EventSize
    }
}

Describe 'Get-CopilotSession rich filters' {
    BeforeEach {
        $ErrorActionPreference = 'Stop'
        $testHome = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $script:FilterSessionRoot = Join-Path $testHome '.copilot' 'session-state'
        $script:FilterWorkspace = Join-Path $testHome 'workspace'
        $script:FilterOtherWorkspace = Join-Path $testHome 'other-workspace'
        New-Item -ItemType Directory -Path $script:FilterSessionRoot, $script:FilterWorkspace, $script:FilterOtherWorkspace -Force -ErrorAction Stop | Out-Null
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotHome -MockWith { $testHome }
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-Date -MockWith { [datetime]::new(2026, 9, 1, 12, 0, 0, [DateTimeKind]::Utc) }
        Mock -ModuleName Shmuelie.Copilot -CommandName Resume-CopilotSession -MockWith { throw 'Unexpected native resume.' }
        Mock -ModuleName Shmuelie.Copilot -CommandName Invoke-CopilotSessionPicker -MockWith { throw 'Unexpected picker.' }

        foreach ($row in @(
            @{ Id = 'old-local'; Cwd = $script:FilterWorkspace; Summary = 'Clean local'; UpdatedAt = '2026-08-01T12:00:00Z' }
            @{ Id = 'old-remote'; Cwd = $script:FilterOtherWorkspace; Summary = 'Clean remote'; UpdatedAt = '2026-08-01T13:00:00+01:00' }
            @{ Id = 'recent-local'; Cwd = $script:FilterWorkspace; Summary = 'Investigate new work'; UpdatedAt = '2026-08-31T12:00:00Z' }
        )) {
            $path = New-CopilotSessionState -SessionRoot $script:FilterSessionRoot @row
            Add-Content -LiteralPath (Join-Path $path 'workspace.yaml') -Value @('repository: owner/repo', 'branch: feature/cleanup') -ErrorAction Stop
        }
        $missing = Join-Path $script:FilterSessionRoot 'missing-metadata'
        $empty = Join-Path $script:FilterSessionRoot 'no-workspace-file'
        New-Item -ItemType Directory -Path $missing, $empty -ErrorAction Stop | Out-Null
        Set-Content -LiteralPath (Join-Path $missing 'workspace.yaml') -Value @('id: missing-metadata', 'created_at: 2020-01-01T00:00:00Z') -ErrorAction Stop
    }

    It 'keeps metadata filters local unless All is supplied and composes wildcard filters' {
        Push-Location -LiteralPath $script:FilterWorkspace
        try {
            $local = @(Get-CopilotSession -Repository 'OWNER/*' -Branch 'feature/c?eanup' -Summary 'C[lr]*')
            $global = @(Get-CopilotSession -All -Repository 'OWNER/*' -Branch 'feature/c?eanup' -Summary 'C[lr]*')
        } finally {
            Pop-Location
        }

        $local.Id | Should -Be 'old-local'
        @($global.Id | Sort-Object) | Should -Be @('old-local', 'old-remote')
        $global[0].PSTypeNames | Should -Contain 'CopilotSession'
    }

    It 'uses explicit Cwd instead of implicit cwd, also when All is supplied' -ForEach @(
        @{ Global = $false }
        @{ Global = $true }
    ) {
        Push-Location -LiteralPath $script:FilterWorkspace
        try {
            $sessions = @(Get-CopilotSession -All:$Global -Cwd '*other-workspace' -Repository 'owner/*')
        } finally {
            Pop-Location
        }

        $sessions.Id | Should -Be 'old-remote'
    }

    It 'filters by <Field> before opening an unrelated locked event file' -ForEach @(
        @{ Field = 'Repository'; Value = 'owner/*' }
        @{ Field = 'Branch'; Value = 'feature/*' }
        @{ Field = 'Cwd'; Value = $null }
        @{ Field = 'Summary'; Value = 'Clean*' }
        @{ Field = 'UpdatedBefore'; Value = '2026-08-02T00:00:00Z' }
        @{ Field = 'OlderThan'; Value = [timespan]::FromDays(1) }
    ) {
        $unrelated = New-CopilotSessionState -SessionRoot $script:FilterSessionRoot -Id 'a-unrelated' -Cwd $script:FilterOtherWorkspace -Summary 'Unrelated' -UpdatedAt '2026-09-01T11:30:00Z'
        Add-Content -LiteralPath (Join-Path $unrelated 'workspace.yaml') -Value @('repository: other/repo', 'branch: other/branch')
        Set-Content -LiteralPath (Join-Path $unrelated 'events.jsonl') -Value (@('{}') * 1000)
        $local = Join-Path $script:FilterSessionRoot 'old-local'
        Set-CopilotTestEvents -SessionPath $local -Lines @('{}')
        if ($Field -eq 'Cwd') { $Value = [WildcardPattern]::Escape($script:FilterWorkspace) }
        $filter = @{ $Field = $Value }
        $locked = [System.IO.FileStream]::new(
            (Join-Path $unrelated 'events.jsonl'),
            [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite,
            [System.IO.FileShare]::None)
        try {
            $sessions = @(Get-CopilotSession -All @filter -ErrorAction Stop)
        } finally {
            $locked.Dispose()
        }

        $sessions.Id | Should -Contain 'old-local'
        $sessions.Id | Should -Not -Contain 'a-unrelated'
        ($sessions | Where-Object Id -eq 'old-local').EventCount | Should -Be 1
        ($sessions | Where-Object Id -eq 'old-local').EventSize | Should -BeGreaterThan 0
    }

    It 'still reports unreadable matching events, including unfiltered and exact-ID listings' {
        $matched = New-CopilotSessionState -SessionRoot $script:FilterSessionRoot -Id 'a-matched' -Cwd $script:FilterWorkspace -Summary 'Locked events'
        Add-Content -LiteralPath (Join-Path $matched 'workspace.yaml') -Value @('repository: owner/repo', 'branch: feature/cleanup')
        Set-CopilotTestEvents -SessionPath $matched -Lines @('{}')
        $locked = [System.IO.FileStream]::new(
            (Join-Path $matched 'events.jsonl'),
            [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite,
            [System.IO.FileShare]::None)
        try {
            { Get-CopilotSession -All -Repository 'owner/repo' -ErrorAction Stop } | Should -Throw
            { Get-CopilotSession -All -ErrorAction Stop } | Should -Throw
            { Get-CopilotSession -Id 'a-matched' -ErrorAction Stop } | Should -Throw
        } finally {
            $locked.Dispose()
        }
    }

    It 'matches literal wildcard characters in Cwd only when escaped' {
        $recordedCwd = Join-Path $script:FilterWorkspace 'project[1]'
        New-CopilotSessionState -SessionRoot $script:FilterSessionRoot -Id 'bracket-path' -Cwd $recordedCwd -Summary 'Literal path' | Out-Null

        $sessions = @(Get-CopilotSession -Cwd ([WildcardPattern]::Escape($recordedCwd)))

        $sessions.Id | Should -Be 'bracket-path'
    }

    It 'excludes missing metadata for an explicitly supplied <Field> wildcard' -ForEach @(
        @{ Field = 'Repository' }
        @{ Field = 'Branch' }
        @{ Field = 'Cwd' }
    ) {
        $filters = @{ $Field = '*' }

        $sessions = @(Get-CopilotSession -All @filters)

        $sessions | Should -HaveCount 3
        $sessions.Id | Should -Not -Contain 'missing-metadata'
    }

    It 'keeps unknown metadata without filters and matches the displayed unnamed Summary' {
        $sessions = @(Get-CopilotSession -All)
        $unnamed = @(Get-CopilotSession -All -Summary '(no summary)')

        $sessions | Should -HaveCount 4
        $sessions[0].Id | Should -Be 'recent-local'
        $unnamed.Id | Should -Be 'missing-metadata'
        $unnamed[0].UpdatedAt | Should -BeNullOrEmpty
        $unnamed[0].EventCount | Should -Be 0
    }

    It 'skips only a malformed <Field> session with a visible error and fails closed under Stop' -ForEach @(
        @{ Field = 'updated_at' }
        @{ Field = 'created_at' }
    ) {
        $badId = "z-corrupt-$Field"
        $badPath = New-CopilotSessionState -SessionRoot $script:FilterSessionRoot -Id $badId -Cwd $script:FilterWorkspace -Summary 'Damaged metadata'
        $workspaceFile = Join-Path $badPath 'workspace.yaml'
        $original = Get-Content -LiteralPath $workspaceFile -Raw
        $damaged = $original -replace "(?m)^${Field}:.*$", "${Field}: not-a-date"
        Set-Content -LiteralPath $workspaceFile -Value $damaged -NoNewline
        $healthyId = 'b-healthy'
        New-CopilotSessionState -SessionRoot $script:FilterSessionRoot -Id $healthyId -Cwd $script:FilterWorkspace -Summary 'Healthy' | Out-Null

        $errors = @()
        $sessions = @(Get-CopilotSession -All -ErrorAction Continue -ErrorVariable +errors)
        $dated = @(Get-CopilotSession -All -UpdatedBefore '2026-08-20T00:00:00Z' -ErrorAction Continue)

        $sessions.Id | Should -Contain $healthyId
        $sessions.Id | Should -Not -Contain $badId
        $sessions[0].Id | Should -Be 'recent-local'
        $dated.Id | Should -Contain $healthyId
        $dated.Id | Should -Not -Contain $badId
        $errors | Should -HaveCount 1
        $errors[0].ToString() | Should -Match ([regex]::Escape($badId))
        $errors[0].ToString() | Should -Match $Field
        (Get-CopilotSession -Id $healthyId).Id | Should -Be $healthyId
        Get-Content -LiteralPath $workspaceFile -Raw | Should -Be $damaged

        $seen = [System.Collections.Generic.List[string]]::new()
        { Get-CopilotSession -All -ErrorAction Stop | ForEach-Object { $seen.Add($_.Id) } } | Should -Throw "*$badId*"
        $seen | Should -HaveCount 0
    }

    It 'keeps missing optional timestamps nullable and out of age-filtered results' {
        $id = 'no-timestamps'
        $path = New-CopilotSessionState -SessionRoot $script:FilterSessionRoot -Id $id -Cwd $script:FilterWorkspace -Summary 'Undated'
        $workspaceFile = Join-Path $path 'workspace.yaml'
        $withoutTimestamps = @(Get-Content -LiteralPath $workspaceFile) |
            Where-Object { $_ -notmatch '^(?:created_at|updated_at):' }
        Set-Content -LiteralPath $workspaceFile -Value $withoutTimestamps

        $session = Get-CopilotSession -Id $id -ErrorAction Stop

        $session.CreatedAt | Should -BeNullOrEmpty
        $session.UpdatedAt | Should -BeNullOrEmpty
        @(Get-CopilotSession -All -ErrorAction Stop).Id | Should -Contain $id
        @(Get-CopilotSession -All -OlderThan ([timespan]::FromDays(1)) -ErrorAction Stop).Id | Should -Not -Contain $id
    }

    It 'excludes empty strings just like missing metadata' {
        $workspaceFile = Join-Path $script:FilterSessionRoot 'missing-metadata' 'workspace.yaml'
        Add-Content -LiteralPath $workspaceFile -Value @("repository: ''", "branch: ''", "cwd: ''", "updated_at: ''") -ErrorAction Stop

        @(Get-CopilotSession -All -Repository '*' -Branch '*' -Cwd '*') | Should -HaveCount 3
        @(Get-CopilotSession -All -UpdatedBefore '2026-08-02T00:00:00Z').Id | Should -Not -Contain 'missing-metadata'
    }

    It 'returns no matches without changing any sessions when filters conflict' {
        $before = @(Get-ChildItem -LiteralPath $script:FilterSessionRoot -Directory).Name

        $sessions = @(Get-CopilotSession -All -Repository 'other/*' -Branch 'feature/*')
        $sessions | Remove-CopilotSession -Confirm:$false

        $sessions | Should -HaveCount 0
        @(Get-ChildItem -LiteralPath $script:FilterSessionRoot -Directory).Name | Should -Be $before
    }

    It 'matches displayed name rather than a superseded legacy summary' {
        $workspaceFile = Join-Path $script:FilterSessionRoot 'old-local' 'workspace.yaml'
        $content = (Get-Content -LiteralPath $workspaceFile -Raw) -replace 'summary: Clean local', 'summary: superseded'
        Set-Content -LiteralPath $workspaceFile -Value $content -ErrorAction Stop

        @(Get-CopilotSession -All -Summary '*superseded*') | Should -HaveCount 0
        (Get-CopilotSession -All -Summary 'Clean local').Id | Should -Be 'old-local'
    }

    It 'compares exclusive instants regardless of timestamp offset' -ForEach @(
        @{ Cutoff = '2026-08-01T12:00:00Z'; Expected = 0 }
        @{ Cutoff = '2026-08-01T08:00:00-04:00'; Expected = 0 }
        @{ Cutoff = '2026-08-01T12:00:00.0000001Z'; Expected = 2 }
    ) {
        $sessions = @(Get-CopilotSession -All -UpdatedBefore $Cutoff)

        $sessions | Should -HaveCount $Expected
        $sessions.Id | Should -Not -Contain 'missing-metadata'
    }

    It 'treats offset-less date-only UpdatedBefore as local midnight' {
        $localMidnight = [datetimeoffset]::new([datetime]::new(2026, 8, 1))
        $path = New-CopilotSessionState -SessionRoot $script:FilterSessionRoot -Id 'local-midnight' -Cwd $script:FilterWorkspace -Summary 'Midnight' -UpdatedAt $localMidnight.ToString('o')

        @(Get-CopilotSession -All -Summary 'Midnight' -UpdatedBefore '2026-08-01') | Should -HaveCount 0
        (Get-CopilotSession -All -Summary 'Midnight' -UpdatedBefore $localMidnight.AddTicks(1)).Id | Should -Be 'local-midnight'
        Test-Path -LiteralPath $path | Should -BeTrue
    }

    It 'uses one frozen UTC clock and an exclusive elapsed age boundary' {
        $sessions = @(Get-CopilotSession -All -OlderThan ([timespan]::FromDays(1)))

        @($sessions.Id | Sort-Object) | Should -Be @('old-local', 'old-remote')
        Should -Invoke -ModuleName Shmuelie.Copilot -CommandName Get-Date -Times 1 -Exactly -ParameterFilter { $AsUTC }
    }

    It 'uses the stricter of the two date cutoffs together with every string filter' -ForEach @(
        @{ Cutoff = '2026-08-01T12:00:00Z'; Expected = 0 }
        @{ Cutoff = '2026-09-02T12:00:00Z'; Expected = 1 }
    ) {
        $sessions = @(Get-CopilotSession -All -Repository 'owner/*' -Branch '*cleanup' -Cwd '*other-workspace' -Summary 'Clean*' -UpdatedBefore $Cutoff -OlderThan ([timespan]::FromDays(1)))

        $sessions | Should -HaveCount $Expected
    }

    It 'rejects nonpositive OlderThan for Get and Select' -ForEach @(
        @{ Duration = [timespan]::Zero }
        @{ Duration = [timespan]::FromDays(-1) }
    ) {
        { Get-CopilotSession -All -OlderThan $Duration } | Should -Throw '*positive TimeSpan*'
        { Select-CopilotSession -OlderThan $Duration } | Should -Throw '*positive TimeSpan*'
    }

    It 'preserves exact ID lookup and rejects combining ID with filters' {
        (Get-CopilotSession -Id 'old-remote').Id | Should -Be 'old-remote'
        @(Get-CopilotSession -Id 'old-*') | Should -HaveCount 0
        { Get-CopilotSession -Id 'old-local' -Summary '*' } | Should -Throw
        { Get-CopilotSession -Id 'old-local' -All } | Should -Throw
        { Get-CopilotSession -Id '../old-local' } | Should -Throw
    }

    It 'previews filtered cleanup then deletes only matching session IDs' {
        $sessions = @(Get-CopilotSession -All -Repository 'owner/*' -Cwd '*other-workspace' -Summary 'Clean*' -OlderThan ([timespan]::FromDays(1)))
        $sessions | Should -HaveCount 1
        $before = @(Get-ChildItem -LiteralPath $script:FilterSessionRoot -Directory).Name

        $sessions | Remove-CopilotSession -WhatIf

        @(Get-ChildItem -LiteralPath $script:FilterSessionRoot -Directory).Name | Should -Be $before
        $canary = Join-Path $testHome 'canary'
        New-Item -ItemType Directory -Path $canary -ErrorAction Stop | Out-Null
        $sessions[0].Path = $canary
        $sessions | Remove-CopilotSession -Confirm:$false

        Test-Path -LiteralPath (Join-Path $script:FilterSessionRoot 'old-remote') | Should -BeFalse
        Test-Path -LiteralPath $canary | Should -BeTrue
        @(Get-CopilotSession -All).Id | Should -Contain 'missing-metadata'
        @(Get-CopilotSession -All).Id | Should -Contain 'old-local'
        @(Get-CopilotSession -All).Id | Should -Contain 'recent-local'
    }

    It 'shares filtering with Select while retaining global discovery and wildcard IDs' {
        Mock -ModuleName Shmuelie.Copilot -CommandName Resume-CopilotSession -MockWith {}
        Push-Location -LiteralPath $script:FilterWorkspace
        try {
            Select-CopilotSession -Id 'old-*' -Repository 'OWNER/*' -Branch '*cleanup' -Cwd '*other-workspace' -Summary 'C*' -UpdatedBefore '2026-08-02T00:00:00Z' -OlderThan ([timespan]::FromDays(1)) -StayInDirectory
        } finally {
            Pop-Location
        }

        Should -Invoke -ModuleName Shmuelie.Copilot -CommandName Resume-CopilotSession -Times 1 -Exactly -ParameterFilter { $Id -eq 'old-remote' }
        Should -Invoke -ModuleName Shmuelie.Copilot -CommandName Invoke-CopilotSessionPicker -Times 0 -Exactly
        Should -Invoke -ModuleName Shmuelie.Copilot -CommandName Get-Date -Times 1 -Exactly
    }

    It 'applies metadata and age filters before identity recovery' {
        $excludedPath = New-CopilotSessionState -SessionRoot $script:FilterSessionRoot -Id 'incomplete-excluded' -Cwd $script:FilterOtherWorkspace -Summary 'Ignored work' -UpdatedAt '2026-08-31T12:00:00Z'
        [IO.File]::WriteAllText((Join-Path $excludedPath 'workspace.yaml'), "cwd: $($script:FilterOtherWorkspace)`nupdated_at: 2026-08-31T12:00:00Z`nsummary: Ignored work")
        Set-CopilotTestEvents -SessionPath $excludedPath -Lines @('{"type":"session.start","data":{"context":{"repository":"owner/repo"}}}')

        Mock -ModuleName Shmuelie.Copilot Get-CopilotSessionScope {
            [pscustomobject]@{ Cwd = $script:FilterWorkspace; Repository = 'owner/repo'; Branch = 'feature/cleanup' }
        }
        Mock -ModuleName Shmuelie.Copilot Get-CopilotLifecycleContext { throw 'Filtered-out sessions must not scan lifecycle journals.' }
        Mock -ModuleName Shmuelie.Copilot Get-CopilotRecordedOriginIdentity { throw 'Filtered-out sessions must not probe Git.' }

        Push-Location -LiteralPath $script:FilterWorkspace
        try {
            $sessions = @(Get-CopilotSession -Summary 'Clean*' -UpdatedBefore '2026-08-02T00:00:00Z' -ErrorAction Stop)
        } finally {
            Pop-Location
        }

        @($sessions.Id | Sort-Object) | Should -Be @('old-local', 'old-remote')
        Should -Invoke -ModuleName Shmuelie.Copilot Get-CopilotLifecycleContext -Times 0 -Exactly
        Should -Invoke -ModuleName Shmuelie.Copilot Get-CopilotRecordedOriginIdentity -Times 0 -Exactly
    }
}

Describe 'Get-CopilotSession ID path traversal guard' {
    BeforeEach {
        $testHome = Join-Path $TestDrive 'home'
        Remove-Item -LiteralPath $testHome -Recurse -Force -ErrorAction SilentlyContinue
        $script:SessionRoot = Join-Path $testHome '.copilot' 'session-state'
        $script:Workspace = Join-Path $TestDrive 'workspace'
        New-Item -ItemType Directory -Path $script:SessionRoot, $script:Workspace -Force | Out-Null
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotHome -MockWith { $testHome }
    }

    It 'still resolves a valid session directory by ID' {
        $sessionId = 'c3c3c3c3-0000-0000-0000-000000000000'
        $sessionPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $sessionId -Cwd $script:Workspace -Summary 'Valid session'

        $session = Get-CopilotSession -Id $sessionId

        $session.Id | Should -Be $sessionId
        $session.Path | Should -Be $sessionPath
    }

    It 'rejects IDs that escape the session-state root' -ForEach @(
        @{ Id = '..\review-canary' }
        @{ Id = '../review-canary' }
        @{ Id = 'nested\child' }
        @{ Id = 'nested/child' }
        @{ Id = '..' }
    ) {
        # A sibling directory that a traversal ID would resolve to.
        New-Item -ItemType Directory -Path (Join-Path (Join-Path $testHome '.copilot') 'review-canary') -Force | Out-Null

        { Get-CopilotSession -Id $Id } | Should -Throw
    }

    It 'rejects a rooted absolute path as an ID' {
        $rooted = Join-Path $TestDrive 'elsewhere'
        New-Item -ItemType Directory -Path $rooted -Force | Out-Null

        { Get-CopilotSession -Id $rooted } | Should -Throw
    }
}

Describe 'Get-CopilotSession literal filesystem paths' {
    BeforeEach {
        $testHome = Join-Path $TestDrive 'home [literal]'
        $script:SessionRoot = Join-Path $testHome '.copilot' 'session-state'
        [System.IO.Directory]::CreateDirectory($script:SessionRoot) | Out-Null
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotHome -MockWith { $testHome }
    }

    It 'discovers and counts a session beneath literal wildcard home and session names' {
        $id = 'session[1]'
        $sessionPath = Join-Path $script:SessionRoot $id
        [System.IO.Directory]::CreateDirectory($sessionPath) | Out-Null
        $cwd = Join-Path $TestDrive 'workspace[1]'
        Set-Content -LiteralPath (Join-Path $sessionPath 'workspace.yaml') -Value @(
            "id: $id"
            "cwd: $cwd"
            'updated_at: 2026-08-20T18:00:00Z'
            'created_at: 2026-08-20T17:00:00Z'
            'name: Literal session'
        )
        Set-Content -LiteralPath (Join-Path $sessionPath 'events.jsonl') -Value '{"type":"session.start"}'

        $all = @(Get-CopilotSession -All -ErrorAction Stop)
        $exact = Get-CopilotSession -Id $id -ErrorAction Stop
        $filtered = @(Get-CopilotSession -Cwd ([WildcardPattern]::Escape($cwd)) -ErrorAction Stop)

        $all | Should -HaveCount 1
        $all[0].Id | Should -Be $id
        $all[0].EventCount | Should -Be 1
        $all[0].EventSize | Should -BeGreaterThan 0
        $all[0].Path | Should -Be $sessionPath
        $exact.Id | Should -Be $id
        $exact.EventCount | Should -Be 1
        $filtered.Id | Should -Be $id
    }

    It 'reports a truly missing session root as empty without inventing sessions' {
        [System.IO.Directory]::Delete($script:SessionRoot, $true)

        @(Get-CopilotSession -All -ErrorAction Stop) | Should -HaveCount 0
        @(Get-CopilotSession -Id 'session[1]' -ErrorAction Stop) | Should -HaveCount 0
    }
}

Describe 'Remove-CopilotSession' {
    BeforeEach {
        $testHome = Join-Path $TestDrive 'home'
        Remove-Item -LiteralPath $testHome -Recurse -Force -ErrorAction SilentlyContinue
        $script:SessionRoot = Join-Path $testHome '.copilot' 'session-state'
        $script:Workspace = Join-Path $TestDrive 'workspace'
        New-Item -ItemType Directory -Path $script:SessionRoot, $script:Workspace -Force | Out-Null
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotHome -MockWith { $testHome }
    }

    It 'honors WhatIf without deleting the target session' {
        $sessionId = 'cccccccc-0000-0000-0000-000000000000'
        $sessionPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $sessionId -Cwd $script:Workspace -Summary 'Keep me'

        Remove-CopilotSession -Id $sessionId -WhatIf

        Test-Path $sessionPath | Should -BeTrue
    }

    It 'removes exactly the requested session directory' {
        $removeId = 'dddddddd-0000-0000-0000-000000000000'
        $keepId = 'eeeeeeee-0000-0000-0000-000000000000'
        $removePath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $removeId -Cwd $script:Workspace -Summary 'Remove me'
        $keepPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $keepId -Cwd $script:Workspace -Summary 'Keep me'

        Remove-CopilotSession -Id $removeId -Confirm:$false

        Test-Path $removePath | Should -BeFalse
        Test-Path $keepPath | Should -BeTrue
        @(Get-ChildItem -Path $script:SessionRoot -Directory | Select-Object -ExpandProperty Name) | Should -Be @($keepId)
    }

    It 'rejects a traversal ID instead of deleting outside the session-state root' {
        $canaryDir = Join-Path (Join-Path $testHome '.copilot') 'review-canary'
        New-Item -ItemType Directory -Path $canaryDir -Force | Out-Null

        { Remove-CopilotSession -Id '..\review-canary' -Confirm:$false } | Should -Throw

        Test-Path $canaryDir | Should -BeTrue
    }

    It 'ignores a malicious InputObject Path and never deletes an external canary' {
        $canaryDir = Join-Path (Join-Path $testHome '.copilot') 'review-canary'
        New-Item -ItemType Directory -Path $canaryDir -Force | Out-Null
        $sessionId = 'a1a1a1a1-0000-0000-0000-000000000000'
        $sessionPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $sessionId -Cwd $script:Workspace -Summary 'Real session'

        $malicious = [PSCustomObject]@{ Id = $sessionId; Summary = 'Spoofed'; Path = $canaryDir }
        $malicious | Remove-CopilotSession -Confirm:$false

        Test-Path $canaryDir | Should -BeTrue
        Test-Path $sessionPath | Should -BeFalse
    }
}

Describe 'Rename-CopilotSession' {
    BeforeEach {
        $testHome = Join-Path $TestDrive 'home'
        Remove-Item -LiteralPath $testHome -Recurse -Force -ErrorAction SilentlyContinue
        $script:SessionRoot = Join-Path $testHome '.copilot' 'session-state'
        $script:Workspace = Join-Path $TestDrive 'workspace'
        New-Item -ItemType Directory -Path $script:SessionRoot, $script:Workspace -Force | Out-Null
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotHome -MockWith { $testHome }
    }

    It 'honors WhatIf without changing workspace.yaml' {
        $sessionId = 'ffffffff-0000-0000-0000-000000000000'
        $sessionPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $sessionId -Cwd $script:Workspace -Summary 'Original name'
        $workspaceFile = Join-Path $sessionPath 'workspace.yaml'
        $before = Get-Content $workspaceFile -Raw

        Rename-CopilotSession -Id $sessionId -Summary 'New name' -WhatIf

        Get-Content $workspaceFile -Raw | Should -Be $before
    }

    It 'updates the workspace name and summary fields' {
        $sessionId = '99999999-0000-0000-0000-000000000000'
        $sessionPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $sessionId -Cwd $script:Workspace -Summary 'Original name'
        $workspaceFile = Join-Path $sessionPath 'workspace.yaml'

        $renamed = Rename-CopilotSession -Id $sessionId -Summary 'Renamed session' -Confirm:$false

        $renamed.Summary | Should -Be 'Renamed session'
        $content = Get-Content $workspaceFile -Raw
        $content | Should -Match '(?m)^name: Renamed session\r?$'
        $content | Should -Match '(?m)^summary: Renamed session\r?$'
    }

    It 'preserves metadata and multiline text through rename and discovery: <Ending>, <IndentName>, summary first <SummaryFirst>' -ForEach @(
        foreach ($ending in @(
            @{ Name = 'LF'; Value = "`n" }
            @{ Name = 'CRLF'; Value = "`r`n" }
            @{ Name = 'CR'; Value = "`r" }
        )) {
            foreach ($indent in @(
                @{ Name = 'none'; Value = '' }
                @{ Name = 'spaces'; Value = '   ' }
            )) {
                foreach ($summaryFirst in $false, $true) {
                    @{
                        NewLine = $ending.Value; Ending = $ending.Name
                        Indent = $indent.Value; IndentName = $indent.Name; SummaryFirst = $summaryFirst
                    }
                }
            }
        }
    ) {
        Mock -ModuleName Shmuelie.Copilot -CommandName Resume-CopilotSession -MockWith { throw 'Unexpected native resume.' }
        Mock -ModuleName Shmuelie.Copilot -CommandName Start-Copilot -MockWith { throw 'Unexpected native launch.' }
        $sessionId = '85858585-0000-0000-0000-000000000000'
        $sessionPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $sessionId -Cwd $script:Workspace -Summary 'Original'
        $workspaceFile = Join-Path $sessionPath 'workspace.yaml'
        $displayFields = if ($SummaryFirst) { 'summary', 'name' } else { 'name', 'summary' }
        $original = @(
            "${Indent}id: $sessionId"
            foreach ($field in $displayFields) { "${Indent}${field}: Original" }
            "${Indent}branch: main"
            "${Indent}cwd: $script:Workspace"
            "${Indent}repository: owner/repo"
            "${Indent}created_at: 2026-09-01T12:00:00Z"
            "${Indent}updated_at: 2026-09-02T12:00:00Z"
            "${Indent}summary_count: 1"
            ''
        ) -join $NewLine
        Set-Content -LiteralPath $workspaceFile -Value $original -NoNewline
        Set-CopilotTestEvents -SessionPath $sessionPath -Lines @(
            (New-CopilotTestEventLine -Type 'session.start' -Id 'start' -Timestamp '2026-09-01T12:00:00Z' -Data @{ sessionId = $sessionId })
            (New-CopilotTestEventLine -Type 'user.message' -Id 'user' -Timestamp '2026-09-02T12:00:00Z' -Data @{ content = 'Synthetic event' })
        )
        $eventsFile = Join-Path $sessionPath 'events.jsonl'
        $eventsBefore = [IO.File]::ReadAllBytes($eventsFile)
        $summaryLines = @(
            'Review plan'
            'branch: invented-branch'
            ''
            'cwd: /invented'
            'created_at: not-a-date'
            'updated_at: not-a-date'
            'repository: invented/repo'
            'summary_count: 999'
            'name: "literal quotes"'
            "summary: 'literal quotes'"
            'notes: >-'
            '  branch: still text'
        )
        $summary = $summaryLines -join "`n"
        $expected = $original
        foreach ($field in $displayFields) {
            $block = @(
                "${Indent}${field}: |-"
                foreach ($line in $summaryLines) { "${Indent}  $line" }
            ) -join $NewLine
            $expected = $expected.Replace("${Indent}${field}: Original", $block)
        }

        $renamed = Rename-CopilotSession -Id $sessionId -Summary $summary -Confirm:$false
        $discovered = Get-CopilotSession -Id $sessionId
        foreach ($session in $renamed, $discovered) {
            $session.Id | Should -BeExactly $sessionId
            $session.Name | Should -BeExactly 'Review plan'
            $session.Summary | Should -BeExactly 'Review plan'
            $session.Branch | Should -BeExactly 'main'
            $session.Cwd | Should -BeExactly $script:Workspace
            $session.Repository | Should -BeExactly 'owner/repo'
            $session.CreatedAt | Should -Be ([datetimeoffset]'2026-09-01T12:00:00Z')
            $session.UpdatedAt | Should -Be ([datetimeoffset]'2026-09-02T12:00:00Z')
            $session.EventCount | Should -Be 2
        }
        Get-Content -LiteralPath $workspaceFile -Raw | Should -BeExactly $expected
        InModuleScope Shmuelie.Copilot -Parameters @{ Path = $workspaceFile; Summary = $summary } {
            foreach ($field in 'name', 'summary') {
                Get-CopilotWorkspaceField -Path $Path -Field $field | Should -BeExactly $Summary
            }
        }
        Push-Location -LiteralPath $script:Workspace
        try {
            @(Get-CopilotSession).Id | Should -BeExactly $sessionId
            @(Get-CopilotSession -All -Branch main).Id | Should -BeExactly $sessionId
            @(Get-CopilotSession -All -Branch invented-branch) | Should -HaveCount 0
            @(Get-CopilotSession -All -Cwd ([WildcardPattern]::Escape($script:Workspace)) -Repository owner/repo -Summary 'Review*' -UpdatedBefore '2026-09-03T00:00:00Z').Id |
                Should -BeExactly $sessionId
            @(Get-CopilotSession -All -Cwd /invented) | Should -HaveCount 0
        } finally {
            Pop-Location
        }
        [IO.File]::ReadAllBytes($eventsFile) | Should -Be $eventsBefore

        $renamedAgain = Rename-CopilotSession -Id $sessionId -Summary 'Final name' -Confirm:$false
        $renamedAgain.Branch | Should -BeExactly 'main'
        Get-Content -LiteralPath $workspaceFile -Raw | Should -BeExactly $original.Replace(': Original', ': Final name')
        [IO.File]::ReadAllBytes($eventsFile) | Should -Be $eventsBefore
    }

    It 'ignores a malicious InputObject Path and never rewrites an external canary' {
        $canaryDir = Join-Path (Join-Path $testHome '.copilot') 'review-canary'
        New-Item -ItemType Directory -Path $canaryDir -Force | Out-Null
        $canaryFile = Join-Path $canaryDir 'workspace.yaml'
        Set-Content -Path $canaryFile -Value @('id: canary', 'name: canary', 'summary: canary')
        $canaryBefore = Get-Content $canaryFile -Raw

        $sessionId = 'b2b2b2b2-0000-0000-0000-000000000000'
        $sessionPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $sessionId -Cwd $script:Workspace -Summary 'Real session'

        $malicious = [PSCustomObject]@{ Id = $sessionId; Summary = 'Spoofed'; Path = $canaryDir }
        $malicious | Rename-CopilotSession -Summary 'Renamed via pipeline' -Confirm:$false

        Get-Content $canaryFile -Raw | Should -Be $canaryBefore
        Get-Content (Join-Path $sessionPath 'workspace.yaml') -Raw | Should -Match '(?m)^name: Renamed via pipeline\r?$'
    }
}

Describe 'Select-CopilotSession' {
    BeforeEach {
        $script:Workspace = Join-Path $TestDrive 'workspace'
        $script:OtherWorkspace = Join-Path $TestDrive 'other-workspace'
        New-Item -ItemType Directory -Path $script:Workspace, $script:OtherWorkspace -Force | Out-Null

        $script:RecentSessionId = '10101010-1111-2222-3333-444444444444'
        $script:OlderSessionId = '20202020-1111-2222-3333-444444444444'
        $script:OtherSessionId = '30303030-1111-2222-3333-444444444444'
        $script:SelectSessions = @(
            [PSCustomObject]@{
                PSTypeName = 'CopilotSession'
                Id         = $script:OlderSessionId
                Name       = 'Older matching session'
                Summary    = 'Older matching session'
                Cwd        = $script:Workspace
                Branch     = 'shmuelie/issue-101'
                Repository = 'shmuelie/powershell-modules'
                CreatedAt  = [DateTimeOffset]::Parse('2026-08-20T10:00:00Z')
                UpdatedAt  = [DateTimeOffset]::Parse('2026-08-20T10:00:00Z')
                EventCount = 4
                EventSize  = 400
                Path       = Join-Path $TestDrive 'older-session'
            }
            [PSCustomObject]@{
                PSTypeName = 'CopilotSession'
                Id         = $script:RecentSessionId
                Name       = 'Recent matching session'
                Summary    = 'Recent matching session'
                Cwd        = $script:OtherWorkspace
                Branch     = 'shmuelie/issue-101'
                Repository = 'shmuelie/powershell-modules'
                CreatedAt  = [DateTimeOffset]::Parse('2026-08-20T11:00:00Z')
                UpdatedAt  = [DateTimeOffset]::Parse('2026-08-20T11:00:00Z')
                EventCount = 8
                EventSize  = 800
                Path       = Join-Path $TestDrive 'recent-session'
            }
            [PSCustomObject]@{
                PSTypeName = 'CopilotSession'
                Id         = $script:OtherSessionId
                Name       = 'Other repository session'
                Summary    = 'Other repository session'
                Cwd        = $script:Workspace
                Branch     = 'main'
                Repository = 'other/repository'
                CreatedAt  = [DateTimeOffset]::Parse('2026-08-20T12:00:00Z')
                UpdatedAt  = [DateTimeOffset]::Parse('2026-08-20T12:00:00Z')
                EventCount = 12
                EventSize  = 1200
                Path       = Join-Path $TestDrive 'other-session'
            }
        )

        $script:ResumedId = $null
        $script:ResumeLocation = $null
        $script:ResumePrompt = $null
        $script:ResumeRemainingArgs = $null
        $script:ResumeBoundParameters = $null
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotSession -MockWith { $script:SelectSessions }
        Mock -ModuleName Shmuelie.Copilot -CommandName Resume-CopilotSession -MockWith {
            $script:ResumedId = $Id
            $script:ResumeLocation = (Get-Location).Path
            $script:ResumePrompt = $Prompt
            $script:ResumeRemainingArgs = $RemainingArgs
            $script:ResumeBoundParameters = @{} + $PSBoundParameters
        }
    }

    It 'uses filters and First to resume the newest matching session from its Cwd' {
        Push-Location $script:Workspace
        try {
            Select-CopilotSession -Repository 'shmuelie/powershell-modules' -Branch 'shmuelie/issue-101' -First 1 -Prompt 'continue work'
            $after = (Get-Location).Path
        } finally {
            Pop-Location
        }

        $script:ResumedId | Should -Be $script:RecentSessionId
        $script:ResumePrompt | Should -Be 'continue work'
        $script:ResumeLocation | Should -Be $script:OtherWorkspace
        $after | Should -Be $script:Workspace
        Should -Invoke -ModuleName Shmuelie.Copilot -CommandName Get-CopilotSession -Times 1 -Exactly -ParameterFilter { $All }
        Should -Invoke -ModuleName Shmuelie.Copilot -CommandName Resume-CopilotSession -Times 1 -Exactly -ParameterFilter { $Id -eq $script:RecentSessionId }
    }

    It 'stays in the current directory when StayInDirectory is specified' {
        Push-Location $script:Workspace
        try {
            Select-CopilotSession -Id $script:RecentSessionId -StayInDirectory
            $after = (Get-Location).Path
        } finally {
            Pop-Location
        }

        $script:ResumedId | Should -Be $script:RecentSessionId
        $script:ResumeLocation | Should -Be $script:Workspace
        $after | Should -Be $script:Workspace
        Should -Invoke -ModuleName Shmuelie.Copilot -CommandName Resume-CopilotSession -Times 1 -Exactly -ParameterFilter { $Id -eq $script:RecentSessionId }
    }

    It 'passes remaining arguments by name without binding them to Prompt' {
        Select-CopilotSession -Id $script:RecentSessionId -StayInDirectory -RemainingArgs '--debug', '--log-level', 'info'

        $script:ResumedId | Should -Be $script:RecentSessionId
        $script:ResumePrompt | Should -BeNullOrEmpty
        $script:ResumeRemainingArgs | Should -Be @('--debug', '--log-level', 'info')
        $script:ResumeBoundParameters.ContainsKey('Prompt') | Should -BeFalse
    }

    It 'honors WhatIf without resuming the resolved session' {
        Push-Location $script:Workspace
        try {
            Select-CopilotSession -Id $script:RecentSessionId -WhatIf
            $after = (Get-Location).Path
        } finally {
            Pop-Location
        }

        $script:ResumedId | Should -BeNullOrEmpty
        $script:ResumeLocation | Should -BeNullOrEmpty
        $after | Should -Be $script:Workspace
        Should -Invoke -ModuleName Shmuelie.Copilot -CommandName Resume-CopilotSession -Times 0 -Exactly
    }

    It 'forwards filters and SkipEventCount to Get-CopilotSession when First is 1 or WhatIf is active' {
        Mock -ModuleName Shmuelie.Copilot Resolve-CopilotSessionPath { $script:Workspace }
        Push-Location $script:Workspace
        try {
            Select-CopilotSession -Repository 'shmuelie/powershell-modules' -First 1 -StayInDirectory
            Select-CopilotSession -Id $script:RecentSessionId -WhatIf
            Select-CopilotSession -Repository 'shmuelie/powershell-modules' -First 2 -SessionSelector { $args[0][0] } -StayInDirectory
        } finally {
            Pop-Location
        }

        Should -Invoke -ModuleName Shmuelie.Copilot -CommandName Get-CopilotSession -Times 1 -Exactly -ParameterFilter {
            $All -and $Repository -eq 'shmuelie/powershell-modules' -and $SkipEventCount
        }
        Should -Invoke -ModuleName Shmuelie.Copilot -CommandName Get-CopilotSession -Times 1 -Exactly -ParameterFilter {
            $All -and -not $Repository -and $SkipEventCount
        }
        Should -Invoke -ModuleName Shmuelie.Copilot -CommandName Get-CopilotSession -Times 1 -Exactly -ParameterFilter {
            $All -and $Repository -eq 'shmuelie/powershell-modules' -and -not $SkipEventCount
        }
    }
}

Describe 'Resume-CopilotSession' {
    BeforeEach {
        $testHome = Join-Path $TestDrive 'home'
        Remove-Item -LiteralPath $testHome -Recurse -Force -ErrorAction SilentlyContinue
        $script:SessionRoot = Join-Path $testHome '.copilot' 'session-state'
        $script:Workspace = Join-Path $TestDrive 'workspace'
        New-Item -ItemType Directory -Path $script:SessionRoot, $script:Workspace -Force | Out-Null
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotHome -MockWith { $testHome }
        $script:CopilotTestLog = Join-Path $TestDrive 'copilot.log'
        Remove-Item $script:CopilotTestLog -Force -ErrorAction SilentlyContinue
        $env:COPILOT_TEST_LOG = $script:CopilotTestLog
        Add-FakeCopilot -Path (Join-Path $TestDrive 'bin')
    }

    AfterEach {
        Remove-Item Env:\COPILOT_TEST_LOG -ErrorAction SilentlyContinue
    }

    It 'invokes copilot with the expected resume arguments without deleting session state' {
        $sessionId = '12121212-3434-5656-7878-909090909090'
        $sessionPath = New-CopilotSessionState -SessionRoot $script:SessionRoot -Id $sessionId -Cwd $script:Workspace -Summary 'Resume me'

        Resume-CopilotSession -Id $sessionId

        Get-Content $script:CopilotTestLog -Raw | Should -Be "--allow-all --experimental --resume $sessionId$([Environment]::NewLine)"
        Test-Path $sessionPath | Should -BeTrue
    }
}

Describe 'Copilot plugin, marketplace, and MCP removal cmdlets' {
    BeforeEach {
        $env:USERPROFILE = Join-Path $TestDrive 'home'
        $testHome = $env:USERPROFILE
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotHome -MockWith { $testHome }
        New-Item -ItemType Directory -Path $env:USERPROFILE -Force | Out-Null
        $script:CopilotTestLog = Join-Path $TestDrive 'copilot.log'
        Remove-Item $script:CopilotTestLog -Force -ErrorAction SilentlyContinue
        $env:COPILOT_TEST_LOG = $script:CopilotTestLog
        Add-FakeCopilot -Path (Join-Path $TestDrive 'bin')
    }

    AfterEach {
        Remove-Item Env:\COPILOT_TEST_LOG -ErrorAction SilentlyContinue
    }

    It 'honors WhatIf without invoking copilot' {
        Uninstall-CopilotPlugin -Name 'dotnet@test-market' -WhatIf
        Unregister-CopilotMarketplace -Name 'test-marketplace' -WhatIf
        Unregister-CopilotMcpServer -Name 'test-server' -WhatIf

        Test-Path $script:CopilotTestLog | Should -BeFalse
    }

    It 'passes the expected uninstall and unregister arguments to copilot' {
        Uninstall-CopilotPlugin -Name 'dotnet@test-market' -Confirm:$false
        Unregister-CopilotMarketplace -Name 'test-marketplace' -Confirm:$false
        Unregister-CopilotMcpServer -Name 'test-server' -Confirm:$false

        $lines = @(Get-Content $script:CopilotTestLog)
        $lines | Should -Contain 'plugin uninstall dotnet@test-market'
        $lines | Should -Contain 'plugin marketplace remove test-marketplace'
        $lines | Should -Contain 'mcp remove test-server'
    }

    It 'rejects unsafe removal arguments before invoking copilot' {
        { Uninstall-CopilotPlugin -Name 'bad&plugin' -Confirm:$false } | Should -Throw '*Unsafe Name value*'
        { Unregister-CopilotMarketplace -Name 'bad&marketplace' -Confirm:$false } | Should -Throw '*Unsafe Name value*'
        { Unregister-CopilotMcpServer -Name 'bad&server' -Confirm:$false } | Should -Throw '*Unsafe Name value*'
        Test-Path $script:CopilotTestLog | Should -BeFalse
    }

    It 'rejects plugin-dir pipeline removals without invoking copilot' {
        $env:COPILOT_TEST_STDOUT = Get-CopilotFixtureText -Name 'CopilotPluginList.Mixed.json'

        {
            Get-CopilotPlugin local-plugin | Uninstall-CopilotPlugin -Confirm:$false -ErrorAction Stop
        } | Should -Throw '*--plugin-dir*'

        @(Get-Content $script:CopilotTestLog) | Should -Be @('plugin list --json')
    }
}

Describe 'Get-CopilotPlugin read-only CLI compatibility' -Tag 'CopilotCompatibility' {
    BeforeEach {
        $env:PATH = $script:OriginalPath
    }

    AfterEach {
        $env:PATH = $script:OriginalPath
    }

    It 'matches the current CLI JSON inventory when copilot is available' {
        if ($env:SHMUELIE_COPILOT_LIVE_COMPATIBILITY_TEST -notin @('1', 'true', 'TRUE', 'yes', 'YES')) {
            Set-ItResult -Skipped -Because 'Set SHMUELIE_COPILOT_LIVE_COMPATIBILITY_TEST=1 to opt in to the live read-only Copilot CLI smoke test.'
            return
        }

        $realCopilot = Get-Command copilot -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $realCopilot) {
            Set-ItResult -Skipped -Because 'copilot is not available'
            return
        }

        $rawJson = & $realCopilot.Source plugin list --json 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "copilot plugin list --json failed with exit code ${LASTEXITCODE}: $($rawJson -join '; ')"
        }

        $expected = Get-ExpectedCopilotPluginsFromJson -Json (($rawJson | ForEach-Object { "$_" }) -join [Environment]::NewLine)
        $actual = @(Get-CopilotPlugin -ErrorAction Stop)
        $normalizedActual = @($actual | Select-Object Name, FullName, Marketplace, Version, Enabled, Source, InstalledFrom, Managed)

        (ConvertTo-Json -InputObject @($normalizedActual) -Depth 4 -Compress) |
            Should -Be (ConvertTo-Json -InputObject @($expected) -Depth 4 -Compress)
    }
}

Describe 'Copilot MCP configuration link protection' {
    BeforeEach {
        $testHome = Join-Path $TestDrive ("home [mcp]-" + [guid]::NewGuid())
        $script:McpConfigDirectory = Join-Path $testHome '.copilot'
        $script:McpConfigPath = Join-Path $script:McpConfigDirectory 'mcp-config.json'
        $script:McpTargetPath = Join-Path $script:McpConfigDirectory 'tracked.json'
        New-Item -ItemType Directory -Path $script:McpConfigDirectory -Force | Out-Null
        $script:McpOriginalContent = '{"mcpServers":{"existing":{"command":"node","args":["server.js"],"autoConnect":false}},"extension":{"keep":true}}'
        Set-Content -LiteralPath $script:McpTargetPath -Value $script:McpOriginalContent -NoNewline
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotHome -MockWith { $testHome }
        $script:CopilotTestLog = Join-Path $testHome 'copilot.log'
        $env:COPILOT_TEST_LOG = $script:CopilotTestLog
        Add-FakeCopilot -Path (Join-Path $TestDrive 'bin')
    }

    AfterEach {
        Remove-Item Env:\COPILOT_TEST_LOG -ErrorAction SilentlyContinue
        Remove-Item Env:\COPILOT_TEST_STDOUT -ErrorAction SilentlyContinue
    }

    It 'blocks <Operation> for a <LinkKind> link without changing any files' -ForEach @(
        foreach ($operation in 'register', 'unregister', 'pipeline removal') {
            foreach ($kind in 'absolute', 'relative', 'chained', 'dangling', 'relative dangling', 'chained dangling', 'cyclic') {
                @{ Operation = $operation; LinkKind = $kind }
            }
        }
    ) {
        $target = $script:McpTargetPath
        $missingPath = Join-Path $script:McpConfigDirectory 'missing.json'
        $intermediatePath = Join-Path $script:McpConfigDirectory 'intermediate.json'
        switch ($LinkKind) {
            'relative' { $target = 'tracked.json' }
            'chained' {
                [IO.File]::CreateSymbolicLink($intermediatePath, 'tracked.json') | Out-Null
                $target = 'intermediate.json'
            }
            'dangling' { $target = $missingPath }
            'relative dangling' { $target = 'missing.json' }
            'chained dangling' {
                [IO.File]::CreateSymbolicLink($intermediatePath, 'missing.json') | Out-Null
                $target = 'intermediate.json'
            }
            'cyclic' { $target = 'mcp-config.json' }
        }
        [IO.File]::CreateSymbolicLink($script:McpConfigPath, $target) | Out-Null

        $failure = {
            switch ($Operation) {
                'register' { Register-CopilotMcpServer -Name 'test-server' -Command 'node' -Confirm:$false }
                'unregister' { Unregister-CopilotMcpServer -Name 'test-server' -Confirm:$false }
                'pipeline removal' {
                    @([pscustomobject]@{ Name = 'first' }, [pscustomobject]@{ Name = 'second' }) |
                        Unregister-CopilotMcpServer -Confirm:$false
                }
            }
        } | Should -Throw '*symbolic link*Manage the target file directly*' -PassThru

        $failure.Exception.Message | Should -Match ([regex]::Escape($script:McpConfigPath))
        $failure.Exception.Message | Should -Match ([regex]::Escape($target))
        [IO.FileInfo]::new($script:McpConfigPath).LinkTarget | Should -BeExactly $target
        Get-Content -LiteralPath $script:McpTargetPath -Raw | Should -BeExactly $script:McpOriginalContent
        [IO.File]::Exists($missingPath) | Should -BeFalse
        if ($LinkKind -like 'chained*') {
            $expectedTarget = if ($LinkKind -eq 'chained') { 'tracked.json' } else { 'missing.json' }
            [IO.FileInfo]::new($intermediatePath).LinkTarget | Should -BeExactly $expectedTarget
        }
        Test-Path -LiteralPath $script:CopilotTestLog | Should -BeFalse
    }

    It 'preserves native registration and removal for <ConfigKind> configuration' -ForEach @(
        @{ ConfigKind = 'regular' }
        @{ ConfigKind = 'invalid JSON' }
        @{ ConfigKind = 'missing file' }
        @{ ConfigKind = 'missing directory' }
    ) {
        if ($ConfigKind -in 'regular', 'invalid JSON') {
            $content = if ($ConfigKind -eq 'regular') { $script:McpOriginalContent } else { 'not JSON' }
            Set-Content -LiteralPath $script:McpConfigPath -Value $content -NoNewline
        } elseif ($ConfigKind -eq 'missing directory') {
            Remove-Item -LiteralPath $script:McpConfigDirectory -Recurse -Force
        }

        Register-CopilotMcpServer -Name 'stdio-server' -Command 'node' -ArgumentList 'server.js', '--verbose' -Env 'MODE=test' -Confirm:$false
        Register-CopilotMcpServer -Name 'http-server' -Transport http -Url 'https://example.com/mcp' -Header 'X-Test:enabled' -Confirm:$false
        Unregister-CopilotMcpServer -Name 'stdio-server' -Confirm:$false
        @([pscustomobject]@{ Name = 'first' }, [pscustomobject]@{ Name = 'second' }) |
            Unregister-CopilotMcpServer -Confirm:$false

        @(Get-Content -LiteralPath $script:CopilotTestLog) | Should -Be @(
            'mcp add --transport stdio --env MODE=test stdio-server -- node server.js --verbose'
            'mcp add --transport http --header X-Test:enabled http-server https://example.com/mcp'
            'mcp remove stdio-server'
            'mcp remove first'
            'mcp remove second'
        )
        if ($ConfigKind -in 'regular', 'invalid JSON') {
            Get-Content -LiteralPath $script:McpConfigPath -Raw | Should -BeExactly $content
            [IO.FileInfo]::new($script:McpConfigPath).LinkTarget | Should -BeNullOrEmpty
        } else {
            Test-Path -LiteralPath $script:McpConfigPath | Should -BeFalse
        }
    }

    It 'passes supported tool filters and timeout values through to native registration' {
        Set-Content -LiteralPath $script:McpConfigPath -Value $script:McpOriginalContent -NoNewline

        Register-CopilotMcpServer -Name 'all-tools' -Command 'node' -Tools '*' -TimeoutMilliseconds 1 -Confirm:$false
        Register-CopilotMcpServer -Name 'no-tools' -Command 'node' -Tools '' -Timeout 4294967295 -Confirm:$false
        Register-CopilotMcpServer -Name 'some-tools' -Transport sse -Url 'https://example.com/sse' -Tools 'resolve,fetch-item' -Confirm:$false
        Register-CopilotMcpServer -Name 'remote-tools' -Transport http -Url 'https://example.com/mcp' -Tools 'resolve' -TimeoutMilliseconds 30000 -Confirm:$false

        @(Get-Content -LiteralPath $script:CopilotTestLog) | Should -Be @(
            'mcp add --transport stdio --tools * --timeout 1 all-tools -- node'
            'mcp add --transport stdio --tools= --timeout 4294967295 no-tools -- node'
            'mcp add --transport sse --tools resolve,fetch-item some-tools https://example.com/sse'
            'mcp add --transport http --tools resolve --timeout 30000 remote-tools https://example.com/mcp'
        )
    }

    It 'rejects invalid tool filters and timeout values before invoking native registration' -ForEach @(
        @{ Name = 'empty list entry'; Script = { Register-CopilotMcpServer -Name 'test-server' -Command 'node' -Tools 'alpha,,beta' -Confirm:$false }; Message = '*comma-separated list*' }
        @{ Name = 'unsafe tool token'; Script = { Register-CopilotMcpServer -Name 'test-server' -Command 'node' -Tools 'alpha,bad tool' -Confirm:$false }; Message = '*Unsafe Tools value*' }
        @{ Name = 'too small timeout'; Script = { Register-CopilotMcpServer -Name 'test-server' -Command 'node' -TimeoutMilliseconds 0 -Confirm:$false }; Message = '*TimeoutMilliseconds*' }
        @{ Name = 'too large timeout'; Script = { Register-CopilotMcpServer -Name 'test-server' -Command 'node' -TimeoutMilliseconds 4294967296 -Confirm:$false }; Message = '*TimeoutMilliseconds*' }
    ) {
        Set-Content -LiteralPath $script:McpConfigPath -Value $script:McpOriginalContent -NoNewline

        $Script | Should -Throw $Message
        Test-Path -LiteralPath $script:CopilotTestLog | Should -BeFalse
    }

    It 'honors WhatIf for <ConfigKind> configuration without invoking native mutations' -ForEach @(
        @{ ConfigKind = 'regular' }
        @{ ConfigKind = 'symbolic link' }
        @{ ConfigKind = 'dangling link' }
    ) {
        if ($ConfigKind -eq 'regular') {
            Set-Content -LiteralPath $script:McpConfigPath -Value $script:McpOriginalContent -NoNewline
        } else {
            $target = if ($ConfigKind -eq 'symbolic link') { 'tracked.json' } else { 'missing.json' }
            [IO.File]::CreateSymbolicLink($script:McpConfigPath, $target) | Out-Null
        }

        Register-CopilotMcpServer -Name 'test-server' -Command 'node' -WhatIf
        Unregister-CopilotMcpServer -Name 'test-server' -WhatIf
        @([pscustomobject]@{ Name = 'first' }, [pscustomobject]@{ Name = 'second' }) |
            Unregister-CopilotMcpServer -WhatIf

        Test-Path -LiteralPath $script:CopilotTestLog | Should -BeFalse
        Get-Content -LiteralPath $script:McpTargetPath -Raw | Should -BeExactly $script:McpOriginalContent
        if ($ConfigKind -eq 'regular') {
            Get-Content -LiteralPath $script:McpConfigPath -Raw | Should -BeExactly $script:McpOriginalContent
        } else {
            [IO.FileInfo]::new($script:McpConfigPath).LinkTarget | Should -BeExactly $target
            [IO.File]::Exists((Join-Path $script:McpConfigDirectory 'missing.json')) | Should -BeFalse
        }
    }

    It 'rechecks the configuration before each pipeline removal' {
        Set-Content -LiteralPath $script:McpConfigPath -Value $script:McpOriginalContent -NoNewline

        {
            & {
                [pscustomobject]@{ Name = 'first' }
                Remove-Item -LiteralPath $script:McpConfigPath
                [IO.File]::CreateSymbolicLink($script:McpConfigPath, 'tracked.json') | Out-Null
                [pscustomobject]@{ Name = 'second' }
            } | Unregister-CopilotMcpServer -Confirm:$false
        } | Should -Throw '*symbolic link*'

        @(Get-Content -LiteralPath $script:CopilotTestLog) | Should -Be @('mcp remove first')
        [IO.FileInfo]::new($script:McpConfigPath).LinkTarget | Should -BeExactly 'tracked.json'
        Get-Content -LiteralPath $script:McpTargetPath -Raw | Should -BeExactly $script:McpOriginalContent
    }

    It 'surfaces native validation failures for regular configuration' {
        Set-Content -LiteralPath $script:McpConfigPath -Value $script:McpOriginalContent -NoNewline
        Add-FakeCopilot -Path (Join-Path $TestDrive 'bin') -ExitCode 1

        { Register-CopilotMcpServer -Name 'no-command' -Confirm:$false -ErrorAction Stop } |
            Should -Throw '*Failed to add MCP server*'
        { Unregister-CopilotMcpServer -Name 'unknown' -Confirm:$false -ErrorAction Stop } |
            Should -Throw '*Failed to remove MCP server*'

        @(Get-Content -LiteralPath $script:CopilotTestLog) | Should -Be @(
            'mcp add --transport stdio no-command --'
            'mcp remove unknown'
        )
        Get-Content -LiteralPath $script:McpConfigPath -Raw | Should -BeExactly $script:McpOriginalContent
    }

    It 'does not invoke native mutations when configuration inspection fails' {
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-Item -MockWith {
            throw [UnauthorizedAccessException]::new('Cannot inspect MCP configuration.')
        } -ParameterFilter { $LiteralPath -eq $script:McpConfigPath }

        { Register-CopilotMcpServer -Name 'test-server' -Command 'node' -Confirm:$false } |
            Should -Throw '*Cannot inspect MCP configuration*'
        { Unregister-CopilotMcpServer -Name 'test-server' -Confirm:$false } |
            Should -Throw '*Cannot inspect MCP configuration*'

        Test-Path -LiteralPath $script:CopilotTestLog | Should -BeFalse
    }
}

Describe 'Update-CopilotPlugin' {
    BeforeEach {
        $env:USERPROFILE = Join-Path $TestDrive 'home'
        New-Item -ItemType Directory -Path $env:USERPROFILE -Force | Out-Null
        $script:CopilotTestLog = Join-Path $TestDrive 'copilot.log'
        Remove-Item $script:CopilotTestLog -Force -ErrorAction SilentlyContinue
        $env:COPILOT_TEST_LOG = $script:CopilotTestLog
        Add-FakeCopilot -Path (Join-Path $TestDrive 'bin')
    }

    AfterEach {
        Remove-Item Env:\COPILOT_TEST_LOG -ErrorAction SilentlyContinue
        Remove-Item Env:\COPILOT_TEST_STDOUT -ErrorAction SilentlyContinue
        Remove-Item Env:\COPILOT_TEST_RETRY_COUNT -ErrorAction SilentlyContinue
    }

    It 'accepts pipeline input from Get-CopilotPlugin' {
        $env:COPILOT_TEST_STDOUT = Get-CopilotFixtureText -Name 'CopilotPluginList.SingleMarketed.json'

        $results = @(Get-CopilotPlugin | Update-CopilotPlugin -Confirm:$false)

        $results | Should -HaveCount 1
        $results[0].Name | Should -Be 'synthetic@curated'
        $results[0].Success | Should -BeTrue
        $results[0].Error | Should -BeNullOrEmpty
        $lines = @(Get-Content $script:CopilotTestLog)
        $lines | Should -Contain 'plugin list --json'
        $lines | Should -Contain 'plugin update synthetic@curated'
    }

    It 'returns a failure result instead of updating a plugin-dir mount from the pipeline' {
        $env:COPILOT_TEST_STDOUT = Get-CopilotFixtureText -Name 'CopilotPluginList.Mixed.json'

        $result = Get-CopilotPlugin local-plugin | Update-CopilotPlugin -Confirm:$false -WarningAction SilentlyContinue

        $result.Success | Should -BeFalse
        $result.Error | Should -Match '--plugin-dir'
        @(Get-Content $script:CopilotTestLog) | Should -Be @('plugin list --json')
    }

    It 'retries once when a plugin update initially fails with EBUSY' {
        $retryBin = Join-Path $TestDrive 'retry-bin'
        New-Item -ItemType Directory -Path $retryBin -Force | Out-Null
        $handler = Join-Path $retryBin 'copilot-retry.ps1'
        Set-Content -Path $handler -Value @(
            'if ($env:COPILOT_TEST_LOG) {'
            "    Add-Content -LiteralPath `$env:COPILOT_TEST_LOG -Value (`$args -join ' ')"
            '}'
            "if (`$args.Count -ge 3 -and `$args[0] -eq 'plugin' -and `$args[1] -eq 'update' -and `$args[2] -eq 'locked-plugin') {"
            '    $countPath = $env:COPILOT_TEST_RETRY_COUNT'
            '    $count = if ($countPath -and (Test-Path -LiteralPath $countPath)) { [int](Get-Content -LiteralPath $countPath -Raw) } else { 0 }'
            '    $count++'
            '    if ($countPath) { Set-Content -LiteralPath $countPath -Value $count }'
            '    if ($count -eq 1) {'
            "        [Console]::Error.WriteLine('Error: EBUSY: resource busy or locked')"
            '        exit 1'
            '    }'
            '}'
            'exit 0'
        )
        $pwsh = (Get-Process -Id $PID).Path
        if ($IsWindows) {
            Set-Content -Path (Join-Path $retryBin 'copilot.cmd') -Value @(
                '@echo off'
                "`"$($pwsh -replace '"', '""')`" -NoLogo -NoProfile -NonInteractive -File `"$($handler -replace '"', '""')`" %*"
                'exit /b %ERRORLEVEL%'
            )
        } else {
            $copilot = Join-Path $retryBin 'copilot'
            Set-Content -Path $copilot -Value @(
                '#!/usr/bin/env sh'
                "'$($pwsh -replace '''', '''\''''')' -NoLogo -NoProfile -NonInteractive -File '$($handler -replace '''', '''\''''')' `"`$@`""
            )
            & chmod +x $copilot
        }
        $env:PATH = "$retryBin$([IO.Path]::PathSeparator)$script:OriginalPath"
        $env:COPILOT_TEST_RETRY_COUNT = Join-Path $TestDrive 'retry-count.txt'
        Mock -ModuleName Shmuelie.Copilot -CommandName Start-Sleep -MockWith { }

        $result = Update-CopilotPlugin -Name 'locked-plugin' -Confirm:$false

        $result.Success | Should -BeTrue
        $result.Error | Should -BeNullOrEmpty
        @((Get-Content $script:CopilotTestLog) | Where-Object { $_ -eq 'plugin update locked-plugin' }) | Should -HaveCount 2
        Get-Content $env:COPILOT_TEST_RETRY_COUNT -Raw | Should -Match '^2\s*$'
        Should -Invoke -ModuleName Shmuelie.Copilot -CommandName Start-Sleep -Exactly -Times 1
    }
}

Describe 'Get-CopilotMcpServer' {
    BeforeEach {
        $env:USERPROFILE = Join-Path $TestDrive 'home'
        New-Item -ItemType Directory -Path $env:USERPROFILE -Force | Out-Null
        $script:CopilotTestLog = Join-Path $TestDrive 'copilot.log'
        Remove-Item $script:CopilotTestLog -Force -ErrorAction SilentlyContinue
        $env:COPILOT_TEST_LOG = $script:CopilotTestLog
        Add-FakeCopilot -Path (Join-Path $TestDrive 'bin')
    }

    AfterEach {
        Remove-Item Env:\COPILOT_TEST_LOG -ErrorAction SilentlyContinue
        Remove-Item Env:\COPILOT_TEST_STDOUT -ErrorAction SilentlyContinue
    }

    It 'parses copilot MCP list JSON output into typed server objects' {
        $env:COPILOT_TEST_STDOUT = [ordered]@{
            mcpServers = [ordered]@{
                local = [ordered]@{
                    type = 'stdio'
                    command = 'pwsh'
                    args = @('-File', 'server.ps1')
                    source = 'user'
                    enabled = $true
                    tools = '*'
                }
                remote = [ordered]@{
                    type = 'http'
                    url = 'https://example.test/mcp'
                    source = 'plugin'
                    enabled = $false
                    tools = ''
                }
            }
        } | ConvertTo-Json -Depth 5 -Compress

        $servers = @(Get-CopilotMcpServer)
        $filtered = @(Get-CopilotMcpServer -Name 'local*' -Source user)

        $servers | Should -HaveCount 2
        $servers[0].PSTypeNames[0] | Should -Be 'CopilotMcpServer'
        $servers[0].Name | Should -Be 'local'
        $servers[0].Type | Should -Be 'stdio'
        $servers[0].Command | Should -Be 'pwsh'
        $servers[0].Args | Should -Be '-File server.ps1'
        $servers[0].Url | Should -Be ''
        $servers[0].Source | Should -Be 'user'
        $servers[0].Enabled | Should -BeTrue
        $servers[0].Tools | Should -Be '*'
        $servers[1].Name | Should -Be 'remote'
        $servers[1].Command | Should -Be ''
        $servers[1].Url | Should -Be 'https://example.test/mcp'
        $servers[1].Enabled | Should -BeFalse
        $servers[1].Tools | Should -Be ''
        $filtered | Should -HaveCount 1
        $filtered[0].Name | Should -Be 'local'
        @(Get-Content $script:CopilotTestLog | Where-Object { $_ -eq 'mcp list --json' }) | Should -HaveCount 2
    }

    It 'fails closed when mcp list returns invalid JSON or missing enabled/tool fields' -ForEach @(
        @{ Name = 'invalid JSON'; Json = '{not-json'; Message = '*invalid JSON*' }
        @{ Name = 'missing enabled/tools'; Json = (@{ mcpServers = @{ local = @{ type = 'stdio'; command = 'pwsh'; source = 'user' } } } | ConvertTo-Json -Depth 5 -Compress); Message = '*Boolean ''enabled'' field*' }
    ) {
        $env:COPILOT_TEST_STDOUT = $Json

        { Get-CopilotMcpServer -ErrorAction Stop } | Should -Throw $Message
        @(Get-Content $script:CopilotTestLog | Where-Object { $_ -eq 'mcp list --json' }) | Should -HaveCount 1
    }

    It 'surfaces native mcp list failures before parsing output' {
        Add-FakeCopilot -Path (Join-Path $TestDrive 'bin') -ExitCode 1
        $env:COPILOT_TEST_STDOUT = '{"mcpServers":{}}'

        { Get-CopilotMcpServer -ErrorAction Stop } | Should -Throw '*mcp list --json failed with exit code 1*'
        @(Get-Content $script:CopilotTestLog | Where-Object { $_ -eq 'mcp list --json' }) | Should -HaveCount 1
    }

    It 'does not treat an empty JSON response as a successful empty inventory' {
        $env:COPILOT_TEST_STDOUT = ''
        $errors = @()

        $servers = @(Get-CopilotMcpServer -ErrorAction SilentlyContinue -ErrorVariable errors)

        $servers | Should -HaveCount 0
        $errors | Should -HaveCount 1
        $errors[0].FullyQualifiedErrorId | Should -BeLike 'CopilotMcpServerJsonInvalid,*'
        { Get-CopilotMcpServer -ErrorAction Stop } | Should -Throw '*empty response*'
    }

    It 'reports one native error without synthesizing invalid JSON on continuing failures' {
        Add-FakeCopilot -Path (Join-Path $TestDrive 'bin') -ExitCode 1
        $env:COPILOT_TEST_STDOUT = ''
        $errors = @()

        $servers = @(Get-CopilotMcpServer -ErrorAction SilentlyContinue -ErrorVariable errors)

        $servers | Should -HaveCount 0
        $errors | Should -HaveCount 1
        $errors[0].ToString() | Should -Match 'exit code 1'
        $errors[0].FullyQualifiedErrorId | Should -BeLike 'CopilotDiscoveryFailed,*'
    }
}

Describe 'Copilot scoped GitHub MCP authentication planning' {
    BeforeEach {
        $testHome = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        New-Item -ItemType Directory -Path $testHome -Force | Out-Null
        Mock -ModuleName Shmuelie.Copilot Get-CopilotHome { $testHome }
        Add-FakeCopilot -Path (Join-Path $TestDrive 'bin')
        $script:AuthConfig = '{"mcpServers":{"first":{"type":"http","url":"https://one.example.org/mcp"},"second":{"type":"sse","url":"https://two.example.org/events"}}}'
    }

    It 'scopes one server without sending a credential value or enabling others' {
        $plan = Get-CopilotLaunchPlan -DeferResume -AdditionalMcpConfig $script:AuthConfig -McpGitHubAuth 'first=https://one.example.org'
        $index = [array]::IndexOf($plan.Args, '--mcp-github-auth')
        $index | Should -BeGreaterOrEqual 0
        $plan.Args[$index + 1] | Should -BeExactly 'first=https://one.example.org'
        @($plan.Args | Where-Object { $_ -eq '--mcp-github-auth' }) | Should -HaveCount 1
        $plan.Args | Should -Not -Contain '--enable-mcp-server'
        ($plan.Args -join ' ') | Should -Not -Match 'credential|token'
    }

    It 'forwards independent scopes through Start-Copilot -PassThru and -WhatIf without launching' {
        $entries = @('first=https://one.example.org', 'second=https://two.example.org')
        $firstConfig = '{"mcpServers":{"first":{"type":"http","url":"https://one.example.org/mcp"}}}'
        $secondConfig = '{"mcpServers":{"second":{"type":"sse","url":"https://two.example.org/events"}}}'
        $plan = Start-Copilot -DeferResume -PassThru -WhatIf -AdditionalMcpConfig $firstConfig, $secondConfig -McpGitHubAuth $entries
        $scopes = for ($i = 0; $i -lt $plan.Args.Count - 1; $i++) {
            if ($plan.Args[$i] -eq '--mcp-github-auth') { $plan.Args[$i + 1] }
        }
        $scopes | Should -BeExactly $entries
        @($plan.Args | Where-Object { $_ -eq '--additional-mcp-config' }) | Should -HaveCount 2
    }

    It 'resolves an explicit @file relative to -ChangeDir without modifying it' {
        $configPath = Join-Path $TestDrive 'auth-mcp.json'
        Set-Content -LiteralPath $configPath -Value $script:AuthConfig
        $plan = Get-CopilotLaunchPlan -DeferResume -ChangeDir $TestDrive -AdditionalMcpConfig '@./auth-mcp.json' -McpGitHubAuth 'second=https://two.example.org'
        $plan.Args | Should -Contain 'second=https://two.example.org'
        Get-Content -LiteralPath $configPath -Raw | Should -BeExactly ($script:AuthConfig + [Environment]::NewLine)
    }

    It 'accepts literal loopback HTTP for both IP families' -ForEach @(
        @{ Origin = 'http://127.0.0.1:3000'; Url = 'http://127.0.0.1:3000/mcp' }
        @{ Origin = 'http://[::1]:3000'; Url = 'http://[::1]:3000/mcp' }
    ) {
        $config = @{ mcpServers = @{ local = @{ type = 'http'; url = $Url } } } | ConvertTo-Json -Depth 5 -Compress
        $plan = Get-CopilotLaunchPlan -DeferResume -AdditionalMcpConfig $config -McpGitHubAuth "local=$Origin"
        $plan.Args | Should -Contain "local=$Origin"
    }

    It 'rejects an implicit-only server even when a user MCP configuration exists' {
        $configDirectory = Join-Path $testHome '.copilot'
        New-Item -ItemType Directory -Path $configDirectory -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $configDirectory 'mcp-config.json') -Value $script:AuthConfig
        { Get-CopilotLaunchPlan -DeferResume -McpGitHubAuth 'first=https://one.example.org' -ErrorAction Continue } |
            Should -Throw '*requires -AdditionalMcpConfig*'
    }

    It 'rejects invalid entry shapes without echoing supplied values' -ForEach @(
        @{ Entry = 'first' }
        @{ Entry = '=https://one.example.org' }
        @{ Entry = 'bad&name=https://one.example.org' }
        @{ Entry = 'first=https://one.example.org/path' }
        @{ Entry = 'first=https://user:password@one.example.org' }
        @{ Entry = 'first=https://one.example.org?token=fake-secret-value' }
        @{ Entry = 'first=http://localhost:3000' }
        @{ Entry = 'first=http://192.168.1.1' }
        @{ Entry = 'first=https://one.example.org:99999' }
        @{ Entry = "first=https://one.example.org`n" }
    ) {
        $message = ''
        try {
            Get-CopilotLaunchPlan -DeferResume -AdditionalMcpConfig $script:AuthConfig -McpGitHubAuth $Entry -ErrorAction Continue | Out-Null
        } catch {
            $message = $_.Exception.Message
        }
        $message | Should -Match 'Invalid -McpGitHubAuth'
        $message | Should -Not -Match 'fake-secret-value|password'
    }

    It 'rejects missing or mismatched explicit remote servers' -ForEach @(
        @{ Entry = 'unknown=https://one.example.org'; Config = '{"mcpServers":{"first":{"url":"https://one.example.org/mcp"}}}' }
        @{ Entry = 'first=https://two.example.org'; Config = '{"mcpServers":{"first":{"url":"https://one.example.org/mcp"}}}' }
        @{ Entry = 'first=https://one.example.org:8443'; Config = '{"mcpServers":{"first":{"url":"https://one.example.org/mcp"}}}' }
        @{ Entry = 'first=https://one.example.org'; Config = '{"mcpServers":{"first":{"type":"stdio","command":"echo","url":"https://one.example.org/mcp"}}}' }
        @{ Entry = 'first=https://one.example.org'; Config = '{"mcpServers":{"first":{"url":"https://user:password@one.example.org/mcp"}}}' }
    ) {
        { Get-CopilotLaunchPlan -DeferResume -AdditionalMcpConfig $Config -McpGitHubAuth $Entry -ErrorAction Continue } |
            Should -Throw '*MCP server*'
    }

    It 'rejects ambiguous duplicate auth scopes and duplicate explicit config names' {
        { Get-CopilotLaunchPlan -DeferResume -AdditionalMcpConfig $script:AuthConfig `
            -McpGitHubAuth 'first=https://one.example.org', 'first=https://one.example.org:443' } |
            Should -Throw '*more than one*'
        { Get-CopilotLaunchPlan -DeferResume -AdditionalMcpConfig $script:AuthConfig, $script:AuthConfig `
            -McpGitHubAuth 'first=https://one.example.org' } |
            Should -Throw '*Duplicate explicit MCP server*'
    }

    It 'fails closed for unreadable or malformed explicit configuration without leaking its contents' {
        { Get-CopilotLaunchPlan -DeferResume -AdditionalMcpConfig '@./missing-mcp.json' -McpGitHubAuth 'first=https://one.example.org' } |
            Should -Throw '*Cannot read or parse*'
        $message = ''
        try {
            Get-CopilotLaunchPlan -DeferResume -AdditionalMcpConfig '{"fake-secret-value":' -McpGitHubAuth 'first=https://one.example.org' | Out-Null
        } catch {
            $message = $_.Exception.Message
        }
        $message | Should -Match 'Cannot read or parse'
        $message | Should -Not -Match 'fake-secret-value'
    }

    It 'redacts inline MCP configuration in WhatIf diagnostics while preserving the plan' {
        $config = $script:AuthConfig.Replace('"type":"http"', '"header":"fake-secret-value","type":"http"')
        $plan = Start-Copilot -PassThru -DeferResume -AdditionalMcpConfig $config -McpGitHubAuth 'first=https://one.example.org'
        $plan.Args | Should -Contain $config
        $transcriptPath = Join-Path $TestDrive 'scoped-auth-preview.txt'
        Start-Transcript -Path $transcriptPath | Out-Null
        try {
            Start-Copilot -WhatIf -DeferResume -AdditionalMcpConfig $config -McpGitHubAuth 'first=https://one.example.org'
        } finally {
            Stop-Transcript | Out-Null
        }
        $output = Get-Content -LiteralPath $transcriptPath -Raw
        $output | Should -Match '<redacted inline MCP config>'
        $output | Should -Match 'first=https://one.example.org'
        $output | Should -Not -Match 'fake-secret-value'
    }

    It 'keeps MCP enable and disable behavior independent from authentication' {
        $plan = Get-CopilotLaunchPlan -DeferResume -AdditionalMcpConfig $script:AuthConfig `
            -McpGitHubAuth 'first=https://one.example.org' -EnableMcpServer 'second' -DisableMcpServer 'other'
        $plan.Args | Should -Contain '--enable-mcp-server'
        $plan.Args | Should -Contain '--disable-mcp-server'
        $plan.Args | Should -Contain 'second'
        $plan.Args | Should -Contain 'other'
        @($plan.Args | Where-Object { $_ -eq '--mcp-github-auth' }) | Should -HaveCount 1
    }
}

Describe 'Copilot remote repository eligibility' -Tag 'RemoteRepository' {
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $testHome = Join-Path $root 'home'
        New-Item -ItemType Directory -Path $testHome -Force | Out-Null
        Mock -ModuleName Shmuelie.Copilot Get-CopilotHome { $testHome }
        Add-FakeCopilot -Path (Join-Path $root 'bin')
        $script:CopilotTestLog = Join-Path $root 'copilot.log'
        $env:COPILOT_TEST_LOG = $script:CopilotTestLog
        $script:RemoteRepo = Join-Path $root 'repo [remote]'
        $script:RemotePlain = Join-Path $root 'plain'
        New-Item -ItemType Directory -Path $script:RemotePlain -Force | Out-Null
        & git init -q -b main $script:RemoteRepo
        if ($LASTEXITCODE -ne 0) { throw 'Could not initialize remote eligibility repository.' }
        & git -C $script:RemoteRepo remote add origin 'https://github.com/owner/repository.git'
        if ($LASTEXITCODE -ne 0) { throw 'Could not add remote eligibility origin.' }
        $script:RemoteCaller = Get-Location
        Set-Location -LiteralPath $script:RemoteRepo
    }

    AfterEach {
        Set-Location -LiteralPath $script:RemoteCaller.Path
    }

    It 'enables requested remote control for a recognized GitHub origin (<Format>)' -ForEach @(
        @{ Format = 'HTTPS'; Url = 'https://github.com/owner/repository.git' }
        @{ Format = 'HTTPS without suffix'; Url = 'https://github.com/owner/repository' }
        @{ Format = 'SCP SSH'; Url = 'git@github.com:owner/repository.git' }
        @{ Format = 'SSH URI'; Url = 'ssh://git@github.com/owner/repository.git' }
        @{ Format = 'case and trailing slash'; Url = 'https://GitHub.com/Owner/Repository.git/' }
    ) {
        & git remote set-url origin $Url
        if ($LASTEXITCODE -ne 0) { throw 'Could not set test origin.' }
        $plan = Get-CopilotLaunchPlan -DeferResume -Remote -WarningVariable warnings
        @($plan.Args | Where-Object { $_ -eq '--remote' }) | Should -HaveCount 1
        $plan.Args | Should -Not -Contain '--no-remote'
        @($warnings) | Should -HaveCount 0
        Test-Path -LiteralPath $script:CopilotTestLog | Should -BeFalse
    }

    It 'keeps an ineligible origin local with a warning (<Context>)' -ForEach @(
        @{ Context = 'another host'; Url = 'https://gitlab.com/owner/repository.git' }
        @{ Context = 'ADO'; Url = 'https://dev.azure.com/acme/project/_git/repository' }
        @{ Context = 'lookalike host'; Url = 'https://github.com.example.org/owner/repository.git' }
        @{ Context = 'extra path'; Url = 'https://github.com/owner/repository/extra' }
        @{ Context = 'query'; Url = 'https://github.com/owner/repository?query=1' }
        @{ Context = 'local path'; Url = '/local/repository.git' }
        @{ Context = 'invalid owner'; Url = 'https://github.com/owner_name/repository.git' }
        @{ Context = 'dot repository'; Url = 'https://github.com/owner/..' }
        @{ Context = 'empty repository'; Url = 'https://github.com/owner/' }
    ) {
        & git remote set-url origin $Url
        if ($LASTEXITCODE -ne 0) { throw 'Could not set ineligible test origin.' }
        $plan = Get-CopilotLaunchPlan -DeferResume -Remote -WarningVariable warnings -WarningAction SilentlyContinue
        $plan.Args | Should -Not -Contain '--remote'
        $plan.Args | Should -Contain '--no-remote'
        @($warnings) | Should -HaveCount 1
        "$warnings" | Should -Match 'Continuing locally'
    }

    It 'rejects failed or unstamped origin discovery even with a GitHub URL (<Failure>)' -ForEach @(
        @{ Failure = 'nonzero exit'; ExitCode = 128 }
        @{ Failure = 'missing exit'; ExitCode = $null }
    ) {
        Mock -ModuleName Shmuelie.Copilot git {
            $global:LASTEXITCODE = 0
            'true'
        } -ParameterFilter { $args[0] -eq 'rev-parse' }
        Mock -ModuleName Shmuelie.Copilot git {
            $global:LASTEXITCODE = $ExitCode
            'https://github.com/owner/repository.git'
        } -ParameterFilter { $args[0] -eq 'remote' }
        $plan = Get-CopilotLaunchPlan -DeferResume -Remote -WarningVariable warnings -WarningAction SilentlyContinue
        $plan.Args | Should -Not -Contain '--remote'
        $plan.Args | Should -Contain '--no-remote'
        @($warnings) | Should -HaveCount 1
        Should -Invoke -ModuleName Shmuelie.Copilot git -Times 1 -Exactly -ParameterFilter { $args[0] -eq 'remote' }
        "$warnings" | Should -Match 'Continuing locally'
    }

    It 'does not enable remote control without a repository or an unambiguous origin (<Context>)' -ForEach @(
        @{ Context = 'non-Git directory' }
        @{ Context = 'no origin' }
        @{ Context = 'multiple origin URLs' }
    ) {
        switch ($Context) {
            'non-Git directory' { Set-Location -LiteralPath $script:RemotePlain }
            'no origin' { & git remote remove origin }
            'multiple origin URLs' { & git config --add remote.origin.url 'https://github.com/other/repository.git' }
        }
        $plan = Get-CopilotLaunchPlan -DeferResume -Remote -WarningVariable warnings -WarningAction SilentlyContinue
        $plan.Args | Should -Not -Contain '--remote'
        $plan.Args | Should -Contain '--no-remote'
        @($warnings) | Should -HaveCount 1
    }

    It 'keeps the session local when Git discovery throws or fails (<Failure>)' -ForEach @(
        @{ Failure = 'missing command'; Throws = $true }
        @{ Failure = 'unsuccessful command'; Throws = $false }
    ) {
        Mock -ModuleName Shmuelie.Copilot git {
            if ($Throws) { throw 'Git discovery is unavailable.' }
            $global:LASTEXITCODE = 128
            'true'
        } -ParameterFilter { $args[0] -eq 'rev-parse' }
        $plan = Get-CopilotLaunchPlan -DeferResume -Remote -WarningVariable warnings -WarningAction SilentlyContinue
        $plan.Args | Should -Not -Contain '--remote'
        $plan.Args | Should -Contain '--no-remote'
        @($warnings) | Should -HaveCount 1
        Should -Invoke -ModuleName Shmuelie.Copilot git -Times 1 -Exactly -ParameterFilter { $args[0] -eq 'rev-parse' }
    }

    It 'does not opt an eligible repository into remote control (<Mode>)' -ForEach @(
        @{ Mode = 'not requested'; Options = @{} }
        @{ Mode = 'explicitly false'; Options = @{ Remote = $false } }
    ) {
        Mock -ModuleName Shmuelie.Copilot Test-CopilotRemoteRepository { throw 'Eligibility must not be inspected.' }
        $plan = Get-CopilotLaunchPlan -DeferResume @Options
        $plan.Args | Should -Not -Contain '--remote'
        $plan.Args | Should -Not -Contain '--no-remote'
    }

    It 'gives explicit disabling precedence without inspecting Git (<Mode>)' -ForEach @(
        @{ Mode = 'disable only'; Options = @{ NoRemote = $true } }
        @{ Mode = 'typed enable and disable'; Options = @{ Remote = $true; NoRemote = $true } }
        @{ Mode = 'typed disable and raw enable'; Options = @{ NoRemote = $true; RemainingArgs = @('--remote') } }
        @{ Mode = 'raw disable and typed enable'; Options = @{ Remote = $true; RemainingArgs = @('--no-remote') } }
    ) {
        Mock -ModuleName Shmuelie.Copilot Test-CopilotRemoteRepository { throw 'Eligibility must not be inspected.' }
        $plan = Get-CopilotLaunchPlan -DeferResume @Options -WarningVariable warnings
        $plan.Args | Should -Not -Contain '--remote'
        @($plan.Args | Where-Object { $_ -eq '--no-remote' }) | Should -HaveCount 1
        @($warnings) | Should -HaveCount 0
    }

    It 'gates raw remote requests without altering remote export or prompt values' {
        Set-Location -LiteralPath $script:RemotePlain
        $plan = Get-CopilotLaunchPlan -DeferResume -Prompt '--remote' -RemoteExport `
            -RemainingArgs '--remote', '--no-remote-export' -WarningAction SilentlyContinue
        $promptIndex = [array]::IndexOf($plan.Args, '-p')
        $promptIndex | Should -BeGreaterOrEqual 0
        $plan.Args[$promptIndex + 1] | Should -Be '--remote'
        @($plan.Args | Where-Object { $_ -eq '--remote' }) | Should -HaveCount 1
        $plan.Args | Should -Contain '--no-remote'
        $plan.Args | Should -Contain '--remote-export'
        $plan.Args | Should -Contain '--no-remote-export'
    }

    It 'enables an eligible raw remote request exactly once' {
        $plan = Get-CopilotLaunchPlan -DeferResume -Remote -RemainingArgs '--remote', '--debug'
        @($plan.Args | Where-Object { $_ -eq '--remote' }) | Should -HaveCount 1
        $plan.Args | Should -Not -Contain '--no-remote'
        $plan.Args | Should -Contain '--debug'
    }

    It 'does not interpret positional remote text after the option separator' {
        Mock -ModuleName Shmuelie.Copilot Test-CopilotRemoteRepository { throw 'Eligibility must not be inspected.' }
        $plan = Get-CopilotLaunchPlan -DeferResume -RemainingArgs '--', '--remote', '--no-remote'
        $separator = [array]::IndexOf($plan.Args, '--')
        $plan.Args[($separator + 1)..($plan.Args.Count - 1)] | Should -Be @('--remote', '--no-remote')
        @($plan.Args | Where-Object { $_ -eq '--remote' }) | Should -HaveCount 1
        @($plan.Args | Where-Object { $_ -eq '--no-remote' }) | Should -HaveCount 1
    }

    It 'uses the effective directory for new and resumed plans (<Mode>)' -ForEach @(
        @{ Mode = 'new'; Options = @{ NoResume = $true } }
        @{ Mode = 'explicit resume'; Options = @{ ResumeSession = 'recorded-session' } }
    ) {
        Set-Location -LiteralPath $script:RemotePlain
        $eligible = Start-Copilot -PassThru -ChangeDir $script:RemoteRepo -Remote @Options
        $eligible.Args | Should -Contain '--remote'
        (Get-Location).Path | Should -Be $script:RemotePlain
        Set-Location -LiteralPath $script:RemoteRepo
        $ineligible = Start-Copilot -PassThru -ChangeDir $script:RemotePlain -Remote @Options -WarningAction SilentlyContinue
        $ineligible.Args | Should -Not -Contain '--remote'
        $ineligible.Args | Should -Contain '--no-remote'
        if ($Options.ResumeSession) {
            $ineligible.Args[[array]::IndexOf($ineligible.Args, '--resume') + 1] | Should -Be 'recorded-session'
        }
        (Get-Location).Path | Should -Be $script:RemoteRepo
    }

    It 'uses the current origin rather than recorded metadata during automatic resume' {
        $sessionRoot = Join-Path $testHome '.copilot' 'session-state'
        $session = New-CopilotSessionState -SessionRoot $sessionRoot -Id recorded `
            -Cwd $script:RemotePlain -Summary 'Existing session'
        Add-Content -LiteralPath (Join-Path $session 'workspace.yaml') -Value 'repository: owner/repository'
        Set-Location -LiteralPath $script:RemotePlain
        $plan = Get-CopilotLaunchPlan -Remote -WarningAction SilentlyContinue
        $plan.Args[[array]::IndexOf($plan.Args, '--resume') + 1] | Should -Be 'recorded'
        $plan.Args | Should -Not -Contain '--remote'
        $plan.Args | Should -Contain '--no-remote'
    }

    It 'allows a detached GitHub worktree without an upstream tracking branch' {
        & git -c user.name=Test -c user.email=test@example.test commit -q --allow-empty -m initial
        if ($LASTEXITCODE -ne 0) { throw 'Could not commit in remote eligibility repository.' }
        & git checkout -q --detach
        if ($LASTEXITCODE -ne 0) { throw 'Could not detach remote eligibility repository.' }
        (Get-CopilotLaunchPlan -DeferResume -Remote).Args | Should -Contain '--remote'
    }

    It 'preserves the caller exit code while checking remote eligibility' {
        $global:LASTEXITCODE = 37
        (Get-CopilotLaunchPlan -DeferResume -Remote).Args | Should -Contain '--remote'
        $global:LASTEXITCODE | Should -Be 37
    }

    It 'restores an absent caller exit code under WhatIf' {
        Remove-Variable -Name LASTEXITCODE -Scope Global -ErrorAction Ignore
        $plan = Start-Copilot -PassThru -WhatIf -DeferResume -Remote
        $plan.Args | Should -Contain '--remote'
        Get-Variable -Name LASTEXITCODE -Scope Global -ErrorAction Ignore | Should -BeNullOrEmpty
    }

    It 'gates raw remote flags during direct resume (<Eligible>)' -ForEach @(
        @{ Eligible = $true }
        @{ Eligible = $false }
    ) {
        $sessionRoot = Join-Path $testHome '.copilot' 'session-state'
        New-CopilotSessionState -SessionRoot $sessionRoot -Id direct `
            -Cwd $script:RemoteRepo -Summary 'Direct resume' | Out-Null
        if (-not $Eligible) { Set-Location -LiteralPath $script:RemotePlain }
        Resume-CopilotSession -Id direct -RemainingArgs '--remote', '--debug' -WarningAction SilentlyContinue
        $log = Get-Content -LiteralPath $script:CopilotTestLog -Raw
        $log | Should -Match '--resume direct'
        $log | Should -Match '--debug'
        if ($Eligible) {
            $log | Should -Match '(?:^|\s)--remote(?:\s|$)'
            $log | Should -Not -Match '--no-remote'
        } else {
            $log | Should -Not -Match '(?:^|\s)--remote(?:\s|$)'
            $log | Should -Match '--no-remote'
        }
    }

    It 'checks the resolved host after Git URL rewriting' {
        & git config url.https://example.org/.insteadOf 'https://github.com/'
        if ($LASTEXITCODE -ne 0) { throw 'Could not configure test URL rewrite.' }
        $plan = Get-CopilotLaunchPlan -DeferResume -Remote -WarningAction SilentlyContinue
        $plan.Args | Should -Not -Contain '--remote'
        $plan.Args | Should -Contain '--no-remote'
    }

    It 'uses the same local-only arguments for plans previews and actual launches' {
        $options = @{ ChangeDir = $script:RemotePlain; DeferResume = $true; Remote = $true; WarningAction = 'SilentlyContinue' }
        $direct = Get-CopilotLaunchPlan @options
        $preview = Start-Copilot @options -PassThru -WhatIf
        $preview.Args | Should -Be $direct.Args
        $transcript = Join-Path $TestDrive 'remote-preview.txt'
        Start-Transcript -LiteralPath $transcript -Force | Out-Null
        try {
            Start-Copilot @options -WhatIf
        } finally {
            Stop-Transcript | Out-Null
        }
        $display = Get-Content -LiteralPath $transcript -Raw
        "$display" | Should -Match '--no-remote'
        "$display" | Should -Not -Match '(?:^|\s)--remote(?:\s|$)'
        Test-Path -LiteralPath $script:CopilotTestLog | Should -BeFalse
        Start-Copilot @options -Confirm:$false
        $log = Get-Content -LiteralPath $script:CopilotTestLog -Raw
        $log | Should -Match '--no-remote'
        $log | Should -Not -Match '(?:^|\s)--remote(?:\s|$)'
    }

    It 'leaves help and update passthrough untouched (<Command>)' -ForEach @(
        @{ Command = 'help' }
        @{ Command = 'update' }
    ) {
        Mock -ModuleName Shmuelie.Copilot Test-CopilotRemoteRepository { throw 'Eligibility must not be inspected.' }
        $plan = Get-CopilotLaunchPlan -Prompt $Command -Remote -RemainingArgs '--remote'
        $plan.Passthrough | Should -BeTrue
        $plan.Args | Should -Be @($Command, '--remote')
    }
}

Describe 'Get-CopilotLaunchPlan additional flag mappings' {
    BeforeEach {
        $testHome = Join-Path $TestDrive 'home'
        $env:USERPROFILE = Join-Path $TestDrive 'legacy-userprofile'
        New-Item -ItemType Directory -Path $testHome -Force | Out-Null
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotHome -MockWith { $testHome }
        Add-FakeCopilot -Path (Join-Path $TestDrive 'bin')
    }

    It 'emits --assisted-approval when -AssistedApproval is set' {
        $plan = Get-CopilotLaunchPlan -DeferResume -AssistedApproval
        $plan.Args | Should -Contain '--assisted-approval'
    }

    It 'emits --usage-output-file with its value' {
        $target = Join-Path $TestDrive 'usage.json'
        $plan = Get-CopilotLaunchPlan -DeferResume -UsageOutputFile $target
        $i = [array]::IndexOf($plan.Args, '--usage-output-file')
        $i | Should -BeGreaterOrEqual 0
        $plan.Args[$i + 1] | Should -Be $target
    }

    It 'emits --allow-all-tools and suppresses --allow-all' {
        $plan = Get-CopilotLaunchPlan -DeferResume -AllowAllTools
        $plan.Args | Should -Contain '--allow-all-tools'
        $plan.Args | Should -Not -Contain '--allow-all'
    }

    It 'emits --allow-all by default and not --allow-all-tools' {
        $plan = Get-CopilotLaunchPlan -DeferResume
        $plan.Args | Should -Contain '--allow-all'
        $plan.Args | Should -Not -Contain '--allow-all-tools'
    }

    It 'maps -Fleet for prompt and interactive launch plans without invoking the CLI' -ForEach @(
        @{ Label = 'prompt'; Options = @{ Prompt = 'Investigate the failures' }; NativeFlag = '-p'; NativeValue = 'Investigate the failures' }
        @{ Label = 'interactive'; Options = @{ Interactive = 'Continue triage' }; NativeFlag = '--interactive'; NativeValue = 'Continue triage' }
    ) {
        $plan = Get-CopilotLaunchPlan -DeferResume -Fleet @Options

        $plan.Args | Should -Contain '--fleet'
        $flagIndex = [array]::IndexOf($plan.Args, $NativeFlag)
        $flagIndex | Should -BeGreaterOrEqual 0
        $plan.Args[$flagIndex + 1] | Should -Be $NativeValue
        Test-Path $script:CopilotTestLog | Should -BeFalse
    }

    It 'rejects -Fleet without -Prompt or -Interactive' {
        { Get-CopilotLaunchPlan -DeferResume -Fleet } |
            Should -Throw '*-Fleet requires -Prompt or -Interactive*'
    }

    It 'maps -AutoTier with native -Model auto plus portable flag forwarding' {
        $workspace = Join-Path $TestDrive 'workspace'
        New-Item -ItemType Directory -Path $workspace -Force | Out-Null

        $plan = Get-CopilotLaunchPlan -DeferResume -ChangeDir $workspace -Model auto `
            -AutoTier intelligence -NoMouse

        $modelIndex = [array]::IndexOf($plan.Args, '--model')
        $modelIndex | Should -BeGreaterOrEqual 0
        $plan.Args[$modelIndex + 1] | Should -Be 'auto'
        $autoTierIndex = [array]::IndexOf($plan.Args, '--auto-tier')
        $autoTierIndex | Should -BeGreaterOrEqual 0
        $plan.Args[$autoTierIndex + 1] | Should -Be 'intelligence'
        $plan.Args | Should -Contain '--no-mouse'
        $changeDirIndex = [array]::IndexOf($plan.Args, '-C')
        $changeDirIndex | Should -BeGreaterOrEqual 0
        $plan.Args[$changeDirIndex + 1] | Should -Be $workspace
    }

    It 'maps -NoEagerPowerShellResolution on Windows only' -Skip:(-not $IsWindows) {
        $plan = Get-CopilotLaunchPlan -DeferResume -NoEagerPowerShellResolution

        $plan.Args | Should -Contain '--no-eager-powershell-resolution'
    }

    It 'rejects -NoEagerPowerShellResolution when the platform is not Windows' {
        if (-not $IsWindows) {
            { Get-CopilotLaunchPlan -DeferResume -NoEagerPowerShellResolution } |
                Should -Throw '*-NoEagerPowerShellResolution is only supported on Windows*'
            return
        }

        InModuleScope Shmuelie.Copilot {
            $hadScriptIsWindows = Test-Path Variable:\script:IsWindows
            if ($hadScriptIsWindows) { $originalScriptIsWindows = $script:IsWindows }
            try {
                $script:IsWindows = $false
                { Get-CopilotLaunchPlan -DeferResume -NoEagerPowerShellResolution } |
                    Should -Throw '*-NoEagerPowerShellResolution is only supported on Windows*'
            }
            finally {
                if ($hadScriptIsWindows) {
                    $script:IsWindows = $originalScriptIsWindows
                } else {
                    Remove-Variable -Scope Script -Name IsWindows -ErrorAction SilentlyContinue
                }
            }
        }
    }

    It 'rejects -AutoTier when -Model is not auto' {
        { Get-CopilotLaunchPlan -DeferResume -Model gpt-5.4 -AutoTier balance } |
            Should -Throw '*-AutoTier can only be combined with -Model auto*'
    }

    It 'maps repeated -DynamicRetrieval values without invoking the CLI' {
        $plan = Start-Copilot -PassThru -DeferResume -DynamicRetrieval 'skills=off'

        $plan.Args | Should -Contain '--dynamic-retrieval'
        $dynamicValues = for ($j = 0; $j -lt $plan.Args.Count - 1; $j++) {
            if ($plan.Args[$j] -eq '--dynamic-retrieval') { $plan.Args[$j + 1] }
        }
        $dynamicValues | Should -Be @('skills=off')
        Test-Path $script:CopilotTestLog | Should -BeFalse
    }

    It 'rejects invalid -DynamicRetrieval values' {
        { Get-CopilotLaunchPlan -DeferResume -DynamicRetrieval 'skills=maybe' } |
            Should -Throw '*DynamicRetrieval values must match*'
    }

    It 'emits native --enable-mcp-server for each -EnableMcpServer name' {
        $plan = Get-CopilotLaunchPlan -DeferResume -EnableMcpServer 'server-a', 'server-b'
        $values = for ($j = 0; $j -lt $plan.Args.Count - 1; $j++) {
            if ($plan.Args[$j] -eq '--enable-mcp-server') { $plan.Args[$j + 1] }
        }
        $values | Should -Contain 'server-a'
        $values | Should -Contain 'server-b'
    }

    It 'forwards the new portable flags from Start-Copilot -PassThru while preserving compatibility switches' {
        $target = Join-Path $TestDrive 'usage2.json'
        $plan = Start-Copilot -PassThru -DeferResume -Prompt 'Investigate this session' -Fleet `
            -Model auto -AutoTier balance -DynamicRetrieval 'skills=on' -NoMouse `
            -Version '1.0.55' -EnableReasoningSummaries `
            -AssistedApproval -AllowAllTools -UsageOutputFile $target
        $plan.Args | Should -Contain '--fleet'
        $plan.Args | Should -Contain '--auto-tier'
        $plan.Args | Should -Contain '--dynamic-retrieval'
        $plan.Args | Should -Contain '--no-mouse'
        $plan.Args | Should -Contain '--assisted-approval'
        $plan.Args | Should -Contain '--allow-all-tools'
        $plan.Args | Should -Not -Contain '--allow-all'
        $versionIndex = [array]::IndexOf($plan.Args, '--prefer-version')
        $versionIndex | Should -BeGreaterOrEqual 0
        $plan.Args[$versionIndex + 1] | Should -Be '1.0.55'
        $plan.Args | Should -Contain '--enable-reasoning-summaries'
        $usageIdx = [array]::IndexOf($plan.Args, '--usage-output-file')
        $usageIdx | Should -BeGreaterOrEqual 0
        $plan.Args[$usageIdx + 1] | Should -Be $target
    }

    It 'forwards -NoEagerPowerShellResolution through Start-Copilot -PassThru on Windows' -Skip:(-not $IsWindows) {
        $plan = Start-Copilot -PassThru -DeferResume -NoEagerPowerShellResolution

        $plan.Args | Should -Contain '--no-eager-powershell-resolution'
    }

    It 'warns when -AssistedApproval is combined with -NoExperimental' {
        Get-CopilotLaunchPlan -DeferResume -AssistedApproval -NoExperimental -WarningVariable warnings -WarningAction SilentlyContinue | Out-Null
        ($warnings -join ' ') | Should -Match 'experimental'
    }

    It 'suppresses --allow-all when both -NoAllowAll and -AllowAllTools are set' {
        $plan = Get-CopilotLaunchPlan -DeferResume -NoAllowAll -AllowAllTools
        $plan.Args | Should -Contain '--allow-all-tools'
        $plan.Args | Should -Not -Contain '--allow-all'
    }

    It 'rejects -NoMouse when combined with -Mouse' {
        { Get-CopilotLaunchPlan -DeferResume -Mouse on -NoMouse } |
            Should -Throw '*-NoMouse cannot be combined with -Mouse*'
    }

    It 'enables a configured server via the native flag instead of disabling it' {
        $mcpHome = Join-Path $TestDrive ([guid]::NewGuid())
        $cfgDir = Join-Path $mcpHome '.copilot'
        New-Item -ItemType Directory -Path $cfgDir -Force | Out-Null
        $config = @{ mcpServers = @{ srv = @{ command = 'x'; autoConnect = @('Z:\no-such-path\*') } } } | ConvertTo-Json -Depth 6
        Set-Content -Path (Join-Path $cfgDir 'mcp-config.json') -Value $config
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotHome -MockWith { $mcpHome }

        $plan = Get-CopilotLaunchPlan -DeferResume -EnableMcpServer 'srv'

        $plan.Args | Should -Contain '--enable-mcp-server'
        $disabled = for ($j = 0; $j -lt $plan.Args.Count - 1; $j++) {
            if ($plan.Args[$j] -eq '--disable-mcp-server') { $plan.Args[$j + 1] }
        }
        $disabled | Should -Not -Contain 'srv'
    }

    It 'forwards -EnableMcpServer through Start-Copilot -PassThru' {
        $plan = Start-Copilot -PassThru -DeferResume -EnableMcpServer 'server-a'
        $values = for ($j = 0; $j -lt $plan.Args.Count - 1; $j++) {
            if ($plan.Args[$j] -eq '--enable-mcp-server') { $plan.Args[$j + 1] }
        }
        $values | Should -Contain 'server-a'
    }
}

Describe 'Copilot single-pass resume discovery' -Tag 'ResumeDiscoveryPerformance' {
    BeforeAll {
        $script:Resume369Plan = Get-Command Shmuelie.Copilot\Get-CopilotLaunchPlan
        $script:Resume369Read = Get-Command Microsoft.PowerShell.Management\Get-Content
        $script:Resume369Split = & (Get-Module Shmuelie.Copilot) { (Get-Command Split-CopilotWorkspaceLines).ScriptBlock }

        function Add-Resume369Session {
            param([string]$Id, [System.Collections.IDictionary]$Fields = @{})
            $path = Join-Path $script:Resume369State $Id
            [void][IO.Directory]::CreateDirectory($path)
            $metadata = [ordered]@{
                cwd = $script:Resume369Old; updated_at = '2026-01-01T00:00:00Z'
                name = $Id; repository = 'acme/Project/widget'; branch = 'feature/topic'
            }
            foreach ($key in $Fields.Keys) { $metadata[$key] = $Fields[$key] }
            $lines = foreach ($key in $metadata.Keys) {
                if ($null -ne $metadata[$key]) { "${key}: $($metadata[$key])" }
            }
            [IO.File]::WriteAllText((Join-Path $path 'workspace.yaml'), ($lines -join "`n"))
            return $path
        }

        function Get-Resume369Candidates {
            @(& (Get-Module Shmuelie.Copilot) { Get-CopilotResumeCandidate -ErrorAction Stop })
        }

        function Get-Resume369Id {
            param($Plan)
            $index = [array]::IndexOf($Plan.Args, '--resume')
            $index | Should -BeGreaterOrEqual 0
            $Plan.Args[$index + 1]
        }
    }

    BeforeEach {
        $script:Resume369Home = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $script:Resume369State = Join-Path $script:Resume369Home '.copilot' 'session-state'
        $script:Resume369Old = Join-Path $script:Resume369Home 'missing-old'
        $script:Resume369Current = Join-Path $script:Resume369Home 'current'
        [void][IO.Directory]::CreateDirectory($script:Resume369Current)
        Mock -ModuleName Shmuelie.Copilot Get-CopilotHome { $script:Resume369Home }
        Mock -ModuleName Shmuelie.Copilot Get-CopilotSessionScope {
            [pscustomobject]@{ Cwd = $script:Resume369Current; Repository = 'acme/Project/widget'; Branch = 'feature/topic' }
        }
        Mock -ModuleName Shmuelie.Copilot git { throw 'Native Git is forbidden in resume fixtures.' }
        Mock -ModuleName Shmuelie.Copilot Get-CopilotRecordedOriginIdentity { $null } -ParameterFilter {
            $Path -in @($script:Resume369Current, $script:Resume369Old)
        }
        Mock -ModuleName Shmuelie.Copilot Resolve-CliExe { throw 'Native Copilot is forbidden in resume fixtures.' }
        Mock -ModuleName Shmuelie.Copilot Invoke-CopilotSessionChoice { throw 'Unexpected host input.' }
        Mock -ModuleName Shmuelie.Copilot Get-Command { throw "Unexpected command discovery: $Name" }
        Mock -ModuleName Shmuelie.Copilot Get-Command { [pscustomobject]@{ Source = 'blocked-fictional-copilot' } } -ParameterFilter {
            $Name.Count -eq 1 -and $Name[0] -eq 'copilot' -and $CommandType -eq 'Application'
        }
        Mock -ModuleName Shmuelie.Copilot Get-Command { $script:Resume369Plan } -ParameterFilter {
            $Name.Count -eq 1 -and $Name[0] -eq 'Get-CopilotLaunchPlan'
        }
    }

    AfterEach {
        Should -Invoke -ModuleName Shmuelie.Copilot git -Times 0 -Exactly
        Should -Invoke -ModuleName Shmuelie.Copilot Resolve-CliExe -Times 0 -Exactly
        Should -Invoke -ModuleName Shmuelie.Copilot Invoke-CopilotSessionChoice -Times 0 -Exactly
    }

    It 'scans workspaces in compiled C# without PowerShell per-session path, field, journal, or Git callbacks' {
        Add-Resume369Session moved | Out-Null
        Add-Resume369Session case-match @{ repository = 'ACME/PROJECT/WIDGET'; updated_at = '2026-01-02T00:00:00Z' } | Out-Null
        Add-Resume369Session branch-case @{ branch = 'Feature/topic'; cwd = $script:Resume369Current } | Out-Null
        Add-Resume369Session wrong-repository @{ repository = 'other/Project/widget'; cwd = $script:Resume369Current } | Out-Null
        Add-Resume369Session excluded-incomplete @{ repository = $null; branch = 'feature/other' } | Out-Null
        Mock -ModuleName Shmuelie.Copilot Resolve-CopilotSessionPath { throw 'Per-session path resolution is forbidden.' }
        Mock -ModuleName Shmuelie.Copilot Get-CopilotWorkspaceField { throw 'Repeated field scans are forbidden.' }
        Mock -ModuleName Shmuelie.Copilot Get-CopilotWorkspaceFields { throw 'PowerShell workspace parsing is forbidden.' }
        Mock -ModuleName Shmuelie.Copilot Get-CopilotWorkspaceBlockScalarInfo { throw 'Plain values need no block scan.' }
        Mock -ModuleName Shmuelie.Copilot ConvertFrom-CopilotWorkspaceFlowScalar { throw 'Ordinary unquoted fields need no decoder callback.' }
        Mock -ModuleName Shmuelie.Copilot Get-CopilotLifecycleContext { throw 'Complete and metadata-excluded identities need no journal.' }
        Mock -ModuleName Shmuelie.Copilot Get-CopilotRecordedOriginIdentity { throw 'Complete and metadata-excluded identities need no Git probe.' }
        Mock -ModuleName Shmuelie.Copilot Split-CopilotWorkspaceLines { throw 'PowerShell line splitting is forbidden.' }
        Mock -ModuleName Shmuelie.Copilot Get-Content {
            throw "Unexpected PowerShell Get-Content: $Path"
        } -ParameterFilter { $Path -and $Path.StartsWith($script:Resume369State) }

        $actual = Get-Resume369Candidates

        $actual.Id | Should -Be @('case-match', 'moved')
        $actual[0].Repository | Should -BeExactly 'ACME/PROJECT/WIDGET'
        $actual[1].Cwd | Should -BeExactly $script:Resume369Old
        $actual[1].Summary | Should -BeExactly 'moved'
        $actual[1].UpdatedAt | Should -Be ([DateTimeOffset]::Parse('2026-01-01T00:00:00Z'))
        Should -Invoke -ModuleName Shmuelie.Copilot Resolve-CopilotSessionPath -Times 0 -Exactly
        Should -Invoke -ModuleName Shmuelie.Copilot Get-Content -Times 0 -Exactly
        Should -Invoke -ModuleName Shmuelie.Copilot Split-CopilotWorkspaceLines -Times 0 -Exactly
        Should -Invoke -ModuleName Shmuelie.Copilot Get-CopilotWorkspaceField -Times 0 -Exactly
        Should -Invoke -ModuleName Shmuelie.Copilot Get-CopilotWorkspaceFields -Times 0 -Exactly
        Should -Invoke -ModuleName Shmuelie.Copilot Get-CopilotWorkspaceBlockScalarInfo -Times 0 -Exactly
        Should -Invoke -ModuleName Shmuelie.Copilot ConvertFrom-CopilotWorkspaceFlowScalar -Times 0 -Exactly
        Should -Invoke -ModuleName Shmuelie.Copilot Get-CopilotLifecycleContext -Times 0 -Exactly
        Should -Invoke -ModuleName Shmuelie.Copilot Get-CopilotRecordedOriginIdentity -Times 0 -Exactly
    }

    It 'matches Get-CopilotWorkspaceFields semantics in SessionStoreScanner.ParseWorkspaceFields' {
        $content = @(
            "notes: |- # comment"
            "  branch: fake"
            ""
            "  name: fake"
            "NAME: `"first\nsecond`" # inline comment"
            "summary: 'It''s # literal'"
            "branch: feature/topic # comment"
            "cwd: `"/fictional/quoted\\path`""
            "repository: ACME/Project/widget"
            "created_at: >-"
            "  2026-01-01"
            "  T00:00:00Z"
            "updated_at: 2026-01-02T00:00:00Z"
        ) -join "`r`n"

        $parsed = InModuleScope Shmuelie.Copilot -Parameters @{ Content = $content } {
            Initialize-CopilotSessionStoreScanner
            [pscustomobject]@{
                Ps = Get-CopilotWorkspaceFields -Content $Content -Fields @('name', 'summary', 'branch', 'cwd', 'repository', 'created_at', 'updated_at')
                Cs = [Shmuelie.Copilot.SessionStoreScanner]::ParseWorkspaceFields($Content)
            }
        }

        $parsed.Cs.Name | Should -BeExactly $parsed.Ps['name']
        $parsed.Cs.Summary | Should -BeExactly $parsed.Ps['summary']
        $parsed.Cs.Branch | Should -BeExactly $parsed.Ps['branch']
        $parsed.Cs.Cwd | Should -BeExactly $parsed.Ps['cwd']
        $parsed.Cs.Repository | Should -BeExactly $parsed.Ps['repository']
        $parsed.Cs.CreatedAt | Should -BeExactly $parsed.Ps['created_at']
        $parsed.Cs.UpdatedAt | Should -BeExactly $parsed.Ps['updated_at']
    }

    It 'retains recovered canonical preference over newer Cwd fallback for <Case>' -ForEach @(
        @{ Case = 'incomplete metadata'; Recorded = $null; ContextRepository = 'acme/Project/widget'; HostName = $null }
        @{ Case = 'legacy metadata'; Recorded = 'Project/widget'; ContextRepository = 'Project/widget'; HostName = 'acme.visualstudio.com' }
    ) {
        $recovered = Add-Resume369Session recovered @{ repository = $Recorded }
        Add-Resume369Session fallback @{ cwd = $script:Resume369Current; repository = $null; updated_at = '2026-01-03T00:00:00Z' } | Out-Null
        $context = @{ cwd = $script:Resume369Old; branch = 'feature/topic'; repository = $ContextRepository }
        if ($HostName) { $context.repositoryHost = $HostName; $context.hostType = 'ado' }
        Set-CopilotTestEvents -SessionPath $recovered -Lines @(
            New-CopilotTestEventLine -Type session.start -Id start -Timestamp '2026-01-01T00:00:00Z' -Data @{ context = $context }
        )

        $actual = Get-Resume369Candidates

        $actual.Id | Should -Be @('recovered')
        $actual[0].Repository | Should -BeExactly 'acme/Project/widget'
        $actual[0].Branch | Should -BeExactly 'feature/topic'
        $actual[0].Cwd | Should -BeExactly $script:Resume369Old
        Get-Resume369Id (Get-CopilotLaunchPlan -ResumeLatest) | Should -BeExactly 'recovered'
    }

    It 'preserves timestamp ties, unnamed displays, missing timestamps and internal-name exclusions' {
        $z = Add-Resume369Session z-last @{ updated_at = '2026-01-02T00:00:00Z' }
        $b = Add-Resume369Session b-tie @{ name = $null; summary = 'Fallback summary' }
        $a = Add-Resume369Session a-tie @{ name = $null; summary = $null }
        $ignored = Add-Resume369Session ignored @{ name = "Session File Path:`n  fictional"; updated_at = '2026-01-04T00:00:00Z' }
        $undated = Add-Resume369Session undated @{ updated_at = $null }

        $actual = Get-Resume369Candidates
        $tiedIds = @($actual.Id[1..2])

        $actual | Should -HaveCount 3
        $actual[0].Id | Should -BeExactly 'z-last'
        @($tiedIds | Sort-Object) | Should -Be @('a-tie', 'b-tie')
        $actual[0].Summary | Should -BeExactly 'z-last'
        ($actual | Where-Object Id -eq 'b-tie').Summary | Should -BeExactly 'Fallback summary'
        ($actual | Where-Object Id -eq 'a-tie').Summary | Should -BeExactly '(no summary)'
        Get-Resume369Id (Get-CopilotLaunchPlan -ResumeLatest) | Should -BeExactly 'z-last'
        $selected = Get-CopilotLaunchPlan -NoAutoResume -IncludeUnnamed -SessionSelector {
            param($Sessions)
            $Sessions.Id | Should -Be $actual.Id
            $Sessions[1]
        }
        Get-Resume369Id $selected | Should -BeExactly $tiedIds[0]
        $cancelled = Get-CopilotLaunchPlan -NoAutoResume -SessionSelector {
            param($Sessions)
            $Sessions.Id | Should -Be @('z-last', 'b-tie')
            $null
        }
        $cancelled.Args | Should -Not -Contain '--resume'
    }

    It 'retains conservative Cwd fallback and branch preference without canonical matches' {
        Add-Resume369Session branch-only @{ cwd = $script:Resume369Current; repository = $null } | Out-Null
        Add-Resume369Session directory-only @{ cwd = $script:Resume369Current; repository = $null; branch = $null; updated_at = '2026-01-02T00:00:00Z' } | Out-Null
        Add-Resume369Session distant-unknown @{ repository = $null; branch = $null } | Out-Null
        Add-Resume369Session conflicting @{ cwd = $script:Resume369Current; repository = 'other/Project/widget'; branch = $null } | Out-Null

        $actual = Get-Resume369Candidates

        $actual.Id | Should -Be @('branch-only')
        $actual[0].Cwd | Should -BeExactly $script:Resume369Current
        $actual[0].Repository | Should -BeNullOrEmpty
        $actual[0].Branch | Should -BeExactly 'feature/topic'
    }

    It 'sees new, rewritten, renamed and deleted fictional sessions on every invocation' {
        $original = Add-Resume369Session original
        (Get-Resume369Candidates).Id | Should -Be @('original')
        $added = Add-Resume369Session added @{ updated_at = '2026-01-02T00:00:00Z' }
        (Get-Resume369Candidates).Id | Should -Be @('added', 'original')
        [IO.File]::WriteAllText((Join-Path $added 'workspace.yaml'), "repository: other/Project/widget`nbranch: feature/topic`nupdated_at: 2026-01-02T00:00:00Z")
        (Get-Resume369Candidates).Id | Should -Be @('original')
        $renamed = Join-Path $script:Resume369State 'renamed'
        [IO.Directory]::Move($original, $renamed)
        (Get-Resume369Candidates).Id | Should -Be @('renamed')
        [IO.Directory]::Delete($renamed, $true)
        @(Get-Resume369Candidates) | Should -HaveCount 0
    }

    It 'auto resumes one parsed candidate and restores ChangeDir without launching' {
        Add-Resume369Session only @{ name = '  "Fictional work"'; summary = 'Old summary' } | Out-Null
        $before = (Get-Location).Path
        Mock -ModuleName Shmuelie.Copilot Get-CopilotSessionScope {
            (Get-Location).Path | Should -BeExactly $script:Resume369Current
            [pscustomobject]@{ Cwd = $script:Resume369Current; Repository = 'acme/Project/widget'; Branch = 'feature/topic' }
        }
        $plan = Start-Copilot -PassThru -ChangeDir $script:Resume369Current -SessionSelector { throw 'Single candidate must auto resume.' }
        Get-Resume369Id $plan | Should -BeExactly 'only'
        $plan.Exe | Should -BeExactly 'blocked-fictional-copilot'
        (Get-Location).Path | Should -BeExactly $before
    }

    It 'bypasses global discovery for <Case>' -ForEach @(
        @{ Case = 'explicit resume'; Options = @{ ResumeSession = 'fictional-explicit' }; Flag = '--resume'; Value = 'fictional-explicit' }
        @{ Case = 'assigned session ID'; Options = @{ SessionId = 'fictional-new' }; Flag = '--session-id'; Value = 'fictional-new' }
        @{ Case = 'no resume'; Options = @{ NoResume = $true }; Flag = $null; Value = $null }
        @{ Case = 'deferred resume'; Options = @{ DeferResume = $true }; Flag = $null; Value = $null }
    ) {
        Mock -ModuleName Shmuelie.Copilot Get-CopilotResumeCandidate { throw 'Global discovery is forbidden for bypass modes.' }
        $plan = Get-CopilotLaunchPlan @Options
        if ($Flag) {
            $index = [array]::IndexOf($plan.Args, $Flag)
            $index | Should -BeGreaterOrEqual 0
            $plan.Args[$index + 1] | Should -BeExactly $Value
        } else {
            $plan.Args | Should -Not -Contain '--resume'
        }
        Should -Invoke -ModuleName Shmuelie.Copilot Get-CopilotResumeCandidate -Times 0 -Exactly
    }

    It 'caches recorded Git origin probes per unique path across sessions in one discovery run' {
        [void][IO.Directory]::CreateDirectory($script:Resume369Old)
        $sharedBadPath = Join-Path $script:Resume369Home 'shared-invalid-origin'
        [void][IO.Directory]::CreateDirectory($sharedBadPath)
        foreach ($id in 'cached-1', 'cached-2') {
            $p = Add-Resume369Session $id @{ repository = $null; branch = 'feature/topic'; cwd = $script:Resume369Old }
            Set-CopilotTestEvents -SessionPath $p -Lines @(
                New-CopilotTestEventLine -Type session.start -Id start -Timestamp '2026-01-01T00:00:00Z' -Data @{
                    context = @{ cwd = $script:Resume369Old; branch = 'feature/topic' }
                }
            )
        }
        foreach ($id in 'bad-1', 'bad-2') {
            $p = Add-Resume369Session $id @{ repository = $null; branch = 'feature/topic'; cwd = $sharedBadPath }
            Set-CopilotTestEvents -SessionPath $p -Lines @(
                New-CopilotTestEventLine -Type session.start -Id start -Timestamp '2026-01-01T00:00:00Z' -Data @{
                    context = @{ cwd = $sharedBadPath; branch = 'feature/topic' }
                }
            )
        }

        Mock -ModuleName Shmuelie.Copilot Get-CopilotRecordedOriginIdentity { 'acme/Project/widget' } -ParameterFilter {
            $Path -eq $script:Resume369Old
        }
        Mock -ModuleName Shmuelie.Copilot Get-CopilotRecordedOriginIdentity {
            throw [FormatException]::new('Recorded Git origin is not recognized.')
        } -ParameterFilter {
            $Path -eq $sharedBadPath
        }

        $result = & (Get-Module Shmuelie.Copilot) {
            $errs = @()
            $candidates = @(Get-CopilotResumeCandidate -ErrorAction Continue -ErrorVariable errs)
            [pscustomobject]@{ Candidates = $candidates; Errors = @($errs) }
        }
        $actual = $result.Candidates
        $errors = $result.Errors

        @($actual.Id | Sort-Object) | Should -Be @('cached-1', 'cached-2')
        $errors | Should -HaveCount 2
        Should -Invoke -ModuleName Shmuelie.Copilot Get-CopilotRecordedOriginIdentity -Times 1 -Exactly -ParameterFilter { $Path -eq $script:Resume369Old }
        Should -Invoke -ModuleName Shmuelie.Copilot Get-CopilotRecordedOriginIdentity -Times 1 -Exactly -ParameterFilter { $Path -eq $sharedBadPath }
    }

    It 'completes ResumeSession candidates in a single workspace scan without Get-CopilotWorkspaceField' {
        Add-Resume369Session 'comp-1' @{ updated_at = '2026-01-01T00:00:00Z' } | Out-Null
        Add-Resume369Session 'comp-2' @{ updated_at = '2026-01-02T00:00:00Z' } | Out-Null
        Mock -ModuleName Shmuelie.Copilot Get-CopilotWorkspaceField { throw 'Repeated field scans are forbidden.' }

        $completions = & (Get-Module Shmuelie.Copilot) {
            Complete-CopilotResumeSession -WordToComplete 'comp-' -BoundParameters @{}
        }

        @($completions.CompletionText) | Should -Be @('comp-2', 'comp-1')
        Should -Invoke -ModuleName Shmuelie.Copilot Get-CopilotWorkspaceField -Times 0 -Exactly
    }
}

Describe 'Copilot documented ADO origin identities' -Tag 'Issue360AdoOrigins' {
    It 'derives the documented ADO identity for <Case>' -ForEach @(
        @{ Case = 'modern explicit project'; Url = 'https://dev.azure.com/acme/Project/_git/widget'; Expected = 'acme/Project/widget' }
        @{ Case = 'modern username differs from organization'; Url = 'https://another-user@dev.azure.com/acme/Project/_git/widget'; Expected = 'acme/Project/widget' }
        @{ Case = 'modern username and encoded segments'; Url = 'https://another-user@dev.azure.com/AcMe/Project%20Name/_git/widget%20name%2Egit/'; Expected = 'acme/Project Name/widget name' }
        @{ Case = 'modern explicit collection'; Url = 'https://dev.azure.com/acme/DefaultCollection/Project/_git/widget.git'; Expected = 'acme/Project/widget' }
        @{ Case = 'modern username and explicit collection'; Url = 'https://another-user@dev.azure.com/acme/DefaultCollection/Project/_git/widget.git'; Expected = 'acme/Project/widget' }
        @{ Case = 'modern omitted project'; Url = 'https://dev.azure.com/acme/_git/widget'; Expected = 'acme/widget/widget' }
        @{ Case = 'modern username and omitted project'; Url = 'https://another-user@dev.azure.com/acme/_git/widget.git'; Expected = 'acme/widget/widget' }
        @{ Case = 'modern encoded omitted project'; Url = 'https://dev.azure.com/AcMe/_git/Widget%20Name%2Egit/'; Expected = 'acme/Widget Name/Widget Name' }
        @{ Case = 'legacy explicit project'; Url = 'https://acme.visualstudio.com/Project/_git/widget.git'; Expected = 'acme/Project/widget' }
        @{ Case = 'legacy username differs from organization'; Url = 'https://another-user@acme.visualstudio.com/Project/_git/widget'; Expected = 'acme/Project/widget' }
        @{ Case = 'legacy explicit collection'; Url = 'https://acme.visualstudio.com/DefaultCollection/Project/_git/widget'; Expected = 'acme/Project/widget' }
        @{ Case = 'legacy omitted project'; Url = 'https://acme.visualstudio.com/_git/widget'; Expected = 'acme/widget/widget' }
        @{ Case = 'legacy username and omitted project'; Url = 'https://another-user@acme.visualstudio.com/_git/widget'; Expected = 'acme/widget/widget' }
        @{ Case = 'legacy collection and omitted project'; Url = 'https://acme.visualstudio.com/DefaultCollection/_git/widget'; Expected = 'acme/widget/widget' }
        @{ Case = 'legacy username collection and omitted project'; Url = 'https://another-user@acme.visualstudio.com/DefaultCollection/_git/widget.git'; Expected = 'acme/widget/widget' }
        @{ Case = 'legacy encoded omitted project'; Url = 'https://AcMe.visualstudio.com/DefaultCollection/_git/Widget%20Name%2Egit/'; Expected = 'acme/Widget Name/Widget Name' }
        @{ Case = 'SCP SSH explicit project'; Url = 'git@ssh.dev.azure.com:v3/acme/Project%20Name/widget.git'; Expected = 'acme/Project Name/widget' }
        @{ Case = 'URI SSH explicit project'; Url = 'ssh://git@ssh.dev.azure.com/v3/AcMe/Project%20Name/widget%2Egit/'; Expected = 'acme/Project Name/widget' }
    ) {
        $identity = & (Get-Module Shmuelie.Copilot) {
            param($Origin)
            ConvertTo-CopilotAdoRepositoryIdentity -Url $Origin
        } $Url

        $identity | Should -BeExactly $Expected
    }

    It 'rejects malformed or ambiguous ADO origins for <Case>' -ForEach @(
        @{ Case = 'password authority'; Url = 'https://sample-user:synthetic-password@dev.azure.com/acme/Project/_git/widget' }
        @{ Case = 'empty username'; Url = 'https://@dev.azure.com/acme/Project/_git/widget' }
        @{ Case = 'multiple authority separators'; Url = 'https://one@two@dev.azure.com/acme/Project/_git/widget' }
        @{ Case = 'HTTP'; Url = 'http://dev.azure.com/acme/Project/_git/widget' }
        @{ Case = 'lookalike modern host'; Url = 'https://dev.azure.com.example.test/acme/Project/_git/widget' }
        @{ Case = 'lookalike legacy host'; Url = 'https://acme.visualstudio.com.example.test/Project/_git/widget' }
        @{ Case = 'unsupported port'; Url = 'https://dev.azure.com:443/acme/Project/_git/widget' }
        @{ Case = 'raw space'; Url = 'https://dev.azure.com/acme/Project Name/_git/widget' }
        @{ Case = 'raw backslash'; Url = 'https://dev.azure.com/acme/Project\Name/_git/widget' }
        @{ Case = 'malformed percent'; Url = 'https://dev.azure.com/acme/Project%ZZ/_git/widget' }
        @{ Case = 'incomplete percent'; Url = 'https://dev.azure.com/acme/_git/widget%2' }
        @{ Case = 'encoded project separator'; Url = 'https://dev.azure.com/acme/Project%2FName/_git/widget' }
        @{ Case = 'encoded repository separator'; Url = 'https://dev.azure.com/acme/_git/widget%2Fextra' }
        @{ Case = 'encoded backslash'; Url = 'https://dev.azure.com/acme/_git/widget%5Cextra' }
        @{ Case = 'encoded query'; Url = 'https://dev.azure.com/acme/_git/widget%3Fquery' }
        @{ Case = 'encoded fragment'; Url = 'https://acme.visualstudio.com/DefaultCollection/_git/widget%23fragment' }
        @{ Case = 'encoded control'; Url = 'https://dev.azure.com/acme/Project/_git/widget%00' }
        @{ Case = 'encoded line feed'; Url = 'https://dev.azure.com/acme/Project/_git/widget%0A' }
        @{ Case = 'encoded format control'; Url = 'https://dev.azure.com/acme/Project/_git/widget%E2%80%8B' }
        @{ Case = 'encoded leading space'; Url = 'https://dev.azure.com/acme/_git/%20widget' }
        @{ Case = 'encoded trailing space'; Url = 'https://dev.azure.com/acme/_git/widget%20' }
        @{ Case = 'dot project'; Url = 'https://dev.azure.com/acme/./_git/widget' }
        @{ Case = 'dot repository'; Url = 'https://dev.azure.com/acme/_git/%2E' }
        @{ Case = 'parent repository'; Url = 'https://acme.visualstudio.com/DefaultCollection/_git/%2E%2E' }
        @{ Case = 'suffix only repository'; Url = 'https://dev.azure.com/acme/_git/%2Egit' }
        @{ Case = 'empty repository'; Url = 'https://dev.azure.com/acme/_git/' }
        @{ Case = 'empty explicit project'; Url = 'https://dev.azure.com/acme//_git/widget' }
        @{ Case = 'extra path'; Url = 'https://dev.azure.com/acme/_git/widget/extra' }
        @{ Case = 'query'; Url = 'https://dev.azure.com/acme/_git/widget?query=1' }
        @{ Case = 'fragment'; Url = 'https://acme.visualstudio.com/DefaultCollection/_git/widget#fragment' }
        @{ Case = 'extra collection path'; Url = 'https://acme.visualstudio.com/OtherCollection/Project/_git/widget' }
        @{ Case = 'missing organization'; Url = 'https://dev.azure.com/_git/widget' }
        @{ Case = 'invalid organization'; Url = 'https://dev.azure.com/acme_name/Project/_git/widget' }
        @{ Case = 'omitted SCP SSH project'; Url = 'git@ssh.dev.azure.com:v3/acme/widget' }
        @{ Case = 'omitted URI SSH project'; Url = 'ssh://git@ssh.dev.azure.com/v3/acme/widget' }
        @{ Case = 'unexpected SSH username'; Url = 'ssh://another-user@ssh.dev.azure.com/v3/acme/Project/widget' }
        @{ Case = 'SSH extra path'; Url = 'git@ssh.dev.azure.com:v3/acme/Project/widget/extra' }
    ) {
        $identities = @(& (Get-Module Shmuelie.Copilot) {
            param($Origin)
            ConvertTo-CopilotAdoRepositoryIdentity -Url $Origin
        } $Url)

        @($identities | Where-Object { $null -ne $_ }) | Should -HaveCount 0
    }
}

Describe 'Copilot documented ADO origin consumers' -Tag 'Issue360AdoOrigins' {
    BeforeAll {
        $script:Ado360PlanCommand = Get-Command Shmuelie.Copilot\Get-CopilotLaunchPlan -ErrorAction Stop
        $script:Ado360StartCommand = Get-Command Shmuelie.Copilot\Start-Copilot -ErrorAction Stop

        function Add-Ado360Session {
            param(
                [string]$Root, [string]$Id, [string]$Cwd,
                [string]$Repository, [string]$Branch,
                [string]$UpdatedAt = '2026-08-10T22:00:00Z'
            )
            $path = New-CopilotSessionState -SessionRoot $Root -Id $Id -Cwd $Cwd -Summary $Id -UpdatedAt $UpdatedAt
            if ($Repository) { Add-Content -LiteralPath (Join-Path $path 'workspace.yaml') -Value "repository: $Repository" }
            if ($Branch) { Add-Content -LiteralPath (Join-Path $path 'workspace.yaml') -Value "branch: $Branch" }
        }

        function Get-Ado360FixtureSnapshot {
            param([string]$Root)
            @(Get-ChildItem -LiteralPath $Root -File -Recurse | Sort-Object FullName | ForEach-Object {
                '{0}:{1}' -f $_.FullName, (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
            })
        }

        function Get-Ado360ResumeValue {
            param($Plan)
            $index = [array]::IndexOf($Plan.Args, '--resume')
            $index | Should -BeGreaterOrEqual 0
            $Plan.Args[$index + 1]
        }
    }

    Context '<Case>' -ForEach @(
        @{ Case = 'generic HTTPS'; Origin = 'https://dev.azure.com/acme/Project/_git/widget'; Identity = 'acme/Project/widget' }
        @{ Case = 'username HTTPS'; Origin = 'https://another-user@dev.azure.com/acme/Project/_git/widget'; Identity = 'acme/Project/widget' }
        @{ Case = 'modern omitted project'; Origin = 'https://dev.azure.com/acme/_git/widget.git'; Identity = 'acme/widget/widget' }
        @{ Case = 'username and omitted project'; Origin = 'https://another-user@dev.azure.com/acme/_git/widget.git'; Identity = 'acme/widget/widget' }
        @{ Case = 'legacy username HTTPS'; Origin = 'https://another-user@acme.visualstudio.com/Project/_git/widget'; Identity = 'acme/Project/widget' }
        @{ Case = 'legacy omitted project'; Origin = 'https://acme.visualstudio.com/DefaultCollection/_git/widget.git'; Identity = 'acme/widget/widget' }
        @{ Case = 'encoded omitted project'; Origin = 'https://another-user@acme.visualstudio.com/DefaultCollection/_git/Widget%20Name%2Egit/'; Identity = 'acme/Widget Name/Widget Name' }
        @{ Case = 'SSH regression'; Origin = 'git@ssh.dev.azure.com:v3/acme/Project/widget.git'; Identity = 'acme/Project/widget' }
    ) {
        BeforeEach {
            $ado360Root = Join-Path $TestDrive ([guid]::NewGuid().ToString())
            $ado360Home = Join-Path $ado360Root 'home'
            $ado360Sessions = Join-Path $ado360Home '.copilot' 'session-state'
            $ado360Caller = Join-Path $ado360Root 'caller'
            $ado360Target = Join-Path $ado360Root 'moved [topic]'
            $ado360OldPath = Join-Path $ado360Root 'old [topic]'
            New-Item -ItemType Directory -Path $ado360Caller, $ado360Target -Force | Out-Null
            $ado360Origins = @($Origin)
            $ado360Branch = 'feature/topic'
            $ado360KnownCalls = [System.Collections.Generic.List[string]]::new()
            Mock -ModuleName Shmuelie.Copilot Get-CopilotHome { $ado360Home }
            Mock -ModuleName Shmuelie.Copilot Get-Command { throw 'Unexpected command discovery.' }
            Mock -ModuleName Shmuelie.Copilot Get-Command {
                [pscustomobject]@{ Source = 'Invoke-Issue360BlockedCopilot' }
            } -ParameterFilter { $Name.Count -eq 1 -and $Name[0] -eq 'copilot' -and $CommandType -eq 'Application' }
            Mock -ModuleName Shmuelie.Copilot Get-Command {
                $script:Ado360PlanCommand
            } -ParameterFilter { $Name.Count -eq 1 -and $Name[0] -eq 'Get-CopilotLaunchPlan' }
            Mock -ModuleName Shmuelie.Copilot Resolve-CliExe { throw 'Native CLI execution is forbidden.' }
            Mock -ModuleName Shmuelie.Copilot Invoke-CopilotSessionChoice { throw 'Unexpected interactive input.' }
            Mock -ModuleName Shmuelie.Copilot Read-Host { throw 'Unexpected console input.' }
            Mock -ModuleName Shmuelie.Copilot git {
                $command = $args -join ' '
                $ado360KnownCalls.Add($command)
                $global:LASTEXITCODE = 0
                $directory = (Get-Location).Path
                if ($args[0] -ceq '-C') {
                    $directory = $args[1]
                    $command = $args[2..($args.Count - 1)] -join ' '
                    if ($directory -cne $ado360Target -or $command -cnotin @(
                        'rev-parse --is-inside-work-tree', 'config --get-all remote.origin.url'
                    )) {
                        throw 'Unexpected recorded-path Git operation: only fixture origin reads are permitted.'
                    }
                }
                switch -Exact ($command) {
                    'symbolic-ref --short HEAD' {
                        if ((Get-Location).Path -eq $ado360Target) { $ado360Branch } else { 'main' }
                    }
                    'config --get-all remote.origin.url' {
                        if ($directory -eq $ado360Target) { $ado360Origins }
                    }
                    'rev-parse --is-inside-work-tree' { 'true' }
                    'remote get-url --all origin' {
                        if ((Get-Location).Path -eq $ado360Target) { $ado360Origins }
                    }
                    default { throw 'Unexpected Git operation: only allowlisted reads are permitted.' }
                }
            }
            $ado360PreviousLocation = Get-Location
            Set-Location -LiteralPath $ado360Target
            Add-Ado360Session -Root $ado360Sessions -Id newest -Cwd $ado360OldPath -Repository $Identity.ToUpperInvariant() -Branch feature/topic -UpdatedAt '2026-08-13T22:00:00Z'
            Add-Ado360Session -Root $ado360Sessions -Id older -Cwd $ado360OldPath -Repository $Identity -Branch feature/topic -UpdatedAt '2026-08-12T22:00:00Z'
            Add-Ado360Session -Root $ado360Sessions -Id wrong-organization -Cwd $ado360Target -Repository "other/$($Identity.Split('/')[1])/$($Identity.Split('/')[2])" -Branch feature/topic
            Add-Ado360Session -Root $ado360Sessions -Id wrong-project -Cwd $ado360Target -Repository "acme/Other/$($Identity.Split('/')[2])" -Branch feature/topic
            Add-Ado360Session -Root $ado360Sessions -Id wrong-repository -Cwd $ado360Target -Repository "acme/$($Identity.Split('/')[1])/Other" -Branch feature/topic
            Add-Ado360Session -Root $ado360Sessions -Id wrong-branch -Cwd $ado360Target -Repository $Identity -Branch feature/other
            Add-Ado360Session -Root $ado360Sessions -Id branch-case-conflict -Cwd $ado360Target -Repository $Identity -Branch Feature/topic
            Add-Ado360Session -Root $ado360Sessions -Id local-legacy -Cwd $ado360Target -UpdatedAt '2026-08-05T22:00:00Z'
            Add-Ado360Session -Root $ado360Sessions -Id partial-repository -Cwd $ado360Target -Repository $Identity -UpdatedAt '2026-08-04T22:00:00Z'
            Add-Ado360Session -Root $ado360Sessions -Id partial-branch -Cwd $ado360Target -Branch feature/topic -UpdatedAt '2026-08-03T22:00:00Z'
            Add-Ado360Session -Root $ado360Sessions -Id partial-repository-conflict -Cwd $ado360Target -Repository acme/Other/Other
            Add-Ado360Session -Root $ado360Sessions -Id partial-branch-conflict -Cwd $ado360Target -Branch Feature/topic
            Add-Ado360Session -Root $ado360Sessions -Id distant-legacy -Cwd $ado360OldPath
        }

        AfterEach {
            try {
                (Get-Location).Path | Should -Be $ado360Target
                Should -Invoke -ModuleName Shmuelie.Copilot Resolve-CliExe -Times 0 -Exactly
                Should -Invoke -ModuleName Shmuelie.Copilot Invoke-CopilotSessionChoice -Times 0 -Exactly
                Should -Invoke -ModuleName Shmuelie.Copilot Read-Host -Times 0 -Exactly
                @($ado360KnownCalls | Where-Object { $_ -notin @(
                    'symbolic-ref --short HEAD', 'config --get-all remote.origin.url',
                    'rev-parse --is-inside-work-tree', 'remote get-url --all origin',
                    "-C $ado360Target rev-parse --is-inside-work-tree",
                    "-C $ado360Target config --get-all remote.origin.url"
                ) }) | Should -HaveCount 0
            } finally {
                Set-Location -LiteralPath $ado360PreviousLocation.Path
            }
        }

        It 'lists moved identities while rejecting conflicting repository and exact branch metadata' {
            @(Get-CopilotSession).Id | Should -Be @('newest', 'older', 'local-legacy', 'partial-repository', 'partial-branch')
            @(& (Get-Module Shmuelie.Copilot) { Get-CopilotResumeCandidate }).Id | Should -Be @('newest', 'older', 'partial-branch')
        }

        It 'plans ResumeLatest and selector candidates using the same exact identity' {
            Get-Ado360ResumeValue (Get-CopilotLaunchPlan -ResumeLatest) | Should -BeExactly 'newest'
            $selected = Get-CopilotLaunchPlan -SessionSelector {
                param($Sessions)
                $Sessions.Id | Should -Be @('newest', 'older', 'partial-branch')
                $Sessions[1]
            }
            Get-Ado360ResumeValue $selected | Should -BeExactly 'older'
        }

        It 'automatically resumes the sole moved identity without a picker' {
            $singleHome = Join-Path $ado360Root 'single-home'
            $singleRoot = Join-Path $singleHome '.copilot' 'session-state'
            Add-Ado360Session -Root $singleRoot -Id auto-only -Cwd $ado360OldPath -Repository $Identity -Branch feature/topic
            Mock -ModuleName Shmuelie.Copilot Get-CopilotHome { $singleHome }

            Get-Ado360ResumeValue (Get-CopilotLaunchPlan) | Should -BeExactly 'auto-only'
            Get-Ado360ResumeValue (Start-Copilot -PassThru) | Should -BeExactly 'auto-only'
        }

        It 'completes scoped IDs for <Entry> with <DirectoryMode>' -ForEach @(
            @{ Entry = 'Get-CopilotLaunchPlan'; DirectoryMode = 'current directory' }
            @{ Entry = 'Start-Copilot'; DirectoryMode = 'current directory' }
            @{ Entry = 'Get-CopilotLaunchPlan'; DirectoryMode = 'ChangeDir' }
            @{ Entry = 'Start-Copilot'; DirectoryMode = 'ChangeDir' }
            @{ Entry = 'Get-CopilotLaunchPlan'; DirectoryMode = 'C alias' }
            @{ Entry = 'Start-Copilot'; DirectoryMode = 'C alias' }
        ) {
            $command = if ($Entry -eq 'Start-Copilot') { $script:Ado360StartCommand } else { $script:Ado360PlanCommand }
            $attribute = $command.Parameters['ResumeSession'].Attributes |
                Where-Object { $_ -is [System.Management.Automation.ArgumentCompleterAttribute] }
            $bound = @{}
            if ($DirectoryMode -ne 'current directory') {
                Set-Location -LiteralPath $ado360Caller
                $bound[$(if ($DirectoryMode -eq 'C alias') { 'C' } else { 'ChangeDir' })] = $ado360Target
            }
            $before = (Get-Location).Path
            try {
                $results = @(& $attribute.ScriptBlock $Entry 'ResumeSession' '' $null $bound)
                $results.CompletionText | Should -Be @('newest', 'older', 'local-legacy', 'partial-repository', 'partial-branch')
                @(& $attribute.ScriptBlock $Entry 'ResumeSession' 'new' $null $bound).CompletionText | Should -Be @('newest')
                (Get-Location).Path | Should -Be $before
            } finally {
                Set-Location -LiteralPath $ado360Target
            }
        }

        It 'uses effective ChangeDir for <Entry> with <DirectoryMode>' -ForEach @(
            @{ Entry = 'Get-CopilotLaunchPlan'; DirectoryMode = 'ChangeDir' }
            @{ Entry = 'Start-Copilot'; DirectoryMode = 'ChangeDir' }
            @{ Entry = 'Get-CopilotLaunchPlan'; DirectoryMode = 'C alias' }
            @{ Entry = 'Start-Copilot'; DirectoryMode = 'C alias' }
        ) {
            Set-Location -LiteralPath $ado360Caller
            $options = @{ ResumeLatest = $true }
            $options[$(if ($DirectoryMode -eq 'C alias') { 'C' } else { 'ChangeDir' })] = $ado360Target
            if ($Entry -eq 'Start-Copilot') { $options.PassThru = $true }
            $command = if ($Entry -eq 'Start-Copilot') { $script:Ado360StartCommand } else { $script:Ado360PlanCommand }
            try {
                @(Get-CopilotSession) | Should -HaveCount 0
                $plan = & $command @options
                Get-Ado360ResumeValue $plan | Should -BeExactly 'newest'
                $index = [array]::IndexOf($plan.Args, '-C')
                $index | Should -BeGreaterOrEqual 0
                $plan.Args[$index + 1] | Should -BeExactly $ado360Target
                (Get-Location).Path | Should -Be $ado360Caller
            } finally {
                Set-Location -LiteralPath $ado360Target
            }
        }

        It 'uses exact directory fallback for <FallbackCase>' -ForEach @(
            @{ FallbackCase = 'no origins'; OriginCount = 0 }
            @{ FallbackCase = 'multiple identical origins'; OriginCount = 2 }
            @{ FallbackCase = 'malformed encoded path'; OriginCount = 1 }
        ) {
            $ado360Origins = switch ($OriginCount) {
                0 { @() }
                1 { @('https://dev.azure.com/acme/Project%2FName/_git/widget') }
                2 { @($Origin, $Origin) }
            }
            Add-Ado360Session -Root $ado360Sessions -Id only-local -Cwd $ado360Target -Branch feature/topic -UpdatedAt '2026-08-14T22:00:00Z'

            $results = @(Get-CopilotSession).Id
            $results | Should -Contain 'only-local'
            $results | Should -Contain 'wrong-project'
            $results | Should -Not -Contain 'newest'
            $results | Should -Not -Contain 'older'
            Get-Ado360ResumeValue (Get-CopilotLaunchPlan -ResumeLatest) | Should -BeExactly 'only-local'
        }

        It 'keeps ADO local without exposing its origin or mutating synthetic state' {
            $before = Get-Ado360FixtureSnapshot -Root $ado360Root
            $diagnostics = @()
            $plan = Get-CopilotLaunchPlan -ResumeLatest -Remote -Verbose -WarningAction SilentlyContinue -WarningVariable warnings -VerboseVariable diagnostics

            $plan.Args | Should -Not -Contain '--remote'
            @($plan.Args | Where-Object { $_ -ceq '--no-remote' }) | Should -HaveCount 1
            @($warnings) | Should -HaveCount 1
            "$warnings $diagnostics $($plan.Args -join ' ')" | Should -Not -Match 'another-user|visualstudio\.com|dev\.azure\.com'
            Get-Ado360FixtureSnapshot -Root $ado360Root | Should -Be $before
        }

        It 'does not expose credential-shaped authority text during conservative fallback' {
            $ado360Origins = @('https://sample-user:synthetic-password@dev.azure.com/acme/Project/_git/widget')
            $before = Get-Ado360FixtureSnapshot -Root $ado360Root
            $diagnostics = @()

            $plan = Get-CopilotLaunchPlan -ResumeLatest -Remote -Verbose -WarningAction SilentlyContinue -WarningVariable warnings -VerboseVariable diagnostics

            $plan.Args | Should -Not -Contain '--remote'
            $plan.Args | Should -Contain '--no-remote'
            "$warnings $diagnostics $($plan.Args -join ' ')" | Should -Not -Match 'sample-user|synthetic-password|dev\.azure\.com'
            Get-Ado360FixtureSnapshot -Root $ado360Root | Should -Be $before
        }
    }
}

Describe 'Copilot plugin and marketplace CLI enhancements' -Tag 'CopilotPluginMarketplace' {
    BeforeEach {
        $script:pmCalls = [System.Collections.Generic.List[string]]::new()
        $script:pmInvalidations = 0
        InModuleScope Shmuelie.Copilot {
            Mock Invoke-CopilotPredictorCacheInvalidation { $script:pmInvalidations++ }
        }
    }

    It 'falls back to legacy text parsing when marketplace list --json is unsupported and fails closed on invalid JSON' {
        InModuleScope Shmuelie.Copilot {
            Mock Invoke-CopilotCliCapture {
                [pscustomobject]@{ ExitCode = 2; Output = @("error: unexpected argument '--json' found") }
            } -ParameterFilter { ($Arguments -join ' ') -eq 'plugin marketplace list --json' }
            Mock Invoke-CopilotDiscovery {
                @('  ◆ curated (GitHub: owner/curated)')
            } -ParameterFilter { ($Arguments -join ' ') -eq 'plugin marketplace list' }

            $items = @(Get-CopilotMarketplace)
            $items | Should -HaveCount 1
            $items[0].Name | Should -Be 'curated'
            $items[0].Repository | Should -Be 'owner/curated'

            Mock Invoke-CopilotCliCapture {
                [pscustomobject]@{ ExitCode = 0; Output = @('[{"name":"bad"}]') }
            } -ParameterFilter { ($Arguments -join ' ') -eq 'plugin marketplace list --json' }
            $errs = @()
            $bad = @(Get-CopilotMarketplace -ErrorAction Continue -ErrorVariable errs 2>$null)
            $bad | Should -HaveCount 0
            $errs | Should -Not -BeNullOrEmpty
            $errs[-1].FullyQualifiedErrorId | Should -BeLike 'CopilotDiscoveryInvalidResult,*'
        }
    }

    It 'falls back to legacy text parsing when marketplace browse --json is unsupported and fails closed on invalid JSON' {
        InModuleScope Shmuelie.Copilot {
            Mock Invoke-CopilotCliCapture {
                [pscustomobject]@{ ExitCode = 2; Output = @("error: unknown option '--json'") }
            } -ParameterFilter { ($Arguments -join ' ') -eq 'plugin marketplace browse curated --json' }
            Mock Invoke-CopilotDiscovery {
                @('  • alpha - Alpha plugin')
            } -ParameterFilter { ($Arguments -join ' ') -eq 'plugin marketplace browse curated' }

            $entries = @(Get-CopilotMarketplacePlugin -Name 'curated')
            $entries | Should -HaveCount 1
            $entries[0].Name | Should -Be 'alpha'
            $entries[0].Description | Should -Be 'Alpha plugin'
            $entries[0].Marketplace | Should -Be 'curated'

            Mock Invoke-CopilotCliCapture {
                [pscustomobject]@{ ExitCode = 0; Output = @('{not-json') }
            } -ParameterFilter { ($Arguments -join ' ') -eq 'plugin marketplace browse curated --json' }
            $errs = @()
            $bad = @(Get-CopilotMarketplacePlugin -Name 'curated' -ErrorAction Continue -ErrorVariable errs 2>$null)
            $bad | Should -HaveCount 0
            $errs | Should -Not -BeNullOrEmpty
            $errs[-1].FullyQualifiedErrorId | Should -BeLike 'CopilotDiscoveryInvalidResult,*'
        }
    }

    It 'enables and disables managed plugins, rejects unmanaged plugins, and honors -WhatIf' {
        $fakeCopilot = Join-Path $TestDrive 'fake-copilot-enable.cmd'
        $logFile = Join-Path $TestDrive 'fake-copilot-enable.log'
        $script:TestLogFile = $logFile

        InModuleScope Shmuelie.Copilot -Parameters @{ LogFile = $logFile } {
            param($LogFile)
            $script:captured = [System.Collections.Generic.List[string]]::new()
            function script:FakeCopilotCli {
                $script:captured.Add(($args -join ' '))
                $global:LASTEXITCODE = 0
            }
            Mock Resolve-CliExe { 'FakeCopilotCli' }

            Enable-CopilotPlugin -Name 'arch@awesome-copilot' -Confirm:$false
            Disable-CopilotPlugin -Name 'arch@awesome-copilot' -Confirm:$false
            Enable-CopilotPlugin -Name 'arch@awesome-copilot' -WhatIf
            Disable-CopilotPlugin -Name 'arch@awesome-copilot' -WhatIf

            $managedObj = [pscustomobject]@{ PSTypeName = 'CopilotPlugin'; Name = 'arch'; FullName = 'arch@awesome-copilot'; Source = 'marketplace'; Managed = $true }
            $unmanagedObj = [pscustomobject]@{ PSTypeName = 'CopilotPlugin'; Name = 'local'; FullName = 'local'; Source = 'plugin-dir'; Managed = $false }
            $managedObj | Enable-CopilotPlugin -Confirm:$false
            $errs = @()
            $unmanagedObj | Disable-CopilotPlugin -Confirm:$false -ErrorAction Continue -ErrorVariable errs 2>$null
            $errs | Should -HaveCount 1
            $errs[0].Exception.Message | Should -Match '--plugin-dir'

            $script:captured | Should -Be @(
                'plugin enable arch@awesome-copilot'
                'plugin disable arch@awesome-copilot'
                'plugin enable arch@awesome-copilot'
            )

            { Enable-CopilotPlugin -Name 'bad&calc' -Confirm:$false } | Should -Throw '*Unsafe*'
            { Disable-CopilotPlugin -Name 'bad|calc' -Confirm:$false } | Should -Throw '*Unsafe*'
        }
    }

    It 'updates one, pipelined, or all marketplaces via Update-CopilotMarketplace and honors -WhatIf' {
        InModuleScope Shmuelie.Copilot {
            $script:captured = [System.Collections.Generic.List[string]]::new()
            function script:FakeCopilotCli {
                $script:captured.Add(($args -join ' '))
                $global:LASTEXITCODE = 0
            }
            Mock Resolve-CliExe { 'FakeCopilotCli' }

            Update-CopilotMarketplace -Confirm:$false
            Update-CopilotMarketplace -Name 'awesome-copilot' -Confirm:$false
            [pscustomobject]@{ PSTypeName = 'CopilotMarketplace'; Name = 'dotnet-agent-skills' } | Update-CopilotMarketplace -Confirm:$false
            Update-CopilotMarketplace -WhatIf

            $script:captured | Should -Be @(
                'plugin marketplace update'
                'plugin marketplace update awesome-copilot'
                'plugin marketplace update dotnet-agent-skills'
            )
            { Update-CopilotMarketplace -Name 'bad&calc' -Confirm:$false } | Should -Throw '*Unsafe*'
        }
    }

    It 'supports Update-CopilotPlugin -All with ShouldProcess and rejects conflicting parameters' {
        InModuleScope Shmuelie.Copilot {
            $script:captured = [System.Collections.Generic.List[string]]::new()
            function script:FakeCopilotCli {
                $script:captured.Add(($args -join ' '))
                $global:LASTEXITCODE = 0
            }
            Mock Resolve-CliExe { 'FakeCopilotCli' }

            $res = Update-CopilotPlugin -All -Confirm:$false
            $res.PSTypeNames | Should -Contain 'CopilotPluginUpdateResult'
            $res.Name | Should -Be 'all'
            $res.Success | Should -BeTrue
            Update-CopilotPlugin -All -WhatIf
            $script:captured | Should -Be @('plugin update --all')

            { Update-CopilotPlugin -All -Name 'foo' } | Should -Throw '*Parameter set cannot be resolved*'
        }
    }

    It 'supports Install-CopilotPlugin --from-github with strict digest validation and -WhatIf' {
        InModuleScope Shmuelie.Copilot {
            $script:captured = [System.Collections.Generic.List[string]]::new()
            function script:FakeCopilotCli {
                $script:captured.Add(($args -join ' '))
                $global:LASTEXITCODE = 0
            }
            Mock Resolve-CliExe { 'FakeCopilotCli' }

            $desc = 'sha256:' + ('a' * 64)
            $bundle = 'sha256:' + ('b' * 64)

            Install-CopilotPlugin -FromGitHub '45862@3' -DescriptorDigest $desc -BundleDigest $bundle -Confirm:$false
            Install-CopilotPlugin -FromGitHub '45862@3' -DescriptorDigest $desc -BundleDigest $bundle -SchemaVersion '1.0.0' -Confirm:$false
            Install-CopilotPlugin -FromGitHub '45862@3' -DescriptorDigest $desc -BundleDigest $bundle -WhatIf

            $script:captured | Should -Be @(
                "plugin install --from-github 45862@3 --descriptor-digest $desc --bundle-digest $bundle"
                "plugin install --from-github 45862@3 --descriptor-digest $desc --bundle-digest $bundle --schema-version 1.0.0"
            )

            { Install-CopilotPlugin -FromGitHub '45862@3' -DescriptorDigest 'sha256:short' -BundleDigest $bundle -Confirm:$false } | Should -Throw '*Unsafe*'
            { Install-CopilotPlugin -FromGitHub 'invalid-no-at' -DescriptorDigest $desc -BundleDigest $bundle -Confirm:$false } | Should -Throw '*Unsafe*'
        }
    }
}

Describe 'Copilot launch flags, MCP enhancements, and remote/import sessions' -Tag 'CopilotLaunchMcpSessions' {
    BeforeEach {
        $testHome = Join-Path $TestDrive ('launch-mcp-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $testHome -Force | Out-Null
        Mock -ModuleName Shmuelie.Copilot -CommandName Get-CopilotHome -MockWith { $testHome }
        Add-FakeCopilot -Path (Join-Path $TestDrive 'bin')
    }

    It 'maps all new launch flags and accepts custom -AutoTier IDs in Get-CopilotLaunchPlan and Start-Copilot -PassThru' {
        $plan = Start-Copilot -PassThru -DeferResume -Prompt 'Classify this issue' `
            -Model auto -AutoTier 'custom-tier-v2' `
            -Sandbox -SyncSession off -TrustFolder `
            -Decision choice -Choice 'bug', 'feature' `
            -Blind -DisableClientTelemetry `
            -ExtensionPreload 'C:\ext\one.mjs', 'C:\ext\two.cjs'

        $plan.Args | Should -Contain '--sandbox'
        $plan.Args | Should -Contain '--sync-session=off'
        $plan.Args | Should -Contain '--trust-folder'
        $plan.Args | Should -Contain '--blind'
        $plan.Args | Should -Contain '--disable-client-telemetry'

        $autoTierIdx = [array]::IndexOf($plan.Args, '--auto-tier')
        $autoTierIdx | Should -BeGreaterOrEqual 0
        $plan.Args[$autoTierIdx + 1] | Should -Be 'custom-tier-v2'

        $decisionIdx = [array]::IndexOf($plan.Args, '--decision')
        $decisionIdx | Should -BeGreaterOrEqual 0
        $plan.Args[$decisionIdx + 1] | Should -Be 'choice'

        $choices = for ($i = 0; $i -lt $plan.Args.Count - 1; $i++) { if ($plan.Args[$i] -eq '--choice') { $plan.Args[$i + 1] } }
        $choices | Should -Be @('bug', 'feature')

        $preloads = for ($i = 0; $i -lt $plan.Args.Count - 1; $i++) { if ($plan.Args[$i] -eq '--extension-preload') { $plan.Args[$i + 1] } }
        $preloads | Should -Be @('C:\ext\one.mjs', 'C:\ext\two.cjs')
    }

    It 'enforces launch flag preconditions for -Blind, -TrustFolder, -Decision, and -Choice' {
        { Get-CopilotLaunchPlan -DeferResume -Blind } | Should -Throw '*-Blind requires -Model*'
        { Get-CopilotLaunchPlan -DeferResume -TrustFolder } | Should -Throw '*-TrustFolder requires -Prompt*'
        { Get-CopilotLaunchPlan -DeferResume -Decision boolean } | Should -Throw '*-Decision requires -Prompt*'
        { Get-CopilotLaunchPlan -DeferResume -Prompt 'test' -Choice 'a', 'b' } | Should -Throw '*-Choice requires -Decision choice*'
        { Get-CopilotLaunchPlan -DeferResume -Prompt 'test' -Decision choice -Choice 'only-one' } | Should -Throw '*at least two -Choice values*'
    }

    It 'enables and disables MCP servers with symlink protection and honors -WhatIf' {
        $mcpHome = Join-Path $TestDrive ('mcp-toggle-' + [guid]::NewGuid().ToString('N'))
        $cfgDir = Join-Path $mcpHome '.copilot'
        $null = New-Item -Path $cfgDir -ItemType Directory -Force
        $cfgPath = Join-Path $cfgDir 'mcp-config.json'
        Set-Content -LiteralPath $cfgPath -Value '{"mcpServers":{}}'

        InModuleScope Shmuelie.Copilot -Parameters @{ McpHome = $mcpHome; CfgPath = $cfgPath } {
            param($McpHome, $CfgPath)
            $script:captured = [System.Collections.Generic.List[string]]::new()
            function script:FakeCopilotCli {
                $script:captured.Add(($args -join ' '))
                $global:LASTEXITCODE = 0
            }
            Mock Get-CopilotHome { $McpHome }
            Mock Resolve-CliExe { 'FakeCopilotCli' }
            Mock Invoke-CopilotPredictorCacheInvalidation { }

            Enable-CopilotMcpServer -Name 'github' -Confirm:$false
            Disable-CopilotMcpServer -Name 'github' -Confirm:$false
            [pscustomobject]@{ Name = 'context7' } | Enable-CopilotMcpServer -Confirm:$false
            Enable-CopilotMcpServer -Name 'github' -WhatIf
            Disable-CopilotMcpServer -Name 'github' -WhatIf

            $script:captured | Should -Be @(
                'mcp enable github'
                'mcp disable github'
                'mcp enable context7'
            )

            { Enable-CopilotMcpServer -Name 'bad&name' -Confirm:$false } | Should -Throw '*Unsafe*'
            { Disable-CopilotMcpServer -Name 'bad|name' -Confirm:$false } | Should -Throw '*Unsafe*'

            Mock Get-Item {
                [pscustomobject]@{ LinkType = 'SymbolicLink'; LinkTarget = 'C:\dotfiles\mcp-config.json' }
            } -ParameterFilter { $LiteralPath -eq $CfgPath }
            { Enable-CopilotMcpServer -Name 'github' -Confirm:$false } | Should -Throw '*symbolic link*'
            { Disable-CopilotMcpServer -Name 'github' -Confirm:$false } | Should -Throw '*symbolic link*'
        }
    }

    It 'fetches MCP server details via Get-CopilotMcpServer -Detailed and supports Register-CopilotMcpServer -PassThru/-ShowSecrets' {
        $mcpHome = Join-Path $TestDrive ('mcp-detail-' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -Path (Join-Path $mcpHome '.copilot') -ItemType Directory -Force
        Set-Content -LiteralPath (Join-Path $mcpHome '.copilot' 'mcp-config.json') -Value '{"mcpServers":{}}'

        InModuleScope Shmuelie.Copilot -Parameters @{ McpHome = $mcpHome } {
            param($McpHome)
            Mock Get-CopilotHome { $McpHome }
            Mock Invoke-CopilotDiscovery {
                @('{"github":{"type":"stdio","command":"npx","args":["-y","mcp-github"],"source":"user","enabled":true,"tools":["*"],"env":{"TOKEN":"visible"},"timeout":30000}}')
            } -ParameterFilter { ($Arguments -join ' ') -eq 'mcp get github --json --show-secrets' }

            $detail = Get-CopilotMcpServer -Name 'github' -Detailed -ShowSecrets
            $detail.PSTypeNames | Should -Contain 'CopilotMcpServerDetail'
            $detail.Name | Should -Be 'github'
            $detail.Type | Should -Be 'stdio'
            $detail.Command | Should -Be 'npx'
            $detail.Args | Should -Be '-y mcp-github'
            $detail.Tools | Should -Be '*'
            $detail.Env['TOKEN'] | Should -Be 'visible'
            $detail.Timeout | Should -Be 30000

            $script:addCaptured = [System.Collections.Generic.List[string]]::new()
            function script:FakeCopilotAdd {
                $script:addCaptured.Add(($args -join ' '))
                $global:LASTEXITCODE = 0
                '{"docs":{"type":"http","url":"https://docs.example.test/mcp","source":"user","enabled":true,"tools":"*"}}'
            }
            Mock Resolve-CliExe { 'FakeCopilotAdd' }
            Mock Invoke-CopilotPredictorCacheInvalidation { }

            $added = Register-CopilotMcpServer -Name 'docs' -Transport http -Url 'https://docs.example.test/mcp' -ShowSecrets -PassThru -Confirm:$false
            $script:addCaptured | Should -Be @('mcp add --transport http --show-secrets --json docs https://docs.example.test/mcp')
            $added.Name | Should -Be 'docs'
            $added.Url | Should -Be 'https://docs.example.test/mcp'
        }
    }

    It 'lists remote sessions via Get-CopilotSession -Remote and imports transcripts via Import-CopilotSession' {
        $transcript = Join-Path $TestDrive ('transcript-' + [guid]::NewGuid().ToString('N') + '.jsonl')
        $workDir = Join-Path $TestDrive ('import-wd-' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -Path $workDir -ItemType Directory -Force
        Set-Content -LiteralPath $transcript -Value '{"type":"session.start"}'

        InModuleScope Shmuelie.Copilot -Parameters @{ Transcript = $transcript; WorkDir = $workDir } {
            param($Transcript, $WorkDir)
            Mock Invoke-CopilotCliCapture {
                [pscustomobject]@{
                    ExitCode = 0
                    Output   = @('{"sessions":[{"source":"remote","resumeId":"rem-1","taskId":"task-1","name":"Older Remote","createdAt":"2026-12-15T10:00:00Z","modifiedAt":"2026-12-15T12:00:00Z","repository":"owner/repo","branch":"main"},{"source":"remote","resumeId":"rem-2","taskId":"task-2","name":"Newer Remote","createdAt":"2026-12-16T10:00:00Z","modifiedAt":"2026-12-16T12:00:00Z","repository":"owner/repo","branch":"feat"}]}')
                }
            } -ParameterFilter { ($Arguments -join ' ') -eq 'sessions list --remote --json --repo owner/repo --limit 5' }

            $remote = @(Get-CopilotSession -Remote -Repository 'owner/repo' -Limit 5)
            $remote | Should -HaveCount 2
            $remote[0].Id | Should -Be 'rem-2'
            $remote[0].TaskId | Should -Be 'task-2'
            $remote[0].Source | Should -Be 'remote'
            $remote[0].Summary | Should -Be 'Newer Remote'
            $remote[1].Id | Should -Be 'rem-1'

            $script:importCalls = [System.Collections.Generic.List[string]]::new()
            $script:invalidations = 0
            Mock Invoke-CopilotPredictorCacheInvalidation { $script:invalidations++ }
            Mock Invoke-CopilotCliCapture {
                param($Arguments)
                $script:importCalls.Add(($Arguments -join ' '))
                [pscustomobject]@{ ExitCode = 0; Output = @('{"sessionId":"imported-123","valid":true}') }
            } -ParameterFilter { $Arguments[0] -eq 'sessions' -and $Arguments[1] -eq 'import' }

            $dry = Import-CopilotSession -Path $Transcript -DryRun -Confirm:$false
            $dry.valid | Should -BeTrue
            $script:invalidations | Should -Be 0

            $imported = Import-CopilotSession -Path $Transcript -Name 'Imported Review' -WorkingDirectory $WorkDir -Confirm:$false
            $imported.sessionId | Should -Be 'imported-123'
            $script:invalidations | Should -Be 1

            Import-CopilotSession -Path $Transcript -WhatIf
            $script:importCalls.Count | Should -Be 2
            $script:importCalls[0] | Should -Be "sessions import --output json --dry-run $Transcript"
            $script:importCalls[1] | Should -Be "sessions import --output json --name Imported Review --working-directory $WorkDir $Transcript"

            { Import-CopilotSession -Path $WorkDir -Confirm:$false } | Should -Throw '*existing filesystem file*'
        }
    }
}

Describe 'Copilot config, skill, instruction, and LSP cmdlets' -Tag 'CopilotConfigSkillInspect' {
    It 'reads, sets, and removes Copilot config settings across scopes with -- safety for dash values' {
        InModuleScope Shmuelie.Copilot {
            $script:captured = [System.Collections.Generic.List[string]]::new()
            Mock Invoke-CopilotPredictorCacheInvalidation { }
            Mock Invoke-CopilotCliCapture {
                param($Arguments)
                $joined = $Arguments -join ' '
                $script:captured.Add($joined)
                if ($joined -eq 'config --repo --list --json') {
                    return [pscustomobject]@{ ExitCode = 0; Output = @('{"theme":"github","autoUpdate":true}') }
                }
                if ($joined -eq 'config footer.showQuota') {
                    return [pscustomobject]@{ ExitCode = 0; Output = @('off') }
                }
                return [pscustomobject]@{ ExitCode = 0; Output = @() }
            }

            $all = @(Get-CopilotConfig -Scope Repo)
            $all | Should -HaveCount 2
            $all[0].PSTypeNames | Should -Contain 'CopilotConfigSetting'
            $all[0].Key | Should -Be 'autoUpdate'
            $all[0].Value | Should -BeTrue
            $all[0].Scope | Should -Be 'Repo'
            $all[1].Key | Should -Be 'theme'
            $all[1].Value | Should -Be 'github'

            (Get-CopilotConfig -Key 'footer.showQuota') | Should -Be 'off'

            Set-CopilotConfig -Key 'powershellFlags' -Value '-NoProfile' -Scope Local -Confirm:$false
            Set-CopilotConfig -Key 'theme' -Value 'dark' -WhatIf
            Remove-CopilotConfig -Key 'allowedUrls' -Value 'github.com' -Scope Repo -Confirm:$false
            Remove-CopilotConfig -Key 'theme' -Confirm:$false
            Remove-CopilotConfig -Key 'theme' -WhatIf

            $script:captured | Should -Be @(
                'config --repo --list --json'
                'config footer.showQuota'
                'config --local powershellFlags -- -NoProfile'
                'config --repo --rm allowedUrls github.com'
                'config --rm theme'
            )

            { Set-CopilotConfig -Key 'bad&key' -Value 'ok' -Confirm:$false } | Should -Throw '*Unsafe*'
            { Remove-CopilotConfig -Key 'bad|key' -Confirm:$false } | Should -Throw '*Unsafe*'
        }
    }

    It 'lists, adds, enables, disables, and removes skills while protecting builtin/plugin skills' {
        InModuleScope Shmuelie.Copilot {
            $script:captured = [System.Collections.Generic.List[string]]::new()
            Mock Invoke-CopilotPredictorCacheInvalidation { }
            Mock Invoke-CopilotCliCapture {
                param($Arguments)
                $joined = $Arguments -join ' '
                $script:captured.Add($joined)
                if ($joined -eq 'skill list --json') {
                    return [pscustomobject]@{
                        ExitCode = 0
                        Output   = @('[{"name":"my-skill","description":"Custom","source":"personal","path":"C:\\skills\\my-skill","enabled":true},{"name":"core-skill","description":"Built-in","source":"builtin","path":"C:\\pkg\\core","enabled":false}]')
                    }
                }
                return [pscustomobject]@{ ExitCode = 0; Output = @() }
            }

            $skills = @(Get-CopilotSkill)
            $skills | Should -HaveCount 2
            $skills[0].PSTypeNames | Should -Contain 'CopilotSkill'
            $skills[0].Removable | Should -BeTrue
            $skills[1].Removable | Should -BeFalse

            @(Get-CopilotSkill -Source personal) | Should -HaveCount 1

            Add-CopilotSkill -Source '.\demo\SKILL.md' -Project -Confirm:$false
            Add-CopilotSkill -Source '.\demo\SKILL.md' -WhatIf
            $skills[0] | Disable-CopilotSkill -Confirm:$false
            $skills[1] | Enable-CopilotSkill -Confirm:$false
            $skills[0] | Remove-CopilotSkill -Confirm:$false

            $errs = @()
            $skills[1] | Remove-CopilotSkill -Confirm:$false -ErrorAction Continue -ErrorVariable errs 2>$null
            $errs | Should -HaveCount 1
            $errs[0].Exception.Message | Should -Match 'not removable'

            $script:captured | Should -Be @(
                'skill list --json'
                'skill list --json'
                'skill add --project .\demo\SKILL.md'
                'skill disable my-skill'
                'skill enable core-skill'
                'skill remove my-skill'
            )

            { Enable-CopilotSkill -Name 'bad&skill' -Confirm:$false } | Should -Throw '*Unsafe*'
        }
    }

    It 'inspects instructions and LSP servers via --json and fails closed on invalid JSON' {
        InModuleScope Shmuelie.Copilot {
            Mock Invoke-CopilotCliCapture {
                [pscustomobject]@{
                    ExitCode = 0
                    Output   = @('[{"id":"repo-copilot","label":".github/copilot-instructions.md","location":"repository","type":"repo","sourcePath":".github/copilot-instructions.md","defaultDisabled":false},{"id":"home-copilot","label":"Home","location":"user","type":"home","sourcePath":"C:\\u\\.copilot\\copilot-instructions.md","defaultDisabled":false}]')
                }
            } -ParameterFilter { ($Arguments -join ' ') -eq 'instruction list --json' }

            $repoInst = @(Get-CopilotInstruction -Location repository)
            $repoInst | Should -HaveCount 1
            $repoInst[0].PSTypeNames | Should -Contain 'CopilotInstruction'
            $repoInst[0].Id | Should -Be 'repo-copilot'

            Mock Invoke-CopilotCliCapture {
                [pscustomobject]@{
                    ExitCode = 0
                    Output   = @('[{"name":"csharp","command":"csharp-ls","extensions":[".cs",".csx"],"source":"plugin","sourcePlugin":"dotnet","enabled":true}]')
                }
            } -ParameterFilter { ($Arguments -join ' ') -eq 'lsp list --json' }

            $lsps = @(Get-CopilotLspServer 'cs*')
            $lsps | Should -HaveCount 1
            $lsps[0].PSTypeNames | Should -Contain 'CopilotLspServer'
            $lsps[0].Name | Should -Be 'csharp'
            $lsps[0].Extensions | Should -Be @('.cs', '.csx')
            $lsps[0].Plugin | Should -Be 'dotnet'

            Mock Invoke-CopilotCliCapture {
                [pscustomobject]@{ ExitCode = 0; Output = @('{broken') }
            } -ParameterFilter { ($Arguments -join ' ') -eq 'lsp list --json' }
            $errs = @()
            @(Get-CopilotLspServer -ErrorAction Continue -ErrorVariable errs 2>$null) | Should -HaveCount 0
            $errs | Should -Not -BeNullOrEmpty
            $errs[-1].FullyQualifiedErrorId | Should -BeLike 'CopilotDiscoveryInvalidResult,*'
        }
    }
}

Describe 'Optional Shmuelie.Tui auto-detection and fallback' {
    BeforeAll {
        $script:TuiStub = New-Module -Name Shmuelie.Tui -ScriptBlock {
            function Select-TuiItem {
                [CmdletBinding()]
                param(
                    [Parameter(Position = 0, ValueFromPipeline)]
                    [object[]]$InputObject,
                    [string]$Title,
                    [string]$LabelProperty,
                    [string]$DisambiguateProperty,
                    [string[]]$SearchProperty,
                    [scriptblock]$PreviewScript,
                    [object[]]$Action
                )
                throw 'Unmocked Shmuelie.Tui\Select-TuiItem.'
            }
            Export-ModuleMember -Function Select-TuiItem
        }
        Import-Module $script:TuiStub -Global -Force
        $script:TuiSelectCommand = Get-Command 'Shmuelie.Tui\Select-TuiItem' -ListImported -ErrorAction Stop
        $script:CopilotManifestPath = Join-Path (Split-Path (Split-Path $PSCommandPath -Parent) -Parent) 'modules' 'Shmuelie.Copilot' 'Shmuelie.Copilot.psd1'
    }

    AfterAll {
        if ($script:TuiStub) {
            Remove-Module -ModuleInfo $script:TuiStub -Force -ErrorAction SilentlyContinue
        }
    }

    BeforeEach {
        $script:SavedDisableTui = [System.Environment]::GetEnvironmentVariable('SHMUELIE_COPILOT_DISABLE_TUI')
        [System.Environment]::SetEnvironmentVariable('SHMUELIE_COPILOT_DISABLE_TUI', $null)
        $script:SampleSessions = @(
            [pscustomobject]@{
                PSTypeName = 'CopilotSession'
                Id         = 'sess-1111'
                Name       = 'Fix build'
                Summary    = 'Fix build'
                Repository = 'shmuelie/powershell-modules'
                Branch     = 'main'
                Cwd        = $TestDrive
                UpdatedAt  = [datetimeoffset]::UtcNow.AddMinutes(-5)
                EventCount = 4
            }
            [pscustomobject]@{
                PSTypeName = 'CopilotSession'
                Id         = 'sess-2222'
                Name       = 'Add TUI'
                Summary    = 'Add TUI'
                Repository = 'shmuelie/powershell-modules'
                Branch     = 'feat/tui'
                Cwd        = $TestDrive
                UpdatedAt  = [datetimeoffset]::UtcNow.AddMinutes(-1)
                EventCount = 9
            }
        )
    }

    AfterEach {
        [System.Environment]::SetEnvironmentVariable('SHMUELIE_COPILOT_DISABLE_TUI', $script:SavedDisableTui)
    }

    It 'does not declare an eager manifest dependency on Shmuelie.Tui' {
        $manifest = Import-PowerShellDataFile -LiteralPath $script:CopilotManifestPath
        $req = @($manifest.RequiredModules)
        $req | Should -Not -Contain 'Shmuelie.Tui'
    }

    It 'uses Shmuelie.Tui lazily when available on an interactive VT host and maps Item/Action/Cancelled outcomes' {
        InModuleScope Shmuelie.Copilot -Parameters @{
            Sessions = $script:SampleSessions
            TuiCmd   = $script:TuiSelectCommand
        } {
            Mock Test-CopilotInteractiveTerminal { $true }
            Mock Get-Command { $TuiCmd } -ParameterFilter { $Name -eq 'Shmuelie.Tui\Select-TuiItem' }

            Mock 'Shmuelie.Tui\Select-TuiItem' {
                [pscustomobject]@{ Kind = 'Item'; SelectedItem = $Sessions[1]; SelectedItems = @($Sessions[1]); ActionKey = $null; Query = 'tui' }
            }
            $picked = Invoke-CopilotSessionPicker -Sessions $Sessions
            $picked.Id | Should -BeExactly 'sess-2222'

            Mock 'Shmuelie.Tui\Select-TuiItem' {
                [pscustomobject]@{ Kind = 'Action'; SelectedItem = $null; SelectedItems = @(); ActionKey = 'Cancel'; Query = '' }
            }
            $cancelledAction = Invoke-CopilotSessionPicker -Sessions $Sessions
            $cancelledAction | Should -BeNullOrEmpty

            Mock 'Shmuelie.Tui\Select-TuiItem' {
                [pscustomobject]@{ Kind = 'Cancelled'; SelectedItem = $null; SelectedItems = @(); ActionKey = $null; Query = '' }
            }
            $cancelled = Invoke-CopilotSessionPicker -Sessions $Sessions
            $cancelled | Should -BeNullOrEmpty
        }
    }

    It 'preserves -SessionSelector precedence over optional Shmuelie.Tui' {
        InModuleScope Shmuelie.Copilot -Parameters @{
            Sessions = $script:SampleSessions
            TuiCmd   = $script:TuiSelectCommand
        } {
            Mock Resolve-CopilotSessionPath { "synthetic://$Id" }
            Mock Test-CopilotInteractiveTerminal { $true }
            Mock Get-Command { $TuiCmd } -ParameterFilter { $Name -eq 'Shmuelie.Tui\Select-TuiItem' }
            Mock 'Shmuelie.Tui\Select-TuiItem' { throw 'TUI must not run when -SessionSelector is provided.' }

            $chosen = Invoke-CopilotLaunchSessionPicker -Sessions $Sessions -SessionSelector {
                param($s)
                $s[0]
            }
            $chosen.Id | Should -BeExactly 'sess-1111'
        }
    }

    It 'respects both -NoTui and SHMUELIE_COPILOT_DISABLE_TUI=1 opt-out controls' {
        InModuleScope Shmuelie.Copilot -Parameters @{ TuiCmd = $script:TuiSelectCommand } {
            Mock Test-CopilotInteractiveTerminal { $true }
            Mock Get-Command { $TuiCmd } -ParameterFilter { $Name -eq 'Shmuelie.Tui\Select-TuiItem' }

            Test-CopilotTuiEnabled | Should -BeTrue
            Test-CopilotTuiEnabled -NoTui | Should -BeFalse

            [System.Environment]::SetEnvironmentVariable('SHMUELIE_COPILOT_DISABLE_TUI', '1')
            Test-CopilotTuiEnabled | Should -BeFalse
        }
    }

    It 'falls back to native PromptForChoice when host is not interactive VT or Shmuelie.Tui is absent' {
        InModuleScope Shmuelie.Copilot {
            Mock Test-CopilotInteractiveTerminal { $false }
            Test-CopilotTuiEnabled | Should -BeFalse

            Mock Test-CopilotInteractiveTerminal { $true }
            Mock Get-Command { $null } -ParameterFilter { $Name -eq 'Shmuelie.Tui\Select-TuiItem' }
            Mock Get-Module { $null } -ParameterFilter { $Name -eq 'Shmuelie.Tui' }
            Test-CopilotTuiEnabled | Should -BeFalse
        }
    }

    It 'never invokes TUI or picker on Select-CopilotSession -WhatIf' {
        InModuleScope Shmuelie.Copilot -Parameters @{
            Sessions = $script:SampleSessions
            TuiCmd   = $script:TuiSelectCommand
        } {
            Mock Get-CopilotSession { $Sessions }
            Mock Test-CopilotInteractiveTerminal { $true }
            Mock Get-Command { $TuiCmd } -ParameterFilter { $Name -eq 'Shmuelie.Tui\Select-TuiItem' }
            Mock 'Shmuelie.Tui\Select-TuiItem' { throw 'TUI must not run under -WhatIf.' }

            $errs = @()
            Select-CopilotSession -WhatIf -ErrorAction Continue -ErrorVariable errs 2>$null
            $errs | Should -Not -BeNullOrEmpty
            $errs[0].Exception.Message | Should -Match 'Multiple Copilot sessions matched'
            Should -Invoke 'Shmuelie.Tui\Select-TuiItem' -Times 0 -Exactly
        }
    }
}
