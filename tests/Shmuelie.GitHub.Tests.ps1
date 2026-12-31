#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
    $repoRoot = Split-Path (Split-Path $PSCommandPath -Parent) -Parent
    $manifestPath = Join-Path $repoRoot 'modules' 'Shmuelie.GitHub' 'Shmuelie.GitHub.psd1'
    Import-Module $manifestPath -Force
}

AfterAll {
    Remove-Module Shmuelie.GitHub -Force -ErrorAction SilentlyContinue
}

Describe 'Shmuelie.GitHub module contract' {
    It 'exports all expected functions and zero aliases' {
        $mod = Get-Module Shmuelie.GitHub
        $mod | Should -Not -BeNullOrEmpty
        $mod.ExportedAliases.Keys | Should -BeNullOrEmpty
        $mod.ExportedFunctions.Keys | Should -Contain 'Get-GitHubAccount'
        $mod.ExportedFunctions.Keys | Should -Contain 'Get-GitHubFork'
        $mod.ExportedFunctions.Keys | Should -Contain 'Sync-GitHubFork'
        $mod.ExportedFunctions.Keys | Should -Contain 'Merge-GitHubPullRequest'
        $mod.ExportedFunctions.Keys | Should -Contain 'Start-GitHubWorkflow'
        $mod.ExportedFunctions.Count | Should -Be 25
    }

    It 'imports cleanly without invoking gh when PATH is empty' {
        $pwsh = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        $manifest = Join-Path (Split-Path (Split-Path $PSCommandPath -Parent) -Parent) 'modules' 'Shmuelie.GitHub' 'Shmuelie.GitHub.psd1'
        $escaped = $manifest.Replace("'", "''")
        $out = & $pwsh -NoProfile -NonInteractive -Command "`$env:PATH = ''; Import-Module '$escaped' -Force; (Get-Module Shmuelie.GitHub).ExportedFunctions.Count" 2>&1
        $LASTEXITCODE | Should -Be 0
        [int](($out | Select-Object -Last 1).ToString().Trim()) | Should -Be 25
    }
}

Describe 'CLI discovery, redaction, and multi-account token scoping' {
    It 'fails closed when gh is not found on PATH' {
        Mock -ModuleName Shmuelie.GitHub Get-Command { $null }
        { Get-GitHubAccount } | Should -Throw -ExpectedMessage '*not found on PATH*'
    }

    It 'rejects Windows .cmd shims for gh' -Skip:(-not $IsWindows) {
        Mock -ModuleName Shmuelie.GitHub Get-Command {
            [PSCustomObject]@{ Source = 'C:\fake\gh.cmd' }
        }
        { Get-GitHubAccount } | Should -Throw -ExpectedMessage '*native .exe*'
    }

    It 'redacts GitHub tokens and bearer credentials from text' {
        $secret = 'gho_1234567890abcdef token github_pat_abc_123 Bearer eyJhbGciOiJIUzI1NiJ9'
        $redacted = InModuleScope Shmuelie.GitHub -Parameters @{ Text = $secret } {
            Protect-GitHubSensitiveText -Text $Text
        }
        $redacted | Should -Not -Match 'gho_'
        $redacted | Should -Not -Match 'github_pat_'
        $redacted | Should -Not -Match 'eyJhbGci'
        $redacted | Should -Match '\[REDACTED\]'
    }

    It 'scopes GH_TOKEN and GH_HOST for -Account and restores prior state even on failure' {
        $hadToken = Test-Path 'Env:GH_TOKEN'
        $origToken = if ($hadToken) { $env:GH_TOKEN } else { $null }
        $hadHost = Test-Path 'Env:GH_HOST'
        $origHost = if ($hadHost) { $env:GH_HOST } else { $null }

        $script:observedTokenDuringCall = $null
        $script:observedHostDuringCall = $null
        Mock -ModuleName Shmuelie.GitHub Resolve-GitHubCli { 'gh.exe' }
        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubProcess {
            if ($Arguments[0] -eq 'auth' -and $Arguments[1] -eq 'token') {
                return [PSCustomObject]@{ ExitCode = 0; StdOut = "gho_ephemeralTokenValue`n"; StdErr = '' }
            }
            $script:observedTokenDuringCall = $env:GH_TOKEN
            $script:observedHostDuringCall = $env:GH_HOST
            throw 'simulated inner failure'
        }

        try {
            $env:GH_TOKEN = 'caller-original-token'
            Remove-Item 'Env:GH_HOST' -ErrorAction SilentlyContinue

            { Get-GitHubRepository -Account 'octocat' -Hostname 'ghe.example.com' } | Should -Throw '*simulated inner failure*'

            $script:observedTokenDuringCall | Should -BeExactly 'gho_ephemeralTokenValue'
            $script:observedHostDuringCall | Should -BeExactly 'ghe.example.com'
            $env:GH_TOKEN | Should -BeExactly 'caller-original-token'
            (Test-Path 'Env:GH_HOST') | Should -BeFalse
        } finally {
            if ($hadToken) { $env:GH_TOKEN = $origToken } else { Remove-Item 'Env:GH_TOKEN' -ErrorAction SilentlyContinue }
            if ($hadHost) { $env:GH_HOST = $origHost } else { Remove-Item 'Env:GH_HOST' -ErrorAction SilentlyContinue }
        }
    }

    It 'removes GH_TOKEN after scoped call when caller had no GH_TOKEN set' {
        $hadToken = Test-Path 'Env:GH_TOKEN'
        $origToken = if ($hadToken) { $env:GH_TOKEN } else { $null }

        Mock -ModuleName Shmuelie.GitHub Resolve-GitHubCli { 'gh.exe' }
        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubProcess {
            if ($Arguments[0] -eq 'auth' -and $Arguments[1] -eq 'token') {
                return [PSCustomObject]@{ ExitCode = 0; StdOut = "gho_temp123`n"; StdErr = '' }
            }
            return [PSCustomObject]@{ ExitCode = 0; StdOut = '[]'; StdErr = '' }
        }

        try {
            Remove-Item 'Env:GH_TOKEN' -ErrorAction SilentlyContinue
            $null = Get-GitHubRepository -Account 'octocat'
            (Test-Path 'Env:GH_TOKEN') | Should -BeFalse
        } finally {
            if ($hadToken) { $env:GH_TOKEN = $origToken } else { Remove-Item 'Env:GH_TOKEN' -ErrorAction SilentlyContinue }
        }
    }
}

Describe 'Argument validation' {
    BeforeEach {
        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubCli {
            throw 'Invoke-GitHubCli should not be called on invalid input.'
        }
    }

    It 'rejects invalid Repository values (<Value>)' -ForEach @(
        @{ Value = '-evil/repo' }
        @{ Value = 'owner/../repo' }
        @{ Value = 'just-one-segment' }
        @{ Value = "owner/repo`n--flag" }
    ) {
        { Get-GitHubRepository -Repository $Value } | Should -Throw '*Invalid GitHub repository*'
    }

    It 'rejects invalid Hostname values (<Value>)' -ForEach @(
        @{ Value = '-github.com' }
        @{ Value = 'bad host' }
        @{ Value = 'host/path' }
    ) {
        { Get-GitHubAccount -Hostname $Value } | Should -Throw '*Invalid GitHub hostname*'
    }

    It 'rejects invalid Git ref names (<Value>)' -ForEach @(
        @{ Value = '-bad-branch' }
        @{ Value = 'feat..other' }
        @{ Value = 'branch.lock' }
        @{ Value = 'refs/heads/bad name' }
    ) {
        { Get-GitHubPullRequest -Base $Value } | Should -Throw '*Invalid Git reference*'
    }

    It 'rejects invalid -Branch values for Get-GitHubFork' {
        { Get-GitHubFork -Branch 'feat..broken' } | Should -Throw '*Invalid Git reference*'
    }

    It 'rejects invalid hex color in Set-GitHubLabel' {
        { Set-GitHubLabel -Name 'bug' -Color 'ZZZZZZ' -Confirm:$false } | Should -Throw '*Invalid hex color*'
    }

    It 'rejects Set-GitHubIssue and Set-GitHubPullRequest when no fields are specified' {
        { Set-GitHubIssue -Number 1 -Confirm:$false } | Should -Throw '*at least one field*'
        { Set-GitHubPullRequest -Number 1 -Confirm:$false } | Should -Throw '*at least one field*'
    }

    It 'rejects missing asset file in New-GitHubRelease' {
        { New-GitHubRelease -Tag 'v1.0.0' -Asset (Join-Path $TestDrive 'missing.zip') -Confirm:$false } |
            Should -Throw '*Release asset file not found*'
    }
}

Describe 'Account cmdlets' {
    It 'parses Get-GitHubAccount JSON and supports -ActiveOnly' {
        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubCli {
            [PSCustomObject]@{
                ExitCode = 0
                StdErr   = ''
                StdOut   = @'
{
  "hosts": {
    "github.com": [
      { "active": true, "login": "alice", "state": "success", "tokenSource": "keyring", "gitProtocol": "https", "scopes": "repo, workflow" },
      { "active": false, "login": "bob", "state": "success", "tokenSource": "keyring", "gitProtocol": "ssh", "scopes": "repo" }
    ]
  }
}
'@
            }
        }

        $all = @(Get-GitHubAccount -Hostname 'github.com')
        $all | Should -HaveCount 2
        $all[0].Login | Should -BeExactly 'alice'
        $all[0].Active | Should -BeTrue
        $all[0].Scopes | Should -Be @('repo', 'workflow')

        $active = @(Get-GitHubAccount -Hostname 'github.com' -ActiveOnly)
        $active | Should -HaveCount 1
        $active[0].Login | Should -BeExactly 'alice'
    }

    It 'honors -WhatIf on Switch-GitHubAccount and calls gh auth switch when confirmed' {
        $script:capturedArgs = $null
        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubCli {
            $script:capturedArgs = $Arguments
            [PSCustomObject]@{ ExitCode = 0; StdOut = ''; StdErr = '' }
        }

        Switch-GitHubAccount -Account 'alice' -WhatIf
        Should -Invoke -ModuleName Shmuelie.GitHub Invoke-GitHubCli -Times 0

        $res = Switch-GitHubAccount -Account 'alice' -Hostname 'github.com' -Confirm:$false
        $res.Switched | Should -BeTrue
        $script:capturedArgs | Should -Be @('auth', 'switch', '--hostname', 'github.com', '--user', 'alice')
    }
}

Describe 'Repository, issue, label, and milestone cmdlets' {
    It 'returns typed objects from Get-GitHubRepository view and list' {
        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubCli {
            if ($Arguments[1] -eq 'view') {
                return [PSCustomObject]@{
                    ExitCode = 0; StdErr = ''
                    StdOut   = '{"name":"demo","nameWithOwner":"octo/demo","description":"Demo","url":"https://github.com/octo/demo","visibility":"PUBLIC","isPrivate":false,"isArchived":false,"isFork":true,"defaultBranchRef":{"name":"main"},"parent":{"owner":{"login":"up"},"name":"demo"},"primaryLanguage":{"name":"PowerShell"},"stargazerCount":5,"forkCount":2}'
                }
            }
            return [PSCustomObject]@{
                ExitCode = 0; StdErr = ''
                StdOut   = '[{"name":"a","nameWithOwner":"octo/a","description":"","url":"https://github.com/octo/a","visibility":"PUBLIC","isPrivate":false,"isArchived":false,"isFork":false,"defaultBranchRef":{"name":"main"},"parent":null,"primaryLanguage":null,"stargazerCount":1,"forkCount":0}]'
            }
        }

        $repo = Get-GitHubRepository -Repository 'octo/demo'
        $repo.PSObject.TypeNames[0] | Should -BeExactly 'Shmuelie.GitHub.Repository'
        $repo.DefaultBranch | Should -BeExactly 'main'
        $repo.Parent | Should -BeExactly 'up/demo'
        $repo.PrimaryLanguage | Should -BeExactly 'PowerShell'

        $list = @(Get-GitHubRepository -Owner 'octo' -Limit 10)
        $list | Should -HaveCount 1
        $list[0].NameWithOwner | Should -BeExactly 'octo/a'
    }

    It 'supports Get-GitHubIssue, New-GitHubIssue, Set-GitHubIssue, and Close-GitHubIssue with -WhatIf' {
        $script:calls = [System.Collections.Generic.List[string[]]]::new()
        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubCli {
            $script:calls.Add($Arguments)
            if ($Arguments[0] -eq 'issue' -and $Arguments[1] -eq 'list') {
                return [PSCustomObject]@{
                    ExitCode = 0; StdErr = ''
                    StdOut   = '[{"number":7,"title":"Fix bug","body":"Details","state":"OPEN","url":"https://github.com/octo/demo/issues/7","author":{"login":"alice"},"labels":[{"name":"bug"}],"assignees":[{"login":"bob"}],"milestone":{"title":"v1"}}]'
                }
            }
            if ($Arguments[0] -eq 'issue' -and $Arguments[1] -eq 'create') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = "https://github.com/octo/demo/issues/8`n" }
            }
            return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = "https://github.com/octo/demo/issues/7`n" }
        }

        $issues = @(Get-GitHubIssue -Repository 'octo/demo' -Label 'bug')
        $issues | Should -HaveCount 1
        $issues[0].Number | Should -Be 7
        $issues[0].Labels | Should -Be @('bug')
        $issues[0].Milestone | Should -BeExactly 'v1'

        New-GitHubIssue -Repository 'octo/demo' -Title 'New one' -WhatIf
        Set-GitHubIssue -Number 7 -Repository 'octo/demo' -AddLabel 'triage' -WhatIf
        Close-GitHubIssue -Number 7 -Repository 'octo/demo' -WhatIf
        $script:calls.Count | Should -Be 1

        $created = New-GitHubIssue -Repository 'octo/demo' -Title 'New one' -Label 'enhancement' -Confirm:$false
        $created.Number | Should -Be 8

        $updated = Set-GitHubIssue -Number 7 -Repository 'octo/demo' -AddLabel 'triage' -Confirm:$false
        $updated.Updated | Should -BeTrue

        $closed = Close-GitHubIssue -Number 7 -Repository 'octo/demo' -Reason 'completed' -Confirm:$false
        $closed.State | Should -BeExactly 'CLOSED'
        $script:calls.Count | Should -Be 4
    }

    It 'lists and updates labels and lists milestones' {
        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubCli {
            if ($Arguments[0] -eq 'label' -and $Arguments[1] -eq 'list') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '[{"name":"bug","description":"Broken","color":"d73a4a","isDefault":true,"url":"https://github.com/octo/demo/labels/bug"}]' }
            }
            if ($Arguments[0] -eq 'api') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '[{"number":1,"title":"v1.0","description":"First","state":"open","open_issues":3,"closed_issues":5,"due_on":null,"html_url":"https://github.com/octo/demo/milestone/1"}]' }
            }
            return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '' }
        }

        $labels = @(Get-GitHubLabel -Repository 'octo/demo')
        $labels | Should -HaveCount 1
        $labels[0].Name | Should -BeExactly 'bug'

        $setLabel = Set-GitHubLabel -Repository 'octo/demo' -Name 'bug' -Color '#1D76DB' -Confirm:$false
        $setLabel.Color | Should -BeExactly '1D76DB'

        $milestones = @(Get-GitHubMilestone -Repository 'octo/demo' -State 'open')
        $milestones | Should -HaveCount 1
        $milestones[0].Title | Should -BeExactly 'v1.0'
        $milestones[0].OpenIssues | Should -Be 3
    }
}

Describe 'Pull request, release, and Actions cmdlets' {
    It 'handles PR list/create/edit/checks (pending exit 8)/merge/close and honors -WhatIf' {
        $script:prArgs = [System.Collections.Generic.List[string[]]]::new()
        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubCli {
            $script:prArgs.Add($Arguments)
            if ($Arguments[0] -eq 'pr' -and $Arguments[1] -eq 'view') {
                return [PSCustomObject]@{
                    ExitCode = 0; StdErr = ''
                    StdOut   = '{"number":12,"title":"Add X","body":"Body","state":"OPEN","isDraft":false,"url":"https://github.com/octo/demo/pull/12","baseRefName":"main","headRefName":"feat/x","author":{"login":"alice"},"labels":[],"assignees":[],"reviewDecision":"APPROVED","mergeable":"MERGEABLE"}'
                }
            }
            if ($Arguments[0] -eq 'pr' -and $Arguments[1] -eq 'checks') {
                return [PSCustomObject]@{
                    ExitCode = 8; StdErr = ''
                    StdOut   = '[{"name":"validate","state":"PENDING","bucket":"pending","workflow":"CI","link":"https://github.com/octo/demo/actions/runs/1","description":""}]'
                }
            }
            if ($Arguments[0] -eq 'pr' -and $Arguments[1] -eq 'create') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = "https://github.com/octo/demo/pull/13`n" }
            }
            return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '' }
        }

        $pr = Get-GitHubPullRequest -Number 12 -Repository 'octo/demo'
        $pr.Number | Should -Be 12
        $pr.HeadRefName | Should -BeExactly 'feat/x'

        $checks = @($pr | Get-GitHubPullRequestCheck)
        $checks | Should -HaveCount 1
        $checks[0].Bucket | Should -BeExactly 'pending'

        Merge-GitHubPullRequest -Number 12 -Repository 'octo/demo' -WhatIf
        Close-GitHubPullRequest -Number 12 -Repository 'octo/demo' -WhatIf
        $script:prArgs.Count | Should -Be 2

        $newPr = New-GitHubPullRequest -Repository 'octo/demo' -Title 'New PR' -Base 'main' -Head 'feat/y' -Draft -Confirm:$false
        $newPr.Number | Should -Be 13
        $newPr.IsDraft | Should -BeTrue

        $edited = Set-GitHubPullRequest -Number 12 -Repository 'octo/demo' -AddReviewer 'bob' -Confirm:$false
        $edited.Updated | Should -BeTrue

        $merged = Merge-GitHubPullRequest -Number 12 -Repository 'octo/demo' -Method Squash -DeleteBranch -Confirm:$false
        $merged.Merged | Should -BeTrue
        $merged.BranchDeleted | Should -BeTrue

        $closed = Close-GitHubPullRequest -Number 12 -Repository 'octo/demo' -Confirm:$false
        $closed.State | Should -BeExactly 'CLOSED'
    }

    It 'manages releases including local asset upload and High ConfirmImpact deletion' {
        $assetFile = Join-Path $TestDrive 'package.zip'
        Set-Content -LiteralPath $assetFile -Value 'payload'

        $script:releaseCalls = [System.Collections.Generic.List[string[]]]::new()
        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubCli {
            $script:releaseCalls.Add($Arguments)
            if ($Arguments[0] -eq 'release' -and $Arguments[1] -eq 'list') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '[{"tagName":"v1.0.0","name":"v1.0.0","isDraft":false,"isPrerelease":false,"isLatest":true}]' }
            }
            if ($Arguments[0] -eq 'release' -and $Arguments[1] -eq 'create') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = "https://github.com/octo/demo/releases/tag/v1.1.0`n" }
            }
            return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '' }
        }

        $releases = @(Get-GitHubRelease -Repository 'octo/demo')
        $releases | Should -HaveCount 1
        $releases[0].IsLatest | Should -BeTrue

        Remove-GitHubRelease -Tag 'v1.0.0' -Repository 'octo/demo' -WhatIf
        $script:releaseCalls.Count | Should -Be 1

        $created = New-GitHubRelease -Repository 'octo/demo' -Tag 'v1.1.0' -GenerateNotes -VerifyTag -Asset $assetFile -Confirm:$false
        $created.TagName | Should -BeExactly 'v1.1.0'
        $created.Assets | Should -HaveCount 1

        $deleted = Remove-GitHubRelease -Tag 'v1.0.0' -Repository 'octo/demo' -CleanupTag -Confirm:$false
        $deleted.Deleted | Should -BeTrue
        $deleted.TagDeleted | Should -BeTrue
    }

    It 'lists workflows/runs and triggers/reruns with -Field and -WhatIf' {
        $script:actionArgs = [System.Collections.Generic.List[string[]]]::new()
        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubCli {
            $script:actionArgs.Add($Arguments)
            if ($Arguments[0] -eq 'workflow' -and $Arguments[1] -eq 'list') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '[{"id":101,"name":"CI","path":".github/workflows/ci.yml","state":"active"}]' }
            }
            if ($Arguments[0] -eq 'run' -and $Arguments[1] -eq 'list') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '[{"databaseId":555,"displayTitle":"Build","workflowName":"CI","status":"completed","conclusion":"failure","event":"push","headBranch":"main","headSha":"abc123","url":"https://github.com/octo/demo/actions/runs/555"}]' }
            }
            return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '' }
        }

        $wfs = @(Get-GitHubWorkflow -Repository 'octo/demo')
        $wfs | Should -HaveCount 1
        $wfs[0].Name | Should -BeExactly 'CI'

        $runs = @(Get-GitHubWorkflowRun -Repository 'octo/demo' -Branch 'main' -Status 'failure')
        $runs | Should -HaveCount 1
        $runs[0].DatabaseId | Should -Be 555

        Start-GitHubWorkflow -Workflow 'ci.yml' -Ref 'main' -Field @{ env = 'staging' } -Repository 'octo/demo' -WhatIf
        Restart-GitHubWorkflowRun -RunId 555 -FailedOnly -Repository 'octo/demo' -WhatIf
        $script:actionArgs.Count | Should -Be 2

        $dispatched = Start-GitHubWorkflow -Workflow 'ci.yml' -Ref 'main' -Field @{ env = 'staging' } -Repository 'octo/demo' -Confirm:$false
        $dispatched.Dispatched | Should -BeTrue
        $script:actionArgs[2] | Should -Contain 'env=staging'

        $rerun = $runs[0] | Restart-GitHubWorkflowRun -FailedOnly -Confirm:$false
        $rerun.Requested | Should -BeTrue
        $rerun.FailedOnly | Should -BeTrue
    }
}

Describe 'Fork discovery and strict fast-forward upstream sync' {
    It 'paginates GraphQL fork discovery, supports -Owner, and filters by -Repository and -Exclude' {
        $script:gqlCalls = [System.Collections.Generic.List[string[]]]::new()
        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubCli {
            if ($Arguments[0] -eq 'auth' -and $Arguments[1] -eq 'status') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '{"hosts":{"github.com":[{"login":"alice","active":true,"state":"success"}]}}' }
            }
            $script:gqlCalls.Add($Arguments)
            if ($Arguments -contains 'cursor=CUR1') {
                $page2 = @{
                    data = @{
                        viewer = @{
                            login = 'alice'
                            repositories = @{
                                pageInfo = @{ hasNextPage = $false; endCursor = 'CUR2' }
                                nodes = @(
                                    @{
                                        name = 'skip-me'; nameWithOwner = 'alice/skip-me'; isArchived = $false; isDisabled = $false; isPrivate = $true
                                        defaultBranchRef = @{ name = 'main'; target = @{ oid = 'bbbb1111' } }
                                        parent = @{ nameWithOwner = 'upstream/skip-me'; isArchived = $false; defaultBranchRef = @{ name = 'main'; target = @{ oid = 'bbbb2222' } } }
                                    },
                                    @{
                                        name = 'tool-cli'; nameWithOwner = 'alice/tool-cli'; isArchived = $false; isDisabled = $false; isPrivate = $false
                                        defaultBranchRef = @{ name = 'master'; target = @{ oid = 'cccc1111' } }
                                        parent = @{ nameWithOwner = 'upstream/tool-cli'; isArchived = $true; defaultBranchRef = @{ name = 'main'; target = @{ oid = 'cccc2222' } } }
                                    }
                                )
                            }
                        }
                    }
                } | ConvertTo-Json -Depth 12 -Compress
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = $page2 }
            }
            $page1 = @{
                data = @{
                    viewer = @{
                        login = 'alice'
                        repositories = @{
                            pageInfo = @{ hasNextPage = $true; endCursor = 'CUR1' }
                            nodes = @(
                                @{
                                    name = 'tool-web'; nameWithOwner = 'alice/tool-web'; isArchived = $false; isDisabled = $false; isPrivate = $true
                                    defaultBranchRef = @{ name = 'main'; target = @{ oid = 'aaaa1111' } }
                                    parent = @{ nameWithOwner = 'upstream/tool-web'; isArchived = $false; defaultBranchRef = @{ name = 'main'; target = @{ oid = 'aaaa1111' } } }
                                }
                            )
                        }
                    }
                }
            } | ConvertTo-Json -Depth 12 -Compress
            return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = $page1 }
        }

        $forks = @(Get-GitHubFork -Name 'tool-*', 'alice/skip-me' -Exclude 'skip-*')
        $script:gqlCalls.Count | Should -Be 2
        $forks | Should -HaveCount 2
        $firstDefaultQuery = $script:gqlCalls[0] -join ' '
        $firstDefaultQuery | Should -Match 'defaultBranchRef'
        $firstDefaultQuery | Should -Not -Match 'ref\(qualifiedName:\s*\$refName\)'
        $firstDefaultQuery | Should -Not -Match '\brefName='
        $forks[0].PSTypeNames | Should -Contain 'Shmuelie.GitHub.ForkInfo'
        $forks[0].Repository | Should -BeExactly 'alice/tool-web'
        $forks[0].UpToDate | Should -BeTrue
        $forks[0].IsPrivate | Should -BeTrue
        $forks[1].Repository | Should -BeExactly 'alice/tool-cli'
        $forks[1].BranchMismatch | Should -BeTrue
        $forks[1].ParentArchived | Should -BeTrue
        $forks[1].UpToDate | Should -BeFalse

        # Owner mode queries repositoryOwner instead of viewer
        $script:ownerQuery = $null
        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubCli {
            if ($Arguments[0] -eq 'auth' -and $Arguments[1] -eq 'status') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '{"hosts":{"github.com":[{"login":"alice","active":true,"state":"success"}]}}' }
            }
            $script:ownerQuery = $Arguments -join ' '
            return [PSCustomObject]@{
                ExitCode = 0; StdErr = ''
                StdOut = '{"data":{"repositoryOwner":{"login":"my-org","repositories":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[]}}}}'
            }
        }
        $null = @(Get-GitHubFork -Owner 'my-org')
        $script:ownerQuery | Should -Match 'repositoryOwner\(login:\s*\$owner\)'
        $script:ownerQuery | Should -Match 'owner=my-org'
    }

    It 'supports Get-GitHubFork -Branch with GraphQL ref variables and branch-specific state' {
        $script:branchGqlCalls = [System.Collections.Generic.List[string[]]]::new()
        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubCli {
            if ($Arguments[0] -eq 'auth' -and $Arguments[1] -eq 'status') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '{"hosts":{"github.com":[{"login":"alice","active":true,"state":"success"}]}}' }
            }
            $script:branchGqlCalls.Add($Arguments)
            $payload = @{
                data = @{
                    viewer = @{
                        login = 'alice'
                        repositories = @{
                            pageInfo = @{ hasNextPage = $false; endCursor = $null }
                            nodes = @(
                                @{
                                    name = 'match'; nameWithOwner = 'alice/match'; isArchived = $false; isDisabled = $false; isPrivate = $false
                                    ref = @{ name = 'release/v2'; target = @{ oid = 'aaaa1111' } }
                                    parent = @{ nameWithOwner = 'up/match'; isArchived = $false; ref = @{ name = 'release/v2'; target = @{ oid = 'aaaa1111' } } }
                                },
                                @{
                                    name = 'behind'; nameWithOwner = 'alice/behind'; isArchived = $false; isDisabled = $false; isPrivate = $false
                                    ref = @{ name = 'release/v2'; target = @{ oid = 'bbbb1111' } }
                                    parent = @{ nameWithOwner = 'up/behind'; isArchived = $true; ref = @{ name = 'release/v2'; target = @{ oid = 'bbbb2222' } } }
                                },
                                @{
                                    name = 'fork-missing'; nameWithOwner = 'alice/fork-missing'; isArchived = $false; isDisabled = $false; isPrivate = $false
                                    ref = $null
                                    parent = @{ nameWithOwner = 'up/fork-missing'; isArchived = $false; ref = @{ name = 'release/v2'; target = @{ oid = 'cccc1111' } } }
                                },
                                @{
                                    name = 'parent-missing'; nameWithOwner = 'alice/parent-missing'; isArchived = $false; isDisabled = $false; isPrivate = $false
                                    ref = @{ name = 'release/v2'; target = @{ oid = 'dddd1111' } }
                                    parent = @{ nameWithOwner = 'up/parent-missing'; isArchived = $false; ref = $null }
                                }
                            )
                        }
                    }
                }
            } | ConvertTo-Json -Depth 12 -Compress
            return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = $payload }
        }

        $forks = @(Get-GitHubFork -Branch 'release/v2')
        $forks | Should -HaveCount 4
        $branchQuery = $script:branchGqlCalls[0] -join ' '
        $branchQuery | Should -Match 'query\(\$cursor: String, \$refName: String!\)'
        $branchQuery | Should -Match 'ref\(qualifiedName: \$refName\)'
        $branchQuery | Should -Not -Match 'defaultBranchRef'
        $branchQuery | Should -Match 'refName=refs/heads/release/v2'
        $branchQuery | Should -Not -Match 'qualifiedName: refs/heads/release/v2'

        $forkMap = @{}
        foreach ($fork in $forks) {
            $forkMap[$fork.Repository] = $fork
            $fork.BranchMismatch | Should -BeFalse
        }

        $forkMap['alice/match'].Branch | Should -BeExactly 'release/v2'
        $forkMap['alice/match'].ParentBranch | Should -BeExactly 'release/v2'
        $forkMap['alice/match'].Commit | Should -BeExactly 'aaaa1111'
        $forkMap['alice/match'].ParentCommit | Should -BeExactly 'aaaa1111'
        $forkMap['alice/match'].UpToDate | Should -BeTrue

        $forkMap['alice/behind'].UpToDate | Should -BeFalse
        $forkMap['alice/behind'].ParentArchived | Should -BeTrue
        $forkMap['alice/fork-missing'].Branch | Should -BeNullOrEmpty
        $forkMap['alice/fork-missing'].Commit | Should -BeNullOrEmpty
        $forkMap['alice/fork-missing'].ParentBranch | Should -BeExactly 'release/v2'
        $forkMap['alice/fork-missing'].UpToDate | Should -BeFalse
        $forkMap['alice/parent-missing'].Branch | Should -BeExactly 'release/v2'
        $forkMap['alice/parent-missing'].ParentBranch | Should -BeNullOrEmpty
        $forkMap['alice/parent-missing'].ParentCommit | Should -BeNullOrEmpty
        $forkMap['alice/parent-missing'].UpToDate | Should -BeFalse
    }

    It 'accepts -InputObject alias on Sync-GitHubFork for single, array, and pipeline input' {
        $cmd = Get-Command Sync-GitHubFork
        $cmd.Parameters['Fork'].Aliases | Should -Contain 'InputObject'
        $cmd.Parameters['Fork'].ParameterType.FullName | Should -BeExactly 'System.Management.Automation.PSObject[]'
        ($cmd.Parameters['Fork'].Attributes | Where-Object { $_ -is [System.Management.Automation.AllowNullAttribute] }).Count | Should -Be 1
        ($cmd.Parameters['Fork'].Attributes | Where-Object { $_ -is [System.Management.Automation.AllowEmptyCollectionAttribute] }).Count | Should -Be 1

        $fork1 = [PSCustomObject]@{
            PSTypeName = 'Shmuelie.GitHub.ForkInfo'
            Account = 'alice'; Hostname = 'github.com'; Repository = 'alice/one'; Name = 'one'; Parent = 'up/one'
            Branch = 'main'; ParentBranch = 'main'; IsArchived = $false; IsDisabled = $false; IsPrivate = $false
            ParentArchived = $false; Commit = '1111111'; ParentCommit = '1111111'; BranchMismatch = $false; UpToDate = $true
        }
        $fork2 = [PSCustomObject]@{
            PSTypeName = 'Shmuelie.GitHub.ForkInfo'
            Account = 'alice'; Hostname = 'github.com'; Repository = 'alice/two'; Name = 'two'; Parent = 'up/two'
            Branch = 'main'; ParentBranch = 'main'; IsArchived = $false; IsDisabled = $false; IsPrivate = $false
            ParentArchived = $false; Commit = '2222222'; ParentCommit = '2222222'; BranchMismatch = $false; UpToDate = $true
        }

        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubCli {
            throw 'Invoke-GitHubCli should not be called for UpToDate fork input binding tests.'
        }

        $single = @(Sync-GitHubFork -InputObject $fork1)
        $single | Should -HaveCount 1
        $single[0].Repository | Should -BeExactly 'alice/one'
        $single[0].Status | Should -BeExactly 'UpToDate'

        $array = @(Sync-GitHubFork -InputObject @($fork1, $fork2))
        $array | Should -HaveCount 2
        ($array | ForEach-Object Repository) | Should -Be @('alice/one', 'alice/two')

        $withNull = @(Sync-GitHubFork -InputObject @($null, $fork1))
        $withNull | Should -HaveCount 1
        $withNull[0].Repository | Should -BeExactly 'alice/one'

        $empty = @(Sync-GitHubFork -InputObject @())
        $empty | Should -BeNullOrEmpty

        $pipeline = @(@($fork1, $fork2) | Sync-GitHubFork)
        $pipeline | Should -HaveCount 2
        ($pipeline | ForEach-Object Repository) | Should -Be @('alice/one', 'alice/two')
    }

    It 'rejects invalid non-ForkInfo input objects for -InputObject' {
        $invalid = [PSCustomObject]@{ Repository = 'alice/notforkinfo' }
        { Sync-GitHubFork -InputObject $invalid } | Should -Throw
    }

    It 'classifies UpToDate, Updated (including archived parent), Ahead, Diverged, BranchMismatch, Archived, NoParent, Empty, and WhatIf' {
        $script:compareCalls = [System.Collections.Generic.List[string]]::new()
        $script:patchCalls = [System.Collections.Generic.List[string[]]]::new()

        $forkInputs = @(
            [PSCustomObject]@{ PSTypeName = 'Shmuelie.GitHub.ForkInfo'; Account = 'alice'; Hostname = 'github.com'; Repository = 'alice/uptodate'; Name = 'uptodate'; Parent = 'up/uptodate'; Branch = 'main'; ParentBranch = 'main'; IsArchived = $false; IsDisabled = $false; IsPrivate = $false; ParentArchived = $false; Commit = '1111111'; ParentCommit = '1111111'; BranchMismatch = $false; UpToDate = $true },
            [PSCustomObject]@{ PSTypeName = 'Shmuelie.GitHub.ForkInfo'; Account = 'alice'; Hostname = 'github.com'; Repository = 'alice/behind'; Name = 'behind'; Parent = 'up/behind'; Branch = 'main'; ParentBranch = 'main'; IsArchived = $false; IsDisabled = $false; IsPrivate = $false; ParentArchived = $true; Commit = '2222222'; ParentCommit = '3333333'; BranchMismatch = $false; UpToDate = $false },
            [PSCustomObject]@{ PSTypeName = 'Shmuelie.GitHub.ForkInfo'; Account = 'alice'; Hostname = 'github.com'; Repository = 'alice/ahead'; Name = 'ahead'; Parent = 'up/ahead'; Branch = 'main'; ParentBranch = 'main'; IsArchived = $false; IsDisabled = $false; IsPrivate = $false; ParentArchived = $false; Commit = '4444444'; ParentCommit = '5555555'; BranchMismatch = $false; UpToDate = $false },
            [PSCustomObject]@{ PSTypeName = 'Shmuelie.GitHub.ForkInfo'; Account = 'alice'; Hostname = 'github.com'; Repository = 'alice/diverged'; Name = 'diverged'; Parent = 'up/diverged'; Branch = 'main'; ParentBranch = 'main'; IsArchived = $false; IsDisabled = $false; IsPrivate = $false; ParentArchived = $false; Commit = '6666666'; ParentCommit = '7777777'; BranchMismatch = $false; UpToDate = $false },
            [PSCustomObject]@{ PSTypeName = 'Shmuelie.GitHub.ForkInfo'; Account = 'alice'; Hostname = 'github.com'; Repository = 'alice/mismatch'; Name = 'mismatch'; Parent = 'up/mismatch'; Branch = 'master'; ParentBranch = 'main'; IsArchived = $false; IsDisabled = $false; IsPrivate = $false; ParentArchived = $false; Commit = '8888888'; ParentCommit = '9999999'; BranchMismatch = $true; UpToDate = $false },
            [PSCustomObject]@{ PSTypeName = 'Shmuelie.GitHub.ForkInfo'; Account = 'alice'; Hostname = 'github.com'; Repository = 'alice/archived'; Name = 'archived'; Parent = 'up/archived'; Branch = 'main'; ParentBranch = 'main'; IsArchived = $true; IsDisabled = $false; IsPrivate = $false; ParentArchived = $false; Commit = 'aaaa111'; ParentCommit = 'aaaa222'; BranchMismatch = $false; UpToDate = $false },
            [PSCustomObject]@{ PSTypeName = 'Shmuelie.GitHub.ForkInfo'; Account = 'alice'; Hostname = 'github.com'; Repository = 'alice/disabled'; Name = 'disabled'; Parent = 'up/disabled'; Branch = 'main'; ParentBranch = 'main'; IsArchived = $false; IsDisabled = $true; IsPrivate = $false; ParentArchived = $false; Commit = 'bbbb111'; ParentCommit = 'bbbb222'; BranchMismatch = $false; UpToDate = $false },
            [PSCustomObject]@{ PSTypeName = 'Shmuelie.GitHub.ForkInfo'; Account = 'alice'; Hostname = 'github.com'; Repository = 'alice/noparent'; Name = 'noparent'; Parent = $null; Branch = 'main'; ParentBranch = $null; IsArchived = $false; IsDisabled = $false; IsPrivate = $false; ParentArchived = $false; Commit = 'cccc111'; ParentCommit = $null; BranchMismatch = $false; UpToDate = $false },
            [PSCustomObject]@{ PSTypeName = 'Shmuelie.GitHub.ForkInfo'; Account = 'alice'; Hostname = 'github.com'; Repository = 'alice/empty'; Name = 'empty'; Parent = 'up/empty'; Branch = $null; ParentBranch = 'main'; IsArchived = $false; IsDisabled = $false; IsPrivate = $false; ParentArchived = $false; Commit = $null; ParentCommit = 'dddd111'; BranchMismatch = $false; UpToDate = $false }
        )

        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubCli {
            if ($Arguments -contains 'PATCH') {
                $script:patchCalls.Add($Arguments)
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '{"ref":"refs/heads/main"}' }
            }
            $endpoint = $Arguments[1]
            $script:compareCalls.Add($endpoint)
            if ($endpoint -like 'repos/alice/behind/compare/*') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '{"status":"ahead","ahead_by":3,"behind_by":0,"commits":[{"sha":"3333333"}]}' }
            }
            if ($endpoint -like 'repos/alice/ahead/compare/*') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '{"status":"behind","ahead_by":0,"behind_by":2,"commits":[]}' }
            }
            if ($endpoint -like 'repos/alice/diverged/compare/*') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '{"status":"diverged","ahead_by":4,"behind_by":1,"commits":[{"sha":"7777777"}]}' }
            }
            throw "Unexpected endpoint: $endpoint"
        }

        # -WhatIf runs read-only compare and makes zero PATCH calls
        $preview = @($forkInputs | Sync-GitHubFork -WhatIf)
        $script:patchCalls.Count | Should -Be 0
        ($preview | Where-Object Repository -EQ 'alice/behind').Status | Should -BeExactly 'WhatIf'
        ($preview | Where-Object Repository -EQ 'alice/behind').BehindBy | Should -Be 3
        ($preview | Where-Object Repository -EQ 'alice/uptodate').Status | Should -BeExactly 'UpToDate'
        # UpToDate fork incurred zero compare calls
        ($script:compareCalls | Where-Object { $_ -like '*uptodate*' }).Count | Should -Be 0

        # Real sync with -ChangedOnly suppresses UpToDate and fast-forwards alice/behind with force=false
        $script:compareCalls.Clear()
        $script:patchCalls.Clear()
        $results = @($forkInputs | Sync-GitHubFork -ChangedOnly -Confirm:$false)
        ($results | Where-Object Repository -EQ 'alice/uptodate').Count | Should -Be 0
        $byRepo = @{}
        foreach ($r in $results) { $byRepo[$r.Repository] = $r }

        $byRepo['alice/behind'].PSTypeNames | Should -Contain 'Shmuelie.GitHub.ForkSyncResult'
        $byRepo['alice/behind'].Status | Should -BeExactly 'Updated'
        $byRepo['alice/behind'].BehindBy | Should -Be 3
        $byRepo['alice/behind'].AheadBy | Should -Be 0
        $byRepo['alice/behind'].PreviousCommit | Should -BeExactly '2222222'
        $byRepo['alice/behind'].NewCommit | Should -BeExactly '3333333'
        $byRepo['alice/behind'].ParentArchived | Should -BeTrue

        $byRepo['alice/ahead'].Status | Should -BeExactly 'Ahead'
        $byRepo['alice/ahead'].AheadBy | Should -Be 2
        $byRepo['alice/ahead'].BehindBy | Should -Be 0

        $byRepo['alice/diverged'].Status | Should -BeExactly 'Diverged'
        $byRepo['alice/diverged'].AheadBy | Should -Be 1
        $byRepo['alice/diverged'].BehindBy | Should -Be 4

        $byRepo['alice/mismatch'].Status | Should -BeExactly 'BranchMismatch'
        $byRepo['alice/archived'].Status | Should -BeExactly 'Archived'
        $byRepo['alice/disabled'].Status | Should -BeExactly 'Archived'
        $byRepo['alice/noparent'].Status | Should -BeExactly 'NoParent'
        $byRepo['alice/empty'].Status | Should -BeExactly 'Empty'

        $script:patchCalls.Count | Should -Be 1
        $script:patchCalls[0] | Should -Contain 'repos/alice/behind/git/refs/heads/main'
        $script:patchCalls[0] | Should -Contain 'sha=3333333'
        $script:patchCalls[0] | Should -Contain 'force=false'
    }

    It 'URL-encodes slash branch names on -Branch override and classifies BranchNotFound cleanly' {
        $script:branchEndpoints = [System.Collections.Generic.List[string]]::new()
        $forkOk = [PSCustomObject]@{ PSTypeName = 'Shmuelie.GitHub.ForkInfo'; Account = 'alice'; Hostname = 'github.com'; Repository = 'alice/app'; Name = 'app'; Parent = 'up/app'; Branch = 'main'; ParentBranch = 'main'; IsArchived = $false; IsDisabled = $false; IsPrivate = $false; ParentArchived = $false; Commit = '111'; ParentCommit = '111'; BranchMismatch = $false; UpToDate = $true }
        $forkMissing = [PSCustomObject]@{ PSTypeName = 'Shmuelie.GitHub.ForkInfo'; Account = 'alice'; Hostname = 'github.com'; Repository = 'alice/missing'; Name = 'missing'; Parent = 'up/missing'; Branch = 'main'; ParentBranch = 'main'; IsArchived = $false; IsDisabled = $false; IsPrivate = $false; ParentArchived = $false; Commit = '111'; ParentCommit = '111'; BranchMismatch = $false; UpToDate = $true }

        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubCli {
            if ($Arguments -contains 'PATCH') {
                $script:branchEndpoints.Add("PATCH:$($Arguments[3])")
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '{}' }
            }
            $ep = $Arguments[1]
            $script:branchEndpoints.Add("GET:$ep")
            if ($ep -eq 'repos/alice/app/git/ref/heads/release%2Fv2') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '{"object":{"sha":"oldsha"}}' }
            }
            if ($ep -eq 'repos/up/app/git/ref/heads/release%2Fv2') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '{"object":{"sha":"newsha"}}' }
            }
            if ($ep -eq 'repos/alice/app/compare/release%2Fv2...up:release%2Fv2') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '{"status":"ahead","ahead_by":1,"behind_by":0,"commits":[{"sha":"newsha"}]}' }
            }
            if ($ep -eq 'repos/alice/missing/git/ref/heads/release%2Fv2') {
                throw 'GitHub CLI (gh) failed (exit code 1). HTTP 404: Not Found'
            }
            throw "Unexpected endpoint: $ep"
        }

        $res = @($forkOk, $forkMissing | Sync-GitHubFork -Branch 'release/v2' -Confirm:$false)
        $res | Should -HaveCount 2
        $res[0].Status | Should -BeExactly 'Updated'
        $res[0].Branch | Should -BeExactly 'release/v2'
        $res[1].Status | Should -BeExactly 'BranchNotFound'
        $script:branchEndpoints | Should -Contain 'GET:repos/alice/app/compare/release%2Fv2...up:release%2Fv2'
        $script:branchEndpoints | Should -Contain 'PATCH:repos/alice/app/git/refs/heads/release%2Fv2'
    }

    It 'supports -AllAccounts with active account first, scoped GH_TOKEN restoration, and no gh auth switch' {
        $hadToken = Test-Path 'Env:GH_TOKEN'
        $origToken = if ($hadToken) { $env:GH_TOKEN } else { $null }
        $script:accountOrder = [System.Collections.Generic.List[string]]::new()
        $script:observedTokens = [System.Collections.Generic.List[string]]::new()
        $script:calledSwitch = $false

        Mock -ModuleName Shmuelie.GitHub Resolve-GitHubCli { 'gh.exe' }
        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubProcess {
            if ($Arguments[0] -eq 'auth' -and $Arguments[1] -eq 'switch') {
                $script:calledSwitch = $true
                throw 'Must never invoke gh auth switch'
            }
            if ($Arguments[0] -eq 'auth' -and $Arguments[1] -eq 'status') {
                $hosts = '{"hosts":{"github.com":[{"login":"zebra","active":false,"state":"success"},{"login":"alpha","active":true,"state":"success"},{"login":"broken","active":false,"state":"error"}]}}'
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = $hosts }
            }
            if ($Arguments[0] -eq 'auth' -and $Arguments[1] -eq 'token') {
                $userIdx = [Array]::IndexOf($Arguments, '--user')
                $user = $Arguments[$userIdx + 1]
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = "gho_token_for_$user`n" }
            }
            $script:observedTokens.Add($env:GH_TOKEN)
            $login = if ($env:GH_TOKEN -eq 'gho_token_for_alpha') { 'alpha' } else { 'zebra' }
            $script:accountOrder.Add($login)
            $gql = @{
                data = @{
                    viewer = @{
                        login = $login
                        repositories = @{
                            pageInfo = @{ hasNextPage = $false; endCursor = $null }
                            nodes = @(
                                @{
                                    name = 'repo'; nameWithOwner = "$login/repo"; isArchived = $false; isDisabled = $false; isPrivate = $false
                                    defaultBranchRef = @{ name = 'main'; target = @{ oid = 'same111' } }
                                    parent = @{ nameWithOwner = 'up/repo'; isArchived = $false; defaultBranchRef = @{ name = 'main'; target = @{ oid = 'same111' } } }
                                }
                            )
                        }
                    }
                }
            } | ConvertTo-Json -Depth 12 -Compress
            return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = $gql }
        }

        try {
            $env:GH_TOKEN = 'caller-token'
            $res = @(Sync-GitHubFork -AllAccounts)
            $script:calledSwitch | Should -BeFalse
            $script:accountOrder | Should -Be @('alpha', 'zebra')
            $script:observedTokens | Should -Be @('gho_token_for_alpha', 'gho_token_for_zebra')
            $env:GH_TOKEN | Should -BeExactly 'caller-token'
            $res | Should -HaveCount 2
            $res[0].Account | Should -BeExactly 'alpha'
            $res[1].Account | Should -BeExactly 'zebra'
        } finally {
            if ($hadToken) { $env:GH_TOKEN = $origToken } else { Remove-Item 'Env:GH_TOKEN' -ErrorAction SilentlyContinue }
        }
    }

    It 'emits structured Failed result and non-terminating error without aborting remaining forks' {
        $f1 = [PSCustomObject]@{ PSTypeName = 'Shmuelie.GitHub.ForkInfo'; Account = 'alice'; Hostname = 'github.com'; Repository = 'alice/workflow-blocked'; Name = 'workflow-blocked'; Parent = 'up/wf'; Branch = 'main'; ParentBranch = 'main'; IsArchived = $false; IsDisabled = $false; IsPrivate = $false; ParentArchived = $false; Commit = 'aaa'; ParentCommit = 'bbb'; BranchMismatch = $false; UpToDate = $false }
        $f2 = [PSCustomObject]@{ PSTypeName = 'Shmuelie.GitHub.ForkInfo'; Account = 'alice'; Hostname = 'github.com'; Repository = 'alice/succeeds'; Name = 'succeeds'; Parent = 'up/ok'; Branch = 'main'; ParentBranch = 'main'; IsArchived = $false; IsDisabled = $false; IsPrivate = $false; ParentArchived = $false; Commit = 'ccc'; ParentCommit = 'ddd'; BranchMismatch = $false; UpToDate = $false }

        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubCli {
            if ($Arguments -contains 'PATCH') {
                if ($Arguments -contains 'repos/alice/workflow-blocked/git/refs/heads/main') {
                    throw 'GitHub CLI (gh) failed (exit code 1). HTTP 422: refusing to allow an OAuth App to create or update workflow without workflow scope'
                }
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '{}' }
            }
            if ($Arguments[1] -like 'repos/alice/workflow-blocked/compare/*') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '{"status":"ahead","ahead_by":1,"behind_by":0,"commits":[{"sha":"bbb"}]}' }
            }
            return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '{"status":"ahead","ahead_by":2,"behind_by":0,"commits":[{"sha":"ddd"}]}' }
        }

        $capturedErrors = @()
        $res = @($f1, $f2 | Sync-GitHubFork -Confirm:$false -ErrorVariable capturedErrors -ErrorAction SilentlyContinue)
        $res | Should -HaveCount 2
        $res[0].Status | Should -BeExactly 'Failed'
        $res[0].Message | Should -Match 'workflow'
        @($capturedErrors | Where-Object { $_.FullyQualifiedErrorId -like 'GitHubForkSyncFailed*' }) | Should -HaveCount 1
        $res[1].Status | Should -BeExactly 'Updated'
        $res[1].NewCommit | Should -BeExactly 'ddd'
    }
}

Describe 'Argument completers and native gh completion' {
    BeforeEach {
        InModuleScope Shmuelie.GitHub { Clear-GitHubCompleterCache }
    }

    It 'completes authenticated accounts, hostnames, labels, workflows, and branches with safe literal quoting' {
        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubCli {
            if ($Arguments[0] -eq 'auth' -and $Arguments[1] -eq 'status') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '{"hosts":{"github.com":[{"login":"alice","active":true,"state":"success"},{"login":"bob","active":false,"state":"success"}],"ghe.example.com":[{"login":"corp","active":true,"state":"success"}]}}' }
            }
            if ($Arguments[0] -eq 'label' -and $Arguments[1] -eq 'list') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '[{"name":"bug","description":"Bug report"},{"name":"good first issue","description":"Starter task"}]' }
            }
            if ($Arguments[0] -eq 'workflow' -and $Arguments[1] -eq 'list') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = '[{"id":1,"name":"CI","path":".github/workflows/ci.yml","state":"active"}]' }
            }
            if ($Arguments[0] -eq 'api' -and $Arguments[1] -eq 'repos/octo/demo/branches') {
                return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = "main`nfeat/safe-branch`n" }
            }
            throw "Unexpected gh args: $($Arguments -join ' ')"
        }

        $accts = @(InModuleScope Shmuelie.GitHub { Get-GitHubAccountCompletion -WordToComplete 'a' -BoundParameters @{ Hostname = 'github.com' } })
        $accts | Should -HaveCount 1
        $accts[0].CompletionText | Should -BeExactly 'alice'

        $hosts = @(InModuleScope Shmuelie.GitHub { Get-GitHubHostnameCompletion -WordToComplete 'g' })
        $hosts.CompletionText | Should -Contain 'github.com'
        $hosts.CompletionText | Should -Contain 'ghe.example.com'

        $labels = @(InModuleScope Shmuelie.GitHub { Get-GitHubLabelCompletion -WordToComplete '' -BoundParameters @{ Repository = 'octo/demo' } })
        $labels | Should -HaveCount 2
        ($labels | Where-Object ListItemText -EQ 'bug').CompletionText | Should -BeExactly 'bug'
        ($labels | Where-Object ListItemText -EQ 'good first issue').CompletionText | Should -BeExactly "'good first issue'"

        $wfs = @(InModuleScope Shmuelie.GitHub { Get-GitHubWorkflowCompletion -WordToComplete 'c' -BoundParameters @{ Repository = 'octo/demo' } })
        $wfs | Should -HaveCount 1
        $wfs[0].CompletionText | Should -BeExactly 'ci.yml'

        $branches = @(InModuleScope Shmuelie.GitHub { Get-GitHubBranchCompletion -WordToComplete 'feat' -BoundParameters @{ Repository = 'octo/demo' } })
        $branches | Should -HaveCount 1
        $branches[0].CompletionText | Should -BeExactly 'feat/safe-branch'
    }

    It 'completes native gh commands via __complete with quoting and fails closed when gh is missing' {
        Mock -ModuleName Shmuelie.GitHub Resolve-GitHubCli { 'gh.exe' }
        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubProcess {
            return [PSCustomObject]@{ ExitCode = 0; StdErr = ''; StdOut = "pr`tManage pull requests`nproject name`tHas space`n:4`n" }
        }

        $ast = [System.Management.Automation.Language.Parser]::ParseInput('gh p', [ref]$null, [ref]$null).EndBlock.Statements[0].PipelineElements[0]
        $items = @(InModuleScope Shmuelie.GitHub -Parameters @{ Ast = $ast } {
            param($Ast)
            Get-GitHubNativeCompletion -WordToComplete 'p' -CommandAst $Ast -CursorPosition 4
        })
        $items | Should -HaveCount 2
        $items[0].CompletionText | Should -BeExactly 'pr'
        $items[1].CompletionText | Should -BeExactly "'project name'"

        # Missing gh fails closed to static top-level fallback without throwing
        Mock -ModuleName Shmuelie.GitHub Resolve-GitHubCli { throw 'not found' }
        $fallback = @(InModuleScope Shmuelie.GitHub -Parameters @{ Ast = $ast } {
            param($Ast)
            Get-GitHubNativeCompletion -WordToComplete 'p' -CommandAst $Ast -CursorPosition 4
        })
        $fallback.CompletionText | Should -Contain 'pr'
        $fallback | Should -Not -BeNullOrEmpty
    }

    It 'fails closed on parameter completion errors without throwing' {
        Mock -ModuleName Shmuelie.GitHub Invoke-GitHubCli { throw 'simulated failure' }
        { InModuleScope Shmuelie.GitHub { Get-GitHubAccountCompletion -WordToComplete '' } } | Should -Not -Throw
        $res = @(InModuleScope Shmuelie.GitHub { Get-GitHubAccountCompletion -WordToComplete '' })
        $res | Should -BeNullOrEmpty
    }
}

Describe 'GitHubPredictor literal arguments and lifecycle ownership' {
    BeforeAll {
        $script:repoRoot = Split-Path (Split-Path $PSCommandPath -Parent) -Parent
        $script:predictorStage = Join-Path $TestDrive 'gh-predictor-stage'
        $script:stagedGitHub = & (Join-Path $script:repoRoot 'build' 'Build-Module.ps1') -Module Shmuelie.GitHub -OutputPath $script:predictorStage
        $script:stagedManifest = Join-Path $script:stagedGitHub.FullName 'Shmuelie.GitHub.psd1'
        $script:stagedDll = Join-Path $script:stagedGitHub.FullName 'bin' 'GitHubPredictor.dll'
        $script:pwshExe = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    }

    It 'predicts native gh subcommands/actions, cmdlet slots, quotes unsafe literals, and fails closed on redirections' {
        $escapedDll = $script:stagedDll.Replace("'", "''")
        $probe = @"
`$ErrorActionPreference = 'Stop'
Import-Module '$escapedDll' -Force
`$predictor = [GitHubPredictor.GitHubCommandPredictor]::new()
`$predictor.SetCachedMetadataForTesting(@('alice', "o'brien", 'bad;calc'), @('github.com', 'ghe.example.com'), @('main', 'feat/a b'))
`$client = [System.Management.Automation.Subsystem.Prediction.PredictionClient]::new('Test', [System.Management.Automation.Subsystem.Prediction.PredictionClientKind]::Terminal)

function Invoke-Predict([string]`$line) {
    `$ctx = [System.Management.Automation.Subsystem.Prediction.PredictionContext]::Create(`$line)
    `$pkg = `$predictor.GetSuggestion(`$client, `$ctx, [System.Threading.CancellationToken]::None)
    if (`$null -eq `$pkg.SuggestionEntries) { return @() }
    return @(`$pkg.SuggestionEntries | ForEach-Object { `$_.SuggestionText })
}

`$s1 = Invoke-Predict 'gh pr c'
if (`$s1 -notcontains 'gh pr checkout' -or `$s1 -notcontains 'gh pr checks') { throw "Unexpected native actions: `$(`$s1 -join ', ')" }

`$s2 = Invoke-Predict 'Sync-GitHubFork -Account '
if (`$s2 -notcontains 'Sync-GitHubFork -Account alice') { throw "Missing bare account: `$(`$s2 -join ', ')" }
if (`$s2 -notcontains "Sync-GitHubFork -Account 'o''brien'") { throw "Missing single-quote escaped account: `$(`$s2 -join ', ')" }
if (`$s2 -notcontains "Sync-GitHubFork -Account 'bad;calc'") { throw "Missing metachar-quoted account: `$(`$s2 -join ', ')" }

`$s3 = Invoke-Predict 'Sync-GitHubFork -Branch feat'
if (`$s3 -notcontains "Sync-GitHubFork -Branch 'feat/a b'") { throw "Missing quoted branch: `$(`$s3 -join ', ')" }

`$s4 = Invoke-Predict 'gh auth switch --hostname ghe'
if (`$s4 -notcontains 'gh auth switch --hostname ghe.example.com') { throw "Missing native hostname: `$(`$s4 -join ', ')" }

`$s5 = Invoke-Predict 'Sync-GitHubFork -Account a > out.txt'
if (`$s5.Count -ne 0) { throw "Redirection must fail closed, got: `$(`$s5 -join ', ')" }
'OK'
"@
        $out = & $script:pwshExe -NoProfile -NonInteractive -Command $probe 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($out -join [Environment]::NewLine)
        ($out | Select-Object -Last 1) | Should -BeExactly 'OK'
    }

    It 'preserves caller-owned predictor registration, cleans up module-owned registration, avoids OnIdle, and fails closed when DLL is absent' {
        $escapedManifest = $script:stagedManifest.Replace("'", "''")
        $escapedDll = $script:stagedDll.Replace("'", "''")
        $guid = '4b8c7d2e-91a3-4f6c-b5e0-2d9f8a1c6e43'

        # Bundled mode: registers on import, unregisters on remove, no OnIdle subscribers
        $bundledProbe = @"
`$ErrorActionPreference = 'Stop'
Import-Module '$escapedManifest' -Force
if ((Get-EventSubscriber | Where-Object SourceIdentifier -EQ 'PowerShell.OnIdle').Count -ne 0) { throw 'Unexpected OnIdle subscriber' }
`$ids = @((Get-PSSubsystem -Kind CommandPredictor).Implementations.Id | Where-Object { `$_ } | ForEach-Object { `$_.ToString() })
if (`$ids -notcontains '$guid') { throw 'Predictor not registered on import' }
Remove-Module Shmuelie.GitHub -Force
`$idsAfter = @((Get-PSSubsystem -Kind CommandPredictor).Implementations.Id | Where-Object { `$_ } | ForEach-Object { `$_.ToString() })
if (`$idsAfter -contains '$guid') { throw 'Predictor still registered after Remove-Module' }
'OK'
"@
        $out1 = & $script:pwshExe -NoProfile -NonInteractive -Command $bundledProbe 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($out1 -join [Environment]::NewLine)
        ($out1 | Select-Object -Last 1) | Should -BeExactly 'OK'

        # Preloaded caller-owned mode: Remove-Module Shmuelie.GitHub preserves caller's predictor
        $preloadedProbe = @"
`$ErrorActionPreference = 'Stop'
Import-Module '$escapedDll' -Force
Import-Module '$escapedManifest' -Force
Remove-Module Shmuelie.GitHub -Force
`$idsAfter = @((Get-PSSubsystem -Kind CommandPredictor).Implementations.Id | Where-Object { `$_ } | ForEach-Object { `$_.ToString() })
if (`$idsAfter -notcontains '$guid') { throw 'Caller-owned predictor was wrongly unregistered' }
'OK'
"@
        $out2 = & $script:pwshExe -NoProfile -NonInteractive -Command $preloadedProbe 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($out2 -join [Environment]::NewLine)
        ($out2 | Select-Object -Last 1) | Should -BeExactly 'OK'

        # Source import (absent bin/GitHubPredictor.dll) fails closed cleanly
        $sourceManifest = (Join-Path $script:repoRoot 'modules' 'Shmuelie.GitHub' 'Shmuelie.GitHub.psd1').Replace("'", "''")
        $absentProbe = @"
`$ErrorActionPreference = 'Stop'
Import-Module '$sourceManifest' -Force
`$ids = @((Get-PSSubsystem -Kind CommandPredictor).Implementations.Id | Where-Object { `$_ } | ForEach-Object { `$_.ToString() })
if (`$ids -contains '$guid') { throw 'Predictor should not register when DLL is absent' }
Remove-Module Shmuelie.GitHub -Force
'OK'
"@
        $out3 = & $script:pwshExe -NoProfile -NonInteractive -Command $absentProbe 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($out3 -join [Environment]::NewLine)
        ($out3 | Select-Object -Last 1) | Should -BeExactly 'OK'
    }
}
