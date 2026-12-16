<#
.SYNOPSIS
    Copies a file when missing or when its SHA-256 hash differs from Source.

.DESCRIPTION
    Class-based DSC v3 resource that compares the SHA-256 hash of Source and
    Destination, creating missing parent directories and copying Source when the
    target is absent or differs. Supports moving a differing existing
    destination file to a timestamped backup before overwriting.

.PROPERTY Destination
    The target file path. This is the key property.

.PROPERTY Source
    The source file path to copy from.

.PROPERTY BackupExisting
    When $true, moves an existing differing Destination file to a timestamped
    backup path before copying Source. Defaults to $false.

.PROPERTY InSync
    Read-only. Reports whether Source and Destination currently exist as files
    with matching SHA-256 hashes.

.EXAMPLE
    - name: Deploy profile config
      type: Shmuelie.Dsc/FileCopy
      properties:
        Destination: C:\Users\me\AppData\Local\Tool\config.dat
        Source: C:\dotfiles\config.dat
        BackupExisting: true
#>
[DscResource()]
class FileCopy {
    [DscProperty(Key)]
    [string] $Destination

    [DscProperty(Mandatory)]
    [string] $Source

    [DscProperty()]
    [bool] $BackupExisting = $false

    [DscProperty(NotConfigurable)]
    [bool] $InSync

    [FileCopy] Get() {
        $inSyncValue = $this.Test()
        return [FileCopy]@{
            Destination    = $this.Destination
            Source         = $this.Source
            BackupExisting = $this.BackupExisting
            InSync         = $inSyncValue
        }
    }

    [bool] Test() {
        $dst = Resolve-DscFileSystemPath -Path $this.Destination -Name 'Destination'
        $src = Resolve-DscFileSystemPath -Path $this.Source -Name 'Source'
        if (-not (Test-Path -LiteralPath $src -PathType Leaf -ErrorAction Stop)) {
            return $false
        }
        if (-not (Test-Path -LiteralPath $dst -PathType Leaf -ErrorAction Stop)) {
            return $false
        }
        $srcHash = (Get-FileHash -LiteralPath $src -Algorithm SHA256 -ErrorAction Stop).Hash
        $dstHash = (Get-FileHash -LiteralPath $dst -Algorithm SHA256 -ErrorAction Stop).Hash
        return [string]::Equals($srcHash, $dstHash, [StringComparison]::OrdinalIgnoreCase)
    }

    [void] Set() {
        $dst = Resolve-DscFileSystemPath -Path $this.Destination -Name 'Destination'
        $src = Resolve-DscFileSystemPath -Path $this.Source -Name 'Source'
        if (-not (Test-Path -LiteralPath $src -PathType Leaf -ErrorAction Stop)) {
            throw "Source file '$($this.Source)' does not exist or is not a file."
        }
        if (Test-Path -LiteralPath $dst -PathType Container -ErrorAction Stop) {
            throw "Cannot copy to '$($this.Destination)' because a directory exists at that path."
        }
        $dstExists = Test-Path -LiteralPath $dst -PathType Leaf -ErrorAction Stop
        if ($dstExists) {
            $srcHash = (Get-FileHash -LiteralPath $src -Algorithm SHA256 -ErrorAction Stop).Hash
            $dstHash = (Get-FileHash -LiteralPath $dst -Algorithm SHA256 -ErrorAction Stop).Hash
            if ([string]::Equals($srcHash, $dstHash, [StringComparison]::OrdinalIgnoreCase)) {
                return
            }
            if ($this.BackupExisting) {
                $timestamp = Get-Date -Format 'yyyyMMddHHmmssfff'
                $backupPath = "$dst.bak.$timestamp"
                $suffix = 0
                while (Test-Path -LiteralPath $backupPath -ErrorAction Stop) {
                    $suffix++
                    $backupPath = "$dst.bak.$timestamp.$suffix"
                }
                Move-Item -LiteralPath $dst -Destination $backupPath -ErrorAction Stop
            }
        }
        $parent = [System.IO.Path]::GetDirectoryName($dst)
        if ($parent -and -not (Test-Path -LiteralPath $parent -PathType Container -ErrorAction Stop)) {
            $null = [System.IO.Directory]::CreateDirectory($parent)
        }
        Copy-Item -LiteralPath $src -Destination $dst -Force -ErrorAction Stop
    }
}
