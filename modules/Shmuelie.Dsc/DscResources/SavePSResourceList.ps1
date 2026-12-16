<#
.SYNOPSIS
    Saves multiple PowerShell modules to a local path using Save-PSResource.

.DESCRIPTION
    Class-based DSC v3 resource that ensures an ordered list of PowerShell
    modules is saved into a single Path from a single Repository in one
    PowerShell DSC adapter invocation. Uses the same read-only manifest and
    layout presence checks as SavePSResource, reports missing modules in
    MissingModules, short-circuits Set() when all declared modules are already
    present, and installs only the missing subset in declared order via
    Save-PSResource (-TrustRepository, -IncludeXml, -AcceptLicense,
    -SkipDependencyCheck).

    A scalar Version is rejected when multiple module names are specified; use
    SavePSResource for individually version-pinned modules.

.PROPERTY Path
    The directory to save modules into. Part of the composite key.

.PROPERTY Repository
    The PSResourceRepository to save from. Defaults to 'PSGallery'. Part of the
    composite key.

.PROPERTY Names
    Ordered list of PowerShell module names to save.

.PROPERTY Version
    Optional specific version when Names contains a single module. Rejected when
    multiple module names are supplied.

.PROPERTY Installed
    Read-only. Reports whether every module in Names passes the read-only
    presence check.

.PROPERTY MissingModules
    Read-only. Ordered list of module names from Names that are currently
    missing or invalid under Path.

.EXAMPLE
    - name: Save developer PowerShell modules
      type: Shmuelie.Dsc/SavePSResourceList
      properties:
        Path: C:\Modules
        Repository: PSGallery
        Names:
          - Pester
          - PSScriptAnalyzer
#>
[DscResource()]
class SavePSResourceList {
    [DscProperty(Key)]
    [string] $Path

    [DscProperty(Key)]
    [string] $Repository = 'PSGallery'

    [DscProperty(Mandatory)]
    [string[]] $Names

    [DscProperty()]
    [string] $Version = ''

    [DscProperty(NotConfigurable)]
    [bool] $Installed

    [DscProperty(NotConfigurable)]
    [string[]] $MissingModules

    hidden [void] ValidateArguments() {
        $null = Resolve-DscFileSystemPath -Path $this.Path -Name 'Path'
        if ([string]::IsNullOrWhiteSpace($this.Repository)) {
            throw [System.ArgumentException]::new('Repository must not be empty.', 'Repository')
        }
        if ($null -eq $this.Names -or $this.Names.Count -eq 0) {
            throw [System.ArgumentException]::new('Names must contain at least one module name.', 'Names')
        }
        foreach ($moduleName in $this.Names) {
            if ([string]::IsNullOrWhiteSpace($moduleName)) {
                throw [System.ArgumentException]::new('Each module name in Names must not be empty.', 'Names')
            }
        }
        if (-not [string]::IsNullOrWhiteSpace($this.Version) -and $this.Names.Count -gt 1) {
            throw [System.ArgumentException]::new(
                'Version cannot be specified when saving multiple modules in SavePSResourceList; use SavePSResource for version-pinned modules.',
                'Version'
            )
        }
    }

    hidden [string[]] GetMissingModules() {
        $missing = [System.Collections.Generic.List[string]]::new()
        $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($moduleName in $this.Names) {
            if (-not $seen.Add($moduleName)) {
                continue
            }
            if (-not (Test-DscSavedModulePresent -Path $this.Path -Name $moduleName -Version $this.Version)) {
                $missing.Add($moduleName)
            }
        }
        return $missing.ToArray()
    }

    [SavePSResourceList] Get() {
        $this.ValidateArguments()
        $missing = $this.GetMissingModules()
        return [SavePSResourceList]@{
            Path           = $this.Path
            Repository     = $this.Repository
            Names          = $this.Names
            Version        = $this.Version
            Installed      = ($missing.Count -eq 0)
            MissingModules = $missing
        }
    }

    [bool] Test() {
        $this.ValidateArguments()
        return ($this.GetMissingModules().Count -eq 0)
    }

    [void] Set() {
        $this.ValidateArguments()
        $missing = $this.GetMissingModules()
        if ($missing.Count -eq 0) {
            return
        }
        foreach ($moduleName in $missing) {
            $params = @{
                Name                = $moduleName
                Path                = $this.Path
                Repository          = $this.Repository
                TrustRepository     = $true
                IncludeXml          = $true
                AcceptLicense       = $true
                SkipDependencyCheck = $true
            }
            if (-not [string]::IsNullOrWhiteSpace($this.Version)) {
                $params['Version'] = $this.Version
            }
            Save-PSResource @params
        }
    }
}
