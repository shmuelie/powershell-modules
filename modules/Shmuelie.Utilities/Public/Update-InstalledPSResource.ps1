function Update-InstalledPSResource {
    <#
    .SYNOPSIS
        Update PowerShell resources deployed to a custom module path via Save-PSResource.
    .DESCRIPTION
        Enumerates modules discovered under the supplied path — as deployed by
        Save-PSResource — determines each module's highest installed version from the
        on-disk layout (<Path>/<Name>/<Version>/<Name>.psd1 for versioned layouts, or
        <Path>/<Name>/<Name>.psd1 for direct layouts), compares it to the latest version
        available in the given repository, and saves a newer version alongside the
        existing ones using Save-PSResource with the same root path.

        No Install-PSResource tracking or PSModulePath manipulation is required; this
        approach works correctly for modules deployed with Save-PSResource to any
        arbitrary directory.

        By default, each module is queried and updated from the repository recorded
        in the highest installed version's PSGetModuleInfo.xml. If only a recorded
        repository source URI is available, the registered repository with that URI
        is used. Modules without provenance fall back to PSGallery. An explicitly
        supplied -Repository overrides recorded provenance for every selected module.

        Prerelease versions are recovered from PSGetModuleInfo.xml, including
        NormalizedVersion and prerelease metadata. Only modules whose highest
        installed version is a prerelease include prereleases in repository queries.
        Prerelease labels are compared semantically (for example, beta.10 is newer
        than beta.2); a stable release is newer than a prerelease with the same
        numeric version. Stable installations stay on stable releases. Older
        versions can supply missing repository provenance, but not prerelease state.
        When XML metadata cannot supply a version, readable manifests provide
        ModuleVersion and PrivateData.PSData.Prerelease before a stable numeric
        directory fallback is used. Recoverable XML versions retain precedence;
        unreadable or dynamic manifests still permit directory-based discovery.

        Use -Name and -Exclude wildcard filters to select managed modules and skip
        local/product-owned modules without repository lookup warnings.

        No-op when the path does not exist, when no selected modules are found, or
        when all selected modules are current. A repository lookup failure for one
        selected module is reported as a warning; other modules continue.
    .PARAMETER Path
        The module root directory to scan for installed PowerShell resources. This
        should be the same root directory that was passed to Save-PSResource when the
        modules were deployed.
    .PARAMETER Repository
        Explicit repository override. When supplied, all selected modules are queried
        and updated from this repository. When omitted, recorded metadata is honored
        and modules without provenance fall back to PSGallery. Required when
        -Credential is supplied.
    .PARAMETER Credential
        Optional credential forwarded to Find-PSResource and Save-PSResource for
        authenticated PSResourceRepository feeds (such as GitHub Packages NuGet
        feeds). Requires an explicit -Repository so credentials are never sent to
        unrelated repositories discovered from recorded provenance.
    .PARAMETER Name
        Optional wildcard pattern(s) selecting module names to update. Accepts arrays
        and comma-separated values.
    .PARAMETER Exclude
        Optional wildcard pattern(s) excluding module names before repository lookup.
        Accepts arrays and comma-separated values.
    .EXAMPLE
        Update-InstalledPSResource -Path (Join-Path $HOME 'PowerShellModules')

        Checks each module's recorded repository (or PSGallery when absent) for
        newer versions and saves updates in place, retaining prerelease tracking
        for modules whose highest installed version is a prerelease.
    .EXAMPLE
        Update-InstalledPSResource -Path $env:PSModulePath.Split([IO.Path]::PathSeparator)[0] -WhatIf

        Shows which resources would be updated without making any changes.
    .EXAMPLE
        Update-InstalledPSResource -Path D:\PowerShell\Modules -Name 'Shmuelie.*' -Exclude '*.Local'

        Updates matching modules from their recorded repositories while skipping
        local modules before any repository lookup.
    .EXAMPLE
        Update-InstalledPSResource -Path D:\PowerShell\Modules -Repository PSGallery

        Explicitly overrides recorded provenance and queries every selected module
        from PSGallery.
    .EXAMPLE
        $cred = [pscredential]::new('shmuelie', (ConvertTo-SecureString $token -AsPlainText -Force))
        Update-InstalledPSResource -Path D:\PowerShell\Modules -Repository GitHubShmuelie -Credential $cred -Name 'Shmuelie.*'

        Updates matching modules from an authenticated GitHub Packages NuGet
        PSResourceRepository, forwarding the supplied credential to lookup and save.
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/Update-InstalledPSResource.html')]
    param(
        [Parameter(Mandatory, Position = 0)]
        [ValidateNotNullOrEmpty()]
        [string]$Path,

        [Parameter()]
        [ValidateNotNullOrEmpty()]
        [string]$Repository = 'PSGallery',

        [Parameter()]
        [ValidateNotNull()]
        [System.Management.Automation.PSCredential]$Credential,

        [string[]]$Name,

        [string[]]$Exclude
    )

    begin {
        $repositoryOverride = $PSBoundParameters.ContainsKey('Repository')
        $hasCredential = $PSBoundParameters.ContainsKey('Credential')
        if ($hasCredential -and -not $repositoryOverride) {
            $errorRecord = [System.Management.Automation.ErrorRecord]::new(
                [System.Management.Automation.ParameterBindingException]::new(
                    'Specify -Repository explicitly when providing -Credential to prevent sending credentials to unrelated recorded repositories.'
                ),
                'CredentialRequiresRepository',
                [System.Management.Automation.ErrorCategory]::InvalidArgument,
                $null
            )
            $PSCmdlet.ThrowTerminatingError($errorRecord)
        }
    }

    process {
        if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
            Write-Verbose "Module path '$Path' does not exist. Nothing to update."
            return
        }

        $resolvedPath = (Resolve-Path -LiteralPath $Path).ProviderPath
        $resources = @(Get-InstalledPSResourceInPath -Path $resolvedPath -Name $Name -Exclude $Exclude)

        foreach ($resource in $resources) {
            $resourceName = $resource.Name
            $installedVersion = $resource.Version
            $selectedRepository = Resolve-PSResourceRepository `
                -Resource $resource `
                -Repository $Repository `
                -Override:$repositoryOverride
            if (-not $selectedRepository) { continue }

            $latestRemote = $null
            try {
                $findParameters = @{
                    Name        = $resourceName
                    Repository  = $selectedRepository
                    ErrorAction = 'Stop'
                }
                if ($resource.IsPrerelease) { $findParameters.Prerelease = $true }
                if ($hasCredential) { $findParameters.Credential = $Credential }
                foreach ($remote in Find-PSResource @findParameters) {
                    $remoteVersion = ConvertTo-PSResourceVersion -Resource $remote
                    if ($null -eq $remoteVersion) {
                        Write-Warning "Could not determine version of '$resourceName' in repository '$selectedRepository'; skipping this result."
                        continue
                    }
                    if (-not $resource.IsPrerelease -and $remoteVersion.IsPrerelease) { continue }
                    if ($null -eq $latestRemote -or (Compare-PSResourceVersion $remoteVersion $latestRemote) -gt 0) {
                        $latestRemote = $remoteVersion
                    }
                }
            }
            catch {
                Write-Warning "Could not look up '$resourceName' in repository '$selectedRepository': $_"
                continue
            }

            if ($null -eq $latestRemote) {
                Write-Verbose "'$resourceName' was not found in repository '$selectedRepository'; skipping."
                continue
            }

            $remoteVersion = $latestRemote.Version
            if ((Compare-PSResourceVersion $resource $latestRemote) -ge 0) {
                Write-Verbose "'$resourceName' $installedVersion is already current (latest: $remoteVersion)."
                continue
            }

            if ($PSCmdlet.ShouldProcess($resourceName, "Update from $installedVersion to $remoteVersion from '$selectedRepository' in '$resolvedPath'")) {
                $saveParameters = @{
                    Name                = $resourceName
                    Version             = $remoteVersion
                    Path                = $resolvedPath
                    Repository          = $selectedRepository
                    TrustRepository     = $true
                    IncludeXml          = $true
                    AcceptLicense       = $true
                    SkipDependencyCheck = $true
                    ErrorAction         = 'Stop'
                }
                if ($hasCredential) { $saveParameters.Credential = $Credential }
                Save-PSResource @saveParameters
            }
        }
    }
}
