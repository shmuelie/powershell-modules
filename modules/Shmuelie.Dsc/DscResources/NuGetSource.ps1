<#
.SYNOPSIS
    Adds, enables, or disables a NuGet package source via dotnet nuget.

.DESCRIPTION
    Class-based DSC v3 resource that manages NuGet package sources using
    'dotnet nuget'. Refreshes process PATH on Windows before querying sources,
    recognizes equivalent registered URLs under another name via UrlPattern, and
    enables, disables, or adds sources as needed.

    When Enabled is $false and no matching source is registered, Test() returns
    $true without adding a disabled source.

.PROPERTY Name
    The NuGet source name. This is the key property.

.PROPERTY Source
    Optional. The NuGet source URL. Required when adding a missing source.

.PROPERTY UrlPattern
    Optional. Regular expression matched against registered source URLs to
    recognize an equivalent source registered under another name.

.PROPERTY Enabled
    Indicates whether the NuGet source should be enabled ($true, default) or
    disabled ($false).

.EXAMPLE
    - name: Ensure corporate NuGet feed is enabled
      type: Shmuelie.Dsc/NuGetSource
      properties:
        Name: nuget.org
        Enabled: false
#>
[DscResource()]
class NuGetSource {
    [DscProperty(Key)]
    [string] $Name

    [DscProperty()]
    [string] $Source = ''

    [DscProperty()]
    [string] $UrlPattern = ''

    [DscProperty()]
    [bool] $Enabled = $true

    [NuGetSource] Get() {
        $match = $null
        try {
            $match = Find-DscNuGetSource -Name $this.Name -UrlPattern $this.UrlPattern
        } catch {
            if (-not (Test-DscCliNotFoundError -ErrorRecord $_)) {
                throw
            }
        }
        if ($null -eq $match) {
            return [NuGetSource]@{
                Name       = $this.Name
                Source     = ''
                UrlPattern = $this.UrlPattern
                Enabled    = $false
            }
        }
        return [NuGetSource]@{
            Name       = $match.Name
            Source     = $match.Url
            UrlPattern = $this.UrlPattern
            Enabled    = $match.Enabled
        }
    }

    [bool] Test() {
        try {
            $match = Find-DscNuGetSource -Name $this.Name -UrlPattern $this.UrlPattern
        } catch {
            if (Test-DscCliNotFoundError -ErrorRecord $_) {
                return $false
            }
            throw
        }
        if ($null -eq $match) {
            return (-not $this.Enabled)
        }
        return ($match.Enabled -eq $this.Enabled)
    }

    [void] Set() {
        $match = Find-DscNuGetSource -Name $this.Name -UrlPattern $this.UrlPattern
        if ($this.Enabled) {
            if ($null -ne $match) {
                if (-not $match.Enabled) {
                    Assert-DscSafeArgument -Value $match.Name -Name 'Name'
                    $result = Invoke-DscDotNet -Arguments @('nuget', 'enable', 'source', $match.Name)
                    if ($result.ExitCode -ne 0) {
                        throw "Failed to enable NuGet source '$($match.Name)': $($result.Output -join '; ')"
                    }
                }
                return
            }
            if ([string]::IsNullOrWhiteSpace($this.Source)) {
                throw "Source URL is required to add missing NuGet source '$($this.Name)'."
            }
            Assert-DscSafeArgument -Value $this.Name -Name 'Name'
            Assert-DscSafeArgument -Value $this.Source -Name 'Source'
            $result = Invoke-DscDotNet -Arguments @('nuget', 'add', 'source', $this.Source, '--name', $this.Name)
            if ($result.ExitCode -ne 0) {
                throw "Failed to add NuGet source '$($this.Name)': $($result.Output -join '; ')"
            }
        } elseif ($null -ne $match -and $match.Enabled) {
            Assert-DscSafeArgument -Value $match.Name -Name 'Name'
            $result = Invoke-DscDotNet -Arguments @('nuget', 'disable', 'source', $match.Name)
            if ($result.ExitCode -ne 0) {
                throw "Failed to disable NuGet source '$($match.Name)': $($result.Output -join '; ')"
            }
        }
    }
}
