#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
    $repoRoot = Split-Path (Split-Path $PSCommandPath -Parent) -Parent
    $manifestPath = Join-Path $repoRoot 'modules' 'Shmuelie.MicrosoftStore' 'Shmuelie.MicrosoftStore.psd1'
    Import-Module $manifestPath -Force
}

AfterAll {
    Remove-Module Shmuelie.MicrosoftStore -Force -ErrorAction SilentlyContinue
}

Describe 'Shmuelie.MicrosoftStore module contract' {
    It 'exports all 15 discovery category and operations functions and zero aliases' {
        $mod = Get-Module Shmuelie.MicrosoftStore
        $mod | Should -Not -BeNullOrEmpty
        $mod.ExportedAliases.Keys | Should -BeNullOrEmpty
        $mod.ExportedFunctions.Count | Should -Be 15
        $mod.ExportedFunctions.Keys | Should -Contain 'Search-MicrosoftStore'
        $mod.ExportedFunctions.Keys | Should -Contain 'Get-MicrosoftStoreProduct'
        $mod.ExportedFunctions.Keys | Should -Contain 'Get-MicrosoftStoreAppCategory'
        $mod.ExportedFunctions.Keys | Should -Contain 'Get-MicrosoftStoreGameCategory'
        $mod.ExportedFunctions.Keys | Should -Contain 'Get-MicrosoftStoreInstalledApp'
        $mod.ExportedFunctions.Keys | Should -Contain 'Install-MicrosoftStoreApp'
        $mod.ExportedFunctions.Keys | Should -Contain 'Update-MicrosoftStoreApp'
        $mod.ExportedFunctions.Keys | Should -Contain 'Get-MicrosoftStoreUpdate'
    }

    It 'imports cleanly without invoking store.exe when PATH is empty' {
        $pwsh = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        $manifest = Join-Path (Split-Path (Split-Path $PSCommandPath -Parent) -Parent) 'modules' 'Shmuelie.MicrosoftStore' 'Shmuelie.MicrosoftStore.psd1'
        $escaped = $manifest.Replace("'", "''")
        $out = & $pwsh -NoProfile -NonInteractive -Command "`$env:PATH = ''; Import-Module '$escaped' -Force; (Get-Module Shmuelie.MicrosoftStore).ExportedFunctions.Count" 2>&1
        $LASTEXITCODE | Should -Be 0
        [int](($out | Select-Object -Last 1).ToString().Trim()) | Should -Be 15
    }
}

Describe 'Microsoft Store operations output and arguments' {
        BeforeEach {
            $script:operationCalls = [System.Collections.Generic.List[string[]]]::new()
            Mock -ModuleName Shmuelie.MicrosoftStore Resolve-MicrosoftStoreCli { 'C:\fake\store.exe' }
            Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreProcess {
                $script:operationCalls.Add($Arguments)
                $data = switch ($Arguments[0]) {
                    'installed' {
                        '{"type":"item","data":{"productId":"9APP","updateId":"update-1","name":"Example App","publisherName":"Example Publisher","version":"1.2.3.4","installedDate":"2026-12-01T10:00:00Z","isInstalled":true}}'
                    }
                    'install' {
                        '{"type":"result","data":{"productId":"9APP","status":"succeeded","operationStatus":0}}'
                    }
                    'update' {
                        '{"type":"result","data":{"productId":"9APP","updateId":"update-1","name":"Example App","status":"succeeded","version":"2.0.0.0"}}'
                    }
                    'updates' {
                        '{"type":"item","data":{"productId":"9APP","updateId":"update-1","name":"Example App","publisherName":"Example Publisher","version":"1.2.3.4","installedDate":"2026-12-01T10:00:00Z"}}'
                    }
                    default { throw "Unexpected Store command: $($Arguments[0])" }
                }
                [PSCustomObject]@{
                    ExitCode = 0; StdErr = ''
                    StdOut = @(
                        '{"type":"metadata","data":{"title":"Operations"}}'
                        '{"type":"progress","data":{"progress":50}}'
                        $data
                        '{"type":"completed","data":{"status":"succeeded"}}'
                    ) -join "`n"
                }
            }
        }

        It 'lists typed installed apps and preserves CLI fields and scalar types' {
            $apps = @(Get-MicrosoftStoreInstalledApp -Filter 'Example Publisher' -Sort DATE -Reverse)

            $apps | Should -HaveCount 1
            $apps[0].PSObject.TypeNames[0] | Should -BeExactly 'Shmuelie.MicrosoftStore.InstalledApp'
            $apps[0].ProductId | Should -BeExactly '9APP'
            $apps[0].UpdateId | Should -BeExactly 'update-1'
            $apps[0].Name | Should -BeExactly 'Example App'
            $apps[0].PublisherName | Should -BeExactly 'Example Publisher'
            $apps[0].Version | Should -BeExactly '1.2.3.4'
            ([datetimeoffset]$apps[0].InstalledDate).UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ssZ') |
                Should -BeExactly '2026-12-01T10:00:00Z'
            $apps[0].IsInstalled | Should -BeOfType ([bool])
            $apps[0].IsInstalled | Should -BeTrue
            $script:operationCalls[0] | Should -Be @('installed', '--filter', 'Example Publisher', '--sort', 'date', '--reverse', 'true', '--format', 'jsonl')
        }

        It 'installs by product name and returns only typed final results' {
            $result = Install-MicrosoftStoreApp -Product 'Example App & Tools' -Confirm:$false

            $result.PSObject.TypeNames[0] | Should -BeExactly 'Shmuelie.MicrosoftStore.InstallResult'
            $result.ProductId | Should -BeExactly '9APP'
            $result.Status | Should -BeExactly 'succeeded'
            $result.OperationStatus | Should -Be 0
            $script:operationCalls | Should -HaveCount 1
            $script:operationCalls[0] | Should -Be @('install', 'Example App & Tools', '--format', 'jsonl')
        }

        It 'applies a single update only with the retail apply option' {
            $result = Update-MicrosoftStoreApp -Product 'update-1' -Confirm:$false

            $result.PSObject.TypeNames[0] | Should -BeExactly 'Shmuelie.MicrosoftStore.Update'
            $result.UpdateId | Should -BeExactly 'update-1'
            $result.Version | Should -BeExactly '2.0.0.0'
            $result.Status | Should -BeExactly 'succeeded'
            $script:operationCalls[0] | Should -Be @('update', 'update-1', '--apply', 'true', '--format', 'jsonl')
        }

        It 'checks a single app without the apply option' {
            $result = Update-MicrosoftStoreApp -Product 'Example App' -CheckOnly -Confirm:$false

            $result.UpdateId | Should -BeExactly 'update-1'
            $script:operationCalls | Should -HaveCount 1
            $script:operationCalls[0] | Should -Be @('update', 'Example App', '--format', 'jsonl')
        }

        It 'reports typed updates with filters and never applies them' {
            $updates = @(Get-MicrosoftStoreUpdate -Filter 'Example Publisher' -Sort publisher -Reverse)

            $updates | Should -HaveCount 1
            $updates[0].PSObject.TypeNames[0] | Should -BeExactly 'Shmuelie.MicrosoftStore.Update'
            $updates[0].UpdateId | Should -BeExactly 'update-1'
            $updates[0].Name | Should -BeExactly 'Example App'
            $updates[0].PublisherName | Should -BeExactly 'Example Publisher'
            $script:operationCalls[0] | Should -Be @('updates', '--filter', 'Example Publisher', '--sort', 'publisher', '--reverse', 'true', '--format', 'jsonl')
        }

        It 'omits unspecified optional list arguments for <Command>' -ForEach @(
            @{ Command = 'Get-MicrosoftStoreInstalledApp'; Verb = 'installed' }
            @{ Command = 'Get-MicrosoftStoreUpdate'; Verb = 'updates' }
        ) {
            $null = & $Command -Reverse:$false
            $script:operationCalls[0] | Should -Be @($Verb, '--format', 'jsonl')
        }

        It 'binds pipeline strings and Name properties as filters for <Command>' -ForEach @(
            @{ Command = 'Get-MicrosoftStoreInstalledApp'; Verb = 'installed' }
            @{ Command = 'Get-MicrosoftStoreUpdate'; Verb = 'updates' }
        ) {
            $null = @('First App', [PSCustomObject]@{ Name = 'Second App' }) | & $Command

            $script:operationCalls | Should -HaveCount 2
            $script:operationCalls[0] | Should -Be @($Verb, '--filter', 'First App', '--format', 'jsonl')
            $script:operationCalls[1] | Should -Be @($Verb, '--filter', 'Second App', '--format', 'jsonl')
        }

        It 'binds pipeline identity properties in preference order for <Command>' -ForEach @(
            @{ Command = 'Install-MicrosoftStoreApp'; Verb = 'install'; Suffix = @() }
            @{ Command = 'Update-MicrosoftStoreApp'; Verb = 'update'; Suffix = @('--apply', 'true') }
        ) {
            $null = @(
                'String App'
                [PSCustomObject]@{ ProductId = '9PRODUCT'; Name = 'Do not select this name' }
                [PSCustomObject]@{ Name = 'Name Only App' }
                [PSCustomObject]@{ Id = '9IDENTITY' }
            ) | & $Command -Confirm:$false

            $script:operationCalls | Should -HaveCount 4
            $script:operationCalls[0] | Should -Be (@($Verb, 'String App') + $Suffix + @('--format', 'jsonl'))
            $script:operationCalls[1] | Should -Be (@($Verb, '9PRODUCT') + $Suffix + @('--format', 'jsonl'))
            $script:operationCalls[2] | Should -Be (@($Verb, 'Name Only App') + $Suffix + @('--format', 'jsonl'))
            $script:operationCalls[3] | Should -Be (@($Verb, '9IDENTITY') + $Suffix + @('--format', 'jsonl'))
        }

        It 'pipes real discovery results into installation using ProductId' {
            Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreProcess {
                $script:operationCalls.Add($Arguments)
                $line = switch ($Arguments[0]) {
                    'search' { '{"type":"item","data":{"productId":"9SEARCH","name":"Search App"}}' }
                    'install' { '{"type":"result","data":{"productId":"9SEARCH","status":"succeeded"}}' }
                    default { throw 'Unexpected Store command.' }
                }
                [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = $line }
            }

            $result = Search-MicrosoftStore 'Search App' | Install-MicrosoftStoreApp -Confirm:$false

            $result.ProductId | Should -BeExactly '9SEARCH'
            $script:operationCalls | Should -HaveCount 2
            $script:operationCalls[1] | Should -Be @('install', '9SEARCH', '--format', 'jsonl')
        }

        It 'pipes reported updates into application using UpdateId before ProductId or Name' {
            $result = Get-MicrosoftStoreUpdate | Update-MicrosoftStoreApp -Confirm:$false

            $result.Status | Should -BeExactly 'succeeded'
            $script:operationCalls | Should -HaveCount 2
            $script:operationCalls[0] | Should -Be @('updates', '--format', 'jsonl')
            $script:operationCalls[1] | Should -Be @('update', 'update-1', '--apply', 'true', '--format', 'jsonl')
        }

        It 'preserves item order and accepts item envelopes for single-app checks' {
            Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreProcess {
                [PSCustomObject]@{
                    ExitCode = 0; StdErr = ''
                    StdOut = @'
    {"type":"item","data":{"updateId":"first","name":"First App","version":"1.0"}}
    {"type":"item","data":{"updateId":"second","name":"Second App","version":"2.0"}}
'@
                }
            }

            $items = @(Update-MicrosoftStoreApp 'Example App' -CheckOnly)
            $items.UpdateId | Should -Be @('first', 'second')
            $items.Name | Should -Be @('First App', 'Second App')
            $items[1].PSObject.TypeNames[0] | Should -BeExactly 'Shmuelie.MicrosoftStore.Update'
        }
    }

    Describe 'Microsoft Store operations preview and validation safety' {
        BeforeEach {
            Mock -ModuleName Shmuelie.MicrosoftStore Resolve-MicrosoftStoreCli {
                throw 'Unexpected CLI resolution.'
            }
            Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreProcess {
                throw 'Unexpected native process invocation.'
            }
        }

        It 'does not resolve or invoke the CLI under WhatIf for <Command> in <Case> mode' -ForEach @(
            @{ Command = 'Install-MicrosoftStoreApp'; Case = 'install'; Parameters = @{} }
            @{ Command = 'Update-MicrosoftStoreApp'; Case = 'apply'; Parameters = @{} }
            @{ Command = 'Update-MicrosoftStoreApp'; Case = 'check-only'; Parameters = @{ CheckOnly = $true } }
        ) {
            $result = @('First App', 'Second App') | & $Command @Parameters -WhatIf

            @($result) | Should -HaveCount 0
            Should -Invoke -ModuleName Shmuelie.MicrosoftStore Resolve-MicrosoftStoreCli -Times 0
            Should -Invoke -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreProcess -Times 0
        }

        It 'rejects invalid product inputs before CLI invocation for <Command> and <Case>' -ForEach @(
            foreach ($command in @('Install-MicrosoftStoreApp', 'Update-MicrosoftStoreApp')) {
                @{ Command = $command; Case = 'null'; Value = $null }
                @{ Command = $command; Case = 'empty'; Value = '' }
                @{ Command = $command; Case = 'whitespace'; Value = '   ' }
                @{ Command = $command; Case = 'option-injection'; Value = '--apply' }
                @{ Command = $command; Case = 'newline'; Value = "App`n--apply" }
                @{ Command = $command; Case = 'nul'; Value = "App`0" }
            }
        ) {
            { & $Command -Product $Value -Confirm:$false -ErrorAction Continue } | Should -Throw
            Should -Invoke -ModuleName Shmuelie.MicrosoftStore Resolve-MicrosoftStoreCli -Times 0
            Should -Invoke -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreProcess -Times 0
        }

        It 'rejects invalid list filters before CLI invocation for <Command> and <Case>' -ForEach @(
            foreach ($command in @('Get-MicrosoftStoreInstalledApp', 'Get-MicrosoftStoreUpdate')) {
                @{ Command = $command; Case = 'null'; Value = $null }
                @{ Command = $command; Case = 'empty'; Value = '' }
                @{ Command = $command; Case = 'whitespace'; Value = '   ' }
                @{ Command = $command; Case = 'option-injection'; Value = '--apply' }
                @{ Command = $command; Case = 'control'; Value = "App`tName" }
            }
        ) {
            { & $Command -Filter $Value -ErrorAction Continue } | Should -Throw
            Should -Invoke -ModuleName Shmuelie.MicrosoftStore Resolve-MicrosoftStoreCli -Times 0
            Should -Invoke -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreProcess -Times 0
        }

        It 'rejects unsupported sort options before CLI invocation for <Command>' -ForEach @(
            @{ Command = 'Get-MicrosoftStoreInstalledApp' }
            @{ Command = 'Get-MicrosoftStoreUpdate' }
        ) {
            { & $Command -Sort '--apply' } | Should -Throw
            Should -Invoke -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreProcess -Times 0
        }
    }

    Describe 'Microsoft Store operations fail-closed boundaries' {
        BeforeDiscovery {
            $operationCases = @(
                @{ Command = 'Get-MicrosoftStoreInstalledApp'; Parameters = @{} }
                @{ Command = 'Install-MicrosoftStoreApp'; Parameters = @{ Product = 'Example App'; Confirm = $false } }
                @{ Command = 'Update-MicrosoftStoreApp'; Parameters = @{ Product = 'Example App'; Confirm = $false } }
                @{ Command = 'Get-MicrosoftStoreUpdate'; Parameters = @{} }
            )
        }
        BeforeEach {
            Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreProcess {
                throw 'Unexpected native process invocation.'
            }
        }

        It 'fails closed on non-Windows before CLI discovery for <Command>' -ForEach $operationCases {
            Mock -ModuleName Shmuelie.MicrosoftStore Test-MicrosoftStoreWindowsPlatform { $false }
            Mock -ModuleName Shmuelie.MicrosoftStore Get-Command { throw 'Unexpected command discovery.' }

            { & $Command @Parameters -ErrorAction Continue } | Should -Throw '*requires Windows*'
            Should -Invoke -ModuleName Shmuelie.MicrosoftStore Get-Command -Times 0
            Should -Invoke -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreProcess -Times 0
        }

        It 'fails closed when the native CLI is unavailable for <Command>' -ForEach $operationCases {
            Mock -ModuleName Shmuelie.MicrosoftStore Test-MicrosoftStoreWindowsPlatform { $true }
            Mock -ModuleName Shmuelie.MicrosoftStore Get-Command { $null } -ParameterFilter {
                $Name -eq 'store.exe' -and $CommandType -eq 'Application'
            }

            { & $Command @Parameters -ErrorAction Continue } | Should -Throw '*store.exe) was not found*'
            Should -Invoke -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreProcess -Times 0
        }

        It 'rejects non-native command shims for <Command>' -ForEach $operationCases {
            Mock -ModuleName Shmuelie.MicrosoftStore Test-MicrosoftStoreWindowsPlatform { $true }
            Mock -ModuleName Shmuelie.MicrosoftStore Get-Command {
                [PSCustomObject]@{ Source = 'C:\fake\store.cmd' }
            } -ParameterFilter { $Name -eq 'store.exe' -and $CommandType -eq 'Application' }

            { & $Command @Parameters } | Should -Throw '*native .exe*'
            Should -Invoke -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreProcess -Times 0
        }

        It 'returns no app objects for empty or completion-only output for <Command>' -ForEach $operationCases {
            Mock -ModuleName Shmuelie.MicrosoftStore Resolve-MicrosoftStoreCli { 'C:\fake\store.exe' }
            foreach ($output in @('', '{"type":"completed","data":{"status":"succeeded","count":0}}')) {
                $script:operationOutput = $output
                Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreProcess {
                    [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = $script:operationOutput }
                }
                @(& $Command @Parameters) | Should -HaveCount 0
            }
        }

        It 'terminates on error envelopes without emitting partial objects for <Command>' -ForEach $operationCases {
            Mock -ModuleName Shmuelie.MicrosoftStore Resolve-MicrosoftStoreCli { 'C:\fake\store.exe' }
            Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreProcess {
                [PSCustomObject]@{
                    ExitCode = 0; StdErr = ''
                    StdOut = @'
    {"type":"item","data":{"productId":"9PARTIAL","name":"Partial"}}
    {"type":"result","data":{"productId":"9PARTIAL","status":"pending"}}
    {"type":"error","data":{"message":"Store operation denied"}}
'@
                }
            }
            $partial = [System.Collections.Generic.List[object]]::new()
            { & $Command @Parameters -ErrorAction Continue | ForEach-Object { $partial.Add($_) } } |
                Should -Throw '*Store operation denied*'
            $partial | Should -HaveCount 0
        }

        It 'rejects malformed JSONL without emitting partial objects for <Command>' -ForEach $operationCases {
            Mock -ModuleName Shmuelie.MicrosoftStore Resolve-MicrosoftStoreCli { 'C:\fake\store.exe' }
            Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreProcess {
                [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = 'not JSONL' }
            }
            { & $Command @Parameters } | Should -Throw '*Unexpected non-JSONL output*'
        }
    }

    Describe 'Microsoft Store operations native exit handling' {
        BeforeDiscovery {
            $nativeExitCases = @(
                @{ Command = 'Get-MicrosoftStoreInstalledApp'; Parameters = @{} }
                @{ Command = 'Install-MicrosoftStoreApp'; Parameters = @{ Product = 'Example App'; Confirm = $false } }
                @{ Command = 'Update-MicrosoftStoreApp'; Parameters = @{ Product = 'Example App'; Confirm = $false } }
                @{ Command = 'Get-MicrosoftStoreUpdate'; Parameters = @{} }
            )
        }
        BeforeAll {
            $script:storeNativeProcess = & (Get-Module Shmuelie.MicrosoftStore) {
                (Get-Command Invoke-MicrosoftStoreProcess).ScriptBlock
            }
            $script:storeTestPwsh = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        }
        It 'propagates nonzero native exits and diagnostics through <Command>' -ForEach $nativeExitCases {
            Mock -ModuleName Shmuelie.MicrosoftStore Resolve-MicrosoftStoreCli { 'C:\fake\store.exe' }
            Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreProcess {
                & $script:storeNativeProcess -FilePath $script:storeTestPwsh -Arguments @(
                    '-NoProfile', '-NonInteractive', '-Command',
                    '[Console]::Out.WriteLine(''{"type":"item","data":{"name":"Do not emit"}}''); [Console]::Error.WriteLine("Synthetic Store failure"); exit 23'
                )
            }

            $partial = [System.Collections.Generic.List[object]]::new()
            { & $Command @Parameters -ErrorAction Continue | ForEach-Object { $partial.Add($_) } } |
                Should -Throw '*exit code 23*Synthetic Store failure*'
            $partial | Should -HaveCount 0
        }
    }

    Describe 'Microsoft Store operations native PowerShell confirmation' {
        BeforeAll {
            if (-not ('MicrosoftStoreTests.ConfirmationHost' -as [type])) {
                Add-Type -TypeDefinition @'
    using System;
    using System.Collections.Generic;
    using System.Collections.ObjectModel;
    using System.Globalization;
    using System.Management.Automation;
    using System.Management.Automation.Host;
    namespace MicrosoftStoreTests {
        public sealed class ConfirmationHost : PSHost {
            public readonly ConfirmationUI Interface = new ConfirmationUI();
            public override PSHostUserInterface UI => Interface;
            public override string Name => "Store deterministic confirmation";
            public override Version Version => new Version(1, 0);
            public override Guid InstanceId { get; } = Guid.NewGuid();
            public override CultureInfo CurrentCulture => CultureInfo.InvariantCulture;
            public override CultureInfo CurrentUICulture => CultureInfo.InvariantCulture;
            public override void EnterNestedPrompt() { throw new InvalidOperationException(); }
            public override void ExitNestedPrompt() { throw new InvalidOperationException(); }
            public override void NotifyBeginApplication() {}
            public override void NotifyEndApplication() {}
            public override void SetShouldExit(int code) {}
        }
        public sealed class ConfirmationUI : PSHostUserInterface {
            public bool Approve;
            public int Prompts;
            public override PSHostRawUserInterface RawUI => null;
            public override int PromptForChoice(string caption, string message, Collection<ChoiceDescription> choices, int defaultChoice) {
                Prompts++;
                for (int i = 0; i < choices.Count; i++)
                    if (choices[i].Label.Replace("&", "") == (Approve ? "Yes" : "No")) return i;
                throw new InvalidOperationException("Expected confirmation choice was absent.");
            }
            public override Dictionary<string, PSObject> Prompt(string c, string m, Collection<FieldDescription> d) { throw new InvalidOperationException(); }
            public override PSCredential PromptForCredential(string c, string m, string u, string t) { throw new InvalidOperationException(); }
            public override PSCredential PromptForCredential(string c, string m, string u, string t, PSCredentialTypes a, PSCredentialUIOptions b) { throw new InvalidOperationException(); }
            public override string ReadLine() { throw new InvalidOperationException(); }
            public override System.Security.SecureString ReadLineAsSecureString() { throw new InvalidOperationException(); }
            public override void Write(string value) {}
            public override void Write(ConsoleColor f, ConsoleColor b, string value) {}
            public override void WriteLine(string value) {}
            public override void WriteErrorLine(string value) {}
            public override void WriteDebugLine(string value) {}
            public override void WriteProgress(long id, ProgressRecord record) {}
            public override void WriteVerboseLine(string value) {}
            public override void WriteWarningLine(string value) {}
        }
    }
'@
            }
        }

        It 'honors real confirmation for <Command> when <Case>' -ForEach @(
            @{ Command = 'Install-MicrosoftStoreApp'; Case = 'declined'; Approve = $false; Expected = 0; Prompts = 2; Parameters = @{} }
            @{ Command = 'Update-MicrosoftStoreApp'; Case = 'declined'; Approve = $false; Expected = 0; Prompts = 2; Parameters = @{} }
            @{ Command = 'Install-MicrosoftStoreApp'; Case = 'approved'; Approve = $true; Expected = 2; Prompts = 2; Parameters = @{} }
            @{ Command = 'Update-MicrosoftStoreApp'; Case = 'approved'; Approve = $true; Expected = 2; Prompts = 2; Parameters = @{} }
            @{ Command = 'Update-MicrosoftStoreApp'; Case = 'check-only'; Approve = $false; Expected = 2; Prompts = 0; Parameters = @{ CheckOnly = $true } }
        ) {
            $testHost = [MicrosoftStoreTests.ConfirmationHost]::new()
            $testHost.Interface.Approve = $Approve
            $runspace = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace($testHost)
            $pipeline = [powershell]::Create()
            try {
                $runspace.Open()
                $pipeline.Runspace = $runspace
                $null = $pipeline.AddScript({
                    param($Manifest, $Command, $Parameters)
                    $ErrorActionPreference = 'Stop'
                    Import-Module $Manifest -Force
                    & (Get-Module Shmuelie.MicrosoftStore) {
                        $script:resolutions = 0
                        $script:invocations = 0
                        function script:Resolve-MicrosoftStoreCli {
                            $script:resolutions++
                            'C:\fake\store.exe'
                        }
                        function script:Invoke-MicrosoftStoreProcess {
                            param($FilePath, $Arguments)
                            $script:invocations++
                            [PSCustomObject]@{
                                ExitCode = 0; StdErr = ''
                                StdOut = '{"type":"result","data":{"productId":"9APP","status":"succeeded"}}'
                            }
                        }
                    }
                    $items = @(@('First App', 'Second App') | & $Command @Parameters -Confirm)
                    $counts = & (Get-Module Shmuelie.MicrosoftStore) {
                        [PSCustomObject]@{ Resolutions = $script:resolutions; Invocations = $script:invocations }
                    }
                    [PSCustomObject]@{ Items = $items.Count; Counts = $counts }
                }).AddArgument($manifestPath).AddArgument($Command).AddArgument($Parameters)

                $output = @($pipeline.Invoke())
                $pipeline.HadErrors | Should -BeFalse
                $pipeline.Streams.Error | Should -HaveCount 0
                $output | Should -HaveCount 1
                $output[0].Items | Should -Be $Expected
                $output[0].Counts.Resolutions | Should -Be $Expected
                $output[0].Counts.Invocations | Should -Be $Expected
                $testHost.Interface.Prompts | Should -Be $Prompts
            } finally {
                $pipeline.Dispose()
                $runspace.Dispose()
            }
        }
    }

Describe 'Platform and CLI resolution fail-closed behavior' {
    It 'fails closed with PlatformNotSupportedException on non-Windows hosts' {
        Mock -ModuleName Shmuelie.MicrosoftStore Test-MicrosoftStoreWindowsPlatform { $false }
        { Search-MicrosoftStore 'Teams' } | Should -Throw -ExpectedMessage '*requires Windows*'
    }

    It 'fails closed when store.exe is not found on PATH' {
        Mock -ModuleName Shmuelie.MicrosoftStore Test-MicrosoftStoreWindowsPlatform { $true }
        Mock -ModuleName Shmuelie.MicrosoftStore Get-Command { $null }
        { Get-MicrosoftStoreAppCategory } | Should -Throw -ExpectedMessage '*store.exe) was not found*'
    }

    It 'rejects batch/command shims instead of native .exe' {
        Mock -ModuleName Shmuelie.MicrosoftStore Test-MicrosoftStoreWindowsPlatform { $true }
        Mock -ModuleName Shmuelie.MicrosoftStore Get-Command {
            [PSCustomObject]@{ Source = 'C:\fake\store.cmd' }
        }
        { Get-MicrosoftStoreGameCategory } | Should -Throw -ExpectedMessage '*native .exe*'
    }

    It 'appends --format jsonl when invoking store.exe' {
        $script:procArgs = $null
        Mock -ModuleName Shmuelie.MicrosoftStore Resolve-MicrosoftStoreCli { 'C:\fake\store.exe' }
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreProcess {
            $script:procArgs = $Arguments
            [PSCustomObject]@{
                ExitCode = 0
                StdErr   = ''
                StdOut   = '{"schemaVersion":1,"command":"app-categories","type":"item","data":{"id":"Business","subcategories":["CRM"]}}'
            }
        }

        $cats = @(Get-MicrosoftStoreAppCategory)
        $cats | Should -HaveCount 1
        $script:procArgs | Should -Be @('app-categories', '--format', 'jsonl')
    }
}

Describe 'Input validation and JSONL error handling' {
    BeforeEach {
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            throw 'Invoke-MicrosoftStoreCli must not be called for invalid arguments.'
        }
    }

    It 'rejects invalid market codes (<Market>)' -ForEach @(
        @{ Market = 'USA' }
        @{ Market = '12' }
        @{ Market = '-US' }
    ) {
        { Search-MicrosoftStore 'Teams' -Market $Market } | Should -Throw '*Invalid market code*'
    }

    It 'rejects invalid language codes (<Language>)' -ForEach @(
        @{ Language = 'e' }
        @{ Language = 'en_US' }
        @{ Language = '-en-US' }
    ) {
        { Search-MicrosoftStore 'Teams' -Language $Language } | Should -Throw '*Invalid language code*'
    }

    It 'rejects leading dash and control characters on query/product arguments' {
        { Search-MicrosoftStore '--inject' } | Should -Throw '*cannot start with*'
        { Get-MicrosoftStoreProduct "9NCBCSZSJRSB`n--bad" } | Should -Throw '*control characters*'
    }

    It 'rejects invalid file extensions and protocol schemes' {
        { Find-MicrosoftStoreExtensionApp '...' } | Should -Throw '*Invalid file extension*'
        { Find-MicrosoftStoreExtensionApp 'pdf bad' } | Should -Throw '*Invalid file extension*'
        { Find-MicrosoftStoreProtocolApp '123bad' } | Should -Throw '*Invalid protocol scheme*'
        { Find-MicrosoftStoreProtocolApp 'http://bad' } | Should -Throw '*Invalid protocol scheme*'
    }

    It 'throws on JSONL error envelopes and non-JSONL output' {
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            [PSCustomObject]@{
                ExitCode = 0; StdErr = ''
                StdOut   = '{"schemaVersion":1,"command":"show","type":"error","data":{"message":"Product not found"}}'
            }
        }
        { Get-MicrosoftStoreProduct '9ZZZZZZZZZZZ' } | Should -Throw '*Product not found*'

        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = 'not valid jsonl' }
        }
        { Get-MicrosoftStoreProduct '9NCBCSZSJRSB' } | Should -Throw '*Unexpected non-JSONL output*'
    }

    It 'returns empty output when store.exe emits no item records' {
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            [PSCustomObject]@{
                ExitCode = 0; StdErr = ''
                StdOut   = @'
{"schemaVersion":1,"command":"search","type":"metadata","data":{"title":"No results"}}
{"schemaVersion":1,"command":"search","type":"completed","data":{"status":"succeeded","count":0,"partial":false}}
'@
            }
        }
        @(Search-MicrosoftStore 'NoSuchProductXYZ') | Should -HaveCount 0
    }
}

Describe 'Discovery and category cmdlets' {
    BeforeEach {
        $script:lastArgs = $null
        $script:sampleItemLine = '{"schemaVersion":1,"command":"search","type":"item","data":{"productId":"9NCBCSZSJRSB","name":"Spotify","publisherName":"Spotify AB","categories":["Music"],"logo":"https://example.invalid/logo.png","displayPrice":"Free","price":0,"includedWithGamepass":false,"productFamilyName":"Apps","packageFamilyNames":["SpotifyAB.SpotifyMusic_zpdnekdrzrea0"]}}'
    }

    It 'builds arguments and parses typed Product objects for Search-MicrosoftStore' {
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            $script:lastArgs = $Arguments
            [PSCustomObject]@{
                ExitCode = 0; StdErr = ''
                StdOut   = "{""schemaVersion"":1,""command"":""search"",""type"":""metadata"",""data"":{""title"":""Search""}}`n$script:sampleItemLine"
            }
        }

        $items = @(Search-MicrosoftStore -Query 'Spotify' -Type apps -Market US -Language en-US)
        $items | Should -HaveCount 1
        $items[0].PSObject.TypeNames[0] | Should -BeExactly 'Shmuelie.MicrosoftStore.Product'
        $items[0].ProductId | Should -BeExactly '9NCBCSZSJRSB'
        $items[0].Categories | Should -Be @('Music')
        $script:lastArgs | Should -Be @('search', 'Spotify', '--type', 'apps', '--market', 'US', '--language', 'en-US')
    }

    It 'parses Get-MicrosoftStoreProduct detail and rating summary and accepts pipeline input' {
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            $script:lastArgs = $Arguments
            [PSCustomObject]@{
                ExitCode = 0; StdErr = ''
                StdOut   = '{"schemaVersion":1,"command":"show","type":"result","data":{"productDetails":{"productId":"9NCBCSZSJRSB","name":"Spotify","publisherName":"Spotify AB","publisherId":"10113470","developerName":"","description":"Music app","categories":["Music"],"displayPrice":"Free","price":0,"includedWithGamepass":false,"hasTrial":true,"installerType":"WindowsUpdate","installerKey":"9NCBCSZSJRSB","productFamilyName":"Apps","packageFamilyNames":["SpotifyAB.SpotifyMusic_zpdnekdrzrea0"],"ratingLabel":"TEEN","ratingAge":13,"logo":"","screenshots":["https://example.invalid/s1.png"],"notes":""},"ratingSummary":{"averageRating":4.2,"reviewCount":268}}}'
            }
        }

        $detail = [PSCustomObject]@{ ProductId = '9NCBCSZSJRSB' } | Get-MicrosoftStoreProduct -Market US
        $detail.PSObject.TypeNames[0] | Should -BeExactly 'Shmuelie.MicrosoftStore.ProductDetail'
        $detail.ProductId | Should -BeExactly '9NCBCSZSJRSB'
        $detail.AverageRating | Should -Be 4.2
        $detail.ReviewCount | Should -Be 268
        $detail.HasTrial | Should -BeTrue
        $script:lastArgs | Should -Be @('show', '9NCBCSZSJRSB', '--market', 'US')
    }

    It 'builds exact arguments for Find-MicrosoftStoreSimilarProduct, Get-MicrosoftStoreAddOn, and Get-MicrosoftStorePublisherProduct' {
        $script:recorded = [System.Collections.Generic.List[string[]]]::new()
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            $script:recorded.Add($Arguments)
            [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = $script:sampleItemLine }
        }

        $null = Find-MicrosoftStoreSimilarProduct -Product '9NXP44L49SHJ' -Category 'games' -Market US
        $null = Get-MicrosoftStoreAddOn -Product '9PNCL2R6G8D0' -ItemTypes durable
        $null = Get-MicrosoftStorePublisherProduct -Publisher 'Microsoft Corporation' -Language en-US

        $script:recorded[0] | Should -Be @('similar', '9NXP44L49SHJ', '--category', 'games', '--market', 'US')
        $script:recorded[1] | Should -Be @('addons', '9PNCL2R6G8D0', '--item-types', 'durable')
        $script:recorded[2] | Should -Be @('publisher', 'Microsoft Corporation', '--language', 'en-US')
    }

    It 'builds exact arguments for Get-MicrosoftStoreApp and Get-MicrosoftStoreGame' {
        $script:recorded = [System.Collections.Generic.List[string[]]]::new()
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            $script:recorded.Add($Arguments)
            [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = $script:sampleItemLine }
        }

        $null = Get-MicrosoftStoreApp -ListingType 'top-paid' -Category 'Developer tools' -Subcategory 'Utilities' -Page 2 -OnlySale -Market US
        $null = Get-MicrosoftStoreGame -ListingType 'top-free' -Category 'Action' -Page 1 -OnlySale -OnlyGamePass -NumberOfPlayers 'online-coop'

        $script:recorded[0] | Should -Be @('browse-apps', 'top-paid', '--category', 'Developer tools', '--subcategory', 'Utilities', '--page', '2', '--only-sale', 'true', '--market', 'US')
        $script:recorded[1] | Should -Be @('browse-games', 'top-free', '--category', 'Action', '--page', '1', '--only-sale', 'true', '--only-game-pass', 'true', '--number-of-players', 'online-coop')
    }

    It 'normalizes leading dot on extension and trailing colon on protocol' {
        $script:recorded = [System.Collections.Generic.List[string[]]]::new()
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            $script:recorded.Add($Arguments)
            [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = $script:sampleItemLine }
        }

        $null = Find-MicrosoftStoreExtensionApp -Extension '.pdf' -Market US
        $null = Find-MicrosoftStoreProtocolApp -Protocol 'ms-settings:' -Language en-US

        $script:recorded[0] | Should -Be @('extension', 'pdf', '--market', 'US')
        $script:recorded[1] | Should -Be @('protocol', 'ms-settings', '--language', 'en-US')
    }

    It 'parses app-categories and game-categories into typed Category objects' {
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            if ($Arguments[0] -eq 'app-categories') {
                return [PSCustomObject]@{
                    ExitCode = 0; StdErr = ''
                    StdOut   = '{"schemaVersion":1,"command":"app-categories","type":"item","data":{"id":"Developer tools","subcategories":["Utilities","Networking"]}}'
                }
            }
            return [PSCustomObject]@{
                ExitCode = 0; StdErr = ''
                StdOut   = '{"schemaVersion":1,"command":"game-categories","type":"item","data":{"id":"Action & adventure","subcategories":[]}}'
            }
        }

        $appCats = @(Get-MicrosoftStoreAppCategory)
        $appCats | Should -HaveCount 1
        $appCats[0].Kind | Should -BeExactly 'App'
        $appCats[0].Id | Should -BeExactly 'Developer tools'
        $appCats[0].Subcategories | Should -Be @('Utilities', 'Networking')

        $gameCats = @(Get-MicrosoftStoreGameCategory)
        $gameCats | Should -HaveCount 1
        $gameCats[0].Kind | Should -BeExactly 'Game'
        $gameCats[0].Id | Should -BeExactly 'Action & adventure'
        $gameCats[0].Subcategories | Should -HaveCount 0
    }
}

Describe 'Argument completers and Windows-only native store.exe completion' {
    BeforeEach {
        InModuleScope Shmuelie.MicrosoftStore { Clear-MicrosoftStoreCompleterCache }
    }

    It 'completes listing types, app/game categories, and locally installed apps with safe literal quoting' {
        Mock -ModuleName Shmuelie.MicrosoftStore Test-MicrosoftStoreWindowsPlatform { $true }
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            if ($Arguments[0] -eq 'app-categories') {
                return [PSCustomObject]@{
                    ExitCode = 0; StdErr = ''
                    StdOut   = '{"schemaVersion":1,"command":"app-categories","type":"item","data":{"id":"Developer tools","subcategories":[]}}' + "`n" +
                               '{"schemaVersion":1,"command":"app-categories","type":"item","data":{"id":"Productivity","subcategories":[]}}'
                }
            }
            if ($Arguments[0] -eq 'game-categories') {
                return [PSCustomObject]@{
                    ExitCode = 0; StdErr = ''
                    StdOut   = '{"schemaVersion":1,"command":"game-categories","type":"item","data":{"id":"Action & adventure","subcategories":[]}}'
                }
            }
            if ($Arguments[0] -eq 'installed') {
                return [PSCustomObject]@{
                    ExitCode = 0; StdErr = ''
                    StdOut   = '{"schemaVersion":1,"command":"installed","type":"item","data":{"name":"Spotify","productId":"9NCBCSZSJRSB"}}' + "`n" +
                               '{"schemaVersion":1,"command":"installed","type":"item","data":{"name":"Windows Terminal","productId":"9N0DX20HK701"}}'
                }
            }
            throw "Unexpected store.exe args: $($Arguments -join ' ')"
        }

        $listings = @(InModuleScope Shmuelie.MicrosoftStore { Get-MicrosoftStoreListingTypeCompletion -Kind 'App' -WordToComplete 'top' })
        $listings.CompletionText | Should -Contain 'top-free'
        $listings.CompletionText | Should -Contain 'top-paid'
        $listings.CompletionText | Should -Contain 'top-grossing'

        $appCats = @(InModuleScope Shmuelie.MicrosoftStore { Get-MicrosoftStoreCategoryCompletion -Kind 'App' -WordToComplete '' })
        ($appCats | Where-Object ListItemText -EQ 'Developer tools').CompletionText | Should -BeExactly "'Developer tools'"
        ($appCats | Where-Object ListItemText -EQ 'Productivity').CompletionText | Should -BeExactly 'Productivity'

        $gameCats = @(InModuleScope Shmuelie.MicrosoftStore { Get-MicrosoftStoreCategoryCompletion -Kind 'Game' -WordToComplete 'Act' })
        $gameCats | Should -HaveCount 1
        $gameCats[0].CompletionText | Should -BeExactly "'Action & adventure'"

        $installed = @(InModuleScope Shmuelie.MicrosoftStore { Get-MicrosoftStoreInstalledAppCompletion -WordToComplete '' })
        ($installed | Where-Object ListItemText -EQ 'Spotify').CompletionText | Should -BeExactly 'Spotify'
        ($installed | Where-Object ListItemText -EQ 'Windows Terminal').CompletionText | Should -BeExactly "'Windows Terminal'"
        ($installed | Where-Object ListItemText -EQ '9NCBCSZSJRSB').CompletionText | Should -BeExactly '9NCBCSZSJRSB'
    }

    It 'completes native store subcommands, options, listing types, categories, and installed apps, and fails closed off Windows or on error' {
        Mock -ModuleName Shmuelie.MicrosoftStore Test-MicrosoftStoreWindowsPlatform { $true }
        Mock -ModuleName Shmuelie.MicrosoftStore Invoke-MicrosoftStoreCli {
            if ($Arguments[0] -eq 'installed') {
                return [PSCustomObject]@{
                    ExitCode = 0; StdErr = ''
                    StdOut   = '{"schemaVersion":1,"command":"installed","type":"item","data":{"name":"Spotify","productId":"9NCBCSZSJRSB"}}'
                }
            }
            throw 'simulated error'
        }

        $ast1 = [System.Management.Automation.Language.Parser]::ParseInput('store br', [ref]$null, [ref]$null).EndBlock.Statements[0].PipelineElements[0]
        $subs = @(InModuleScope Shmuelie.MicrosoftStore -Parameters @{ Ast = $ast1 } {
            param($Ast)
            Get-MicrosoftStoreNativeCompletion -WordToComplete 'br' -CommandAst $Ast -CursorPosition 8
        })
        $subs.CompletionText | Should -Contain 'browse-apps'
        $subs.CompletionText | Should -Contain 'browse-games'

        $ast2 = [System.Management.Automation.Language.Parser]::ParseInput('store browse-apps --c', [ref]$null, [ref]$null).EndBlock.Statements[0].PipelineElements[0]
        $opts = @(InModuleScope Shmuelie.MicrosoftStore -Parameters @{ Ast = $ast2 } {
            param($Ast)
            Get-MicrosoftStoreNativeCompletion -WordToComplete '--c' -CommandAst $Ast -CursorPosition 21
        })
        $opts.CompletionText | Should -Contain '--category'

        $ast3 = [System.Management.Automation.Language.Parser]::ParseInput('store update Sp', [ref]$null, [ref]$null).EndBlock.Statements[0].PipelineElements[0]
        $apps = @(InModuleScope Shmuelie.MicrosoftStore -Parameters @{ Ast = $ast3 } {
            param($Ast)
            Get-MicrosoftStoreNativeCompletion -WordToComplete 'Sp' -CommandAst $Ast -CursorPosition 15
        })
        $apps.CompletionText | Should -Contain 'Spotify'

        # Non-Windows fails closed without throwing
        Mock -ModuleName Shmuelie.MicrosoftStore Test-MicrosoftStoreWindowsPlatform { $false }
        $offWin = @(InModuleScope Shmuelie.MicrosoftStore -Parameters @{ Ast = $ast1 } {
            param($Ast)
            Get-MicrosoftStoreNativeCompletion -WordToComplete 'br' -CommandAst $Ast -CursorPosition 8
        })
        $offWin | Should -BeNullOrEmpty
    }
}

Describe 'MicrosoftStorePredictor literal arguments and lifecycle ownership' {
    BeforeAll {
        $script:repoRoot = Split-Path (Split-Path $PSCommandPath -Parent) -Parent
        $script:predictorStage = Join-Path $TestDrive 'store-predictor-stage'
        $script:stagedStore = & (Join-Path $script:repoRoot 'build' 'Build-Module.ps1') -Module Shmuelie.MicrosoftStore -OutputPath $script:predictorStage
        $script:stagedManifest = Join-Path $script:stagedStore.FullName 'Shmuelie.MicrosoftStore.psd1'
        $script:stagedDll = Join-Path $script:stagedStore.FullName 'bin' 'MicrosoftStorePredictor.dll'
        $script:pwshExe = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    }

    It 'predicts native store subcommands/options/categories/apps, cmdlet slots, quotes unsafe literals, and fails closed on redirections' {
        $escapedDll = $script:stagedDll.Replace("'", "''")
        $probe = @"
`$ErrorActionPreference = 'Stop'
Import-Module '$escapedDll' -Force
`$predictor = [MicrosoftStorePredictor.MicrosoftStoreCommandPredictor]::new()
`$predictor.SetCachedMetadataForTesting(@('Spotify', "Joe's App", 'bad;calc'), @('Developer tools', 'Productivity'), @('Action & adventure'))
`$client = [System.Management.Automation.Subsystem.Prediction.PredictionClient]::new('Test', [System.Management.Automation.Subsystem.Prediction.PredictionClientKind]::Terminal)

function Invoke-Predict([string]`$line) {
    `$ctx = [System.Management.Automation.Subsystem.Prediction.PredictionContext]::Create(`$line)
    `$pkg = `$predictor.GetSuggestion(`$client, `$ctx, [System.Threading.CancellationToken]::None)
    if (`$null -eq `$pkg.SuggestionEntries) { return @() }
    return @(`$pkg.SuggestionEntries | ForEach-Object { `$_.SuggestionText })
}

`$s1 = Invoke-Predict 'store br'
if (`$s1 -notcontains 'store browse-apps' -or `$s1 -notcontains 'store browse-games') { throw "Unexpected native subcommands: `$(`$s1 -join ', ')" }

`$s2 = Invoke-Predict 'store browse-apps --c'
if (`$s2 -notcontains 'store browse-apps --category') { throw "Missing native option: `$(`$s2 -join ', ')" }

`$s3 = Invoke-Predict 'Get-MicrosoftStoreApp -Category Dev'
if (`$s3 -notcontains "Get-MicrosoftStoreApp -Category 'Developer tools'") { throw "Missing quoted category: `$(`$s3 -join ', ')" }

`$s4 = Invoke-Predict 'Update-MicrosoftStoreApp '
if (`$s4 -notcontains 'Update-MicrosoftStoreApp Spotify') { throw "Missing bare app: `$(`$s4 -join ', ')" }
if (`$s4 -notcontains "Update-MicrosoftStoreApp 'Joe''s App'") { throw "Missing single-quote escaped app: `$(`$s4 -join ', ')" }
if (`$s4 -notcontains "Update-MicrosoftStoreApp 'bad;calc'") { throw "Missing metachar-quoted app: `$(`$s4 -join ', ')" }

`$s5 = Invoke-Predict 'Update-MicrosoftStoreApp Sp > out.txt'
if (`$s5.Count -ne 0) { throw "Redirection must fail closed, got: `$(`$s5 -join ', ')" }
'OK'
"@
        $out = & $script:pwshExe -NoProfile -NonInteractive -Command $probe 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($out -join [Environment]::NewLine)
        ($out | Select-Object -Last 1) | Should -BeExactly 'OK'
    }

    It 'preserves caller-owned predictor registration, cleans up module-owned registration, avoids OnIdle, and fails closed when DLL is absent' -Skip:(-not $IsWindows) {
        $escapedManifest = $script:stagedManifest.Replace("'", "''")
        $escapedDll = $script:stagedDll.Replace("'", "''")
        $guid = 'c3e7a914-6d28-4f1b-9a52-8e4c1b70d3f9'

        $bundledProbe = @"
`$ErrorActionPreference = 'Stop'
Import-Module '$escapedManifest' -Force
if ((Get-EventSubscriber | Where-Object SourceIdentifier -EQ 'PowerShell.OnIdle').Count -ne 0) { throw 'Unexpected OnIdle subscriber' }
`$ids = @((Get-PSSubsystem -Kind CommandPredictor).Implementations.Id | Where-Object { `$_ } | ForEach-Object { `$_.ToString() })
if (`$ids -notcontains '$guid') { throw 'Predictor not registered on import' }
Remove-Module Shmuelie.MicrosoftStore -Force
`$idsAfter = @((Get-PSSubsystem -Kind CommandPredictor).Implementations.Id | Where-Object { `$_ } | ForEach-Object { `$_.ToString() })
if (`$idsAfter -contains '$guid') { throw 'Predictor still registered after Remove-Module' }
'OK'
"@
        $out1 = & $script:pwshExe -NoProfile -NonInteractive -Command $bundledProbe 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($out1 -join [Environment]::NewLine)
        ($out1 | Select-Object -Last 1) | Should -BeExactly 'OK'

        $preloadedProbe = @"
`$ErrorActionPreference = 'Stop'
Import-Module '$escapedDll' -Force
Import-Module '$escapedManifest' -Force
Remove-Module Shmuelie.MicrosoftStore -Force
`$idsAfter = @((Get-PSSubsystem -Kind CommandPredictor).Implementations.Id | Where-Object { `$_ } | ForEach-Object { `$_.ToString() })
if (`$idsAfter -notcontains '$guid') { throw 'Caller-owned predictor was wrongly unregistered' }
'OK'
"@
        $out2 = & $script:pwshExe -NoProfile -NonInteractive -Command $preloadedProbe 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($out2 -join [Environment]::NewLine)
        ($out2 | Select-Object -Last 1) | Should -BeExactly 'OK'

        $sourceManifest = (Join-Path $script:repoRoot 'modules' 'Shmuelie.MicrosoftStore' 'Shmuelie.MicrosoftStore.psd1').Replace("'", "''")
        $absentProbe = @"
`$ErrorActionPreference = 'Stop'
Import-Module '$sourceManifest' -Force
`$ids = @((Get-PSSubsystem -Kind CommandPredictor).Implementations.Id | Where-Object { `$_ } | ForEach-Object { `$_.ToString() })
if (`$ids -contains '$guid') { throw 'Predictor should not register when DLL is absent' }
Remove-Module Shmuelie.MicrosoftStore -Force
'OK'
"@
        $out3 = & $script:pwshExe -NoProfile -NonInteractive -Command $absentProbe 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($out3 -join [Environment]::NewLine)
        ($out3 | Select-Object -Last 1) | Should -BeExactly 'OK'
    }
}
