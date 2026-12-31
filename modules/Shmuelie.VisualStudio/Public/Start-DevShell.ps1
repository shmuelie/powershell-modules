function Start-DevShell {
    <#
    .SYNOPSIS
        Starts a nested PowerShell session for a Visual Studio developer environment.

    .DESCRIPTION
        Starts pwsh inline in the current window and waits until the nested shell
        exits. The selected Visual Studio year is passed to the child process via
        VSDEV_VERSION, with VSDEV_CHANNEL carrying the selected channel and
        VSDEV_ARCH and VSDEV_HOSTARCH carrying architecture
        choices. Normal PowerShell profiles run first; the module then initializes
        the exact selected installation using VsDevCmd.bat before interactive use.
        No PSVSEnv or custom profile initialization is required. A profile may
        use this module's Set-VS commands with the VSDEV_* values; an exactly
        matching environment is reused, while conflicting toolsets fail.

        The child receives a clean login PATH and restored or cleared inherited
        toolset variables. The parent's environment is unchanged. The caller's
        filesystem working directory is restored after profiles have run.
        Complete, launchable installations of Visual Studio 2017, 2019, 2022,
        and 2026, including Build Tools, are supported. Release installations
        are selected by default; -Channel Preview selects only Previews.

    .PARAMETER Version
        Visual Studio year to request, such as 2022 or 2026. Defaults to the
        latest year available in the selected channel.

    .PARAMETER Arch
        Target architecture to pass to the child session through VSDEV_ARCH.
        Defaults to amd64.
        Alias: Architecture.

    .PARAMETER Channel
        Installation channel to select: Release (default) or Preview.

    .PARAMETER HostArch
        Host architecture to pass to the child session through VSDEV_HOSTARCH.
        Defaults to amd64.
        Alias: HostArchitecture.

    .PARAMETER WorkingDirectory
        Filesystem directory for the nested shell. Defaults to the caller's
        current location and must resolve to an existing filesystem directory.

    .PARAMETER ArgumentList
        Additional pwsh arguments to pass to the nested shell. Startup switches
        are passed before Start-DevShell's internal -EncodedCommand bootstrap.
        When -Command/-c or -File/-f is provided, Start-DevShell executes that
        command or script after Visual Studio initialization.

    .EXAMPLE
        Start-DevShell
        Starts a nested PowerShell session for the latest discoverable Visual
        Studio developer environment.

    .EXAMPLE
        Start-DevShell 2022
        Starts a nested PowerShell session requesting Visual Studio 2022.
    .EXAMPLE
        Start-DevShell 2022 -WhatIf
        Shows the nested developer shell that would be launched without
        starting a child process.
    .EXAMPLE
        Start-DevShell 2026 -Channel Preview
        Starts a nested shell using VS 2026 Preview.
    .EXAMPLE
        Start-DevShell -Architecture arm64 -HostArchitecture amd64
        Uses parameter aliases while launching a nested shell.
    .EXAMPLE
        Start-DevShell -WorkingDirectory 'D:\src\repo' -ArgumentList '-NoProfile'
        Starts in the requested filesystem directory and forwards startup flags.
    .EXAMPLE
        Start-DevShell 2026 -ArgumentList @('-Command', 'Get-Command msbuild')
        Initializes Visual Studio first, then runs the command in the child shell.
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.VisualStudio/Start-DevShell.html')]
    param(
        [Parameter(Position = 0)]
        [ArgumentCompleter({
            param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
            $channel = if ($fakeBoundParameters.ContainsKey('Channel')) { $fakeBoundParameters['Channel'] } else { 'Release' }
            Get-InstalledVsVersion -Channel $channel |
                Where-Object { "$_" -like "$wordToComplete*" } |
                ForEach-Object { "$_" }
        })]
        [int]$Version,

        [Alias('Architecture')]
        [ValidateSet('x86', 'amd64', 'arm', 'arm64')]
        [string]$Arch = 'amd64',

        [Alias('HostArchitecture')]
        [ValidateSet('x86', 'amd64', 'arm64')]
        [string]$HostArch = 'amd64',

        [ValidateSet('Release', 'Preview')]
        [string]$Channel = 'Release',

        [string]$WorkingDirectory,

        [AllowNull()]
        [string[]]$ArgumentList
    )

    Assert-WindowsOnly -CommandName $MyInvocation.MyCommand.Name

    $installations = @(Get-VsDeveloperInstallation -Channel $Channel)
    if ($installations.Count -eq 0) {
        throw "No complete, launchable Visual Studio $Channel installations with VsDevCmd.bat were found."
    }

    $selectedVersion = if ($PSBoundParameters.ContainsKey('Version')) { $Version } else { $installations[0].Year }
    $installation = $installations | Where-Object Year -EQ $selectedVersion | Select-Object -First 1
    if (-not $installation) {
        $installedVersions = @($installations.Year | Sort-Object -Descending -Unique)
        throw "Visual Studio $selectedVersion is not available in the $Channel channel. Available versions: $($installedVersions -join ', ')."
    }

    $workingDirectoryPath = Resolve-VsDevShellWorkingDirectory -Path $WorkingDirectory -PathProvided:$PSBoundParameters.ContainsKey('WorkingDirectory')
    $target = "Visual Studio $selectedVersion $Channel ($Arch, host $HostArch) in $workingDirectoryPath"
    if ($PSCmdlet.ShouldProcess($target, 'Start nested developer shell')) {
        $environment = Get-VsCleanChildEnvironment
        $environment['VSDEV_VERSION'] = [string]$selectedVersion
        $environment['VSDEV_CHANNEL'] = $Channel
        $environment['VSDEV_ARCH'] = $Arch
        $environment['VSDEV_HOSTARCH'] = $HostArch
        $arguments = Get-VsDevShellArguments -Installation $installation -Architecture $Arch -HostArchitecture $HostArch -WorkingDirectory $workingDirectoryPath -ArgumentList $ArgumentList
        Invoke-DevShellProcess -Environment $environment -ArgumentList $arguments -WorkingDirectory $workingDirectoryPath
    }
}
