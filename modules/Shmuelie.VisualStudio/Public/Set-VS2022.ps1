function Set-VS2022 {
    <#
    .SYNOPSIS
        Initializes Visual Studio 2022 in the current PowerShell session.
    .DESCRIPTION
        Uses the newest complete, launchable installation for this year and channel,
        including Build Tools, and its VsDevCmd.bat. No PSVSEnv is required.
        Repeating the same environment is a no-op. Conflicting active toolsets
        fail; use Start-DevShell for a fresh session. Windows-only.
    .PARAMETER Architecture
        Target architecture: x86, amd64, arm, or arm64. Defaults to x86.
    .PARAMETER HostArchitecture
        Host architecture: x86, amd64, or arm64. Defaults to x86. The selected
        toolset must support the requested combination.
    .PARAMETER Channel
        Release (default) or Preview. When omitted, honors VSDEV_CHANNEL set by
        Start-DevShell so profile initialization uses the requested channel.
    .EXAMPLE
        Shmuelie.VisualStudio\Set-VS2022 -Arch amd64 -HostArch amd64
        Initializes the current session without relying on another provider.
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.VisualStudio/Set-VS2022.html')]
    param(
        [Alias('Arch')]
        [ValidateSet('x86', 'amd64', 'arm', 'arm64')]
        [string]$Architecture = 'x86',
        [Alias('HostArch')]
        [ValidateSet('x86', 'amd64', 'arm64')]
        [string]$HostArchitecture = 'x86',
        [ValidateSet('Release', 'Preview')]
        [string]$Channel = 'Release'
    )
    Set-VsYearEnvironment -Year 2022 -Architecture $Architecture -HostArchitecture $HostArchitecture -Channel $Channel -Caller $PSCmdlet
}
