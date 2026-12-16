<#
.SYNOPSIS
    Ensures a directory exists or is absent.

.DESCRIPTION
    Class-based DSC v3 resource that ensures a directory exists when Ensure is
    $true or is removed recursively when Ensure is $false, without relying on
    Windows PowerShell 5.1 / WinRM PSDesiredStateConfiguration/File.

    Creates missing parent directories when creating a directory. Refuses to
    overwrite or delete a non-directory file at Path.

.PROPERTY Path
    The directory path to manage. This is the key property.

.PROPERTY Ensure
    Indicates whether the directory should exist ($true, default) or be absent
    ($false).

.PROPERTY Exists
    Read-only. Reports whether a directory currently exists at Path.

.EXAMPLE
    - name: Ensure projects directory exists
      type: Shmuelie.Dsc/Directory
      properties:
        Path: C:\repos
        Ensure: true
#>
[DscResource()]
class Directory {
    [DscProperty(Key)]
    [string] $Path

    [DscProperty()]
    [bool] $Ensure = $true

    [DscProperty(NotConfigurable)]
    [bool] $Exists

    [Directory] Get() {
        $resolved = Resolve-DscFileSystemPath -Path $this.Path -Name 'Path'
        return [Directory]@{
            Path   = $this.Path
            Ensure = $this.Ensure
            Exists = [bool](Test-Path -LiteralPath $resolved -PathType Container -ErrorAction Stop)
        }
    }

    [bool] Test() {
        $resolved = Resolve-DscFileSystemPath -Path $this.Path -Name 'Path'
        if ($this.Ensure) {
            return [bool](Test-Path -LiteralPath $resolved -PathType Container -ErrorAction Stop)
        }
        return -not (Test-Path -LiteralPath $resolved -ErrorAction Stop)
    }

    [void] Set() {
        $resolved = Resolve-DscFileSystemPath -Path $this.Path -Name 'Path'
        if ($this.Ensure) {
            if (Test-Path -LiteralPath $resolved -PathType Leaf -ErrorAction Stop) {
                throw "Cannot create directory '$($this.Path)' because a file already exists at that path."
            }
            if (-not (Test-Path -LiteralPath $resolved -PathType Container -ErrorAction Stop)) {
                $null = [System.IO.Directory]::CreateDirectory($resolved)
            }
        } else {
            if (Test-Path -LiteralPath $resolved -PathType Leaf -ErrorAction Stop) {
                throw "Cannot remove directory '$($this.Path)' because the existing item is not a directory."
            }
            if (Test-Path -LiteralPath $resolved -PathType Container -ErrorAction Stop) {
                Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction Stop
            }
        }
    }
}
