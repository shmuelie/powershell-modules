function Get-Branch {
    <#
    .SYNOPSIS
    List local and remote-tracking branches with tracking information.
    .DESCRIPTION
    Reads refs with git for-each-ref and returns GitBranch objects. By default,
    includes local branches and locally stored remote-tracking refs, including
    symbolic refs such as origin/HEAD. Never fetches or contacts a remote.
    Implicit partial-clone fetches are disabled; unavailable promised objects
    surface as git errors.

    Branch is the name below refs/heads/ or refs/remotes/. RefName, Upstream and
    SymbolicTarget retain full ref names to distinguish otherwise ambiguous
    local and remote names. Current identifies the branch named by HEAD in the
    selected repository or worktree, not other branches sharing its commit.

    AheadBy and BehindBy count commits relative to the configured upstream using
    the locally available history. Both are null without an upstream or when
    that upstream is gone; UpstreamGone distinguishes these cases. Empty string
    ref metadata is exposed as null. A detached HEAD marks no branch Current.
    An unborn branch has no ref yet and produces no row.
    .PARAMETER Path
    Literal directory inside the git working tree, or a bare repository.
    Defaults to the current location. Accepts pipeline paths or objects with a
    Path, RepositoryPath or RepoPath property. Does not change location.
    .PARAMETER Local
    Include local branches only, unless Remote is also specified.
    .PARAMETER Remote
    Include remote-tracking refs only, unless Local is also specified. These
    are cached refs in this repository, not a live query of any remote.
    .OUTPUTS
    GitBranch
    Branch, RefName, Current, Commit, Upstream, AheadBy, BehindBy, UpstreamGone,
    SymbolicTarget, IsRemote, Subject and RepositoryPath.
    .EXAMPLE
    Get-Branch
    Lists local and remote-tracking branches for the current repository.
    .EXAMPLE
    Get-Branch -Path ../project -Local
    Lists local branches for another repository without changing location.
    .EXAMPLE
    Get-Worktrees | Get-Branch -Local | Where-Object Current
    Gets each worktree's current branch with its repository context.
    #>
    [OutputType('GitBranch')]
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Git/Get-Branch.html')]
    param(
        [Parameter(Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('RepositoryPath', 'RepoPath')]
        [string]$Path,

        [switch]$Local,

        [switch]$Remote
    )

    process {
        $gitEnvironment = @{ GIT_NO_LAZY_FETCH = '1'; LC_ALL = 'C'; LANG = 'C' }
        $includeLocal = $Local -or -not $Remote
        $includeRemote = $Remote -or -not $Local
        $refPrefixes = @(
            if ($includeLocal) { 'refs/heads/' }
            if ($includeRemote) { 'refs/remotes/' }
        )
        $format = '%(refname)%00%(HEAD)%00%(objectname)%00%(upstream)%00%(upstream:track,nobracket)%00%(symref)%00%(subject)%00'
        $refs = Invoke-Git -Path $Path -AllowBare -Environment $gitEnvironment -Arguments (
            @('for-each-ref', '--sort=refname', "--format=$format", '--') + $refPrefixes
        )
        if (-not $refs -or -not $refs.StandardOutput) { return }

        $repoPath = $refs.RepositoryPath
        $entries = [System.Collections.Generic.List[object]]::new()
        $presentRefs = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        # Each record has seven NUL-terminated fields followed by git's newline.
        # Do not split records on newlines or trim user-controlled subjects.
        $fields = $refs.StandardOutput.Split([char]0)
        if ($fields.Count % 7 -ne 1 -or $fields[-1] -notin @("`n", "`r`n")) {
            $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
                [System.FormatException]::new("Invalid branch ref output from git in '$repoPath'."),
                'InvalidGitBranchOutput', [System.Management.Automation.ErrorCategory]::InvalidData, $refs))
            return
        }

        for ($index = 0; $index -lt $fields.Count - 1; $index += 7) {
            $refName = if ($index -eq 0) { $fields[$index] } else { $fields[$index] -replace '\A\r?\n', '' }
            $isRemote = $refName.StartsWith('refs/remotes/', [System.StringComparison]::Ordinal)
            $prefix = if ($isRemote) { 'refs/remotes/' } else { 'refs/heads/' }
            if (-not $refName.StartsWith($prefix, [System.StringComparison]::Ordinal) -or
                $refName.Length -eq $prefix.Length -or
                $fields[$index + 1] -notin @(' ', '*') -or
                $fields[$index + 2] -cnotmatch '\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z') {
                $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
                    [System.FormatException]::new("Invalid branch ref record from git in '$repoPath'."),
                    'InvalidGitBranchOutput', [System.Management.Automation.ErrorCategory]::InvalidData, $refs))
                return
            }

            $null = $presentRefs.Add($refName)
            $upstream = if ($fields[$index + 3]) { $fields[$index + 3] } else { $null }
            $track = $fields[$index + 4]
            $aheadBy = $null
            $behindBy = $null
            $upstreamGone = $false
            if ($upstream) {
                if ($track -ceq 'gone') {
                    $upstreamGone = $true
                } elseif ($track -ceq '') {
                    $aheadBy = [long]0
                    $behindBy = [long]0
                } elseif ($track -cmatch '\A(?:ahead ([0-9]+))?(?:, )?(?:behind ([0-9]+))?\z' -and ($Matches[1] -or $Matches[2])) {
                    $aheadBy = if ($Matches[1]) { [long]$Matches[1] } else { [long]0 }
                    $behindBy = if ($Matches[2]) { [long]$Matches[2] } else { [long]0 }
                } else {
                    $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
                        [System.FormatException]::new("Invalid tracking counts from git in '$repoPath'."),
                        'InvalidGitBranchOutput', [System.Management.Automation.ErrorCategory]::InvalidData, $refs))
                    return
                }
            }

            $entries.Add([PSCustomObject]@{
                PSTypeName     = 'GitBranch'
                Branch         = $refName.Substring($prefix.Length)
                RefName        = $refName
                Current        = $fields[$index + 1] -ceq '*'
                Commit         = $fields[$index + 2]
                Upstream       = $upstream
                AheadBy        = $aheadBy
                BehindBy       = $behindBy
                UpstreamGone   = $upstreamGone
                SymbolicTarget = if ($fields[$index + 5]) { $fields[$index + 5] } else { $null }
                IsRemote       = $isRemote
                Subject        = $fields[$index + 6]
                RepositoryPath = $repoPath
            })
        }

        # Verify exact, case-sensitive upstream existence (case-insensitive filesystems
        # can otherwise resolve loose ref names differing only by case).
        $unresolvedUpstreams = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($entry in $entries) {
            if (-not $entry.Upstream -or $entry.UpstreamGone) { continue }
            if ($presentRefs.Contains($entry.Upstream)) { continue }
            $coveredByInitialQuery =
                ($includeLocal -and $entry.Upstream.StartsWith('refs/heads/', [System.StringComparison]::Ordinal)) -or
                ($includeRemote -and $entry.Upstream.StartsWith('refs/remotes/', [System.StringComparison]::Ordinal))
            if ($coveredByInitialQuery) {
                $entry.UpstreamGone = $true
                $entry.AheadBy = $null
                $entry.BehindBy = $null
            } else {
                $null = $unresolvedUpstreams.Add($entry.Upstream)
            }
        }

        if ($unresolvedUpstreams.Count -gt 0) {
            $upstreams = Invoke-Git -Path $repoPath -AllowBare -SkipRepositoryValidation -Environment $gitEnvironment -Arguments (
                @('for-each-ref', '--format=%(refname)', '--') + @($unresolvedUpstreams)
            )
            if (-not $upstreams) { return }

            $verifiedUpstreams = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            foreach ($line in ($upstreams.StandardOutput -split '\r?\n')) {
                if (-not $line) { continue }
                if ($unresolvedUpstreams.Contains($line)) {
                    $null = $verifiedUpstreams.Add($line)
                }
            }

            foreach ($entry in $entries) {
                if (-not $entry.Upstream -or $entry.UpstreamGone) { continue }
                if ($unresolvedUpstreams.Contains($entry.Upstream) -and -not $verifiedUpstreams.Contains($entry.Upstream)) {
                    $entry.UpstreamGone = $true
                    $entry.AheadBy = $null
                    $entry.BehindBy = $null
                }
            }
        }

        $entries
    }
}
