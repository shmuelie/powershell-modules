<#
.SYNOPSIS
    Installs a GitHub Copilot CLI plugin.

.DESCRIPTION
    DSC resource that ensures a Copilot CLI plugin is installed. Tests by
    checking whether the plugin's name appears as a whole token in
    'copilot plugin list' output. Supports the owner/repo, plugin@marketplace,
    and market:plugin@marketplace source formats accepted by the Copilot CLI.
    Failed discovery or unknown native completion raises an error instead of
    reporting the plugin as installed or absent.

    For a URL source (or any source whose installed plugin name cannot be
    derived from the source spec), set the Name property so Test() can match the
    installed plugin; otherwise the plugin is re-installed on every apply.

    Depends only on the public GitHub Copilot CLI (copilot) on PATH.

.PROPERTY Source
    The plugin source to install (owner/repo, plugin@marketplace,
    market:plugin@marketplace, or a URL). This is the key property.

.PROPERTY Name
    Optional. The installed plugin name used for the presence check. Defaults to
    the name derived from Source. Set this for URL sources.

.PROPERTY Installed
    Read-only. Reports whether the plugin is installed.

.EXAMPLE
    - name: Install a plugin
      type: Shmuelie.Dsc/CopilotPlugin
      properties:
        Source: owner/repo
#>
[DscResource()]
class CopilotPlugin {
    [DscProperty(Key)]
    [string] $Source

    [DscProperty()]
    [string] $Name = ''

    [DscProperty(NotConfigurable)]
    [bool] $Installed

    hidden [string] ResolveName() {
        if ($this.Name) {
            return $this.Name
        }
        $spec = (($this.Source -split '@')[0]) -replace '^market:', ''
        return ($spec -split '/' | Where-Object { $_ -ne '' } | Select-Object -Last 1)
    }

    [CopilotPlugin] Get() {
        $state = [CopilotPlugin]@{
            Source = $this.Source
            Name   = $this.Name
        }
        $state.Installed = $this.Test()
        return $state
    }

    [bool] Test() {
        try {
            $result = Invoke-DscCopilot -Arguments @('plugin', 'list')
        } catch {
            if (Test-DscCliNotFoundError -ErrorRecord $_) {
                return $false
            }
            throw
        }
        Assert-DscCliResult -Result $result -Operation 'Copilot plugin discovery'
        return Test-DscListContainsToken -Lines $result.Output -Token $this.ResolveName()
    }

    [void] Set() {
        Assert-DscSafeArgument -Value $this.Source -Name 'Source'
        if ($this.Test()) {
            return
        }
        $result = Invoke-DscCopilot -Arguments @('plugin', 'install', $this.Source)
        if ($result.ExitCode -ne 0) {
            throw "Failed to install Copilot plugin '$($this.Source)': $($result.Output -join '; ')"
        }
    }
}
