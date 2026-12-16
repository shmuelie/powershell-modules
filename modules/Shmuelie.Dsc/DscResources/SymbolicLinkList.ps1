class SymbolicLinkEntry {
    [string] $Path
    [string] $Target
}

<#
.SYNOPSIS
    Creates or verifies multiple symbolic links in a single DSC resource.

.DESCRIPTION
    Class-based DSC v3 resource that ensures an ordered list of symbolic links
    exist and point to their declared targets in a single PowerShell DSC
    adapter invocation. Uses the same immediate-target and case-equivalence
    checks as SymbolicLink, auto-creates missing parent directories, reports
    drifted or missing link paths in DriftedPaths, short-circuits Set() when
    every link is compliant, and creates or updates only the drifted entries.

    On Windows, creating symbolic links requires Developer Mode or an elevated
    session.

.PROPERTY Name
    Logical identifier for this set of symbolic links. This is the key property.

.PROPERTY Links
    Ordered list of SymbolicLinkEntry objects ({ Path, Target }) to verify and
    manage.

.PROPERTY InSync
    Read-only. Reports whether every declared symbolic link exists and points
    to its desired target.

.PROPERTY DriftedPaths
    Read-only. Ordered list of link paths from Links that are missing or point
    to a different target.

.EXAMPLE
    - name: Symlink dotfiles
      type: Shmuelie.Dsc/SymbolicLinkList
      properties:
        Name: dotfiles
        Links:
          - Path: C:\Users\me\.gitconfig
            Target: C:\dotfiles\.gitconfig
          - Path: C:\Users\me\.gitignore
            Target: C:\dotfiles\.gitignore
#>
[DscResource()]
class SymbolicLinkList {
    [DscProperty(Key)]
    [string] $Name

    [DscProperty(Mandatory)]
    [SymbolicLinkEntry[]] $Links

    [DscProperty(NotConfigurable)]
    [bool] $InSync

    [DscProperty(NotConfigurable)]
    [string[]] $DriftedPaths

    hidden [void] ValidateArguments() {
        if ([string]::IsNullOrWhiteSpace($this.Name)) {
            throw [System.ArgumentException]::new('Name must not be empty.', 'Name')
        }
        if ($null -eq $this.Links -or $this.Links.Count -eq 0) {
            throw [System.ArgumentException]::new('Links must contain at least one symbolic link entry.', 'Links')
        }
        foreach ($entry in $this.Links) {
            if ($null -eq $entry) {
                throw [System.ArgumentException]::new('Links must not contain null entries.', 'Links')
            }
            if ([string]::IsNullOrWhiteSpace($entry.Path)) {
                throw [System.ArgumentException]::new('Each symbolic link entry must specify a non-empty Path.', 'Links')
            }
            if ([string]::IsNullOrWhiteSpace($entry.Target)) {
                throw [System.ArgumentException]::new("Symbolic link entry '$($entry.Path)' must specify a non-empty Target.", 'Links')
            }
        }
    }

    hidden [SymbolicLinkEntry[]] GetDriftedEntries() {
        $drifted = [System.Collections.Generic.List[SymbolicLinkEntry]]::new()
        foreach ($entry in $this.Links) {
            $item = Get-DscSymbolicLinkItem -Path $entry.Path
            if ($null -eq $item -or $item.LinkType -ne 'SymbolicLink') {
                $drifted.Add($entry)
                continue
            }
            if (-not (Test-DscSymbolicLinkTarget -LinkPath $entry.Path -ActualTarget ([string]$item.Target) -DesiredTarget $entry.Target)) {
                $drifted.Add($entry)
            }
        }
        return $drifted.ToArray()
    }

    [SymbolicLinkList] Get() {
        $this.ValidateArguments()
        $drifted = $this.GetDriftedEntries()
        return [SymbolicLinkList]@{
            Name         = $this.Name
            Links        = $this.Links
            InSync       = ($drifted.Count -eq 0)
            DriftedPaths = [string[]]@($drifted | ForEach-Object { $_.Path })
        }
    }

    [bool] Test() {
        $this.ValidateArguments()
        return ($this.GetDriftedEntries().Count -eq 0)
    }

    [void] Set() {
        $this.ValidateArguments()
        $drifted = $this.GetDriftedEntries()
        if ($drifted.Count -eq 0) {
            return
        }
        foreach ($entry in $drifted) {
            $parentDir = Split-Path -Path $entry.Path -Parent
            if ($parentDir -and -not (Test-Path -LiteralPath $parentDir)) {
                New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
            }
            New-DscSymbolicLink -Path $entry.Path -Target $entry.Target
        }
    }
}
