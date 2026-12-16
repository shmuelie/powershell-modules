class PSResourceRepositoryEntry {
    [string] $Name
    [string] $Uri
    [bool] $Trusted = $true
    [int] $Priority = 50
    [string] $ApiVersion = ''
}

<#
.SYNOPSIS
    Registers and verifies multiple PSResourceGet repositories in a single pass.

.DESCRIPTION
    Class-based DSC v3 resource that ensures multiple named
    Microsoft.PowerShell.PSResourceGet repositories are registered with their
    desired Uri, Trusted flag, Priority (0..100), and optional ApiVersion in a
    single PowerShell DSC adapter invocation. Queries
    Get-PSResourceRepository once per Get(), Test(), or Set() call, normalizes
    equivalent URIs (including UNC paths and file:// URIs), reports drifted or
    missing repository names in DriftedRepositories, short-circuits Set() when
    every repository is compliant, and registers, updates, or force-reregisters
    (on ApiVersion drift) only the drifted repositories.

.PROPERTY Name
    Logical identifier for this set of PSResourceGet repositories. This is the
    key property.

.PROPERTY Repositories
    Ordered list of PSResourceRepositoryEntry objects ({ Name, Uri, Trusted,
    Priority, ApiVersion }) to verify and manage.

.PROPERTY Configured
    Read-only. Reports whether every declared repository exists with all
    desired properties matching.

.PROPERTY DriftedRepositories
    Read-only. Ordered list of repository names from Repositories that are
    missing or out of compliance.

.EXAMPLE
    - name: Register PSResourceGet feeds
      type: Shmuelie.Dsc/PSResourceRepositoryList
      properties:
        Name: dev-repos
        Repositories:
          - Name: ContosoModules
            Uri: https://pkgs.example.invalid/nuget/v3/index.json
            Trusted: true
            Priority: 50
            ApiVersion: V3
#>
[DscResource()]
class PSResourceRepositoryList {
    [DscProperty(Key)]
    [string] $Name

    [DscProperty(Mandatory)]
    [PSResourceRepositoryEntry[]] $Repositories

    [DscProperty(NotConfigurable)]
    [bool] $Configured

    [DscProperty(NotConfigurable)]
    [string[]] $DriftedRepositories

    hidden [void] ValidateArguments() {
        if ([string]::IsNullOrWhiteSpace($this.Name)) {
            throw [System.ArgumentException]::new('Name must not be empty.', 'Name')
        }
        if ($null -eq $this.Repositories -or $this.Repositories.Count -eq 0) {
            throw [System.ArgumentException]::new('Repositories must contain at least one repository entry.', 'Repositories')
        }
        foreach ($entry in $this.Repositories) {
            if ($null -eq $entry) {
                throw [System.ArgumentException]::new('Repositories must not contain null entries.', 'Repositories')
            }
            if ([string]::IsNullOrWhiteSpace($entry.Name)) {
                throw [System.ArgumentException]::new('Each repository entry must specify a non-empty Name.', 'Repositories')
            }
            $null = ConvertTo-DscNormalizedRepositoryUri -Uri $entry.Uri
            if ($entry.Priority -lt 0 -or $entry.Priority -gt 100) {
                throw [System.ArgumentOutOfRangeException]::new('Priority', "Priority for repository '$($entry.Name)' must be between 0 and 100.")
            }
        }
    }

    hidden [object[]] GetDriftedPlan([object[]]$ExistingRepositories) {
        $byName = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($repo in @($ExistingRepositories)) {
            if ($null -ne $repo -and -not [string]::IsNullOrWhiteSpace([string]$repo.Name)) {
                $byName[[string]$repo.Name] = $repo
            }
        }

        $plan = [System.Collections.Generic.List[object]]::new()
        foreach ($entry in $this.Repositories) {
            $existing = $null
            $null = $byName.TryGetValue($entry.Name, [ref]$existing)
            if (-not (Test-DscPSResourceRepositoryMatch -Existing $existing -Uri $entry.Uri -Trusted $entry.Trusted -Priority $entry.Priority -ApiVersion $entry.ApiVersion)) {
                $plan.Add([pscustomobject]@{
                    Entry    = $entry
                    Existing = $existing
                })
            }
        }
        return $plan.ToArray()
    }

    [PSResourceRepositoryList] Get() {
        $this.ValidateArguments()
        $existing = @(Get-DscAllPSResourceRepositories)
        $drifted = $this.GetDriftedPlan($existing)
        return [PSResourceRepositoryList]@{
            Name                = $this.Name
            Repositories        = $this.Repositories
            Configured          = ($drifted.Count -eq 0)
            DriftedRepositories = [string[]]@($drifted | ForEach-Object { $_.Entry.Name })
        }
    }

    [bool] Test() {
        $this.ValidateArguments()
        $existing = @(Get-DscAllPSResourceRepositories)
        return ($this.GetDriftedPlan($existing).Count -eq 0)
    }

    [void] Set() {
        $this.ValidateArguments()
        $existing = @(Get-DscAllPSResourceRepositories)
        $drifted = $this.GetDriftedPlan($existing)
        if ($drifted.Count -eq 0) {
            return
        }

        foreach ($item in $drifted) {
            $entry = $item.Entry
            $current = $item.Existing
            if ($null -eq $current) {
                Register-DscPSResourceRepository -Name $entry.Name -Uri $entry.Uri -Trusted $entry.Trusted -Priority $entry.Priority -ApiVersion $entry.ApiVersion
                continue
            }
            $apiVersionDrifted = -not [string]::IsNullOrWhiteSpace($entry.ApiVersion) -and
                -not [string]::Equals([string]$current.ApiVersion, $entry.ApiVersion, [System.StringComparison]::OrdinalIgnoreCase)
            if ($apiVersionDrifted) {
                Register-DscPSResourceRepository -Name $entry.Name -Uri $entry.Uri -Trusted $entry.Trusted -Priority $entry.Priority -ApiVersion $entry.ApiVersion -Force
                continue
            }
            Set-DscPSResourceRepository -Name $entry.Name -Uri $entry.Uri -Trusted $entry.Trusted -Priority $entry.Priority
        }
    }
}
