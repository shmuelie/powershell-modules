function Set-Repository {
    <#
    .SYNOPSIS
    Navigate to an existing local repository's working tree.
    .DESCRIPTION
    Resolves <root>/<org>/<repo> from any current directory. Only actual Git
    working-tree roots at or below that repository directory are eligible,
    including nested branch folders and detached worktrees. Directory links,
    bare repositories and .git contents are not searched. Registered worktrees
    outside that directory are not discovered; use Set-Worktree -Path for those.

    A sole valid working tree is selected automatically. With multiple trees
    from one Git repository, prefer its locally known default branch worktree
    (origin/HEAD), then its primary worktree. Neither a branch nor a folder named
    main is assumed. Ambiguous repository names or targets require qualification
    or an exact -Branch/-Worktree. All validation is local and read-only; this
    command never clones, fetches, pulls, checks out a branch or creates worktrees.
    Failures and -WhatIf leave location unchanged.
    .PARAMETER Name
    Literal repository directory name, optionally qualified as org/name.
    Names are case-sensitive, even on Windows. Wildcards are not expanded.
    .PARAMETER Org
    Literal organization directory name. May not be combined with org/name.
    .PARAMETER Root
    Existing filesystem repository root. Defaults to $env:SOURCE_REPOS.
    An explicitly supplied root always takes precedence, including invalid roots.
    .PARAMETER Branch
    Exact, case-sensitive checked-out local branch name, not a folder name.
    Detached trees must be selected by Worktree. Does not switch branches.
    Tab completion suggests branches in the selected repository's eligible trees.
    .PARAMETER Worktree
    Exact working-tree root, either absolute or relative to <root>/<org>/<repo>.
    Must match a discovered candidate; subdirectories and outside paths fail.
    Tab completion suggests eligible roots, including detached and nested trees.
    .EXAMPLE
    Set-Repository terminal -Org microsoft
    Enters the default-branch, primary, or sole valid tree of $env:SOURCE_REPOS/microsoft/terminal.
    .EXAMPLE
    Set-Repository dotnet/runtime -Branch release/10.0
    Enters the existing tree whose checked-out branch is release/10.0.
    .EXAMPLE
    Set-Repository 'my repo' -Org 'my org' -Root '/src/repos' -Worktree 'topic folder' -WhatIf
    Previews navigation to an exact local working tree without changing location.
    .EXAMPLE
    Set-Repository terminal -Org microsoft -Worktree 'main' -Confirm
    Requests native confirmation before entering that existing working tree.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Automatic', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Git/Set-Repository.html')]
    param(
        [Parameter(Mandatory, Position = 0)]
        [ValidateNotNullOrEmpty()]
        [string]$Name,

        [ValidateNotNullOrEmpty()]
        [string]$Org,

        [ValidateNotNullOrEmpty()]
        [string]$Root,

        [Parameter(Mandatory, ParameterSetName = 'Branch')]
        [ArgumentCompleter([LocalRepositoryArgumentCompleter])]
        [ValidateNotNullOrEmpty()]
        [string]$Branch,

        [Parameter(Mandatory, ParameterSetName = 'Worktree')]
        [ArgumentCompleter([LocalRepositoryArgumentCompleter])]
        [ValidateNotNullOrEmpty()]
        [string]$Worktree
    )

    if ($Name.Contains('/')) {
        $parts = $Name.Split('/')
        if ($Org -or $parts.Count -ne 2) {
            Write-Error 'Use either org/name or -Name with -Org, not both.'
            return
        }
        $Org, $Name = $parts
    }
    $segments = @($Name; if ($Org) { $Org })
    foreach ($segment in $segments) {
        if (-not $segment -or $segment -in '.', '..' -or $segment.IndexOfAny([char[]]"/\`0") -ge 0) {
            Write-Error 'Repository and organization names must be literal directory names, not paths.'
            return
        }
    }
    $reposRoot = if ($PSBoundParameters.ContainsKey('Root')) { $Root } else { $env:SOURCE_REPOS }
    if (-not $reposRoot) {
        Write-Error 'No repository root specified. Pass -Root or set $env:SOURCE_REPOS.'
        return
    }
    $resolved = Resolve-Path -LiteralPath $reposRoot -ErrorAction Ignore
    if (-not $resolved -or $resolved.Provider.Name -ne 'FileSystem' -or
        -not (Test-Path -LiteralPath $resolved.ProviderPath -PathType Container)) {
        Write-Error "Repository root must be an existing FileSystem directory: '$reposRoot'."
        return
    }
    $repositories = @(Get-LocalRepositoryDirectory -Root $resolved.ProviderPath -Org $Org -ErrorAction Stop |
        Where-Object Name -CEQ $Name)
    if ($repositories.Count -eq 0) {
        Write-Error "Repository '$Name' was not found under '$reposRoot' (organization '$Org')."
        return
    }
    if ($repositories.Count -gt 1) {
        Write-Error "Repository name '$Name' is ambiguous: $(($repositories | ForEach-Object { "$($_.Org)/$($_.Name)" }) -join ', '). Specify -Org."
        return
    }
    $container = $repositories[0].Path
    $targets = @(Get-LocalRepositoryWorkingTree -Path $container -ErrorAction Stop)
    if ($PSCmdlet.ParameterSetName -eq 'Branch') {
        $targets = @($targets | Where-Object Branch -CEQ $Branch)
    } elseif ($PSCmdlet.ParameterSetName -eq 'Worktree') {
        $targetPath = if ([IO.Path]::IsPathRooted($Worktree)) { $Worktree } else { Join-Path $container $Worktree }
        $targets = @($targets | Where-Object { Test-WorktreePathEquals -Left $_.Path -Right $targetPath })
    } elseif ($targets.Count -gt 1) {
        $targets = @(Get-LocalRepositoryDefaultWorkingTree -WorkingTree $targets -ErrorAction Stop)
    }
    if ($targets.Count -eq 0) {
        Write-Error "No valid Git working tree matches repository '$($repositories[0].Org)/$Name' and the supplied selection."
        return
    }
    if ($targets.Count -gt 1) {
        Write-Error "Working tree selection is ambiguous: $(($targets.Path | Sort-Object) -join ', '). Specify an exact -Branch or -Worktree."
        return
    }
    if ($PSCmdlet.ShouldProcess($targets[0].Path, 'Set current location')) {
        Set-Location -LiteralPath $targets[0].Path -ErrorAction Stop
    }
}
