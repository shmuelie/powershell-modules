function Expand-PSResourcePattern {
    [CmdletBinding()]
    param(
        [string[]]$Pattern
    )

    foreach ($entry in $Pattern) {
        foreach ($part in ($entry -split ',')) {
            $trimmed = $part.Trim()
            if ($trimmed) { $trimmed }
        }
    }
}

function Test-PSResourcePattern {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Value,

        [string[]]$Pattern
    )

    if (-not $Pattern -or $Pattern.Count -eq 0) { return $true }
    foreach ($item in $Pattern) {
        if ($Value -like $item) { return $true }
    }
    return $false
}

function Get-PSResourceMetadata {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Directory
    )

    $metadataPath = Join-Path $Directory 'PSGetModuleInfo.xml'
    if (-not (Test-Path -LiteralPath $metadataPath -PathType Leaf)) {
        return $null
    }

    try {
        Import-Clixml -LiteralPath $metadataPath -ErrorAction Stop
    }
    catch {
        Write-Verbose "Could not read PSResourceGet metadata from '$metadataPath': $_"
        return $null
    }
}

function ConvertTo-PSResourceVersion {
    [CmdletBinding()]
    param(
        [PSObject]$Resource,

        [string]$FallbackVersion
    )

    $prerelease = [string]$Resource.Prerelease
    if (-not $prerelease) { $prerelease = [string]$Resource.AdditionalMetadata.Prerelease }
    $isPrerelease = $prerelease -or
        [string]$Resource.IsPrerelease -eq 'true' -or
        [string]$Resource.AdditionalMetadata.IsPrerelease -eq 'true'

    foreach ($text in @(
        [string]$Resource.AdditionalMetadata.NormalizedVersion
        [string]$Resource.NormalizedVersion
        [string]$Resource.Version
        $FallbackVersion
    )) {
        if (-not $text) { continue }

        # PSResourceInfo splits Version and Prerelease; serialized metadata may
        # instead carry the complete version in Version or NormalizedVersion.
        if ($prerelease -and ($text -split '\+', 2)[0] -notmatch '-') {
            $parts = $text -split '\+', 2
            $text = "$($parts[0])-$prerelease"
            if ($parts.Count -gt 1) { $text += "+$($parts[1])" }
        }

        if ($text -notmatch '^(?<Core>[0-9]+(?:\.[0-9]+){1,3})(?:-(?<Label>[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$') {
            Write-Verbose "Could not parse PSResource version '$text'."
            continue
        }
        $label = $Matches.Label
        $core = $null
        if (-not [version]::TryParse($Matches.Core, [ref]$core)) {
            Write-Verbose "Could not parse PSResource numeric version '$text'."
            continue
        }
        if ($isPrerelease -and -not $label) {
            Write-Verbose "PSResource version '$text' is marked prerelease but has no prerelease label."
            continue
        }

        [PSCustomObject]@{
            Version        = $text
            NumericVersion = [version]::new($core.Major, $core.Minor, [Math]::Max(0, $core.Build), [Math]::Max(0, $core.Revision))
            Prerelease     = [string]$label
            IsPrerelease   = [bool]$label
        }
        return
    }
}

function Compare-PSResourceVersion {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [PSObject]$Left,

        [Parameter(Mandatory)]
        [PSObject]$Right
    )

    $comparison = $Left.NumericVersion.CompareTo($Right.NumericVersion)
    if ($comparison -ne 0) { return $comparison }
    if (-not $Left.IsPrerelease) {
        if ($Right.IsPrerelease) { return 1 }
        return 0
    }
    if (-not $Right.IsPrerelease) { return -1 }

    $leftLabels = $Left.Prerelease.Split('.')
    $rightLabels = $Right.Prerelease.Split('.')
    for ($index = 0; $index -lt [Math]::Min($leftLabels.Count, $rightLabels.Count); $index++) {
        $leftLabel = $leftLabels[$index]
        $rightLabel = $rightLabels[$index]
        $leftNumeric = $leftLabel -match '^[0-9]+$'
        $rightNumeric = $rightLabel -match '^[0-9]+$'
        if ($leftNumeric -and $rightNumeric) {
            # Numeric identifiers are unbounded in SemVer, not Int32 values.
            $comparison = ([System.Numerics.BigInteger]::Parse($leftLabel)).CompareTo(
                [System.Numerics.BigInteger]::Parse($rightLabel))
        }
        elseif ($leftNumeric) { return -1 }
        elseif ($rightNumeric) { return 1 }
        else {
            $comparison = [StringComparer]::OrdinalIgnoreCase.Compare($leftLabel, $rightLabel)
        }
        if ($comparison -ne 0) { return $comparison }
    }
    return $leftLabels.Count.CompareTo($rightLabels.Count)
}

function Get-InstalledPSResourceInfoInPath {
    <#
    .SYNOPSIS
        Gets the highest installed version and repository provenance for a module.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [string]$Name
    )

    $moduleRoot = Join-Path $Path $Name
    if (-not (Test-Path -LiteralPath $moduleRoot -PathType Container)) {
        return $null
    }

    $candidates = [System.Collections.Generic.List[PSObject]]::new()

    foreach ($versionDirectory in Get-ChildItem -LiteralPath $moduleRoot -Directory -ErrorAction SilentlyContinue) {
        $manifestPath = Join-Path $versionDirectory.FullName "$Name.psd1"
        if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { continue }

        $metadata = Get-PSResourceMetadata -Directory $versionDirectory.FullName
        $version = ConvertTo-PSResourceVersion -Resource $metadata
        $directoryVersion = $null
        if ($null -eq $version) {
            $directoryVersion = ConvertTo-PSResourceVersion -Resource $metadata -FallbackVersion $versionDirectory.Name
            # XML can store just a prerelease label alongside a numeric directory.
            if ($directoryVersion -and $directoryVersion.IsPrerelease) { $version = $directoryVersion }
        }

        if ($null -eq $version) {
            try {
                $manifest = Import-PowerShellDataFile -LiteralPath $manifestPath -ErrorAction Stop
                $version = ConvertTo-PSResourceVersion -Resource ([PSCustomObject]@{
                    Version      = $manifest.ModuleVersion
                    Prerelease   = $manifest.PrivateData.PSData.Prerelease
                    IsPrerelease = ([string]$metadata.IsPrerelease -eq 'true' -or
                        [string]$metadata.AdditionalMetadata.IsPrerelease -eq 'true')
                })
            }
            catch {
                Write-Verbose "Could not read module version from '$manifestPath': $_"
            }
        }
        # A stable directory fallback must not mask a readable manifest's label.
        if ($null -eq $version) { $version = $directoryVersion }
        if ($null -eq $version) {
            Write-Warning "Could not determine module version from '$versionDirectory' or '$manifestPath'; skipping this version."
            continue
        }

        $candidates.Add([PSCustomObject]@{
            Name                     = $Name
            Version                  = $version.Version
            NumericVersion           = $version.NumericVersion
            Prerelease               = $version.Prerelease
            IsPrerelease             = $version.IsPrerelease
            Repository               = $metadata.Repository
            RepositorySourceLocation = $metadata.RepositorySourceLocation
            ManifestPath             = $manifestPath
        })
    }

    $directManifest = Join-Path $moduleRoot "$Name.psd1"
    if (Test-Path -LiteralPath $directManifest -PathType Leaf) {
        $metadata = Get-PSResourceMetadata -Directory $moduleRoot
        $version = ConvertTo-PSResourceVersion -Resource $metadata
        if ($null -eq $version) {
            try {
                $manifest = Import-PowerShellDataFile -LiteralPath $directManifest -ErrorAction Stop
                $version = ConvertTo-PSResourceVersion -Resource ([PSCustomObject]@{
                    Version      = $manifest.ModuleVersion
                    Prerelease   = $manifest.PrivateData.PSData.Prerelease
                    IsPrerelease = ([string]$metadata.IsPrerelease -eq 'true' -or
                        [string]$metadata.AdditionalMetadata.IsPrerelease -eq 'true')
                })
            }
            catch {
                Write-Verbose "Could not read module version from '$directManifest': $_"
            }
        }
        if ($null -ne $version) {
            $candidates.Add([PSCustomObject]@{
                Name                     = $Name
                Version                  = $version.Version
                NumericVersion           = $version.NumericVersion
                Prerelease               = $version.Prerelease
                IsPrerelease             = $version.IsPrerelease
                Repository               = $metadata.Repository
                RepositorySourceLocation = $metadata.RepositorySourceLocation
                ManifestPath             = $directManifest
            })
        }
        else {
            Write-Warning "Could not determine module version from '$directManifest'; skipping this version."
        }
    }

    $highest = $null
    $recorded = $null
    foreach ($candidate in $candidates) {
        if ($null -eq $highest -or (Compare-PSResourceVersion $candidate $highest) -gt 0) {
            $highest = $candidate
        }
        if ($candidate.Repository -or $candidate.RepositorySourceLocation) {
            if ($null -eq $recorded -or (Compare-PSResourceVersion $candidate $recorded) -gt 0) {
                $recorded = $candidate
            }
        }
    }
    if ($null -eq $highest) { return $null }
    if (-not $highest.Repository -and -not $highest.RepositorySourceLocation -and $recorded) {
        $highest.Repository = $recorded.Repository
        $highest.RepositorySourceLocation = $recorded.RepositorySourceLocation
    }

    return $highest
}

function Get-InstalledPSResourceInPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [string[]]$Name,

        [string[]]$Exclude
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        return
    }

    $namePatterns = @(Expand-PSResourcePattern $Name)
    $excludePatterns = @(Expand-PSResourcePattern $Exclude)

    Get-ChildItem -LiteralPath $Path -Directory -ErrorAction SilentlyContinue |
        ForEach-Object {
            $resourceName = $_.Name
            if (-not (Test-PSResourcePattern -Value $resourceName -Pattern $namePatterns)) { return }
            if ($excludePatterns.Count -gt 0 -and
                (Test-PSResourcePattern -Value $resourceName -Pattern $excludePatterns)) {
                return
            }

            Get-InstalledPSResourceInfoInPath -Path $Path -Name $resourceName
        } |
        Where-Object { $null -ne $_ } |
        Sort-Object Name
}

function Resolve-PSResourceRepository {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [PSObject]$Resource,

        [string]$Repository = 'PSGallery',

        [switch]$Override,

        [switch]$FailOnLookupError,

        [System.Management.Automation.PSCmdlet]$Cmdlet
    )

    if ($Override) { return $Repository }
    if ($Resource.Repository) { return [string]$Resource.Repository }

    if ($Resource.RepositorySourceLocation) {
        $lookupException = $null
        try {
            $source = ([string]$Resource.RepositorySourceLocation).TrimEnd('/')
            $match = Get-PSResourceRepository -ErrorAction Stop |
                Where-Object { "$($_.Uri)".TrimEnd('/') -eq $source } |
                Select-Object -First 1
            if ($match) { return [string]$match.Name }
        }
        catch {
            $lookupException = $_.Exception
            Write-Verbose "Could not resolve repository source '$($Resource.RepositorySourceLocation)': $_"
        }

        $message = "Could not resolve recorded repository source '$($Resource.RepositorySourceLocation)' for '$($Resource.Name)'; skipping instead of falling back to '$Repository'."
        if ($FailOnLookupError -and $Cmdlet) {
            if ($null -eq $lookupException) {
                $lookupException = [System.Management.Automation.ItemNotFoundException]::new($message)
            }
            $errorRecord = [System.Management.Automation.ErrorRecord]::new(
                $lookupException,
                'PSResourceRepositoryResolveFailed',
                [System.Management.Automation.ErrorCategory]::ObjectNotFound,
                $Resource.Name
            )
            $Cmdlet.WriteError($errorRecord)
        }
        else {
            Write-Warning $message
        }
        return $null
    }

    return $Repository
}
