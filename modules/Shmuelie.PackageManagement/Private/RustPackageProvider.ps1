function Get-RustPackageProvider {
    <#
    .SYNOPSIS
        Describe the cross-platform Rust (rustup and cargo) adapter without probing dependencies.
    .DESCRIPTION
        Supports rustup toolchains (plus rustup self-update when reported by
        rustup check) and cargo-installed binaries on Windows, Linux, and macOS.
        Reports Skipped when neither rustup nor cargo is available on PATH.
        Prefers cargo-install-update when installed so git, feature, and custom
        registry metadata are preserved; otherwise restricts fallback updates to
        plain crates.io installs from cargo install --list, skipping git, local
        path, and custom registry installs.
    #>
    [CmdletBinding()]
    param()

    [pscustomobject]@{
        Name             = 'Rust'
        Platforms        = @('Windows', 'Linux', 'MacOS')
        RequiredModules  = @()
        RequiredCommands = @()
        OptionNames      = @()
        TestAvailable    = {
            param([hashtable]$Options)
            $hasRustup = [bool](Get-Command -Name 'rustup' -ListImported -ErrorAction Ignore)
            $hasCargo = [bool](Get-Command -Name 'cargo' -ListImported -ErrorAction Ignore)
            if (-not $hasRustup -and -not $hasCargo) {
                return [pscustomobject]@{
                    Available = $false
                    Reason    = "Install rustup or cargo and expose it on PATH for provider 'Rust'."
                }
            }
            [pscustomobject]@{ Available = $true; Reason = $null }
        }
        GetTargets       = {
            param([hashtable]$Options)
            $hasRustup = [bool](Get-Command -Name 'rustup' -ListImported -ErrorAction Ignore)
            $hasCargo = [bool](Get-Command -Name 'cargo' -ListImported -ErrorAction Ignore)

            if ($hasRustup) {
                foreach ($entry in @(Get-RustupCheckEntries)) {
                    if (-not $entry.UpdateAvailable) { continue }
                    if ($entry.Kind -eq 'RustupSelf') {
                        New-PackageUpdateTarget -Target 'rustup:self' `
                            -PreviousVersion $entry.CurrentVersion `
                            -ProposedVersion $entry.ProposedVersion `
                            -Data @{ Kind = 'RustupSelf'; Name = 'rustup' }
                    } else {
                        New-PackageUpdateTarget -Target "rustup:$($entry.Name)" `
                            -PreviousVersion $entry.CurrentVersion `
                            -ProposedVersion $entry.ProposedVersion `
                            -Data @{ Kind = 'RustupToolchain'; Name = $entry.Name }
                    }
                }
            }

            if ($hasCargo) {
                $hasCargoInstallUpdate = [bool](Get-Command -Name 'cargo-install-update' -ListImported -ErrorAction Ignore)
                if ($hasCargoInstallUpdate) {
                    foreach ($pkg in @(Get-CargoInstallUpdateEntries)) {
                        if (-not $pkg.NeedsUpdate) { continue }
                        New-PackageUpdateTarget -Target "cargo:$($pkg.Name)" `
                            -PreviousVersion $pkg.InstalledVersion `
                            -ProposedVersion $pkg.LatestVersion `
                            -Data @{ Kind = 'CargoInstallUpdate'; Name = $pkg.Name }
                    }
                } else {
                    foreach ($crate in @(Get-CargoInstalledCrates)) {
                        if (-not $crate.IsCratesIo) {
                            Write-Verbose "Skipping non-crates.io cargo package '$($crate.Name)' ($($crate.Source)); install cargo-update (cargo-install-update) to update git, local-path, or custom-registry binaries."
                            continue
                        }
                        New-PackageUpdateTarget -Target "cargo:$($crate.Name)" `
                            -PreviousVersion $crate.Version `
                            -Data @{ Kind = 'CargoCrate'; Name = $crate.Name }
                    }
                }
            }
        }
        Update           = {
            param($Target, [hashtable]$Options)
            Update-RustProviderTarget -Target $Target -Confirm:$false
        }
    }
}

function Assert-RustToolchainName {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Name)

    if ($Name -cnotmatch '\A[A-Za-z0-9][A-Za-z0-9._-]*\z') {
        throw "Rust provider rejected invalid toolchain identifier '$Name'."
    }
}

function Assert-CargoCrateName {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Name)

    if ($Name -cnotmatch '\A[A-Za-z0-9][A-Za-z0-9_-]*\z') {
        throw "Rust provider rejected invalid cargo crate identifier '$Name'."
    }
}

function Format-RustVersionToken {
    param([Parameter(Mandatory)][string]$Version)

    $trimmed = $Version.Trim()
    if ($trimmed -cmatch '\Av(?=\d+\.)') {
        return $trimmed.Substring(1)
    }
    return $trimmed
}

function Invoke-RustProviderCommand {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('rustup', 'cargo')][string]$Executable,
        [Parameter(Mandatory)][string[]]$Arguments,
        [int[]]$AllowedExitCodes = @(0)
    )

    # rustup and cargo emit normal progress/diagnostics on stderr; rely on exit codes.
    $PSNativeCommandUseErrorActionPreference = $false
    $previousExitCode = Get-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore
    $previousValue = if ($previousExitCode) { $previousExitCode.Value } else { $null }
    try {
        $global:LASTEXITCODE = $null
        $output = if ($Executable -eq 'rustup') {
            @(& rustup @Arguments 2>&1)
        } else {
            @(& cargo @Arguments 2>&1)
        }
        $exitCode = $global:LASTEXITCODE
        if ($exitCode -isnot [int]) {
            throw "$Executable did not report a numeric exit code."
        }
        if ($exitCode -notin $AllowedExitCodes) {
            throw "$Executable $($Arguments -join ' ') failed (exit $exitCode): $($output -join [Environment]::NewLine)"
        }
        $output | ForEach-Object { $_.ToString() }
    } finally {
        if ($previousExitCode) { $global:LASTEXITCODE = $previousValue }
        else { Remove-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore }
    }
}

function Get-RustupCheckEntries {
    [CmdletBinding()]
    param()

    # rustup check exits 0 when everything is up to date and 100 when updates are available.
    $lines = @(Invoke-RustProviderCommand -Executable 'rustup' -Arguments @('check') -AllowedExitCodes @(0, 100))
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($rawLine in $lines) {
        $line = $rawLine.Trim()
        if ([string]::IsNullOrWhiteSpace($line)) { continue }

        if ($line -cmatch '\A(?<name>[A-Za-z0-9][A-Za-z0-9._-]*)\s+-\s+Update available\s*:\s*(?<current>.+?)\s*->\s*(?<proposed>.+?)\z') {
            $name = $Matches['name']
            if (-not $seen.Add($name)) {
                throw "rustup check returned duplicate entry '$name'."
            }
            $kind = if ($name -ceq 'rustup') { 'RustupSelf' } else { 'RustupToolchain' }
            [pscustomobject]@{
                Kind            = $kind
                Name            = $name
                CurrentVersion  = $Matches['current'].Trim()
                ProposedVersion = $Matches['proposed'].Trim()
                UpdateAvailable = $true
            }
        } elseif ($line -cmatch '\A(?<name>[A-Za-z0-9][A-Za-z0-9._-]*)\s+-\s+Up to date\s*:\s*(?<current>\S.*?)\z') {
            $name = $Matches['name']
            if (-not $seen.Add($name)) {
                throw "rustup check returned duplicate entry '$name'."
            }
            $kind = if ($name -ceq 'rustup') { 'RustupSelf' } else { 'RustupToolchain' }
            [pscustomobject]@{
                Kind            = $kind
                Name            = $name
                CurrentVersion  = $Matches['current'].Trim()
                ProposedVersion = $null
                UpdateAvailable = $false
            }
        } elseif ($line -cmatch '\A[A-Za-z0-9][A-Za-z0-9._-]*\s+-\s+(?:Custom toolchain|Not installed)\b') {
            Write-Verbose "Ignoring rustup check entry: $line"
        } else {
            throw "Unsupported rustup check output: $line"
        }
    }
}

function Get-CargoInstallUpdateEntries {
    [CmdletBinding()]
    param()

    $lines = @(Invoke-RustProviderCommand -Executable 'cargo' -Arguments @('install-update', '--list'))
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $sawHeader = $false

    foreach ($rawLine in $lines) {
        $line = $rawLine.Trim()
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        if ($line -cmatch '\ANo packages need updating\.?\z') { continue }
        if ($line -cmatch '\APackage\s+Installed\s+Latest\s+Needs update\z') {
            $sawHeader = $true
            continue
        }
        if ($sawHeader -and $line -cmatch '\A(?<name>[A-Za-z0-9][A-Za-z0-9_-]*)\s+(?<installed>\S+)\s+(?<latest>\S+)\s+(?<needs>Yes|No)\z') {
            $name = $Matches['name']
            if (-not $seen.Add($name)) {
                throw "cargo install-update --list returned duplicate package '$name'."
            }
            [pscustomobject]@{
                Name             = $name
                InstalledVersion = Format-RustVersionToken -Version $Matches['installed']
                LatestVersion    = Format-RustVersionToken -Version $Matches['latest']
                NeedsUpdate      = ($Matches['needs'] -ceq 'Yes')
            }
        } else {
            throw "Unsupported cargo install-update --list output: $rawLine"
        }
    }
}

function Get-CargoInstalledCrates {
    [CmdletBinding()]
    param()

    $lines = @(Invoke-RustProviderCommand -Executable 'cargo' -Arguments @('install', '--list'))
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $hasCrate = $false

    foreach ($rawLine in $lines) {
        if ([string]::IsNullOrWhiteSpace($rawLine)) { continue }
        if ($rawLine -cmatch '\A(?<name>[A-Za-z0-9][A-Za-z0-9_-]*)\s+v(?<version>[^\s:()]+):\s*\z') {
            $name = $Matches['name']
            if (-not $seen.Add($name)) {
                throw "cargo install --list returned duplicate crate '$name'."
            }
            $hasCrate = $true
            [pscustomobject]@{
                Name       = $name
                Version    = $Matches['version']
                IsCratesIo = $true
                Source     = 'crates.io'
            }
        } elseif ($rawLine -cmatch '\A(?<name>[A-Za-z0-9][A-Za-z0-9_-]*)\s+v(?<version>[^\s:()]+)\s+\((?<source>.+)\):\s*\z') {
            $name = $Matches['name']
            if (-not $seen.Add($name)) {
                throw "cargo install --list returned duplicate crate '$name'."
            }
            $hasCrate = $true
            [pscustomobject]@{
                Name       = $name
                Version    = $Matches['version']
                IsCratesIo = $false
                Source     = $Matches['source']
            }
        } elseif (-not ($hasCrate -and $rawLine -cmatch '\A\s+\S')) {
            throw "Unsupported cargo install --list output: $rawLine"
        }
    }
}

function Update-RustProviderTarget {
    <#
    .SYNOPSIS
        Update one approved rustup toolchain, rustup binary, or cargo crate and observe its version.
    .DESCRIPTION
        Private adapter callback. The aggregate command supplies Confirm false
        after approving this exact target. Native diagnostics are written to
        Verbose; malformed output and failed updates propagate to the core as
        failures.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][psobject]$Target)

    $kind = $Target.Data.Kind
    $name = $Target.Data.Name
    $expectedTarget = switch ($kind) {
        'RustupSelf' {
            if ($name -cne 'rustup') { throw "RustupSelf target name must be 'rustup'." }
            'rustup:self'
        }
        'RustupToolchain' {
            Assert-RustToolchainName -Name $name
            "rustup:$name"
        }
        'CargoInstallUpdate' {
            Assert-CargoCrateName -Name $name
            "cargo:$name"
        }
        'CargoCrate' {
            Assert-CargoCrateName -Name $name
            "cargo:$name"
        }
        default { throw "Unsupported Rust target kind '$kind'." }
    }

    if ($Target.Target -cne $expectedTarget) {
        throw 'Rust target identity does not match its toolchain or crate data.'
    }
    if (-not $PSCmdlet.ShouldProcess($Target.Target, 'Update Rust toolchain or cargo binary')) {
        return New-PackageUpdateResult -Provider Rust -Target $Target.Target -PreviousVersion $Target.PreviousVersion -Status Skipped -Reason 'Update was not confirmed.'
    }

    switch ($kind) {
        'RustupSelf' {
            Invoke-RustProviderCommand -Executable 'rustup' -Arguments @('self', 'update') |
                ForEach-Object { Write-Verbose $_ }
            $observed = @(Get-RustupCheckEntries | Where-Object { $_.Kind -eq 'RustupSelf' })
            if ($observed.Count -ne 1) {
                throw 'Cannot observe rustup version after self update.'
            }
            $version = $observed[0].CurrentVersion
        }
        'RustupToolchain' {
            Invoke-RustProviderCommand -Executable 'rustup' -Arguments @('update', $name) |
                ForEach-Object { Write-Verbose $_ }
            $observed = @(Get-RustupCheckEntries | Where-Object { $_.Kind -eq 'RustupToolchain' -and $_.Name -ceq $name })
            if ($observed.Count -ne 1) {
                throw "Cannot observe installed rustup toolchain '$name' after update."
            }
            $version = $observed[0].CurrentVersion
        }
        'CargoInstallUpdate' {
            Invoke-RustProviderCommand -Executable 'cargo' -Arguments @('install-update', $name) |
                ForEach-Object { Write-Verbose $_ }
            $observed = @(Get-CargoInstallUpdateEntries | Where-Object { $_.Name -ieq $name })
            if ($observed.Count -ne 1) {
                throw "Cannot observe installed cargo package '$name' after cargo install-update."
            }
            $version = $observed[0].InstalledVersion
        }
        'CargoCrate' {
            Invoke-RustProviderCommand -Executable 'cargo' -Arguments @('install', $name) |
                ForEach-Object { Write-Verbose $_ }
            $observed = @(Get-CargoInstalledCrates | Where-Object { $_.IsCratesIo -and $_.Name -ieq $name })
            if ($observed.Count -ne 1) {
                throw "Cannot observe installed crates.io cargo package '$name' after cargo install."
            }
            $version = $observed[0].Version
        }
    }

    if (-not $version -or -not $Target.PreviousVersion) {
        throw "Cannot determine a version change for Rust target '$($Target.Target)'; its previous or observed version is unknown."
    }
    $status = if ($version -ceq $Target.PreviousVersion) { 'Unchanged' } else { 'Updated' }
    New-PackageUpdateResult -Provider Rust -Target $Target.Target -PreviousVersion $Target.PreviousVersion -ResultingVersion $version -Status $status
}
