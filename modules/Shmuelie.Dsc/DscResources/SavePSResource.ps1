<#
.SYNOPSIS
    Saves a PowerShell module to a local path using Save-PSResource.

.DESCRIPTION
    DSC resource that ensures a PowerShell module is saved (not installed) to a
    specified directory. Tests for a readable, correctly named manifest with a
    valid ModuleVersion and any declared root module and local startup files.
    Accepts a flat module directory or at least one matching version directory.
    Presence checks read data only; they do not import candidate module code or
    resolve dependencies, and do not prove runtime compatibility.
    Uses Save-PSResource with -TrustRepository, -IncludeXml, -AcceptLicense, and
    -SkipDependencyCheck so it runs non-interactively.

    Depends only on the public Microsoft.PowerShell.PSResourceGet module (which
    ships with PowerShell 7.4+).

.PROPERTY Name
    The name of the PowerShell module to save. This is the key property.

.PROPERTY Path
    The directory to save the module into (e.g. a local modules directory).

.PROPERTY Repository
    The PSResourceRepository to save from. Defaults to 'PSGallery'.

.PROPERTY Version
    Optional specific version to save. When set, Test() checks only that exact
    subfolder and requires its manifest version to match. Set() passes the value
    unchanged to Save-PSResource -Version; Test() does not resolve version ranges.

.PROPERTY Installed
    Read-only. Reports whether the saved module layout passes the read-only
    presence check (and matches the version directory, if specified).

.EXAMPLE
    - name: Save Pester
      type: Shmuelie.Dsc/SavePSResource
      properties:
        Name: Pester
        Path: C:\Modules
#>
[DscResource()]
class SavePSResource {
    [DscProperty(Key)]
    [string] $Name

    [DscProperty(Mandatory)]
    [string] $Path

    [DscProperty()]
    [string] $Repository = 'PSGallery'

    [DscProperty()]
    [string] $Version = ''

    [DscProperty(NotConfigurable)]
    [bool] $Installed

    [SavePSResource] Get() {
        $state = [SavePSResource]@{
            Name       = $this.Name
            Path       = $this.Path
            Repository = $this.Repository
            Version    = $this.Version
        }
        $state.Installed = $this.Test()
        return $state
    }

    [bool] Test() {
        $modulePath = Join-Path $this.Path $this.Name
        if (-not (Test-Path -LiteralPath $modulePath -PathType Container -ErrorAction Stop)) {
            return $false
        }
        if ($this.Version) {
            return (Test-DscSavedModule -Directory (Join-Path $modulePath $this.Version) -Name $this.Name -Version $this.Version)
        }
        if (Test-DscSavedModule -Directory $modulePath -Name $this.Name) {
            return $true
        }
        foreach ($directory in Get-ChildItem -LiteralPath $modulePath -Directory -ErrorAction Stop) {
            if (Test-DscSavedModule -Directory $directory.FullName -Name $this.Name -Version $directory.Name) {
                return $true
            }
        }
        return $false
    }

    [void] Set() {
        if ($this.Test()) {
            return
        }
        $params = @{
            Name                = $this.Name
            Path                = $this.Path
            Repository          = $this.Repository
            TrustRepository     = $true
            IncludeXml          = $true
            AcceptLicense       = $true
            SkipDependencyCheck = $true
        }
        if ($this.Version) {
            $params['Version'] = $this.Version
        }
        Save-PSResource @params
    }
}
