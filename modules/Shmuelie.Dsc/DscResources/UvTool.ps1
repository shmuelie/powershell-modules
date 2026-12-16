<#
.SYNOPSIS
    Installs a Python tool via uv.

.DESCRIPTION
    DSC resource that ensures a Python tool is installed via 'uv tool install'.
    Tests by checking whether the tool name appears as a whole token in
    'uv tool list' output.
    Failed discovery or unknown native completion raises an error instead of
    reporting the tool as installed or absent.

    Depends only on the public uv CLI on PATH.

.PROPERTY Name
    The name of the Python tool to install. This is the key property.

.PROPERTY Installed
    Read-only. Reports whether the tool is installed.

.EXAMPLE
    - name: Install a tool
      type: Shmuelie.Dsc/UvTool
      properties:
        Name: fast-agent-mcp
#>
[DscResource()]
class UvTool {
    [DscProperty(Key)]
    [string] $Name

    [DscProperty(NotConfigurable)]
    [bool] $Installed

    [UvTool] Get() {
        $state = [UvTool]@{
            Name = $this.Name
        }
        $state.Installed = $this.Test()
        return $state
    }

    [bool] Test() {
        try {
            $result = Invoke-DscUv -Arguments @('tool', 'list')
        } catch {
            if (Test-DscCliNotFoundError -ErrorRecord $_) {
                return $false
            }
            throw
        }
        Assert-DscCliResult -Result $result -Operation 'uv tool discovery'
        return Test-DscListContainsToken -Lines $result.Output -Token $this.Name
    }

    [void] Set() {
        Assert-DscSafeArgument -Value $this.Name -Name 'Name'
        if ($this.Test()) {
            return
        }
        $result = Invoke-DscUv -Arguments @('tool', 'install', $this.Name)
        if ($result.ExitCode -ne 0) {
            throw "Failed to install uv tool '$($this.Name)': $($result.Output -join '; ')"
        }
    }
}
