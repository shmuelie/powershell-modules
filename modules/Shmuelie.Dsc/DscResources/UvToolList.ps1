<#
.SYNOPSIS
    Installs multiple Python tools via uv in a single DSC resource.

.DESCRIPTION
    Class-based DSC v3 resource that ensures an ordered list of Python CLI
    tools is installed via 'uv tool install'. Queries 'uv tool list' once per
    Get(), Test(), or Set() call, uses whole-token matching (after stripping
    ANSI escape codes), reports missing tools in MissingTools, short-circuits
    Set() when all tools are already installed, and installs only the missing
    tools in declared order.

    When 'uv' is not on PATH, Test() returns $false, Get() reports Installed as
    $false with all declared tools in MissingTools, and Set() raises a
    DscCliNotFound terminating error.

.PROPERTY Name
    Logical identifier for this set of uv tools. This is the key property.

.PROPERTY Tools
    Ordered list of Python CLI tool names to install via 'uv tool install'.

.PROPERTY Installed
    Read-only. Reports whether every tool in Tools is currently installed.

.PROPERTY MissingTools
    Read-only. Ordered list of tool names from Tools that are not yet installed.

.EXAMPLE
    - name: Install uv CLI tools
      type: Shmuelie.Dsc/UvToolList
      properties:
        Name: dev-tools
        Tools:
          - ruff
          - mypy
#>
[DscResource()]
class UvToolList {
    [DscProperty(Key)]
    [string] $Name

    [DscProperty(Mandatory)]
    [string[]] $Tools

    [DscProperty(NotConfigurable)]
    [bool] $Installed

    [DscProperty(NotConfigurable)]
    [string[]] $MissingTools

    hidden [void] ValidateArguments() {
        if ([string]::IsNullOrWhiteSpace($this.Name)) {
            throw [System.ArgumentException]::new('Name must not be empty.', 'Name')
        }
        if ($null -eq $this.Tools -or $this.Tools.Count -eq 0) {
            throw [System.ArgumentException]::new('Tools must contain at least one tool name.', 'Tools')
        }
        foreach ($tool in $this.Tools) {
            if ([string]::IsNullOrWhiteSpace($tool)) {
                throw [System.ArgumentException]::new('Each tool name in Tools must not be empty.', 'Tools')
            }
        }
    }

    hidden [string[]] GetMissingTools([string[]]$ListOutput) {
        $missing = [System.Collections.Generic.List[string]]::new()
        $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($tool in $this.Tools) {
            if (-not $seen.Add($tool)) {
                continue
            }
            if (-not (Test-DscListContainsToken -Lines $ListOutput -Token $tool)) {
                $missing.Add($tool)
            }
        }
        return $missing.ToArray()
    }

    [UvToolList] Get() {
        $this.ValidateArguments()
        $result = $null
        try {
            $result = Invoke-DscUv -Arguments @('tool', 'list')
        } catch {
            if (Test-DscCliNotFoundError -ErrorRecord $_) {
                return [UvToolList]@{
                    Name         = $this.Name
                    Tools        = $this.Tools
                    Installed    = $false
                    MissingTools = $this.Tools
                }
            }
            throw
        }
        Assert-DscCliResult -Result $result -Operation 'uv tool discovery'
        $missing = $this.GetMissingTools($result.Output)
        return [UvToolList]@{
            Name         = $this.Name
            Tools        = $this.Tools
            Installed    = ($missing.Count -eq 0)
            MissingTools = $missing
        }
    }

    [bool] Test() {
        $this.ValidateArguments()
        $result = $null
        try {
            $result = Invoke-DscUv -Arguments @('tool', 'list')
        } catch {
            if (Test-DscCliNotFoundError -ErrorRecord $_) {
                return $false
            }
            throw
        }
        Assert-DscCliResult -Result $result -Operation 'uv tool discovery'
        return ($this.GetMissingTools($result.Output).Count -eq 0)
    }

    [void] Set() {
        $this.ValidateArguments()
        foreach ($tool in $this.Tools) {
            Assert-DscSafeArgument -Value $tool -Name 'Tools'
        }
        $result = Invoke-DscUv -Arguments @('tool', 'list')
        Assert-DscCliResult -Result $result -Operation 'uv tool discovery'
        $missing = $this.GetMissingTools($result.Output)
        if ($missing.Count -eq 0) {
            return
        }
        foreach ($tool in $missing) {
            $install = Invoke-DscUv -Arguments @('tool', 'install', $tool)
            if ($install.ExitCode -ne 0) {
                throw "Failed to install uv tool '$tool': $($install.Output -join '; ')"
            }
        }
    }
}
