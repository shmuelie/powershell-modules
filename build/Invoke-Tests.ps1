<#
.SYNOPSIS
    Run the repository's Pester unit test suite.
.DESCRIPTION
    Ensures stable Pester >=6.2.0 and <7.0.0 is available, discovers every
    *.Tests.ps1 under tests/, runs them, and fails (non-zero exit / terminating
    error) if any test fails. Complements build/Test-Modules.ps1, which covers
    build/import, docs, changelog, and version-consistency validation.

    The suite targets Pester 6.2's strict parameter-filtered mock behavior.
    Prereleases and higher major versions are excluded until explicitly adopted.
.PARAMETER Path
    Optional path or list of paths to specific test files or directories.
    Defaults to tests/.
.PARAMETER ExcludePath
    Optional test file names or paths to exclude when expanding test files from
    Path.
.PARAMETER ShardIndex
    Optional 1-based shard index when partitioning discovered top-level Describe
    blocks across ShardCount shards. Must be paired with ShardCount.
.PARAMETER ShardCount
    Optional total number of shards when partitioning discovered top-level
    Describe blocks. Must be paired with ShardIndex.
.EXAMPLE
    ./build/Invoke-Tests.ps1
    Runs the full suite.
.EXAMPLE
    ./build/Invoke-Tests.ps1 -Path tests/Shmuelie.Git.Tests.ps1
    Runs a single test file.
.EXAMPLE
    ./build/Invoke-Tests.ps1 -Path tests/Shmuelie.Git.Tests.ps1 -ShardIndex 1 -ShardCount 4
    Runs shard 1 of 4 balanced across top-level Describe blocks.
#>
[CmdletBinding()]
param(
    [string[]]$Path,

    [string[]]$ExcludePath,

    [int]$ShardIndex = 0,

    [int]$ShardCount = 0
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path $PSScriptRoot -Parent
if (-not $Path -or $Path.Count -eq 0) {
    $Path = @(Join-Path $repoRoot 'tests')
}

if (($ShardIndex -ne 0) -xor ($ShardCount -ne 0)) {
    throw 'Specify both -ShardIndex and -ShardCount together.'
}
if ($ShardCount -lt 0 -or $ShardIndex -lt 0) {
    throw 'ShardIndex and ShardCount must be positive integers.'
}
if ($ShardCount -gt 0 -and ($ShardIndex -lt 1 -or $ShardIndex -gt $ShardCount)) {
    throw "ShardIndex ($ShardIndex) must be between 1 and ShardCount ($ShardCount)."
}

function Get-PesterModule {
    Get-Module -ListAvailable -Name Pester |
        Where-Object {
            $_.Version -ge [version]'6.2.0' -and $_.Version -lt [version]'7.0.0' -and
            -not $_.PrivateData.PSData.Prerelease
        } |
        Sort-Object Version -Descending |
        Select-Object -First 1
}

function Get-PesterBlockTestCount {
    param([Parameter(Mandatory)]$Block)

    $count = @($Block.Tests).Count
    foreach ($child in @($Block.Blocks)) {
        $count += Get-PesterBlockTestCount -Block $child
    }
    return $count
}

function Select-PesterShardLineFilter {
    param(
        [Parameter(Mandatory)]$Discovery,
        [Parameter(Mandatory)][int]$Index,
        [Parameter(Mandatory)][int]$Count
    )

    $topLevelBlocks = @($Discovery.Containers | ForEach-Object { $_.Blocks })
    if ($topLevelBlocks.Count -eq 0) {
        return @()
    }

    # Group by File:StartLine so -ForEach Describe expansions stay together on
    # the exact same shard and are never duplicated or omitted.
    $groups = @(
        $topLevelBlocks |
            Group-Object { "$($_.ScriptBlock.File):$($_.StartLine)" } |
            ForEach-Object {
                $testTotal = 0
                foreach ($block in $_.Group) {
                    $testTotal += Get-PesterBlockTestCount -Block $block
                }
                [pscustomobject]@{
                    LineKey   = $_.Name
                    File      = [string]$_.Group[0].ScriptBlock.File
                    StartLine = [int]$_.Group[0].StartLine
                    Tests     = $testTotal
                }
            } |
            Sort-Object @{ Expression = 'Tests'; Descending = $true }, File, StartLine
    )

    $shards = @(
        for ($i = 1; $i -le $Count; $i++) {
            [pscustomobject]@{
                Index = $i
                Tests = 0
                Lines = [System.Collections.Generic.List[string]]::new()
            }
        }
    )

    foreach ($group in $groups) {
        $target = $shards | Sort-Object Tests, Index | Select-Object -First 1
        $target.Lines.Add($group.LineKey)
        $target.Tests += $group.Tests
    }

    return @($shards[$Index - 1].Lines)
}

$runPaths = $Path
if ($ExcludePath -and $ExcludePath.Count -gt 0) {
    $excludedNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $excludedFullPaths = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($entry in $ExcludePath) {
        if ([string]::IsNullOrWhiteSpace($entry)) { continue }
        $null = $excludedNames.Add([System.IO.Path]::GetFileName($entry))
        if (Test-Path -LiteralPath $entry) {
            $null = $excludedFullPaths.Add([System.IO.Path]::GetFullPath($entry))
        }
    }

    $expanded = [System.Collections.Generic.List[string]]::new()
    foreach ($candidate in $Path) {
        if (Test-Path -LiteralPath $candidate -PathType Container) {
            foreach ($file in (Get-ChildItem -LiteralPath $candidate -Filter '*.Tests.ps1' -File | Sort-Object Name)) {
                if (-not $excludedNames.Contains($file.Name) -and -not $excludedFullPaths.Contains($file.FullName)) {
                    $expanded.Add($file.FullName)
                }
            }
        } else {
            $fileName = [System.IO.Path]::GetFileName($candidate)
            $full = if (Test-Path -LiteralPath $candidate) { [System.IO.Path]::GetFullPath($candidate) } else { $candidate }
            if (-not $excludedNames.Contains($fileName) -and -not $excludedFullPaths.Contains($full)) {
                $expanded.Add($candidate)
            }
        }
    }
    if ($expanded.Count -eq 0) {
        throw 'No test files remained after applying -ExcludePath.'
    }
    $runPaths = @($expanded)
}

$pester = Get-PesterModule
if (-not $pester) {
    Write-Information 'Stable Pester >=6.2.0 and <7.0.0 not found; installing from PSGallery...' -InformationAction Continue
    # Install-Module has an inclusive upper bound; cover every valid 6.x version.
    $maximumVersion = [version]::new(6, [int]::MaxValue, [int]::MaxValue, [int]::MaxValue)
    Install-Module Pester -MinimumVersion 6.2.0 -MaximumVersion $maximumVersion -Scope CurrentUser -Force
    $pester = Get-PesterModule
}
if (-not $pester) {
    throw 'Unable to locate or install stable Pester >=6.2.0 and <7.0.0.'
}

Import-Module $pester.Path -Force
Write-Information "Using Pester $($pester.Version)" -InformationAction Continue

$selectedLines = $null
if ($ShardCount -gt 0) {
    $discoveryConfig = New-PesterConfiguration
    $discoveryConfig.Run.Path = $runPaths
    $discoveryConfig.Run.SkipRun = $true
    $discoveryConfig.Run.PassThru = $true
    $discoveryConfig.Output.Verbosity = 'None'
    $discovery = Invoke-Pester -Configuration $discoveryConfig
    $selectedLines = @(Select-PesterShardLineFilter -Discovery $discovery -Index $ShardIndex -Count $ShardCount)
    if ($selectedLines.Count -eq 0) {
        Write-Information "Shard $ShardIndex/$ShardCount has no assigned test blocks; skipping run." -InformationAction Continue
        return
    }
    Write-Information "Running shard $ShardIndex/$ShardCount ($($selectedLines.Count) Describe block group(s))" -InformationAction Continue
}

$config = New-PesterConfiguration
$config.Run.Path = $runPaths
$config.Run.Throw = $true
$config.Output.Verbosity = 'Detailed'
$config.TestResult.Enabled = $false
if ($null -ne $selectedLines) {
    $config.Filter.Line = $selectedLines
}

Invoke-Pester -Configuration $config
