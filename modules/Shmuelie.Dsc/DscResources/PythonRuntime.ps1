<#
.SYNOPSIS
    Installs and verifies a managed Python runtime via pymanager.

.DESCRIPTION
    Class-based DSC v3 resource that queries Python Install Manager
    (pymanager.exe) for a managed PythonCore runtime matching Version
    (major.minor, e.g. '3.14') and installs it when missing.

.PROPERTY Version
    Target Python major.minor tag matching ^\d+\.\d+$ (e.g. '3.14'). This is
    the key property.

.PROPERTY Executable
    Read-only. Resolved Python executable path reported by pymanager.

.EXAMPLE
    - name: Install Python 3.14
      type: Shmuelie.Dsc/PythonRuntime
      properties:
        Version: '3.14'
#>
[DscResource()]
class PythonRuntime {
    [DscProperty(Key)]
    [string] $Version

    [DscProperty(NotConfigurable)]
    [string] $Executable

    [PythonRuntime] Get() {
        $runtime = $null
        try {
            $runtime = Find-DscPythonRuntime -Version $this.Version
        } catch {
            if (-not (Test-DscCliNotFoundError -ErrorRecord $_)) {
                throw
            }
        }
        $exe = if ($runtime) { [string]$runtime.executable } else { '' }
        return [PythonRuntime]@{
            Version    = $this.Version
            Executable = $exe
        }
    }

    [bool] Test() {
        try {
            $runtime = Find-DscPythonRuntime -Version $this.Version
        } catch {
            if (Test-DscCliNotFoundError -ErrorRecord $_) {
                return $false
            }
            throw
        }
        return ($null -ne $runtime)
    }

    [void] Set() {
        if ($this.Version -notmatch '^\d+\.\d+$') {
            throw [System.ArgumentException]::new("Version must be a major.minor tag such as '3.14': '$($this.Version)'.", 'Version')
        }
        if ($this.Test()) {
            return
        }
        $result = Invoke-DscPyManager -Arguments @('install', '-y', $this.Version)
        if ($result.ExitCode -ne 0) {
            throw "Failed to install Python $($this.Version): $($result.Output -join '; ')"
        }
        $runtime = Find-DscPythonRuntime -Version $this.Version
        if ($null -eq $runtime) {
            throw "Python Install Manager reported success, but no managed Python $($this.Version) runtime was found."
        }
    }
}
