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
    .PARAMETER ExpandedProgress
        Shows detailed per-module progress while checking, updating, and optionally
        pruning selected modules. When omitted, no additional progress output is
        emitted.
    .PARAMETER FailOnLookupError
        Emits non-terminating errors for repository lookup failures (including
        recorded-source resolution failures) instead of warnings, so callers can
        detect failures via ErrorVariable or terminate with -ErrorAction Stop.
        When omitted, lookup failures remain warning-only and processing continues.
    .PARAMETER Prune
        Removes strictly older unlocked side-by-side version directories under
        <Path>\<Module>\<Version> after each selected module is checked. Direct
        module layouts (<Path>\<Module>\<Module>.psd1) and non-version directories
        are preserved.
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
    .EXAMPLE
        Update-InstalledPSResource -Path D:\PowerShell\Modules -ExpandedProgress -Prune -Confirm:$false

        Shows per-module update progress and prunes strictly older unlocked
        side-by-side module versions after each selected module check.
    .EXAMPLE
        Update-InstalledPSResource -Path D:\PowerShell\Modules -FailOnLookupError -ErrorAction Stop

        Treats repository lookup failures as errors and stops on the first lookup
        failure because -ErrorAction Stop is specified.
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

        [string[]]$Exclude,

        [switch]$ExpandedProgress,

        [switch]$FailOnLookupError,

        [switch]$Prune
    )

    begin {
        $repositoryOverride = $PSBoundParameters.ContainsKey('Repository')
        $hasCredential = $PSBoundParameters.ContainsKey('Credential')
        $progressId = 570
        $progressActivity = 'Update-InstalledPSResource'

        $writeExpandedProgress = {
            param(
                [int]$CurrentIndex,
                [int]$TotalCount,
                [string]$ResourceName,
                [string]$RepositoryName,
                [string]$State
            )

            if (-not $ExpandedProgress) { return }
            if ($TotalCount -lt 1) { $TotalCount = 1 }
            $percentComplete = [int][Math]::Min(100, [Math]::Max(0, [Math]::Floor(($CurrentIndex / $TotalCount) * 100)))
            $status = "[{0}/{1}] {2}" -f $CurrentIndex, $TotalCount, $ResourceName
            if ($RepositoryName) { $status = "$status ($RepositoryName)" }
            Write-Progress -Id $progressId -Activity $progressActivity -Status $status -CurrentOperation $State -PercentComplete $percentComplete
        }

        $invokePrune = {
            param(
                [string]$RootPath,
                [string]$ResourceName,
                [int]$ResourceIndex,
                [int]$ResourceCount,
                [string]$SelectedRepository
            )

            $moduleRoot = Join-Path $RootPath $ResourceName
            if (-not (Test-Path -LiteralPath $moduleRoot -PathType Container)) { return }

            $directManifest = Join-Path $moduleRoot "$ResourceName.psd1"
            if (Test-Path -LiteralPath $directManifest -PathType Leaf) { return }

            $versionCandidates = @(
                Get-ChildItem -LiteralPath $moduleRoot -Directory -ErrorAction SilentlyContinue |
                    ForEach-Object {
                        $manifestPath = Join-Path $_.FullName "$ResourceName.psd1"
                        if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { return }
                        $versionInfo = ConvertTo-PSResourceVersion -Resource ([PSCustomObject]@{}) -FallbackVersion $_.Name
                        if ($null -eq $versionInfo) { return }
                        [PSCustomObject]@{
                            Directory = $_
                            Version   = $versionInfo
                        }
                    } |
                    Where-Object { $null -ne $_ }
            )

            if ($versionCandidates.Count -le 1) { return }

            $keepCandidate = $null
            foreach ($candidate in $versionCandidates) {
                if ($null -eq $keepCandidate -or (Compare-PSResourceVersion $candidate.Version $keepCandidate.Version) -gt 0) {
                    $keepCandidate = $candidate
                }
            }

            foreach ($candidate in $versionCandidates) {
                if ($candidate.Directory.FullName -eq $keepCandidate.Directory.FullName) { continue }
                $versionDirectory = $candidate.Directory
                $versionLabel = $candidate.Version.Version

                & $writeExpandedProgress `
                    -CurrentIndex $ResourceIndex `
                    -TotalCount $ResourceCount `
                    -ResourceName $ResourceName `
                    -RepositoryName $SelectedRepository `
                    -State "Pruning older version $versionLabel"

                if (-not $PSCmdlet.ShouldProcess($versionDirectory.FullName, "Remove older version $versionLabel of '$ResourceName'")) {
                    continue
                }

                $tempPath = Join-Path $moduleRoot ".$($versionDirectory.Name).pruning.$([guid]::NewGuid().ToString('N'))"
                try {
                    [System.IO.Directory]::Move($versionDirectory.FullName, $tempPath)
                }
                catch {
                    Write-Warning "Could not prune '$($versionDirectory.FullName)': $_"
                    continue
                }

                try {
                    Remove-Item -LiteralPath $tempPath -Recurse -Force -ErrorAction Stop
                }
                catch {
                    Write-Warning "Failed to delete temporary pruned directory '$tempPath': $_"
                    try {
                        if (-not (Test-Path -LiteralPath $versionDirectory.FullName)) {
                            [System.IO.Directory]::Move($tempPath, $versionDirectory.FullName)
                            Write-Warning "Restored '$($versionDirectory.FullName)' after prune deletion failure."
                        }
                        else {
                            Write-Warning "Left pruned directory at '$tempPath' because '$($versionDirectory.FullName)' already exists."
                        }
                    }
                    catch {
                        Write-Warning "Failed to restore pruned directory to '$($versionDirectory.FullName)'; directory remains at '$tempPath': $_"
                    }
                }
            }
        }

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

        $resourceCount = $resources.Count
        $resourceIndex = 0

        try {
            foreach ($resource in $resources) {
                $resourceIndex++
                $resourceName = $resource.Name
                $installedVersion = $resource.Version
                & $writeExpandedProgress `
                    -CurrentIndex $resourceIndex `
                    -TotalCount $resourceCount `
                    -ResourceName $resourceName `
                    -RepositoryName $null `
                    -State 'Checking repository metadata'

                $selectedRepository = Resolve-PSResourceRepository `
                    -Resource $resource `
                    -Repository $Repository `
                    -Override:$repositoryOverride `
                    -FailOnLookupError:$FailOnLookupError `
                    -Cmdlet $PSCmdlet
                if (-not $selectedRepository) { continue }

                & $writeExpandedProgress `
                    -CurrentIndex $resourceIndex `
                    -TotalCount $resourceCount `
                    -ResourceName $resourceName `
                    -RepositoryName $selectedRepository `
                    -State 'Checking for updates'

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
                    if ($FailOnLookupError) {
                        $errorRecord = [System.Management.Automation.ErrorRecord]::new(
                            $_.Exception,
                            'PSResourceLookupFailed',
                            [System.Management.Automation.ErrorCategory]::InvalidOperation,
                            $resourceName
                        )
                        $PSCmdlet.WriteError($errorRecord)
                    }
                    else {
                        Write-Warning "Could not look up '$resourceName' in repository '$selectedRepository': $_"
                    }
                    continue
                }

                if ($null -eq $latestRemote) {
                    Write-Verbose "'$resourceName' was not found in repository '$selectedRepository'; skipping."
                    continue
                }

                $remoteVersion = $latestRemote.Version
                if ((Compare-PSResourceVersion $resource $latestRemote) -ge 0) {
                    & $writeExpandedProgress `
                        -CurrentIndex $resourceIndex `
                        -TotalCount $resourceCount `
                        -ResourceName $resourceName `
                        -RepositoryName $selectedRepository `
                        -State "Current ($installedVersion)"
                    Write-Verbose "'$resourceName' $installedVersion is already current (latest: $remoteVersion)."
                }
                else {
                    if ($PSCmdlet.ShouldProcess($resourceName, "Update from $installedVersion to $remoteVersion from '$selectedRepository' in '$resolvedPath'")) {
                        & $writeExpandedProgress `
                            -CurrentIndex $resourceIndex `
                            -TotalCount $resourceCount `
                            -ResourceName $resourceName `
                            -RepositoryName $selectedRepository `
                            -State "Updating to $remoteVersion"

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

                if ($Prune) {
                    & $invokePrune `
                        -RootPath $resolvedPath `
                        -ResourceName $resourceName `
                        -ResourceIndex $resourceIndex `
                        -ResourceCount $resourceCount `
                        -SelectedRepository $selectedRepository
                }
            }
        }
        finally {
            if ($ExpandedProgress) {
                Write-Progress -Id $progressId -Activity $progressActivity -Completed
            }
        }
    }
}
