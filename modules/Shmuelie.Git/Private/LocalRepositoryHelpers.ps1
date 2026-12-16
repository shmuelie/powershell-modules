class LocalRepositoryArgumentCompleter : System.Management.Automation.IArgumentCompleter {
    [System.Collections.Generic.IEnumerable[System.Management.Automation.CompletionResult]] CompleteArgument(
        [string]$commandName,
        [string]$parameterName,
        [string]$wordToComplete,
        [System.Management.Automation.Language.CommandAst]$commandAst,
        [System.Collections.IDictionary]$fakeBoundParameters
    ) {
        # An empty typed result suppresses PowerShell's unrelated filesystem fallback.
        $results = @(Get-LocalRepositoryCompletion -ParameterName $parameterName -WordToComplete $wordToComplete -CommandAst $commandAst -BoundParameters $fakeBoundParameters)
        return [System.Management.Automation.CompletionResult[]]$results
    }
}

function Get-LocalRepositoryDirectory {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [string]$Org
    )

    # Enumerate names instead of constructing wildcard paths. Do not follow
    # directory links while discovering repositories owned by this root.
    foreach ($ownerPath in [System.IO.Directory]::EnumerateDirectories($Root)) {
        $ownerName = [System.IO.Path]::GetFileName($ownerPath)
        if ($ownerName -eq '.git' -or ([System.IO.File]::GetAttributes($ownerPath) -band [System.IO.FileAttributes]::ReparsePoint)) { continue }
        if ($Org -and $ownerName -cne $Org) { continue }
        foreach ($repoPath in [System.IO.Directory]::EnumerateDirectories($ownerPath)) {
            $repoName = [System.IO.Path]::GetFileName($repoPath)
            if ($repoName -eq '.git' -or ([System.IO.File]::GetAttributes($repoPath) -band [System.IO.FileAttributes]::ReparsePoint)) { continue }
            [pscustomobject]@{ Org = $ownerName; Name = $repoName; Path = $repoPath }
        }
    }
}

function Get-LocalRepositoryWorkingTree {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    # Ambient repository overrides must not redirect validation to some other
    # repository. Overrides apply only to these read-only child processes.
    $environment = @{
        GIT_DIR = $null; GIT_WORK_TREE = $null; GIT_COMMON_DIR = $null
        GIT_INDEX_FILE = $null; GIT_OBJECT_DIRECTORY = $null
        GIT_ALTERNATE_OBJECT_DIRECTORIES = $null; GIT_NAMESPACE = $null
        GIT_CEILING_DIRECTORIES = $null; GIT_DISCOVERY_ACROSS_FILESYSTEM = $null
    }
    $pending = [Collections.Generic.Stack[string]]::new()
    $pending.Push($Path)
    while ($pending.Count) {
        $directory = $pending.Pop()
        $dotGit = [System.IO.Path]::Combine($directory, '.git')
        if ([System.IO.Directory]::Exists($dotGit) -or [System.IO.File]::Exists($dotGit)) {
            $inside = Invoke-GitProcess -Arguments @(
                '-C', $directory, 'rev-parse', '--is-inside-work-tree', '--show-prefix'
            ) -Environment $environment
            # Require the actual root, not a subdirectory discovered through a
            # broken marker or through an enclosing repository.
            if ($inside.ExitCode -eq 0 -and
                $inside.StandardOutput.Replace("`r`n", "`n") -ceq "true`n`n") {
                $head = Invoke-GitProcess -Arguments @(
                    '-C', $directory, 'symbolic-ref', '--quiet', 'HEAD'
                ) -Environment $environment
                if ($head.ExitCode -notin 0, 1) { continue }
                $ref = $head.StandardOutput.TrimEnd("`r", "`n")
                $branch = if ($head.ExitCode -eq 0 -and $ref.StartsWith('refs/heads/', [StringComparison]::Ordinal)) {
                    $ref.Substring('refs/heads/'.Length)
                } else { $null }
                [pscustomobject]@{ Path = $directory; Branch = $branch }
            }
            # A working tree (even an invalid one) is a discovery boundary.
            continue
        }
        # A bare repository is not a working tree or a branch-folder container.
        if ([System.IO.File]::Exists([System.IO.Path]::Combine($directory, 'HEAD')) -and
            [System.IO.Directory]::Exists([System.IO.Path]::Combine($directory, 'objects'))) { continue }
        foreach ($childPath in [System.IO.Directory]::EnumerateDirectories($directory)) {
            if ([System.IO.File]::GetAttributes($childPath) -band [System.IO.FileAttributes]::ReparsePoint) { continue }
            $pending.Push($childPath)
        }
    }
}

function Get-LocalRepositoryDefaultWorkingTree {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object[]]$WorkingTree)

    $environment = @{
        GIT_DIR = $null; GIT_WORK_TREE = $null; GIT_COMMON_DIR = $null
        GIT_INDEX_FILE = $null; GIT_OBJECT_DIRECTORY = $null
        GIT_ALTERNATE_OBJECT_DIRECTORIES = $null; GIT_NAMESPACE = $null
        GIT_CEILING_DIRECTORIES = $null; GIT_DISCOVERY_ACROSS_FILESYSTEM = $null
    }
    $list = Invoke-GitProcess -Arguments @(
        '-C', $WorkingTree[0].Path, 'worktree', 'list', '--porcelain', '-z'
    ) -Environment $environment
    if ($list.ExitCode -ne 0) { return $WorkingTree }

    $comparer = if ([System.IO.Path]::DirectorySeparatorChar -eq '\') {
        [System.StringComparer]::OrdinalIgnoreCase
    } else {
        [System.StringComparer]::Ordinal
    }
    $registeredPaths = [System.Collections.Generic.HashSet[string]]::new($comparer)
    $primaryPath = $null
    foreach ($token in $list.StandardOutput.Split([char]0)) {
        if ($token.StartsWith('worktree ', [StringComparison]::Ordinal)) {
            $wtPath = $token.Substring('worktree '.Length)
            if ($null -eq $primaryPath) { $primaryPath = $wtPath }
            $null = $registeredPaths.Add((ConvertTo-ComparableWorktreePath -Path $wtPath))
        }
    }
    if (-not $primaryPath) { return $WorkingTree }
    foreach ($tree in $WorkingTree) {
        if (-not $registeredPaths.Contains((ConvertTo-ComparableWorktreePath -Path $tree.Path))) {
            return $WorkingTree
        }
    }

    $head = Invoke-GitProcess -Arguments @(
        '-C', $WorkingTree[0].Path, 'symbolic-ref', '--quiet', 'refs/remotes/origin/HEAD'
    ) -Environment $environment
    if ($head.ExitCode -notin 0, 1) { return $WorkingTree }
    $ref = $head.StandardOutput.TrimEnd("`r", "`n")
    $remotePrefix = 'refs/remotes/origin/'
    if ($head.ExitCode -eq 0 -and $ref.StartsWith($remotePrefix, [StringComparison]::Ordinal)) {
        $branch = $ref.Substring($remotePrefix.Length)
        $default = @($WorkingTree | Where-Object Branch -CEQ $branch)
        if ($default.Count) { return $default }
    }
    $primary = @($WorkingTree | Where-Object {
        Test-WorktreePathEquals -Left $_.Path -Right $primaryPath
    })
    if ($primary.Count -eq 1) { return $primary }
    return $WorkingTree
}

function Get-LocalRepositoryCompletion {
    [CmdletBinding()]
    param(
        [string]$ParameterName,
        [string]$WordToComplete,
        [System.Management.Automation.Language.CommandAst]$CommandAst,
        [System.Collections.IDictionary]$BoundParameters
    )

    try {
        $binding = [System.Management.Automation.Language.StaticParameterBinder]::BindCommand($CommandAst)
        foreach ($failure in $binding.BindingExceptions.Values) {
            # A trailing selector is precisely where empty-prefix completion
            # is needed. Other binding errors must still fail closed.
            if ($failure.BindingException.ErrorId -ne 'MissingArgument' -or
                $failure.BindingException.ParameterName -ne $ParameterName) { return }
        }
        foreach ($parameter in 'Root', 'Org') {
            if ($binding.BoundParameters.ContainsKey($parameter) -and
                (-not $BoundParameters.Contains($parameter) -or
                 $BoundParameters[$parameter] -isnot [string] -or
                 -not $BoundParameters[$parameter])) { return }
        }
        $root = if ($BoundParameters.Contains('Root')) { $BoundParameters['Root'] } else { $env:SOURCE_REPOS }
        if (-not $root) { return }
        $resolved = Resolve-Path -LiteralPath $root -ErrorAction Ignore
        if (-not $resolved -or $resolved.Provider.Name -ne 'FileSystem' -or
            -not (Test-Path -LiteralPath $resolved.ProviderPath -PathType Container)) { return }
        $prefix = $WordToComplete
        if ($prefix.StartsWith("'")) { $prefix = $prefix.Trim("'").Replace("''", "'") }
        elseif ($prefix.StartsWith('"')) { $prefix = $prefix.Trim('"') }
        $org = $BoundParameters['Org']
        $comparison = [StringComparison]::Ordinal
        if ($ParameterName -eq 'Org') {
            $values = @(Get-ChildItem -LiteralPath $resolved.ProviderPath -Directory -Force -ErrorAction Stop |
                Where-Object { $_.Name -ne '.git' -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } |
                Select-Object -ExpandProperty Name)
        } elseif ($ParameterName -eq 'Name') {
            $qualified = $prefix.Contains('/')
            if ($qualified) {
                if ($org -or $prefix.Split('/').Count -ne 2) { return }
                $org = $prefix.Split('/')[0]
            }
            $values = @(Get-LocalRepositoryDirectory -Root $resolved.ProviderPath -Org $org -ErrorAction Stop |
                ForEach-Object { if ($qualified) { "$($_.Org)/$($_.Name)" } else { $_.Name } })
        } else {
            if (-not $BoundParameters.Contains('Name') -or
                $BoundParameters['Name'] -isnot [string] -or
                -not $BoundParameters['Name']) { return }
            $otherSelector = if ($ParameterName -eq 'Branch') { 'Worktree' } else { 'Branch' }
            if ($binding.BoundParameters.ContainsKey($otherSelector)) { return }
            $name = $BoundParameters['Name']
            if ($name.Contains('/')) {
                $parts = $name.Split('/')
                if ($org -or $parts.Count -ne 2) { return }
                $org, $name = $parts
            }
            foreach ($segment in @($name; if ($org) { $org })) {
                if (-not $segment -or $segment -in '.', '..' -or
                    $segment.IndexOfAny([char[]]"/\`0") -ge 0) { return }
            }
            $repositories = @(Get-LocalRepositoryDirectory -Root $resolved.ProviderPath -Org $org -ErrorAction Stop |
                Where-Object Name -CEQ $name)
            if ($repositories.Count -ne 1) { return }
            $container = $repositories[0].Path
            $trees = @(Get-LocalRepositoryWorkingTree -Path $container -ErrorAction Stop)
            if ($ParameterName -eq 'Branch') {
                $values = @($trees | Where-Object Branch | Select-Object -ExpandProperty Branch)
            } else {
                if ([IO.Path]::DirectorySeparatorChar -eq '\') {
                    $prefix = $prefix.Replace('/', '\')
                    $comparison = [StringComparison]::OrdinalIgnoreCase
                }
                if ($prefix.StartsWith('.' + [IO.Path]::DirectorySeparatorChar, [StringComparison]::Ordinal)) {
                    $prefix = $prefix.Substring(2)
                }
                $absolute = [IO.Path]::IsPathRooted($prefix)
                $values = @($trees | ForEach-Object {
                    if ($absolute) { $_.Path }
                    else { [IO.Path]::GetRelativePath($container, $_.Path) }
                })
            }
        }
        foreach ($value in $values | Sort-Object -Unique -CaseSensitive) {
            if ($value.StartsWith($prefix, $comparison)) {
                [System.Management.Automation.CompletionResult]::new(
                    "'" + $value.Replace("'", "''") + "'", $value, 'ParameterValue', $value)
            }
        }
    } catch {
        # Completion is best-effort, but never fall back to another root/org.
        return
    }
}
