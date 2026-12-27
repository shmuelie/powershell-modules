function Get-InstalledVsVersion {
    <#
    .SYNOPSIS
        Lists installed Visual Studio years that can be loaded in PowerShell.

    .DESCRIPTION
        Uses vswhere.exe to enumerate complete, launchable installations,
        including Build Tools, that contain Common7/Tools/VsDevCmd.bat. Returns
        sorted unique years for Visual Studio 2017, 2019, 2022, and 2026.
        No PSVSEnv or Set-VS provider command is required. Only release
        installations are returned by default. Use -Channel Preview to return
        only Preview installations. Discovery errors terminate rather than
        hiding failures.

        The catalog_productLineVersion field is intentionally ignored because it
        can be inconsistent across Visual Studio products.

    .PARAMETER Channel
        Installation channel to discover: Release (default) or Preview.

    .EXAMPLE
        Get-InstalledVsVersion
        Returns years such as 2022 or 2026 for eligible installed toolsets.

    .EXAMPLE
        Get-InstalledVsVersion -Channel Preview
        Returns years with eligible Preview installations.
    #>
    [OutputType([int])]
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.VisualStudio/Get-InstalledVsVersion.html')]
    param(
        [ValidateSet('Release', 'Preview')]
        [string]$Channel = 'Release'
    )

    Assert-WindowsOnly -CommandName $MyInvocation.MyCommand.Name

    Get-VsDeveloperInstallation -Channel $Channel | Select-Object -ExpandProperty Year | Sort-Object -Unique
}
