class NuGetSourceEntry {
    [string] $Name
    [string] $Source = ''
    [string] $UrlPattern = ''
    [bool] $Enabled = $true
}

<#
.SYNOPSIS
    Adds, enables, or disables multiple NuGet package sources in a single pass.

.DESCRIPTION
    Class-based DSC v3 resource that manages multiple NuGet package sources
    using 'dotnet nuget'. Queries 'dotnet nuget list source --format Detailed'
    once per Get(), Test(), or Set() call, evaluates all declared entries
    (including UrlPattern matching and same-name URL conflict checks), reports
    missing or drifted source names in DriftedSources, short-circuits Set()
    when all entries are compliant, and mutates only the drifted entries.

.PROPERTY Name
    Logical identifier for this set of NuGet sources. This is the key property.

.PROPERTY Sources
    Ordered list of NuGetSourceEntry objects ({ Name, Source, UrlPattern,
    Enabled }) to verify and manage.

.PROPERTY InSync
    Read-only. Reports whether every declared NuGet source entry is compliant.

.PROPERTY DriftedSources
    Read-only. Ordered list of source names from Sources that are missing or
    out of compliance.

.EXAMPLE
    - name: Configure NuGet sources
      type: Shmuelie.Dsc/NuGetSourceList
      properties:
        Name: dev-feeds
        Sources:
          - Name: nuget.org
            Enabled: false
          - Name: ContosoFeed
            Source: https://pkgs.example.invalid/nuget/v3/index.json
            Enabled: true
#>
[DscResource()]
class NuGetSourceList {
    [DscProperty(Key)]
    [string] $Name

    [DscProperty(Mandatory)]
    [NuGetSourceEntry[]] $Sources

    [DscProperty(NotConfigurable)]
    [bool] $InSync

    [DscProperty(NotConfigurable)]
    [string[]] $DriftedSources

    hidden [void] ValidateArguments() {
        if ([string]::IsNullOrWhiteSpace($this.Name)) {
            throw [System.ArgumentException]::new('Name must not be empty.', 'Name')
        }
        if ($null -eq $this.Sources -or $this.Sources.Count -eq 0) {
            throw [System.ArgumentException]::new('Sources must contain at least one NuGet source entry.', 'Sources')
        }
        foreach ($entry in $this.Sources) {
            if ($null -eq $entry) {
                throw [System.ArgumentException]::new('Sources must not contain null entries.', 'Sources')
            }
            if ([string]::IsNullOrWhiteSpace($entry.Name)) {
                throw [System.ArgumentException]::new('Each NuGet source entry must specify a non-empty Name.', 'Sources')
            }
            if (-not [string]::IsNullOrWhiteSpace($entry.UrlPattern)) {
                try {
                    $null = [regex]::new($entry.UrlPattern)
                } catch {
                    throw [System.ArgumentException]::new("Invalid UrlPattern regular expression '$($entry.UrlPattern)' for NuGet source '$($entry.Name)': $($_.Exception.Message)", 'Sources', $_.Exception)
                }
            }
        }
    }

    hidden [object[]] GetDriftedPlan([object[]]$ExistingSources) {
        $plan = [System.Collections.Generic.List[object]]::new()
        foreach ($entry in $this.Sources) {
            $match = Resolve-DscNuGetSourceFromList -Sources $ExistingSources -Name $entry.Name -UrlPattern $entry.UrlPattern
            if ($null -ne $match -and
                $match.MatchedBy -eq 'Name' -and
                $entry.Enabled -and
                -not [string]::IsNullOrWhiteSpace($entry.Source) -and
                -not [string]::IsNullOrWhiteSpace($match.Url) -and
                -not (Test-DscNuGetSourceUrlEqual -Actual $match.Url -Desired $entry.Source)) {
                throw [System.InvalidOperationException]::new(
                    "NuGet source '$($entry.Name)' is already registered with conflicting URL '$($match.Url)' (expected '$($entry.Source)')."
                )
            }

            $isCompliant = if ($null -eq $match) {
                (-not $entry.Enabled)
            } else {
                ($match.Enabled -eq $entry.Enabled)
            }

            if (-not $isCompliant) {
                $plan.Add([pscustomobject]@{
                    Entry = $entry
                    Match = $match
                })
            }
        }
        return $plan.ToArray()
    }

    [NuGetSourceList] Get() {
        $this.ValidateArguments()
        $existing = $null
        try {
            $existing = @(Get-DscNuGetSources)
        } catch {
            if (Test-DscCliNotFoundError -ErrorRecord $_) {
                return [NuGetSourceList]@{
                    Name           = $this.Name
                    Sources        = $this.Sources
                    InSync         = $false
                    DriftedSources = [string[]]@($this.Sources | ForEach-Object { $_.Name })
                }
            }
            throw
        }
        $drifted = $this.GetDriftedPlan($existing)
        return [NuGetSourceList]@{
            Name           = $this.Name
            Sources        = $this.Sources
            InSync         = ($drifted.Count -eq 0)
            DriftedSources = [string[]]@($drifted | ForEach-Object { $_.Entry.Name })
        }
    }

    [bool] Test() {
        $this.ValidateArguments()
        $existing = $null
        try {
            $existing = @(Get-DscNuGetSources)
        } catch {
            if (Test-DscCliNotFoundError -ErrorRecord $_) {
                return $false
            }
            throw
        }
        return ($this.GetDriftedPlan($existing).Count -eq 0)
    }

    [void] Set() {
        $this.ValidateArguments()
        $existing = @(Get-DscNuGetSources)
        $drifted = $this.GetDriftedPlan($existing)
        if ($drifted.Count -eq 0) {
            return
        }

        foreach ($item in $drifted) {
            $entry = $item.Entry
            $match = $item.Match
            if ($entry.Enabled) {
                if ($null -ne $match) {
                    Assert-DscSafeArgument -Value $match.Name -Name 'Name'
                    $result = Invoke-DscDotNet -Arguments @('nuget', 'enable', 'source', $match.Name)
                    if ($result.ExitCode -ne 0) {
                        throw "Failed to enable NuGet source '$($match.Name)': $($result.Output -join '; ')"
                    }
                } else {
                    if ([string]::IsNullOrWhiteSpace($entry.Source)) {
                        throw "Source URL is required to add missing NuGet source '$($entry.Name)'."
                    }
                    Assert-DscSafeArgument -Value $entry.Name -Name 'Name'
                    Assert-DscSafeArgument -Value $entry.Source -Name 'Source'
                    $result = Invoke-DscDotNet -Arguments @('nuget', 'add', 'source', $entry.Source, '--name', $entry.Name)
                    if ($result.ExitCode -ne 0) {
                        throw "Failed to add NuGet source '$($entry.Name)': $($result.Output -join '; ')"
                    }
                }
            } elseif ($null -ne $match -and $match.Enabled) {
                Assert-DscSafeArgument -Value $match.Name -Name 'Name'
                $result = Invoke-DscDotNet -Arguments @('nuget', 'disable', 'source', $match.Name)
                if ($result.ExitCode -ne 0) {
                    throw "Failed to disable NuGet source '$($match.Name)': $($result.Output -join '; ')"
                }
            }
        }
    }
}
