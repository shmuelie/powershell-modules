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
        $mod.ExportedFunctions.Keys | Should -Contain 'Merge-GitHubPullRequest'
        $mod.ExportedFunctions.Keys | Should -Contain 'Start-GitHubWorkflow'
        $mod.ExportedFunctions.Count | Should -Be 23
    }

    It 'imports cleanly without invoking gh when PATH is empty' {
        $pwsh = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        $manifest = Join-Path (Split-Path (Split-Path $PSCommandPath -Parent) -Parent) 'modules' 'Shmuelie.GitHub' 'Shmuelie.GitHub.psd1'
        $escaped = $manifest.Replace("'", "''")
        $out = & $pwsh -NoProfile -NonInteractive -Command "`$env:PATH = ''; Import-Module '$escaped' -Force; (Get-Module Shmuelie.GitHub).ExportedFunctions.Count" 2>&1
        $LASTEXITCODE | Should -Be 0
        [int](($out | Select-Object -Last 1).ToString().Trim()) | Should -Be 23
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
