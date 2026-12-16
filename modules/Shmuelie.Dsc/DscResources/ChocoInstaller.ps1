<#
.SYNOPSIS
    Installs Chocolatey in PowerShell 7+ without legacy cChoco/cChocoInstaller.

.DESCRIPTION
    Class-based DSC v3 resource that verifies Chocolatey is installed at
    InstallDir (checking <InstallDir>\bin\choco.exe) and installs it via the
    official Chocolatey install script when absent.

    Sets ChocolateyInstall in the current process and persists it at Machine
    scope when InstallDir differs from C:\ProgramData\chocolatey.

.PROPERTY InstallDir
    Target Chocolatey installation directory. Defaults to
    C:\ProgramData\chocolatey. This is the key property.

.PROPERTY Installed
    Read-only. Reports whether choco.exe exists under InstallDir\bin.

.EXAMPLE
    - name: Install Chocolatey
      type: Shmuelie.Dsc/ChocoInstaller
      properties:
        InstallDir: C:\ProgramData\chocolatey
#>
[DscResource()]
class ChocoInstaller {
    [DscProperty(Key)]
    [string] $InstallDir = 'C:\ProgramData\chocolatey'

    [DscProperty(NotConfigurable)]
    [bool] $Installed

    [ChocoInstaller] Get() {
        return [ChocoInstaller]@{
            InstallDir = $this.InstallDir
            Installed  = $this.Test()
        }
    }

    [bool] Test() {
        Assert-DscWindowsPlatform -ResourceName 'ChocoInstaller'
        $resolved = Resolve-DscFileSystemPath -Path $this.InstallDir -Name 'InstallDir'
        return [bool](Test-Path -LiteralPath (Join-Path $resolved 'bin' 'choco.exe') -PathType Leaf -ErrorAction Stop)
    }

    [void] Set() {
        Assert-DscWindowsPlatform -ResourceName 'ChocoInstaller'
        $resolved = [System.IO.Path]::TrimEndingDirectorySeparator((Resolve-DscFileSystemPath -Path $this.InstallDir -Name 'InstallDir'))
        $chocoExe = Join-Path $resolved 'bin' 'choco.exe'
        if (Test-Path -LiteralPath $chocoExe -PathType Leaf -ErrorAction Stop) {
            return
        }
        Set-DscEnvironmentVariable -Name 'ChocolateyInstall' -Value $resolved -Target ([System.EnvironmentVariableTarget]::Process)
        if (-not [string]::Equals($resolved, 'C:\ProgramData\chocolatey', [System.StringComparison]::OrdinalIgnoreCase)) {
            Set-DscEnvironmentVariable -Name 'ChocolateyInstall' -Value $resolved -Target ([System.EnvironmentVariableTarget]::Machine)
        }
        Invoke-DscChocolateyInstaller -InstallDir $resolved
        if (-not (Test-Path -LiteralPath $chocoExe -PathType Leaf -ErrorAction Stop)) {
            throw "Chocolatey installation completed, but '$chocoExe' was not found."
        }
    }
}
