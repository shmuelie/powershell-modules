function Get-CopilotSession {
    <#
    .SYNOPSIS
        Lists GitHub Copilot CLI sessions with directory, metadata, and age filters.

    .DESCRIPTION
        Enumerates session-state directories under ~/.copilot/session-state/ and
        parses each workspace.yaml to extract session metadata. Includes
        EventCount and EventSize for diagnosing oversized sessions.

        By default, in a GitHub or Azure DevOps worktree with one recognized origin
        remote and a checked-out branch, sessions with matching repository and
        branch metadata are returned even after the worktree moves. Azure DevOps
        accepts dev.azure.com HTTPS, ssh.dev.azure.com SSH, and legacy
        {organization}.visualstudio.com HTTPS origins, including username-prefixed
        HTTPS, optional .git, encoded segments, and applicable DefaultCollection
        prefixes. HTTPS may omit a project named after the repository; a collection
        segment is not treated as that project. Sessions missing either field
        first try read-only recovery from the latest
        applicable session.start/resume/context_changed journal context or a
        surviving recorded Git path's single recognized origin. Historical
        branches come only from recorded metadata or lifecycle context, never
        today's Git branch. Legacy DefaultCollection/project/repository and
        project/repository identities require independent organization evidence,
        such as a validated organization.visualstudio.com context hostname or
        compatible recorded-path origin. Conflicting known fields are preserved.
        Unresolved sessions fall back to an exact recorded working-directory
        match only when known fields do not conflict. Without a resolvable
        current identity, use the directory match.
        Use -All to search every directory, or -Cwd to replace the implicit current
        scope. Repository, Branch, and Summary filter within that scope.
        All supplied filters must match. String filters use case-insensitive
        PowerShell wildcards against recorded metadata, without resolving paths.
        Results remain sorted by UpdatedAt descending.
        Returned fields and wildcard filters always use recorded workspace
        values, not the derived identity. No session files or Git configuration
        are rewritten. Recovery scans the complete journal without size, line-count,
        or processing-time cutoffs, skipping conversation records in fixed-size
        buffers and deserializing lifecycle events only. Complete identities
        need no scan. Incomplete trailing records or concurrent journal changes
        discard partial recovery evidence and emit verbose output only.
        Malformed or unreadable recovery evidence emits InvalidCopilotSessionIdentity;
        use -ErrorAction Stop to abort rather than retain directory-only fallback.

        Missing repository, branch, or cwd metadata does not match even '*'.
        Summary matches the displayed Summary (name, then legacy summary, then
        '(no summary)'). Missing UpdatedAt never matches a date filter; no
        creation time or filesystem timestamp is substituted.
        A session with a malformed created_at or updated_at is skipped with a
        nonterminating error naming the session and field. Use -ErrorAction Stop
        to abort the complete listing before using it for cleanup.

    .PARAMETER All
        Search sessions for all directories, still applying any supplied filters.

    .PARAMETER Id
        Return only the session with the specified ID. The ID must be a single
        session directory name (a GUID for CLI-created sessions); values with path
        separators, drive qualifiers, or relative segments are rejected so they
        cannot escape the session-state root. This is an exact lookup, independent
        of the current directory, and cannot be combined with All or filters.

    .PARAMETER Repository
        Match recorded Repository using a case-insensitive wildcard pattern.

    .PARAMETER Branch
        Match recorded Branch using a case-insensitive wildcard pattern.

    .PARAMETER Cwd
        Match recorded Cwd using a case-insensitive wildcard pattern instead of
        the implicit current-directory restriction. Paths are not normalized or
        resolved; escape literal wildcard characters with a PowerShell backtick.

    .PARAMETER Summary
        Match the displayed Summary using a case-insensitive wildcard pattern.
        Unnamed sessions have the displayed value '(no summary)'.

    .PARAMETER UpdatedBefore
        Return sessions whose UpdatedAt is strictly earlier than this DateTimeOffset
        instant. Use ISO 8601 with Z or an explicit offset for portable results.
        Input without an offset is interpreted in the local timezone. A date-only
        input means local midnight, not the end of that day.

    .PARAMETER OlderThan
        Return sessions last updated strictly more than this positive TimeSpan ago.
        Use New-TimeSpan -Days 30 or [timespan]::FromDays(30), not a bare number.
        The UTC clock is sampled once per invocation; days are elapsed 24-hour
        periods, not calendar days. With UpdatedBefore, both limits must match.

    .PARAMETER SkipEventCount
        Skip reading events.jsonl to count EventCount. Metadata and EventSize are
        still populated, making queries faster when EventCount is not needed.

    .PARAMETER Remote
        List remote Mission Control sessions for the signed-in account using
        'copilot sessions list --remote --json' without starting an interactive
        session or login flow. Optionally filter by exact -Repository
        (owner/name) and cap results with -Limit (1-100).

    .PARAMETER Limit
        Maximum number of remote sessions to return (1-100). Only valid with
        -Remote.

    .EXAMPLE
        Get-CopilotSession
        # Lists sessions for the current repository and branch, or current directory.

    .EXAMPLE
        Get-CopilotSession -All
        # Lists all sessions across every directory.

    .EXAMPLE
        Get-CopilotSession -Id "abc-123"
        # Returns the session with the given ID.

    .EXAMPLE
        Get-CopilotSession -All -Repository 'owner/*' -Branch 'feature/*' -Summary '*cleanup*'
        # Combines filters across every directory.

    .EXAMPLE
        Get-CopilotSession -All -UpdatedBefore '2026-08-01T00:00:00Z' -OlderThan (New-TimeSpan -Days 30) |
            Remove-CopilotSession -WhatIf
        # Previews cleanup of sessions matching both exclusive age cutoffs.
    #>
    [OutputType('CopilotSession')]
    [CmdletBinding(DefaultParameterSetName = 'Filter', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Get-CopilotSession.html')]
    param(
        [Parameter(ParameterSetName = 'Filter')]
        [switch]$All,

        [Parameter(ParameterSetName = 'ById', Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Id,

        [Parameter(ParameterSetName = 'Filter')]
        [Parameter(ParameterSetName = 'Remote')]
        [SupportsWildcards()]
        [ValidateNotNullOrEmpty()]
        [string]$Repository,

        [Parameter(ParameterSetName = 'Filter')]
        [SupportsWildcards()]
        [ValidateNotNullOrEmpty()]
        [string]$Branch,

        [Parameter(ParameterSetName = 'Filter')]
        [SupportsWildcards()]
        [ValidateNotNullOrEmpty()]
        [string]$Cwd,

        [Parameter(ParameterSetName = 'Filter')]
        [SupportsWildcards()]
        [ValidateNotNullOrEmpty()]
        [string]$Summary,

        [Parameter(ParameterSetName = 'Filter')]
        [datetimeoffset]$UpdatedBefore,

        [Parameter(ParameterSetName = 'Filter')]
        [ValidateScript({ $_ -gt [timespan]::Zero }, ErrorMessage = 'OlderThan must be a positive TimeSpan.')]
        [timespan]$OlderThan,

        [Parameter(ParameterSetName = 'Filter')]
        [Parameter(ParameterSetName = 'ById')]
        [switch]$SkipEventCount,

        [Parameter(ParameterSetName = 'Remote', Mandatory)]
        [switch]$Remote,

        [Parameter(ParameterSetName = 'Remote')]
        [ValidateRange(1, 100)]
        [int]$Limit
    )

    if ($Remote) {
        $remoteArgs = @('sessions', 'list', '--remote', '--json')
        if ($PSBoundParameters.ContainsKey('Repository')) {
            Assert-CopilotShimArgument -Value $Repository -ParameterName 'Repository' -Pattern '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$'
            $remoteArgs += '--repo', $Repository
        }
        if ($PSBoundParameters.ContainsKey('Limit')) {
            $remoteArgs += '--limit', "$Limit"
        }

        $result = Invoke-CopilotCliCapture -Arguments $remoteArgs
        if ($result.ExitCode -isnot [int] -or $result.ExitCode -ne 0) {
            Write-CopilotDiscoveryFailure -Arguments $remoteArgs -Result $result
            return
        }

        try {
            $remoteSessions = @(ConvertFrom-CopilotRemoteSessionJson -Output $result.Output)
        } catch {
            $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
                $_.Exception,
                'CopilotDiscoveryInvalidResult',
                [System.Management.Automation.ErrorCategory]::InvalidData,
                ($result.Output -join [Environment]::NewLine)))
            return
        }

        if ($remoteSessions.Count -eq 1) {
            return $remoteSessions[0]
        }
        if ($remoteSessions.Count -gt 1) {
            $remoteSessions | Sort-Object UpdatedAt -Descending
        }
        return
    }

    $stringFilters = @{}
    foreach ($field in 'Repository', 'Branch', 'Cwd', 'Summary') {
        if ($PSBoundParameters.ContainsKey($field)) {
            $stringFilters[$field] = $PSBoundParameters[$field]
        }
    }
    $hasUpdatedBefore = $PSBoundParameters.ContainsKey('UpdatedBefore')
    $hasOlderThan = $PSBoundParameters.ContainsKey('OlderThan')
    $hasCwdFilter = $stringFilters.ContainsKey('Cwd')
    $hasFilters = $stringFilters.Count -gt 0 -or $hasUpdatedBefore -or $hasOlderThan
    $cutoff = if ($hasUpdatedBefore -or $hasOlderThan) {
        Get-CopilotSessionDateCutoff `
            -UpdatedBefore $UpdatedBefore -HasUpdatedBefore $hasUpdatedBefore `
            -OlderThan $OlderThan -HasOlderThan $hasOlderThan
    } else { $null }

    $sessionStateDir = Join-Path (Get-CopilotHome) '.copilot' 'session-state'
    if (-not (Test-Path -LiteralPath $sessionStateDir -PathType Container -ErrorAction Stop)) {
        return
    }

    Initialize-CopilotSessionStoreScanner

    $useScope = -not $Id -and -not $All -and -not $hasCwdFilter
    $scope = if ($useScope) {
        Get-CopilotSessionScope
    } else { $null }
    $originCache = if ($scope) {
        [System.Collections.Generic.Dictionary[string, object]]::new($(if ($IsWindows) { [StringComparer]::OrdinalIgnoreCase } else { [StringComparer]::Ordinal }))
    } else { $null }

    $singleTargetDir = if ($Id) {
        $target = Resolve-CopilotSessionPath -Id $Id
        if ($target) { $target } else { return }
    } else { $null }

    $scanned = [Shmuelie.Copilot.SessionStoreScanner]::ScanSessions(
        $sessionStateDir,
        $singleTargetDir,
        $stringFilters['Repository'],
        $stringFilters['Branch'],
        $stringFilters['Cwd'],
        $stringFilters['Summary'],
        $cutoff,
        $(if ($scope) { $scope.Cwd } else { $null }),
        $(if ($scope) { $scope.Repository } else { $null }),
        $(if ($scope) { $scope.Branch } else { $null }),
        $useScope
    )

    $results = [System.Collections.Generic.List[PSObject]]::new()
    foreach ($entry in $scanned) {
        if ($entry.TimestampErrorField) {
            $message = "Invalid $($entry.TimestampErrorField) for Copilot session '$($entry.Id)' in '$($entry.TimestampErrorPath)'."
            $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
                [FormatException]::new($message), 'InvalidCopilotSessionTimestamp',
                [System.Management.Automation.ErrorCategory]::InvalidData, $entry.Path))
            continue
        }

        if ($entry.NeedsIdentityRecovery) {
            $identity = Resolve-CopilotSessionIdentity -SessionPath $entry.Path -Cwd $entry.Cwd -Repository $entry.Repository -Branch $entry.Branch -Scope $scope -OriginCache $originCache
            if ($identity.RecoveryError) { $PSCmdlet.WriteError($identity.RecoveryError) }
            if (-not (Test-CopilotSessionScope -Scope $scope -Cwd $identity.Cwd -Repository $identity.Repository -Branch $identity.Branch)) {
                continue
            }
        }

        $eventCount = 0
        $eventSize = [long]0
        $fi = [System.IO.FileInfo]::new([System.IO.Path]::Combine($entry.Path, 'events.jsonl'))
        if ($fi.Exists) {
            $eventSize = $fi.Length
            if (-not $SkipEventCount) {
                $eventCount = [Shmuelie.Copilot.SessionStoreScanner]::CountLines($fi.FullName)
            }
        }

        $results.Add([PSCustomObject]@{
            PSTypeName = 'CopilotSession'
            Id         = $entry.Id
            Name       = $entry.DisplayName
            Summary    = $entry.DisplayName
            Cwd        = $entry.Cwd
            Branch     = $entry.Branch
            Repository = $entry.Repository
            CreatedAt  = $entry.CreatedAt
            UpdatedAt  = $entry.UpdatedAt
            EventCount = $eventCount
            EventSize  = $eventSize
            Path       = $entry.Path
        })
    }

    if ($results.Count -eq 1) {
        return $results[0]
    }
    if ($results.Count -gt 1) {
        $results | Sort-Object UpdatedAt -Descending
    }
}
