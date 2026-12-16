function Install-CopilotPlugin {
    <#
    .SYNOPSIS
        Install a Copilot CLI plugin.
    .DESCRIPTION
        Installs a plugin from a GitHub repository, marketplace, or direct URL.
        If discovery of already-installed plugins fails, terminates without
        installing. Duplicate detection uses the installed plugin's full managed
        identity when the Copilot CLI reports it, so different marketplaces and
        unmanaged --plugin-dir mounts are not confused with the requested source.
    .PARAMETER Source
        The plugin source: owner/repo (GitHub), plugin@marketplace, or a URL.
    .PARAMETER InputObject
        A marketplace plugin object (e.g. from Get-CopilotMarketplacePlugin) to
        install, accepted from the pipeline.
    .EXAMPLE
        Install-CopilotPlugin -Source shmuelie/shmuelie-skills
        Installs a plugin from a GitHub repository.
    .EXAMPLE
        Install-CopilotPlugin -Source dotnet@dotnet-agent-skills
        Installs a plugin from a registered marketplace.
    .EXAMPLE
        Get-CopilotMarketplacePlugin dotnet-agent-skills | Install-CopilotPlugin
        Installs all plugins from the dotnet-agent-skills marketplace.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'BySource')]
    param(
        [Parameter(ParameterSetName = 'BySource', Position = 0, Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Source,

        [Parameter(ParameterSetName = 'ByObject', Mandatory, ValueFromPipeline)]
        [PSObject]$InputObject
    )
    process {
        $installSource = if ($PSCmdlet.ParameterSetName -eq 'ByObject') {
            Assert-CopilotShimArgument -Value $InputObject.Name -ParameterName 'InputObject.Name' -Pattern '^[A-Za-z0-9][A-Za-z0-9._#/-]*$'
            Assert-CopilotShimArgument -Value $InputObject.Marketplace -ParameterName 'InputObject.Marketplace' -Pattern '^[A-Za-z0-9][A-Za-z0-9._#/-]*$'
            "$($InputObject.Name)@$($InputObject.Marketplace)"
        } else {
            $Source
        }
        Assert-CopilotShimArgument -Value $installSource -ParameterName 'Source'

        $exe = Resolve-CliExe -Name copilot
        if ($PSCmdlet.ShouldProcess($installSource, 'copilot plugin install')) {
            $requestedPlugin = Resolve-CopilotPluginInstallRequest -Source $installSource
            $installedPlugins = @(Get-CopilotPlugin -ErrorAction Stop)
            $existing = switch ($requestedPlugin.Kind) {
                'Marketplace' {
                    @($installedPlugins | Where-Object {
                        $_.Managed -and $_.FullName -eq $requestedPlugin.FullName
                    })
                    break
                }
                'Direct' {
                    $exact = @($installedPlugins | Where-Object {
                        $_.Managed -and $_.InstalledFrom -and $_.InstalledFrom -eq $requestedPlugin.InstalledFrom
                    })
                    if ($exact) {
                        $exact
                        break
                    }

                    $legacy = @($installedPlugins | Where-Object {
                        -not $_.Source -and ($_.Name -eq $requestedPlugin.Name -or $_.FullName -eq $installSource)
                    })
                    if ($legacy) {
                        $legacy
                        break
                    }

                    $ambiguous = @($installedPlugins | Where-Object {
                        $_.Managed -and
                        -not $_.Marketplace -and
                        $_.Name -eq $requestedPlugin.Name -and
                        -not $_.InstalledFrom
                    })
                    if ($ambiguous) {
                        throw "Cannot determine whether plugin '$($requestedPlugin.Name)' is already installed because the Copilot CLI did not report its install source."
                    }

                    @()
                    break
                }
                default { @() }
            }
            if ($existing) {
                Write-Verbose "Plugin '$($existing.FullName)' is already installed."
                return
            }
            & $exe plugin install $installSource 2>&1
            if ($LASTEXITCODE -ne 0) {
                Write-Error "Failed to install plugin: $installSource"
            } else {
                Invoke-CopilotPredictorCacheInvalidation
            }
        }
    }
}
