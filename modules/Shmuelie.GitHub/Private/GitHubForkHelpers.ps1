function Resolve-GitHubForkAccountTargets {
    [CmdletBinding()]
    param(
        [string[]]$Account,
        [switch]$AllAccounts,
        [string]$Hostname = 'github.com'
    )

    Assert-GitHubHostname -Hostname $Hostname

    if ($AllAccounts) {
        $accounts = @(Get-GitHubAccount -Hostname $Hostname | Where-Object {
            $_.State -eq 'success' -and -not [string]::IsNullOrWhiteSpace($_.Login)
        })
        if ($accounts.Count -eq 0) {
            throw "No authenticated GitHub CLI accounts found for hostname '$Hostname'."
        }

        $ordered = @($accounts | Sort-Object -Property @{ Expression = { -not $_.Active } }, @{ Expression = { $_.Login } })
        $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $targets = [System.Collections.Generic.List[object]]::new()
        foreach ($entry in $ordered) {
            if ($seen.Add($entry.Login)) {
                Assert-GitHubOwner -Owner $entry.Login -ParameterName 'Account'
                $targets.Add([PSCustomObject]@{
                    Login            = $entry.Login
                    UseExplicitToken = $true
                })
            }
        }
        return $targets.ToArray()
    }

    if ($null -ne $Account -and $Account.Count -gt 0) {
        $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $targets = [System.Collections.Generic.List[object]]::new()
        foreach ($login in $Account) {
            Assert-GitHubOwner -Owner $login -ParameterName 'Account'
            if ($seen.Add($login)) {
                $targets.Add([PSCustomObject]@{
                    Login            = $login
                    UseExplicitToken = $true
                })
            }
        }
        return $targets.ToArray()
    }

    $activeLogin = $null
    try {
        $activeAccount = Get-GitHubAccount -Hostname $Hostname -ActiveOnly |
            Where-Object { $_.State -eq 'success' -and -not [string]::IsNullOrWhiteSpace($_.Login) } |
            Select-Object -First 1
        if ($activeAccount) {
            $activeLogin = $activeAccount.Login
        }
    } catch {
        $activeLogin = $null
    }

    return @(
        [PSCustomObject]@{
            Login            = $activeLogin
            UseExplicitToken = $false
        }
    )
}

function Test-GitHubForkFilterMatch {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$Repository,
        [Parameter(Mandatory)][string]$Name,
        [string[]]$Include,
        [string[]]$Exclude
    )

    if ($null -ne $Include -and $Include.Count -gt 0) {
        $matched = $false
        foreach ($pattern in $Include) {
            if ($Name -like $pattern -or $Repository -like $pattern) {
                $matched = $true
                break
            }
        }
        if (-not $matched) {
            return $false
        }
    }

    if ($null -ne $Exclude -and $Exclude.Count -gt 0) {
        foreach ($pattern in $Exclude) {
            if ($Name -like $pattern -or $Repository -like $pattern) {
                return $false
            }
        }
    }

    return $true
}

function ConvertTo-GitHubEncodedRefSegment {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Branch
    )

    Assert-GitHubRefName -RefName $Branch -ParameterName 'Branch'
    return [System.Uri]::EscapeDataString($Branch)
}

function Invoke-GitHubForkCliCall {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string[]]$Arguments,
        [string]$Account,
        [switch]$UseExplicitToken,
        [string]$Hostname = 'github.com'
    )

    $cliParams = @{
        Arguments = $Arguments
    }
    if ($UseExplicitToken -and -not [string]::IsNullOrWhiteSpace($Account)) {
        $cliParams['Account'] = $Account
    }
    if (-not [string]::IsNullOrWhiteSpace($Hostname) -and $Hostname -ine 'github.com') {
        $cliParams['Hostname'] = $Hostname
    } elseif ($UseExplicitToken -and -not [string]::IsNullOrWhiteSpace($Hostname)) {
        $cliParams['Hostname'] = $Hostname
    }

    return Invoke-GitHubCli @cliParams
}

function Get-GitHubForkGraphQLItems {
    [CmdletBinding()]
    param(
        [string]$Owner,
        [string]$Account,
        [switch]$UseExplicitToken,
        [string]$Branch,
        [string]$Hostname = 'github.com'
    )

    if (-not [string]::IsNullOrWhiteSpace($Owner)) {
        Assert-GitHubOwner -Owner $Owner
    }
    if (-not [string]::IsNullOrWhiteSpace($Branch)) {
        Assert-GitHubRefName -RefName $Branch -ParameterName 'Branch'
    }
    Assert-GitHubHostname -Hostname $Hostname

    $hasBranchOverride = -not [string]::IsNullOrWhiteSpace($Branch)
    $qualifiedBranchRefName = if ($hasBranchOverride) { "refs/heads/$Branch" } else { $null }

    $query = if ($hasBranchOverride) {
        if ([string]::IsNullOrWhiteSpace($Owner)) {
            'query($cursor: String, $refName: String!) { viewer { login repositories(first: 100, isFork: true, after: $cursor, ownerAffiliations: [OWNER]) { pageInfo { hasNextPage endCursor } nodes { name nameWithOwner isArchived isDisabled isPrivate ref(qualifiedName: $refName) { name target { oid } } parent { nameWithOwner isArchived ref(qualifiedName: $refName) { name target { oid } } } } } } }'
        } else {
            'query($owner: String!, $cursor: String, $refName: String!) { repositoryOwner(login: $owner) { login repositories(first: 100, isFork: true, after: $cursor) { pageInfo { hasNextPage endCursor } nodes { name nameWithOwner isArchived isDisabled isPrivate ref(qualifiedName: $refName) { name target { oid } } parent { nameWithOwner isArchived ref(qualifiedName: $refName) { name target { oid } } } } } } }'
        }
    } else {
        if ([string]::IsNullOrWhiteSpace($Owner)) {
            'query($cursor: String) { viewer { login repositories(first: 100, isFork: true, after: $cursor, ownerAffiliations: [OWNER]) { pageInfo { hasNextPage endCursor } nodes { name nameWithOwner isArchived isDisabled isPrivate defaultBranchRef { name target { oid } } parent { nameWithOwner isArchived defaultBranchRef { name target { oid } } } } } } }'
        } else {
            'query($owner: String!, $cursor: String) { repositoryOwner(login: $owner) { login repositories(first: 100, isFork: true, after: $cursor) { pageInfo { hasNextPage endCursor } nodes { name nameWithOwner isArchived isDisabled isPrivate defaultBranchRef { name target { oid } } parent { nameWithOwner isArchived defaultBranchRef { name target { oid } } } } } } }'
        }
    }

    $cursor = $null
    $seenCursors = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)

    while ($true) {
        $cliArgs = [System.Collections.Generic.List[string]]::new()
        $cliArgs.Add('api')
        $cliArgs.Add('graphql')
        $cliArgs.Add('-f')
        $cliArgs.Add("query=$query")
        if (-not [string]::IsNullOrWhiteSpace($Owner)) {
            $cliArgs.Add('-f')
            $cliArgs.Add("owner=$Owner")
        }
        if ($hasBranchOverride) {
            $cliArgs.Add('-f')
            $cliArgs.Add("refName=$qualifiedBranchRefName")
        }
        if (-not [string]::IsNullOrWhiteSpace($cursor)) {
            $cliArgs.Add('-f')
            $cliArgs.Add("cursor=$cursor")
        }

        $result = Invoke-GitHubForkCliCall -Arguments $cliArgs.ToArray() -Account $Account -UseExplicitToken:$UseExplicitToken -Hostname $Hostname
        $payload = ConvertFrom-GitHubJsonOutput -Json $result.StdOut
        if ($null -eq $payload) {
            break
        }

        if ($payload.PSObject.Properties['errors'] -and $null -ne $payload.errors -and @($payload.errors).Count -gt 0) {
            $errorText = (@($payload.errors) | ForEach-Object {
                if ($_.PSObject.Properties['message']) { [string]$_.message } else { [string]$_ }
            }) -join '; '
            throw "GitHub GraphQL fork discovery failed: $(Protect-GitHubSensitiveText -Text $errorText)"
        }

        $container = if ([string]::IsNullOrWhiteSpace($Owner)) {
            $payload.data.viewer
        } else {
            $payload.data.repositoryOwner
        }
        if ($null -eq $container -or $null -eq $container.repositories) {
            break
        }

        $resolvedAccount = if (-not [string]::IsNullOrWhiteSpace($Account)) {
            $Account
        } elseif ($container.PSObject.Properties['login'] -and -not [string]::IsNullOrWhiteSpace([string]$container.login)) {
            [string]$container.login
        } else {
            $null
        }

        foreach ($node in @($container.repositories.nodes)) {
            if ($null -eq $node) { continue }
            $forkRef = if ($hasBranchOverride) { $node.ref } else { $node.defaultBranchRef }
            $parentRef = if ($node.parent) {
                if ($hasBranchOverride) { $node.parent.ref } else { $node.parent.defaultBranchRef }
            } else {
                $null
            }
            $forkBranch = if ($forkRef -and -not [string]::IsNullOrWhiteSpace([string]$forkRef.name)) { [string]$forkRef.name } else { $null }
            $forkOid = if ($forkRef -and $forkRef.target) { [string]$forkRef.target.oid } else { $null }
            $parentName = if ($node.parent) { [string]$node.parent.nameWithOwner } else { $null }
            $parentArchived = [bool]($null -ne $node.parent -and $node.parent.isArchived)
            $parentBranch = if ($parentRef -and -not [string]::IsNullOrWhiteSpace([string]$parentRef.name)) { [string]$parentRef.name } else { $null }
            $parentOid = if ($parentRef -and $parentRef.target) { [string]$parentRef.target.oid } else { $null }

            $branchMismatch = [bool](-not [string]::IsNullOrWhiteSpace($forkBranch) -and -not [string]::IsNullOrWhiteSpace($parentBranch) -and ($forkBranch -cne $parentBranch))
            $upToDate = [bool](-not $branchMismatch -and -not [string]::IsNullOrWhiteSpace($forkOid) -and -not [string]::IsNullOrWhiteSpace($parentOid) -and ($forkOid -ceq $parentOid))

            [PSCustomObject]@{
                PSTypeName     = 'Shmuelie.GitHub.ForkInfo'
                Account        = $resolvedAccount
                Hostname       = $Hostname
                Repository     = [string]$node.nameWithOwner
                Name           = [string]$node.name
                Parent         = $parentName
                Branch         = $forkBranch
                ParentBranch   = $parentBranch
                IsArchived     = [bool]$node.isArchived
                IsDisabled     = [bool]$node.isDisabled
                IsPrivate      = [bool]$node.isPrivate
                ParentArchived = $parentArchived
                Commit         = $forkOid
                ParentCommit   = $parentOid
                BranchMismatch = $branchMismatch
                UpToDate       = $upToDate
            }
        }

        $pageInfo = $container.repositories.pageInfo
        if ($null -eq $pageInfo -or -not [bool]$pageInfo.hasNextPage) {
            break
        }

        $nextCursor = [string]$pageInfo.endCursor
        if ([string]::IsNullOrWhiteSpace($nextCursor) -or -not $seenCursors.Add($nextCursor)) {
            break
        }
        $cursor = $nextCursor
    }
}

function Test-GitHubNotFoundError {
    param([AllowNull()][string]$Message)

    if ([string]::IsNullOrWhiteSpace($Message)) {
        return $false
    }
    return [bool]($Message -match '\b404\b' -or $Message -match '(?i)Not Found')
}

function Format-GitHubForkSyncErrorMessage {
    param(
        [Parameter(Mandatory)][string]$RawMessage,
        [string]$Branch
    )

    $safe = Protect-GitHubSensitiveText -Text $RawMessage
    if ($safe -match '\b422\b' -and $safe -match '(?i)workflow') {
        return "Fast-forward rejected (HTTP 422): token lacks the 'workflow' scope required to update '.github/workflows/*' files. Run 'gh auth refresh -s workflow'. Details: $safe"
    }
    if ($safe -match '\b422\b' -and $safe -match '(?i)fast[- ]forward') {
        return "Fast-forward rejected (HTTP 422): branch '$Branch' changed concurrently and is no longer a fast-forward. Details: $safe"
    }
    if ($safe -match '\b403\b') {
        return "Fast-forward forbidden (HTTP 403): branch protection or insufficient permissions on '$Branch'. Details: $safe"
    }
    return $safe
}

function New-GitHubForkSyncResult {
    param(
        [string]$Account,
        [string]$Hostname,
        [string]$Repository,
        [string]$Parent,
        [string]$Branch,
        [string]$ParentBranch,
        [Parameter(Mandatory)][string]$Status,
        [Nullable[int]]$AheadBy = $null,
        [Nullable[int]]$BehindBy = $null,
        [string]$PreviousCommit = $null,
        [string]$NewCommit = $null,
        [bool]$ParentArchived = $false,
        [string]$Message = ''
    )

    [PSCustomObject]@{
        PSTypeName     = 'Shmuelie.GitHub.ForkSyncResult'
        Account        = $Account
        Hostname       = $Hostname
        Repository     = $Repository
        Parent         = $Parent
        Branch         = $Branch
        ParentBranch   = $ParentBranch
        Status         = $Status
        AheadBy        = $AheadBy
        BehindBy       = $BehindBy
        PreviousCommit = $PreviousCommit
        NewCommit      = $NewCommit
        ParentArchived = $ParentArchived
        Message        = $Message
    }
}
