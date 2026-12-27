function Install-DotNetSdk {
    <#
    .SYNOPSIS
        Install a user-local .NET SDK using Microsoft's dotnet-install script.
    .DESCRIPTION
        Installs an exact version, or resolves the latest version of a channel.
        Existing matching SDKs in the selected directory are not reinstalled.
        Architectures cannot be mixed in one directory. Downloads, installation,
        persistent user PATH, and current process PATH have separate ShouldProcess
        decisions. Neither PATH nor DOTNET_ROOT is changed by default.
        Windows checks Authenticode when present. Linux/macOS require bash and
        GPG and verify Microsoft's detached signature in an isolated keyring.
        Staging content is created below the current filesystem directory and
        removed even on failure. Installation failures can leave partial SDK files.
        Existing non-versioned hosts are preserved; the highest versioned hostfxr
        supplies runtime resolution. Before success, the exact SDK is launched
        with the selected host to verify compatibility (except under WhatIf).
        An incompatible host requires a separate InstallDir or explicit servicing.
        Environment access failures terminate even under caller preference Continue.
    .PARAMETER Version
        Exact three-part SDK version, optionally with a prerelease suffix.
        Cannot be combined with Channel or Quality.
    .PARAMETER Channel
        LTS (default), STS, a major.minor release, or a major.minor.Nxx feature
        band (.NET 5+). Resolves the latest available version on each invocation.
    .PARAMETER Quality
        daily, preview, or GA. Requires an explicit numeric .NET 5+ channel.
    .PARAMETER Architecture
        auto (the OS architecture), amd64/x64, x86, arm64, arm, s390x, ppc64le,
        or riscv64. Availability depends on the selected SDK and operating system.
    .PARAMETER InstallDir
        Filesystem installation directory. Defaults to LocalAppData/Microsoft/dotnet
        on Windows and HOME/.dotnet on Linux/macOS, independent of DOTNET_INSTALL_DIR.
        Use separate directories for different architectures.
    .PARAMETER AddToProcessPath
        Prepend the installation directory to this process's PATH if absent.
    .PARAMETER AddToUserPath
        Prepend to Windows persistent user PATH and this process's PATH if absent.
        On Linux/macOS, throws before any download, installation, or PATH change.
    .OUTPUTS
        DotNetSdkInstallResult with requested/resolved version and channel, quality,
        architecture, InstallDir, Status (Installed, AlreadyInstalled, or Skipped),
        ProcessPathChanged, and UserPathChanged. Failures terminate without a result.
    .EXAMPLE
        Install-DotNetSdk -Version 8.0.412
        Install exactly this SDK without changing PATH.
    .EXAMPLE
        Install-DotNetSdk -Channel 10.0 -Quality GA -AddToProcessPath
        Install the latest stable SDK on the channel and opt into process PATH.
    .EXAMPLE
        Install-DotNetSdk -Channel LTS -InstallDir ./sdk -WhatIf
        Preview without downloading or invoking an installer or changing PATH.
    .LINK
        https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DotNet/Install-DotNetSdk.html
    .LINK
        https://learn.microsoft.com/dotnet/core/tools/dotnet-install-script
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Channel', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.DotNet/Install-DotNetSdk.html')]
    [OutputType('DotNetSdkInstallResult')]
    param(
        [Parameter(Mandatory, ParameterSetName = 'Version')]
        [ValidatePattern('^[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z]+(?:[.-][0-9A-Za-z]+)*)?\z')]
        [string]$Version,

        [Parameter(ParameterSetName = 'Channel')]
        [ValidatePattern('^(?i:LTS|STS|[0-9]+\.[0-9]+(?:\.[0-9]xx)?)\z')]
        [string]$Channel = 'LTS',

        [Parameter(ParameterSetName = 'Channel')]
        [ValidateSet('daily', 'preview', 'GA')]
        [string]$Quality,

        [ValidateSet('auto', 'amd64', 'x64', 'x86', 'arm64', 'arm', 's390x', 'ppc64le', 'riscv64')]
        [string]$Architecture = 'auto',

        [ValidateNotNullOrEmpty()]
        [string]$InstallDir,

        [switch]$AddToProcessPath,
        [switch]$AddToUserPath
    )
    $ErrorActionPreference = 'Stop'
    $platform = Get-DotNetSdkPlatform
    $windows = $platform -eq 'Windows'
    if ($AddToUserPath -and -not $windows) {
        throw [PlatformNotSupportedException]::new('-AddToUserPath is supported only on Windows. Use -AddToProcessPath instead.')
    }
    if ($Quality -and ($Channel -notmatch '^\d+\.' -or [int]($Channel.Split('.')[0]) -lt 5)) {
        throw 'Quality requires a numeric .NET 5+ Channel, not LTS or STS.'
    }
    if ($Channel -match 'xx$' -and [int]($Channel.Split('.')[0]) -lt 5) {
        throw 'SDK feature-band channels require .NET 5 or later.'
    }
    $Architecture = $Architecture.ToLowerInvariant()
    if ($Architecture -eq 'auto') { $Architecture = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant() }
    if ($Architecture -eq 'amd64') { $Architecture = 'x64' }
    $allowedArchitectures = if ($windows) { @('x64', 'x86', 'arm64', 'arm') }
        elseif ($platform -eq 'macOS') { @('x64', 'arm64') }
        else { @('x64', 'x86', 'arm64', 'arm', 's390x', 'ppc64le', 'riscv64') }
    if ($Architecture -notin $allowedArchitectures) { throw "Unsupported architecture '$Architecture' on $platform." }
    if (-not $InstallDir) {
        $homePath = if ($windows) { Get-DotNetSdkEnvironment -Name LOCALAPPDATA } else { $HOME }
        if ([string]::IsNullOrWhiteSpace($homePath)) { throw 'Cannot determine the user-local SDK directory; specify InstallDir.' }
        $InstallDir = if ($windows) { Join-Path $homePath 'Microsoft' 'dotnet' } else { Join-Path $homePath '.dotnet' }
    }
    if ([string]::IsNullOrWhiteSpace($InstallDir) -or $InstallDir -match '[\x00-\x1f\x7f"*?<>|]' -or
        $InstallDir.Contains([string][IO.Path]::PathSeparator)) {
        throw 'InstallDir must be a literal filesystem path without control characters, wildcards, quotes, or PATH separators.'
    }
    $provider = $null
    $drive = $null
    $InstallDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($InstallDir, [ref]$provider, [ref]$drive)
    if ($provider.Name -ne 'FileSystem') { throw 'InstallDir must be a filesystem path.' }
    if ($IsWindows -and $InstallDir.Substring([IO.Path]::GetPathRoot($InstallDir).Length).Contains(':')) {
        throw 'InstallDir must not contain alternate data stream syntax.'
    }
    if (Test-Path -LiteralPath $InstallDir -PathType Leaf -ErrorAction Stop) { throw 'InstallDir refers to a file, not a directory.' }
    $hostPath = Join-Path $InstallDir $(if ($windows) { 'dotnet.exe' } else { 'dotnet' })
    $hostExists = Test-Path -LiteralPath $hostPath -PathType Leaf -ErrorAction Stop
    if ($hostExists -and (Get-DotNetSdkHostArchitecture -Path $hostPath) -ne $Architecture) {
        throw 'InstallDir contains a different dotnet architecture. Specify a separate directory.'
    }
    $resolvedVersion = $Version
    $status = 'Skipped'
    $ready = $hostExists -and $Version -and (Test-DotNetSdkInstalled -InstallDir $InstallDir -Version $Version)
    if ($ready) { $status = 'AlreadyInstalled' }
    elseif ($PSCmdlet.ShouldProcess("https://dot.net/v1/dotnet-install.$(if ($windows) { 'ps1' } else { 'sh' })", 'Download and verify Microsoft SDK installer')) {
        $directory = Join-Path $ExecutionContext.SessionState.Path.CurrentFileSystemLocation.ProviderPath ('.dotnet-install-' + [guid]::NewGuid().ToString('N'))
        $created = $false
        try {
            $null = New-Item -ItemType Directory -Path $directory -ErrorAction Stop
            $created = $true
            $name = if ($windows) { 'dotnet-install.ps1' } else { 'dotnet-install.sh' }
            $installer = Get-DotNetSdkInstallerFile -Name $name -Directory $directory
            Test-DotNetSdkInstaller -Installer $installer -Platform $platform -Directory $directory
            $executable = if ($windows) { Join-Path $PSHOME 'pwsh.exe' }
                else { (Get-Command bash -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source }
            # Keep the one-element Unix prefix as an array, not a string that
            # concatenates subsequent argument arrays into a single token.
            [string[]]$prefix = if ($windows) { @('-NoProfile', '-NonInteractive', '-File', $installer) } else { @($installer) }
            $common = if ($windows) { @('-Architecture', $Architecture, '-InstallDir', $InstallDir, '-NoPath', '-ZipPath', (Join-Path $directory 'sdk.zip')) }
                else { @('--architecture', $Architecture, '--install-dir', $InstallDir, '--no-path', '--zip-path', (Join-Path $directory 'sdk.tar.gz')) }
            $environment = @{ TMPDIR = $directory; TEMP = $directory; TMP = $directory; DOTNET_CLI_UI_LANGUAGE = 'en-US' }
            if (-not $Version) {
                $selection = if ($windows) { @('-Channel', $Channel, '-DryRun') } else { @('--channel', $Channel, '--dry-run') }
                if ($Quality) { $selection += @($(if ($windows) { '-Quality' } else { '--quality' }), $Quality) }
                $output = Invoke-DotNetSdkProcess -FilePath $executable -Arguments ($prefix + $common + $selection) -Environment $environment
                # Parse only the validated version token; never execute the printed command.
                $matchesFound = [regex]::Matches($output, '(?im)^.*Repeatable invocation:.*?--?version\s+"(?<version>[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z]+(?:[.-][0-9A-Za-z]+)*)?)"')
                if ($matchesFound.Count -ne 1) { throw 'Installer did not resolve exactly one valid SDK version.' }
                $resolvedVersion = $matchesFound[0].Groups['version'].Value
            }
            $ready = $hostExists -and (Test-DotNetSdkInstalled -InstallDir $InstallDir -Version $resolvedVersion)
            if ($ready) { $status = 'AlreadyInstalled' }
            elseif ($PSCmdlet.ShouldProcess("$InstallDir ($Architecture, $resolvedVersion)", 'Install .NET SDK')) {
                $selection = @($(if ($windows) { '-Version' } else { '--version' }), $resolvedVersion)
                # The muxer loads the highest versioned hostfxr. SDK feature-band
                # order says nothing about the age of its bundled host/runtime.
                if ($hostExists) {
                    $selection += $(if ($windows) { '-SkipNonVersionedFiles' } else { '--skip-non-versioned-files' })
                }
                $output = Invoke-DotNetSdkProcess -FilePath $executable -Arguments ($prefix + $common + $selection) -Environment $environment
                Write-Verbose $output
                if (-not (Test-Path -LiteralPath $hostPath -PathType Leaf -ErrorAction Stop) -or
                    (Get-DotNetSdkHostArchitecture -Path $hostPath) -ne $Architecture -or
                    -not (Test-DotNetSdkInstalled -InstallDir $InstallDir -Version $resolvedVersion)) {
                    throw "Installer exited successfully but SDK '$resolvedVersion' ($Architecture) was not found in '$InstallDir'."
                }
                $ready = $true
                $status = 'Installed'
            }
        } finally {
            if ($created -and (Test-Path -LiteralPath $directory)) {
                Remove-Item -LiteralPath $directory -Recurse -Force -Confirm:$false -WhatIf:$false -ErrorAction Stop
            }
        }
    } elseif ($WhatIfPreference) {
        $null = $PSCmdlet.ShouldProcess("$InstallDir ($Architecture)", 'Install .NET SDK')
    }
    if ($ready -and -not $WhatIfPreference) {
        Assert-DotNetSdkCompatibility -HostPath $hostPath -InstallDir $InstallDir -Version $resolvedVersion
    }
    $userChanged = $false
    $processChanged = $false
    foreach ($target in @('User', 'Process')) {
        $requested = if ($target -eq 'User') { $AddToUserPath } else { $AddToProcessPath -or $AddToUserPath }
        if (-not $requested) { continue }
        $oldPath = Get-DotNetSdkEnvironment -Name PATH -Target $target
        $newPath = Get-DotNetSdkPathUpdate -Path $oldPath -InstallDir $InstallDir -Platform $platform
        if ($oldPath -cne $newPath -and $PSCmdlet.ShouldProcess("$target PATH", "Add $InstallDir") -and $ready) {
            Set-DotNetSdkEnvironment -Name PATH -Value $newPath -Target $target
            if ($target -eq 'User') { $userChanged = $true } else { $processChanged = $true }
        }
    }
    [pscustomobject]@{
        PSTypeName = 'DotNetSdkInstallResult'
        RequestedVersion = $Version
        RequestedChannel = $(if (-not $Version) { $Channel } else { $null })
        Quality = $Quality
        ResolvedVersion = $resolvedVersion
        ResolvedChannel = $(if ($resolvedVersion) { ($resolvedVersion -split '\.')[0..1] -join '.' } else { $null })
        Architecture = $Architecture
        InstallDir = $InstallDir
        Status = $status
        ProcessPathChanged = $processChanged
        UserPathChanged = $userChanged
    }
}
