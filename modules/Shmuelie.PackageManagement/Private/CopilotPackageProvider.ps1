function Get-CopilotPackageProvider {
    <#
    .SYNOPSIS
        Describe the cross-platform GitHub Copilot CLI and plugin adapter without probing dependencies.
    .DESCRIPTION
        Updates the GitHub Copilot CLI (passing an explicit update channel:
        stable or prerelease, defaulting to stable) and managed installed
        Copilot CLI plugins on Windows, Linux, and macOS.
        Reports Skipped when the copilot CLI is not available on PATH.
        Lazily uses Shmuelie.Copilot (Get-CopilotPlugin / Update-CopilotPlugin)
        when available, and falls back to native copilot plugin CLI commands
        when Shmuelie.Copilot is not installed.
    #>
    [CmdletBinding()]
    param()

    [pscustomobject]@{
        Name             = 'Copilot'
        Platforms        = @('Windows', 'Linux', 'MacOS')
        RequiredModules  = @()
        RequiredCommands = @('copilot')
        OptionNames      = @('Channel')
        TestAvailable    = {
            param([hashtable]$Options)
            $null = Resolve-CopilotProviderOptions -Options $Options
            [pscustomobject]@{ Available = $true; Reason = $null }
        }
        GetTargets       = {
            param([hashtable]$Options)
            $settings = Resolve-CopilotProviderOptions -Options $Options
            $cliVersion = Get-CopilotCliVersion
            New-PackageUpdateTarget -Target 'cli:copilot' `
                -PreviousVersion $cliVersion `
                -Data @{
                    Kind    = 'Cli'
                    Channel = $settings.Channel
                }

            $pluginContext = Get-CopilotProviderPlugins
            foreach ($plugin in @($pluginContext.Plugins)) {
                if (-not $plugin.Managed) {
                    Write-Verbose "Skipping unmanaged Copilot plugin '$($plugin.FullName)' (source: $($plugin.Source))."
                    continue
                }
                Assert-CopilotProviderPluginName -Name $plugin.FullName
                $prevVersion = if ([string]::IsNullOrWhiteSpace($plugin.Version)) { $null } else { $plugin.Version }
                New-PackageUpdateTarget -Target "plugin:$($plugin.FullName)" `
                    -PreviousVersion $prevVersion `
                    -Data @{
                        Kind             = 'Plugin'
                        Name             = $plugin.FullName
                        Plugin           = $plugin.Record
                        UseCopilotModule = $pluginContext.UseCopilotModule
                    }
            }
        }
        Update           = {
            param($Target, [hashtable]$Options)
            Update-CopilotProviderTarget -Target $Target -Confirm:$false
        }
    }
}

function Resolve-CopilotProviderOptions {
    [CmdletBinding()]
    param([Parameter(Mandatory)][hashtable]$Options)

    $channel = 'stable'
    if ($Options.ContainsKey('Channel')) {
        if ($Options.Channel -isnot [string] -or [string]::IsNullOrWhiteSpace($Options.Channel)) {
            throw "Copilot option 'Channel' must be 'stable' or 'prerelease'."
        }
        $normalized = $Options.Channel.Trim().ToLowerInvariant()
        if ($normalized -cnotin @('stable', 'prerelease')) {
            throw "Copilot option 'Channel' must be 'stable' or 'prerelease' (received '$($Options.Channel)')."
        }
        $channel = $normalized
    }

    [pscustomobject]@{
        Channel = $channel
    }
}

function Assert-CopilotProviderPluginName {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Name)

    if ($Name -cnotmatch '\A[A-Za-z0-9][A-Za-z0-9._-]*(?:@[A-Za-z0-9][A-Za-z0-9._-]*)?\z' -or
        $Name.Contains('..')) {
        throw "Copilot provider rejected invalid plugin identifier '$Name'."
    }
}

function Invoke-CopilotProviderCommand {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string[]]$Arguments)

    # copilot writes status messages to stderr; rely on its numeric exit code.
    $PSNativeCommandUseErrorActionPreference = $false
    $previousExitCode = Get-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore
    $previousValue = if ($previousExitCode) { $previousExitCode.Value } else { $null }
    try {
        $global:LASTEXITCODE = $null
        $output = @(& copilot @Arguments 2>&1)
        $exitCode = $global:LASTEXITCODE
        if ($exitCode -isnot [int]) {
            throw 'copilot did not report a numeric exit code.'
        }
        if ($exitCode -ne 0) {
            throw "copilot $($Arguments -join ' ') failed (exit $exitCode): $($output -join [Environment]::NewLine)"
        }
        $output | ForEach-Object { $_.ToString() }
    } finally {
        if ($previousExitCode) { $global:LASTEXITCODE = $previousValue }
        else { Remove-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore }
    }
}

function Get-CopilotCliVersion {
    [CmdletBinding()]
    param()

    $lines = @(Invoke-CopilotProviderCommand -Arguments @('--version'))
    foreach ($rawLine in $lines) {
        $line = $rawLine.Trim()
        if ($line -match 'GitHub Copilot CLI\s+(?<ver>\d+\.\d+\.\d+(?:-[A-Za-z0-9]+(?:\.[A-Za-z0-9]+)*)?)(?:\.?(?:\s|$))' -or
            $line -cmatch '\Av?(?<ver>\d+\.\d+\.\d+(?:-[A-Za-z0-9]+(?:\.[A-Za-z0-9]+)*)?)\z') {
            return $Matches['ver']
        }
    }
    throw "Unable to parse installed Copilot CLI version from 'copilot --version': $($lines -join ' ')"
}

function Resolve-CopilotOptionalModule {
    [CmdletBinding()]
    param()

    $loaded = Get-Module -Name 'Shmuelie.Copilot'
    if (-not $loaded) {
        $available = Get-Module -ListAvailable -Name 'Shmuelie.Copilot' -ErrorAction Stop | Select-Object -First 1
        if (-not $available) {
            return $false
        }
        Import-Module -Name 'Shmuelie.Copilot' -ErrorAction Stop
    }

    $hasGet = [bool](Get-Command -Name 'Shmuelie.Copilot\Get-CopilotPlugin' -ListImported -ErrorAction Ignore)
    $hasUpdate = [bool](Get-Command -Name 'Shmuelie.Copilot\Update-CopilotPlugin' -ListImported -ErrorAction Ignore)
    return ($hasGet -and $hasUpdate)
}

function Get-CopilotProviderPlugins {
    [CmdletBinding()]
    param()

    $useModule = Resolve-CopilotOptionalModule
    $plugins = [System.Collections.Generic.List[object]]::new()

    if ($useModule) {
        $records = @(Shmuelie.Copilot\Get-CopilotPlugin -ErrorAction Stop)
        foreach ($record in $records) {
            if ($null -eq $record -or -not $record.PSObject.Properties['FullName'] -or
                [string]::IsNullOrWhiteSpace([string]$record.FullName)) {
                throw 'Shmuelie.Copilot\Get-CopilotPlugin returned an invalid plugin object.'
            }
            $managed = if ($record.PSObject.Properties['Managed']) { [bool]$record.Managed } else { $true }
            $source = if ($record.PSObject.Properties['Source']) { [string]$record.Source } else { '' }
            $version = if ($record.PSObject.Properties['Version'] -and $null -ne $record.Version) { [string]$record.Version } else { '' }
            $plugins.Add([pscustomobject]@{
                FullName = [string]$record.FullName
                Version  = $version
                Managed  = $managed
                Source   = $source
                Record   = $record
            })
        }
    } else {
        $lines = @(Invoke-CopilotProviderCommand -Arguments @('plugin', 'list', '--json'))
        $json = ($lines -join [Environment]::NewLine).Trim()
        if (-not [string]::IsNullOrWhiteSpace($json)) {
            try {
                $parsed = $json | ConvertFrom-Json -AsHashtable -NoEnumerate -Depth 16
            } catch {
                throw "copilot plugin list --json returned invalid JSON: $($_.Exception.Message)"
            }
            if ($parsed -isnot [System.Collections.IList]) {
                throw 'copilot plugin list --json must return a JSON array.'
            }
            foreach ($entry in $parsed) {
                if ($entry -isnot [System.Collections.IDictionary] -or
                    -not $entry.Contains('name') -or $entry['name'] -isnot [string] -or
                    [string]::IsNullOrWhiteSpace($entry['name'])) {
                    throw 'copilot plugin list --json returned an invalid plugin entry.'
                }
                $name = [string]$entry['name']
                $marketplace = if ($entry.Contains('marketplace') -and $null -ne $entry['marketplace']) { [string]$entry['marketplace'] } else { '' }
                $fullName = if ($marketplace) { "$name@$marketplace" } else { $name }
                $version = if ($entry.Contains('version') -and $null -ne $entry['version']) { [string]$entry['version'] } else { '' }
                $source = if ($entry.Contains('source') -and $null -ne $entry['source']) { [string]$entry['source'] } else { '' }
                $managed = -not [string]::Equals($source, 'builtin', [System.StringComparison]::OrdinalIgnoreCase) -and
                    -not [string]::Equals($source, 'plugin-dir', [System.StringComparison]::OrdinalIgnoreCase)
                $plugins.Add([pscustomobject]@{
                    FullName = $fullName
                    Version  = $version
                    Managed  = $managed
                    Source   = $source
                    Record   = $null
                })
            }
        }
    }

    [pscustomobject]@{
        UseCopilotModule = $useModule
        Plugins          = $plugins.ToArray()
    }
}

function Update-CopilotProviderTarget {
    <#
    .SYNOPSIS
        Update the approved Copilot CLI channel or one managed Copilot plugin and observe its version.
    .DESCRIPTION
        Private adapter callback. The aggregate command supplies Confirm false
        after approving this exact target. Native diagnostics are written to
        Verbose; failures propagate to the core as typed Failed results.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][psobject]$Target)

    $kind = $Target.Data.Kind
    $expectedTarget = switch ($kind) {
        'Cli' { 'cli:copilot' }
        'Plugin' {
            Assert-CopilotProviderPluginName -Name $Target.Data.Name
            "plugin:$($Target.Data.Name)"
        }
        default { throw "Unsupported Copilot target kind '$kind'." }
    }

    if ($Target.Target -cne $expectedTarget) {
        throw 'Copilot target identity does not match its payload data.'
    }
    if (-not $PSCmdlet.ShouldProcess($Target.Target, 'Update Copilot CLI or plugin')) {
        return New-PackageUpdateResult -Provider Copilot -Target $Target.Target -PreviousVersion $Target.PreviousVersion -Status Skipped -Reason 'Update was not confirmed.'
    }

    if ($kind -eq 'Cli') {
        $channel = $Target.Data.Channel
        if ($channel -cnotin @('stable', 'prerelease')) {
            throw "Copilot target channel '$channel' is invalid; expected 'stable' or 'prerelease'."
        }
        Invoke-CopilotProviderCommand -Arguments @('update', $channel) |
            ForEach-Object { Write-Verbose $_ }
        $version = Get-CopilotCliVersion
        $status = if ($Target.PreviousVersion -and $version -ceq $Target.PreviousVersion) { 'Unchanged' } else { 'Updated' }
        return New-PackageUpdateResult -Provider Copilot -Target $Target.Target `
            -PreviousVersion $Target.PreviousVersion `
            -ResultingVersion $version `
            -Status $status
    }

    $pluginName = $Target.Data.Name
    if ([bool]$Target.Data.UseCopilotModule) {
        $updateResults = @(Shmuelie.Copilot\Update-CopilotPlugin -InputObject $Target.Data.Plugin -Confirm:$false -ErrorAction Stop)
        if ($updateResults.Count -ne 1 -or
            -not $updateResults[0].PSObject.Properties['Success'] -or
            $updateResults[0].Success -isnot [bool]) {
            throw "Shmuelie.Copilot\Update-CopilotPlugin returned invalid output for '$pluginName'."
        }
        if (-not $updateResults[0].Success) {
            $errText = if ($updateResults[0].PSObject.Properties['Error'] -and $updateResults[0].Error) {
                [string]$updateResults[0].Error
            } else {
                "Update-CopilotPlugin reported failure for '$pluginName'."
            }
            throw $errText
        }
    } else {
        Invoke-CopilotProviderCommand -Arguments @('plugin', 'update', $pluginName) |
            ForEach-Object { Write-Verbose $_ }
    }

    $after = Get-CopilotProviderPlugins
    $observed = @($after.Plugins | Where-Object { $_.FullName -ieq $pluginName })
    if ($observed.Count -ne 1) {
        throw "Cannot observe installed Copilot plugin '$pluginName' after update."
    }
    $version = if ([string]::IsNullOrWhiteSpace($observed[0].Version)) { $null } else { $observed[0].Version }
    $status = if ($Target.PreviousVersion -and $version -and $version -ceq $Target.PreviousVersion) {
        'Unchanged'
    } else {
        'Updated'
    }
    New-PackageUpdateResult -Provider Copilot -Target $Target.Target `
        -PreviousVersion $Target.PreviousVersion `
        -ResultingVersion $version `
        -Status $status
}
