function Install-CopilotPlugin {
    <#
    .SYNOPSIS
        Install a Copilot CLI plugin.
    .DESCRIPTION
        Installs a plugin from a registered marketplace, a verified GitHub
        resource (--from-github with descriptor and bundle SHA-256 digests), or
        a legacy direct source (owner/repo, URL, or local directory).

        Note: The Copilot CLI has deprecated direct non-marketplace installs
        (owner/repo, git URLs, and local directories); prefer
        plugin@marketplace or verified --from-github installs, or use
        Start-Copilot -PluginDir during local plugin development.

        For marketplace and direct installs, if discovery of already-installed
        plugins fails, terminates without installing. Duplicate detection uses
        the installed plugin's full managed identity when the Copilot CLI
        reports it, so different marketplaces and unmanaged --plugin-dir mounts
        are not confused with the requested source.
    .PARAMETER Source
        The plugin source: plugin@marketplace, or (deprecated) owner/repo, URL,
        or local directory.
    .PARAMETER InputObject
        A marketplace plugin object (e.g. from Get-CopilotMarketplacePlugin) to
        install, accepted from the pipeline.
    .PARAMETER FromGitHub
        Verified GitHub resource and revision ID (resource@revision) passed to
        'copilot plugin install --from-github'.
    .PARAMETER DescriptorDigest
        Expected SHA-256 descriptor digest (sha256:<64 hex chars>) for
        --from-github verification.
    .PARAMETER BundleDigest
        Expected SHA-256 bundle digest (sha256:<64 hex chars>) for
        --from-github verification.
    .PARAMETER SchemaVersion
        Optional descriptor schema version passed to --schema-version with
        --from-github.
    .EXAMPLE
        Install-CopilotPlugin -Source dotnet@dotnet-agent-skills
        Installs a plugin from a registered marketplace.
    .EXAMPLE
        Install-CopilotPlugin -FromGitHub 45862@3 -DescriptorDigest 'sha256:0123...' -BundleDigest 'sha256:89ab...'
        Installs a verified GitHub resource using exact SHA-256 digests.
    .EXAMPLE
        Get-CopilotMarketplacePlugin dotnet-agent-skills | Install-CopilotPlugin
        Installs all plugins from the dotnet-agent-skills marketplace.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'BySource', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Install-CopilotPlugin.html')]
    param(
        [Parameter(ParameterSetName = 'BySource', Position = 0, Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Source,

        [Parameter(ParameterSetName = 'ByObject', Mandatory, ValueFromPipeline)]
        [PSObject]$InputObject,

        [Parameter(ParameterSetName = 'ByGitHubResource', Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$FromGitHub,

        [Parameter(ParameterSetName = 'ByGitHubResource', Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$DescriptorDigest,

        [Parameter(ParameterSetName = 'ByGitHubResource', Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$BundleDigest,

        [Parameter(ParameterSetName = 'ByGitHubResource')]
        [ValidateNotNullOrEmpty()]
        [string]$SchemaVersion
    )
    process {
        if ($PSCmdlet.ParameterSetName -eq 'ByGitHubResource') {
            Assert-CopilotShimArgument -Value $FromGitHub -ParameterName 'FromGitHub' -Pattern '^[A-Za-z0-9._-]+@[A-Za-z0-9._-]+$'
            Assert-CopilotShimArgument -Value $DescriptorDigest -ParameterName 'DescriptorDigest' -Pattern '^sha256:[0-9a-fA-F]{64}$'
            Assert-CopilotShimArgument -Value $BundleDigest -ParameterName 'BundleDigest' -Pattern '^sha256:[0-9a-fA-F]{64}$'
            if ($PSBoundParameters.ContainsKey('SchemaVersion')) {
                Assert-CopilotShimArgument -Value $SchemaVersion -ParameterName 'SchemaVersion' -Pattern '^[0-9]+(?:\.[0-9]+){1,3}(?:-[A-Za-z0-9.-]+)?$'
            }

            $exe = Resolve-CliExe -Name copilot
            if ($PSCmdlet.ShouldProcess($FromGitHub, 'copilot plugin install --from-github')) {
                $cliArgs = @(
                    'plugin', 'install',
                    '--from-github', $FromGitHub,
                    '--descriptor-digest', $DescriptorDigest,
                    '--bundle-digest', $BundleDigest
                )
                if ($PSBoundParameters.ContainsKey('SchemaVersion')) {
                    $cliArgs += @('--schema-version', $SchemaVersion)
                }
                & $exe @cliArgs 2>&1
                if ($LASTEXITCODE -ne 0) {
                    Write-Error "Failed to install verified GitHub plugin: $FromGitHub"
                } else {
                    Invoke-CopilotPredictorCacheInvalidation
                }
            }
            return
        }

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
