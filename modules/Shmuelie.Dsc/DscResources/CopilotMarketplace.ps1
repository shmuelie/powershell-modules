<#
.SYNOPSIS
    Registers a GitHub Copilot CLI plugin marketplace.

.DESCRIPTION
    DSC resource that ensures a Copilot CLI plugin marketplace is registered.
    Registers Repository as the single source argument to
    'copilot plugin marketplace add'. The source's marketplace.json name becomes
    its registered identity; the CLI does not support a custom local name.
    Tests by checking whether the marketplace name appears as a whole token in
    'copilot plugin marketplace list' output. This is a presence check, not a
    comparison or replacement of an existing registration's source.
    Failed discovery or unknown native completion raises an error instead of
    reporting the marketplace as registered or absent.

    Depends only on the public GitHub Copilot CLI (copilot) on PATH.

.PROPERTY Name
    The actual marketplace name declared in the source's marketplace.json and
    shown by 'copilot plugin marketplace list'. This is the key property used by
    Test() and Get(), not a custom alias or a name derived from Repository.
    If it differs from the source's identity, Test() remains false after Set().

.PROPERTY Repository
    The marketplace source (GitHub owner/repo, URL, or local path). Passed
    unchanged as the single source argument to 'copilot plugin marketplace add'.

.PROPERTY Installed
    Read-only. Reports whether the marketplace is registered.

.EXAMPLE
    - name: Register a marketplace
      type: Shmuelie.Dsc/CopilotMarketplace
      properties:
        Name: team-tools
        Repository: example-org/plugin-catalog

    The source's marketplace.json must declare its name as 'team-tools'.
#>
[DscResource()]
class CopilotMarketplace {
    [DscProperty(Key)]
    [string] $Name

    [DscProperty(Mandatory)]
    [string] $Repository

    [DscProperty(NotConfigurable)]
    [bool] $Installed

    [CopilotMarketplace] Get() {
        $state = [CopilotMarketplace]@{
            Name       = $this.Name
            Repository = $this.Repository
        }
        $state.Installed = $this.Test()
        return $state
    }

    [bool] Test() {
        try {
            $result = Invoke-DscCopilot -Arguments @('plugin', 'marketplace', 'list')
        } catch {
            if (Test-DscCliNotFoundError -ErrorRecord $_) {
                return $false
            }
            throw
        }
        Assert-DscCliResult -Result $result -Operation 'Copilot marketplace discovery'
        return Test-DscListContainsToken -Lines $result.Output -Token $this.Name
    }

    [void] Set() {
        Assert-DscSafeArgument -Value $this.Name -Name 'Name'
        Assert-DscSafeArgument -Value $this.Repository -Name 'Repository'
        if ($this.Test()) {
            return
        }
        $result = Invoke-DscCopilot -Arguments @('plugin', 'marketplace', 'add', $this.Repository)
        if ($result.ExitCode -ne 0) {
            throw "Failed to register Copilot marketplace '$($this.Name)': $($result.Output -join '; ')"
        }
    }
}
