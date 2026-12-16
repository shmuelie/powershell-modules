<#
.SYNOPSIS
    Registers and verifies a Microsoft.PowerShell.PSResourceGet repository.

.DESCRIPTION
    Class-based DSC v3 resource that ensures a named PSResourceGet repository
    is registered with the desired Uri, Trusted flag, Priority (0..100), and
    optional ApiVersion on PowerShell 7.4+.

    Normalizes equivalent URIs (such as UNC paths vs file:// URIs and trailing
    slashes) to avoid false drift. Registers missing repositories via
    Register-PSResourceRepository, updates drifted Uri/Trusted/Priority via
    Set-PSResourceRepository, and re-registers with -Force when ApiVersion
    drifts.

.PROPERTY Name
    The repository name. This is the key property.

.PROPERTY Uri
    The repository URI (https://, file://, local path, or UNC path).

.PROPERTY Trusted
    Whether the repository should be trusted. Defaults to $true.

.PROPERTY Priority
    Repository priority between 0 and 100. Defaults to 50.

.PROPERTY ApiVersion
    Optional PSResourceGet API version (for example, Local, V2, or V3).

.PROPERTY Configured
    Read-only. Reports whether the repository currently exists with all
    desired properties matching.

.EXAMPLE
    - name: Register internal PSResourceGet feed
      type: Shmuelie.Dsc/PSResourceRepository
      properties:
        Name: ContosoModules
        Uri: https://pkgs.example.invalid/nuget/v3/index.json
        Trusted: true
        Priority: 50
        ApiVersion: V3
#>
[DscResource()]
class PSResourceRepository {
    [DscProperty(Key)]
    [string] $Name

    [DscProperty(Mandatory)]
    [string] $Uri

    [DscProperty()]
    [bool] $Trusted = $true

    [DscProperty()]
    [int] $Priority = 50

    [DscProperty()]
    [string] $ApiVersion = ''

    [DscProperty(NotConfigurable)]
    [bool] $Configured

    hidden [void] ValidateArguments() {
        if ([string]::IsNullOrWhiteSpace($this.Name)) {
            throw [System.ArgumentException]::new('Repository Name must not be empty.', 'Name')
        }
        $null = ConvertTo-DscNormalizedRepositoryUri -Uri $this.Uri
        if ($this.Priority -lt 0 -or $this.Priority -gt 100) {
            throw [System.ArgumentOutOfRangeException]::new('Priority', 'Priority must be between 0 and 100.')
        }
    }

    hidden [bool] TestRepositoryMatch([object]$Existing) {
        if ($null -eq $Existing) {
            return $false
        }
        if ([string]::IsNullOrWhiteSpace([string]$Existing.Uri) -or
            -not (Test-DscRepositoryUriEqual -Actual ([string]$Existing.Uri) -Desired $this.Uri)) {
            return $false
        }
        if ([bool]$Existing.Trusted -ne $this.Trusted) {
            return $false
        }
        if ([int]$Existing.Priority -ne $this.Priority) {
            return $false
        }
        if (-not [string]::IsNullOrWhiteSpace($this.ApiVersion) -and
            -not [string]::Equals([string]$Existing.ApiVersion, $this.ApiVersion, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $false
        }
        return $true
    }

    [PSResourceRepository] Get() {
        $this.ValidateArguments()
        $existing = Get-DscPSResourceRepository -Name $this.Name
        if ($null -eq $existing) {
            return [PSResourceRepository]@{
                Name       = $this.Name
                Uri        = ''
                Trusted    = $false
                Priority   = 0
                ApiVersion = ''
                Configured = $false
            }
        }
        return [PSResourceRepository]@{
            Name       = [string]$existing.Name
            Uri        = [string]$existing.Uri
            Trusted    = [bool]$existing.Trusted
            Priority   = [int]$existing.Priority
            ApiVersion = [string]$existing.ApiVersion
            Configured = $this.TestRepositoryMatch($existing)
        }
    }

    [bool] Test() {
        $this.ValidateArguments()
        $existing = Get-DscPSResourceRepository -Name $this.Name
        return $this.TestRepositoryMatch($existing)
    }

    [void] Set() {
        $this.ValidateArguments()
        $existing = Get-DscPSResourceRepository -Name $this.Name
        if ($null -eq $existing) {
            Register-DscPSResourceRepository -Name $this.Name -Uri $this.Uri -Trusted $this.Trusted -Priority $this.Priority -ApiVersion $this.ApiVersion
            return
        }
        if ($this.TestRepositoryMatch($existing)) {
            return
        }
        $apiVersionDrifted = -not [string]::IsNullOrWhiteSpace($this.ApiVersion) -and
            -not [string]::Equals([string]$existing.ApiVersion, $this.ApiVersion, [System.StringComparison]::OrdinalIgnoreCase)
        if ($apiVersionDrifted) {
            Register-DscPSResourceRepository -Name $this.Name -Uri $this.Uri -Trusted $this.Trusted -Priority $this.Priority -ApiVersion $this.ApiVersion -Force
            return
        }
        Set-DscPSResourceRepository -Name $this.Name -Uri $this.Uri -Trusted $this.Trusted -Priority $this.Priority
    }
}
