function Get-WindowsTerminalSettings {
    <#
    .SYNOPSIS
        Get the parsed Windows Terminal settings.json.
    .DESCRIPTION
        Reads and parses the Windows Terminal settings.json file. Checks both
        stable and preview package paths.
    .EXAMPLE
        Get-WindowsTerminalSettings
        Returns the parsed settings object.
    .EXAMPLE
        (Get-WindowsTerminalSettings).profiles.list | Select-Object name, guid
        Lists all profiles defined in settings.json.
    .NOTES
        Windows only.
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Windows/Get-WindowsTerminalSettings.html')]
    param()

    Assert-WindowsOnly -CommandName $MyInvocation.MyCommand.Name

    foreach ($pkg in @('Microsoft.WindowsTerminal_8wekyb3d8bbwe', 'Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe')) {
        $path = Join-Path $env:LOCALAPPDATA "Packages\$pkg\LocalState\settings.json"
        if (Test-Path $path) {
            return Get-Content $path -Raw | ConvertFrom-Json
        }
    }
    Write-Verbose "Windows Terminal settings.json not found."
}
