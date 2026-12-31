function Sync-GitHubFork {
    <#
    .SYNOPSIS
    Synchronize GitHub forks with their upstream parent repositories using strict fast-forward updates.
    .DESCRIPTION
    Discovers forks (or accepts piped `Shmuelie.GitHub.ForkInfo` objects from
    `Get-GitHubFork`), skips forks whose commit OIDs already match upstream,
    computes exact ahead/behind counts via the GitHub compare API, and atomically
    fast-forwards eligible behind-only branches via `PATCH /repos/{owner}/{repo}/git/refs/heads/{branch}`
    with `force: false`. Never performs hard resets or merge commits.
    .PARAMETER Fork
    One or more `Shmuelie.GitHub.ForkInfo` objects from `Get-GitHubFork`. Also available as `-InputObject`.
    .PARAMETER Repository
    Optional wildcard pattern(s) matching bare repository name or `owner/repo`.
    .PARAMETER Exclude
    Optional wildcard pattern(s) excluding forks matching bare repository name or `owner/repo`.
    .PARAMETER Owner
    Optional GitHub user or organization login to inspect via `repositoryOwner(login: $owner)`.
    .PARAMETER Account
    One or more authenticated GitHub CLI account logins to sync using process-scoped ephemeral `GH_TOKEN`.
    .PARAMETER AllAccounts
    Sync forks across all authenticated GitHub CLI accounts on `-Hostname` (active account first). Mutually exclusive with `-Owner` and `-Account`.
    .PARAMETER Branch
    Optional specific branch name to compare and fast-forward against the matching branch on the upstream parent (defaults to each fork's default branch).
    .PARAMETER Hostname
    Target GitHub hostname (default: `github.com`).
    .PARAMETER ChangedOnly
    Emit only non-`UpToDate` results.
    .EXAMPLE
    Sync-GitHubFork -WhatIf
    Previews which forks of the active account are behind upstream and by how many commits without making write calls.
    .EXAMPLE
    Get-GitHubFork -AllAccounts | Sync-GitHubFork -ChangedOnly
    Fast-forwards all eligible forks across authenticated accounts and displays only forks that changed or need attention.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Sync-GitHubFork.html
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Discover', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.GitHub/Sync-GitHubFork.html')]
    [OutputType('Shmuelie.GitHub.ForkSyncResult')]
    param(
        [Parameter(Mandatory, ValueFromPipeline, ParameterSetName = 'FromFork')]
        [AllowNull()]
        [AllowEmptyCollection()]
        [PSTypeName('Shmuelie.GitHub.ForkInfo')]
        [Alias('InputObject')]
        [PSObject[]]$Fork,

        [Parameter(Position = 0, ValueFromPipeline, ParameterSetName = 'Discover')]
        [Parameter(Position = 0, ParameterSetName = 'AllAccounts')]
        [Alias('Name')]
        [string[]]$Repository,

        [string[]]$Exclude,

        [Parameter(ParameterSetName = 'Discover')]
        [string]$Owner,

        [Parameter(ParameterSetName = 'Discover')]
        [string[]]$Account,

        [Parameter(Mandatory, ParameterSetName = 'AllAccounts')]
        [switch]$AllAccounts,

        [string]$Branch,

        [string]$Hostname = 'github.com',

        [switch]$ChangedOnly
    )

    begin {
        Assert-GitHubHostname -Hostname $Hostname
        if (-not [string]::IsNullOrWhiteSpace($Owner)) {
            Assert-GitHubOwner -Owner $Owner
        }
        if (-not [string]::IsNullOrWhiteSpace($Branch)) {
            Assert-GitHubRefName -RefName $Branch -ParameterName 'Branch'
        }
        if ($null -ne $Exclude) {
            foreach ($pattern in $Exclude) {
                Assert-GitHubTokenText -Value $pattern -ParameterName 'Exclude' -DisallowLeadingDash
            }
        }

        $collectedForks = [System.Collections.Generic.List[object]]::new()
        $collectedRepositories = [System.Collections.Generic.List[string]]::new()
    }

    process {
        if ($PSCmdlet.ParameterSetName -eq 'FromFork') {
            foreach ($item in $Fork) {
                if ($null -ne $item) {
                    $collectedForks.Add($item)
                }
            }
            return
        }

        if ($null -ne $Repository) {
            foreach ($repoItem in $Repository) {
                Assert-GitHubTokenText -Value $repoItem -ParameterName 'Repository' -DisallowLeadingDash
                $collectedRepositories.Add($repoItem)
            }
        }
    }

    end {
        $workItems = [System.Collections.Generic.List[object]]::new()

        if ($PSCmdlet.ParameterSetName -eq 'FromFork') {
            foreach ($item in $collectedForks) {
                $repoFull = [string]$item.Repository
                $repoName = if ($item.PSObject.Properties['Name'] -and -not [string]::IsNullOrWhiteSpace([string]$item.Name)) {
                    [string]$item.Name
                } else {
                    ($repoFull -split '/')[-1]
                }
                if (-not (Test-GitHubForkFilterMatch -Repository $repoFull -Name $repoName -Exclude $Exclude)) {
                    continue
                }
                $itemHost = if ($item.PSObject.Properties['Hostname'] -and -not [string]::IsNullOrWhiteSpace([string]$item.Hostname)) {
                    [string]$item.Hostname
                } else {
                    $Hostname
                }
                $itemAccount = if ($item.PSObject.Properties['Account'] -and -not [string]::IsNullOrWhiteSpace([string]$item.Account)) {
                    [string]$item.Account
                } else {
                    $null
                }
                $workItems.Add([PSCustomObject]@{
                    Fork             = $item
                    Hostname         = $itemHost
                    Account          = $itemAccount
                    UseExplicitToken = -not [string]::IsNullOrWhiteSpace($itemAccount)
                })
            }
        } else {
            $repoFilter = if ($collectedRepositories.Count -gt 0) { $collectedRepositories.ToArray() } else { $null }
            $targets = Resolve-GitHubForkAccountTargets -Account $Account -AllAccounts:$AllAccounts -Hostname $Hostname
            foreach ($target in $targets) {
                $discovered = Get-GitHubForkGraphQLItems `
                    -Owner $Owner `
                    -Account $target.Login `
                    -UseExplicitToken:([bool]$target.UseExplicitToken) `
                    -Hostname $Hostname

                foreach ($item in $discovered) {
                    if (Test-GitHubForkFilterMatch -Repository $item.Repository -Name $item.Name -Include $repoFilter -Exclude $Exclude) {
                        $workItems.Add([PSCustomObject]@{
                            Fork             = $item
                            Hostname         = $Hostname
                            Account          = if (-not [string]::IsNullOrWhiteSpace($item.Account)) { $item.Account } else { $target.Login }
                            UseExplicitToken = [bool]$target.UseExplicitToken
                        })
                    }
                }
            }
        }

        foreach ($entry in $workItems) {
            $forkItem = $entry.Fork
            $itemHost = $entry.Hostname
            $itemAccount = $entry.Account
            $useExplicitToken = [bool]$entry.UseExplicitToken
            $repo = [string]$forkItem.Repository
            $parent = if ($forkItem.PSObject.Properties['Parent']) { [string]$forkItem.Parent } else { $null }
            $parentArchived = [bool]($forkItem.PSObject.Properties['ParentArchived'] -and $forkItem.ParentArchived)
            $isArchived = [bool]($forkItem.PSObject.Properties['IsArchived'] -and $forkItem.IsArchived)
            $isDisabled = [bool]($forkItem.PSObject.Properties['IsDisabled'] -and $forkItem.IsDisabled)

            $targetForkBranch = if (-not [string]::IsNullOrWhiteSpace($Branch)) { $Branch } else { [string]$forkItem.Branch }
            $targetParentBranch = if (-not [string]::IsNullOrWhiteSpace($Branch)) { $Branch } else { [string]$forkItem.ParentBranch }

            if ($isArchived -or $isDisabled) {
                $reason = if ($isArchived) { 'Fork is archived.' } else { 'Fork is disabled.' }
                New-GitHubForkSyncResult -Account $itemAccount -Hostname $itemHost -Repository $repo -Parent $parent `
                    -Branch $targetForkBranch -ParentBranch $targetParentBranch -Status 'Archived' `
                    -ParentArchived $parentArchived -Message $reason
                continue
            }

            if ([string]::IsNullOrWhiteSpace($parent)) {
                New-GitHubForkSyncResult -Account $itemAccount -Hostname $itemHost -Repository $repo -Parent $null `
                    -Branch $targetForkBranch -ParentBranch $null -Status 'NoParent' `
                    -ParentArchived $false -Message 'Fork has no accessible upstream parent repository.'
                continue
            }

            try {
                Assert-GitHubRepository -Repository $repo -ParameterName 'Repository'
                Assert-GitHubRepository -Repository $parent -ParameterName 'Parent'

                $forkOid = $null
                $parentOid = $null

                if ([string]::IsNullOrWhiteSpace($Branch)) {
                    $forkOid = if ($forkItem.PSObject.Properties['Commit']) { [string]$forkItem.Commit } else { $null }
                    $parentOid = if ($forkItem.PSObject.Properties['ParentCommit']) { [string]$forkItem.ParentCommit } else { $null }

                    if ([string]::IsNullOrWhiteSpace($targetForkBranch) -or [string]::IsNullOrWhiteSpace($forkOid) -or
                        [string]::IsNullOrWhiteSpace($targetParentBranch) -or [string]::IsNullOrWhiteSpace($parentOid)) {
                        New-GitHubForkSyncResult -Account $itemAccount -Hostname $itemHost -Repository $repo -Parent $parent `
                            -Branch $targetForkBranch -ParentBranch $targetParentBranch -Status 'Empty' `
                            -ParentArchived $parentArchived -Message 'Fork or upstream parent has no default branch commits.'
                        continue
                    }

                    if ($targetForkBranch -cne $targetParentBranch) {
                        New-GitHubForkSyncResult -Account $itemAccount -Hostname $itemHost -Repository $repo -Parent $parent `
                            -Branch $targetForkBranch -ParentBranch $targetParentBranch -Status 'BranchMismatch' `
                            -PreviousCommit $forkOid -ParentArchived $parentArchived `
                            -Message "Default branch mismatch: fork uses '$targetForkBranch', parent uses '$targetParentBranch'. Specify -Branch to sync a specific branch."
                        continue
                    }

                    if ($forkOid -ceq $parentOid) {
                        if (-not $ChangedOnly) {
                            New-GitHubForkSyncResult -Account $itemAccount -Hostname $itemHost -Repository $repo -Parent $parent `
                                -Branch $targetForkBranch -ParentBranch $targetParentBranch -Status 'UpToDate' `
                                -AheadBy 0 -BehindBy 0 -PreviousCommit $forkOid -NewCommit $forkOid `
                                -ParentArchived $parentArchived -Message 'Already up to date.'
                        }
                        continue
                    }
                } else {
                    $encodedOverrideBranch = ConvertTo-GitHubEncodedRefSegment -Branch $Branch
                    $forkRefMissing = $false
                    try {
                        $forkRefRes = Invoke-GitHubForkCliCall -Arguments @('api', "repos/$repo/git/ref/heads/$encodedOverrideBranch") `
                            -Account $itemAccount -UseExplicitToken:$useExplicitToken -Hostname $itemHost
                        $forkRefObj = ConvertFrom-GitHubJsonOutput -Json $forkRefRes.StdOut
                        $forkOid = if ($forkRefObj -and $forkRefObj.object) { [string]$forkRefObj.object.sha } else { $null }
                    } catch {
                        if (Test-GitHubNotFoundError -Message $_.Exception.Message) {
                            $forkRefMissing = $true
                        } else {
                            throw
                        }
                    }

                    if ($forkRefMissing -or [string]::IsNullOrWhiteSpace($forkOid)) {
                        New-GitHubForkSyncResult -Account $itemAccount -Hostname $itemHost -Repository $repo -Parent $parent `
                            -Branch $Branch -ParentBranch $Branch -Status 'BranchNotFound' `
                            -ParentArchived $parentArchived -Message "Branch '$Branch' was not found in fork '$repo'."
                        continue
                    }

                    $parentRefMissing = $false
                    try {
                        $parentRefRes = Invoke-GitHubForkCliCall -Arguments @('api', "repos/$parent/git/ref/heads/$encodedOverrideBranch") `
                            -Account $itemAccount -UseExplicitToken:$useExplicitToken -Hostname $itemHost
                        $parentRefObj = ConvertFrom-GitHubJsonOutput -Json $parentRefRes.StdOut
                        $parentOid = if ($parentRefObj -and $parentRefObj.object) { [string]$parentRefObj.object.sha } else { $null }
                    } catch {
                        if (Test-GitHubNotFoundError -Message $_.Exception.Message) {
                            $parentRefMissing = $true
                        } else {
                            throw
                        }
                    }

                    if ($parentRefMissing -or [string]::IsNullOrWhiteSpace($parentOid)) {
                        New-GitHubForkSyncResult -Account $itemAccount -Hostname $itemHost -Repository $repo -Parent $parent `
                            -Branch $Branch -ParentBranch $Branch -Status 'BranchNotFound' `
                            -PreviousCommit $forkOid -ParentArchived $parentArchived `
                            -Message "Branch '$Branch' was not found in upstream parent '$parent'."
                        continue
                    }

                    if ($forkOid -ceq $parentOid) {
                        if (-not $ChangedOnly) {
                            New-GitHubForkSyncResult -Account $itemAccount -Hostname $itemHost -Repository $repo -Parent $parent `
                                -Branch $Branch -ParentBranch $Branch -Status 'UpToDate' `
                                -AheadBy 0 -BehindBy 0 -PreviousCommit $forkOid -NewCommit $forkOid `
                                -ParentArchived $parentArchived -Message 'Already up to date.'
                        }
                        continue
                    }
                }

                $encodedForkBranch = ConvertTo-GitHubEncodedRefSegment -Branch $targetForkBranch
                $encodedParentBranch = ConvertTo-GitHubEncodedRefSegment -Branch $targetParentBranch
                $parentOwner = ($parent -split '/')[0]
                Assert-GitHubOwner -Owner $parentOwner -ParameterName 'Parent'

                $comparePath = "repos/$repo/compare/${encodedForkBranch}...${parentOwner}:${encodedParentBranch}"
                $compareRes = Invoke-GitHubForkCliCall -Arguments @('api', $comparePath) `
                    -Account $itemAccount -UseExplicitToken:$useExplicitToken -Hostname $itemHost
                $compareObj = ConvertFrom-GitHubJsonOutput -Json $compareRes.StdOut

                # Note: compare/{fork}...{parent} measures parent relative to fork:
                # parent ahead_by = commits the fork is BEHIND upstream;
                # parent behind_by = commits the fork is AHEAD of upstream.
                $forkBehindBy = [int]$compareObj.ahead_by
                $forkAheadBy = [int]$compareObj.behind_by
                $resolvedParentOid = if ($compareObj.commits -and @($compareObj.commits).Count -gt 0) {
                    $lastCommit = @($compareObj.commits)[-1]
                    if ($lastCommit -and $lastCommit.sha) { [string]$lastCommit.sha } else { $parentOid }
                } else {
                    $parentOid
                }

                if ($forkAheadBy -eq 0 -and $forkBehindBy -eq 0) {
                    if (-not $ChangedOnly) {
                        New-GitHubForkSyncResult -Account $itemAccount -Hostname $itemHost -Repository $repo -Parent $parent `
                            -Branch $targetForkBranch -ParentBranch $targetParentBranch -Status 'UpToDate' `
                            -AheadBy 0 -BehindBy 0 -PreviousCommit $forkOid -NewCommit $forkOid `
                            -ParentArchived $parentArchived -Message 'Already up to date.'
                    }
                    continue
                }

                if ($forkAheadBy -gt 0 -and $forkBehindBy -eq 0) {
                    New-GitHubForkSyncResult -Account $itemAccount -Hostname $itemHost -Repository $repo -Parent $parent `
                        -Branch $targetForkBranch -ParentBranch $targetParentBranch -Status 'Ahead' `
                        -AheadBy $forkAheadBy -BehindBy 0 -PreviousCommit $forkOid -ParentArchived $parentArchived `
                        -Message "Fork is $forkAheadBy commit(s) ahead of '$parent'; skipped."
                    continue
                }

                if ($forkAheadBy -gt 0 -and $forkBehindBy -gt 0) {
                    New-GitHubForkSyncResult -Account $itemAccount -Hostname $itemHost -Repository $repo -Parent $parent `
                        -Branch $targetForkBranch -ParentBranch $targetParentBranch -Status 'Diverged' `
                        -AheadBy $forkAheadBy -BehindBy $forkBehindBy -PreviousCommit $forkOid -ParentArchived $parentArchived `
                        -Message "Fork has diverged ($forkAheadBy ahead, $forkBehindBy behind '$parent'); strict fast-forward skipped."
                    continue
                }

                $shortTarget = if ($resolvedParentOid.Length -ge 7) { $resolvedParentOid.Substring(0, 7) } else { $resolvedParentOid }
                $actionDescription = "Fast-forward '$targetForkBranch' by $forkBehindBy commit(s) to $shortTarget from '$parent'"
                if (-not $PSCmdlet.ShouldProcess("$repo ($targetForkBranch)", $actionDescription)) {
                    $skipStatus = if ($WhatIfPreference) { 'WhatIf' } else { 'Skipped' }
                    $skipMessage = if ($WhatIfPreference) {
                        "Would fast-forward '$targetForkBranch' by $forkBehindBy commit(s) to $shortTarget."
                    } else {
                        "Fast-forward of '$targetForkBranch' ($forkBehindBy commit(s) behind) declined."
                    }
                    New-GitHubForkSyncResult -Account $itemAccount -Hostname $itemHost -Repository $repo -Parent $parent `
                        -Branch $targetForkBranch -ParentBranch $targetParentBranch -Status $skipStatus `
                        -AheadBy 0 -BehindBy $forkBehindBy -PreviousCommit $forkOid -ParentArchived $parentArchived `
                        -Message $skipMessage
                    continue
                }

                $patchPath = "repos/$repo/git/refs/heads/$encodedForkBranch"
                $null = Invoke-GitHubForkCliCall -Arguments @(
                    'api', '--method', 'PATCH', $patchPath,
                    '-f', "sha=$resolvedParentOid",
                    '-F', 'force=false'
                ) -Account $itemAccount -UseExplicitToken:$useExplicitToken -Hostname $itemHost

                New-GitHubForkSyncResult -Account $itemAccount -Hostname $itemHost -Repository $repo -Parent $parent `
                    -Branch $targetForkBranch -ParentBranch $targetParentBranch -Status 'Updated' `
                    -AheadBy 0 -BehindBy $forkBehindBy -PreviousCommit $forkOid -NewCommit $resolvedParentOid `
                    -ParentArchived $parentArchived `
                    -Message "Fast-forwarded '$targetForkBranch' by $forkBehindBy commit(s) to $shortTarget."
            } catch {
                $formatted = Format-GitHubForkSyncErrorMessage -RawMessage $_.Exception.Message -Branch $targetForkBranch
                $errRecord = [System.Management.Automation.ErrorRecord]::new(
                    [System.InvalidOperationException]::new("Failed to sync fork '$repo': $formatted", $_.Exception),
                    'GitHubForkSyncFailed',
                    [System.Management.Automation.ErrorCategory]::InvalidOperation,
                    $repo
                )
                $PSCmdlet.WriteError($errRecord)
                New-GitHubForkSyncResult -Account $itemAccount -Hostname $itemHost -Repository $repo -Parent $parent `
                    -Branch $targetForkBranch -ParentBranch $targetParentBranch -Status 'Failed' `
                    -PreviousCommit $forkOid -ParentArchived $parentArchived -Message $formatted
            }
        }
    }
}
