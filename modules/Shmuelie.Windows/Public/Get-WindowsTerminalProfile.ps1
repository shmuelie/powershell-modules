function Get-WindowsTerminalProfile {
    <#
    .SYNOPSIS
        Get Windows Terminal profiles by name or GUID.
    .DESCRIPTION
        Searches for profiles across settings.json and fragment JSON files.
        Without parameters, returns the current session's profile (from WT_PROFILE_ID).
    .PARAMETER Name
        Filter by profile name. Supports wildcards.
    .PARAMETER Id
        Filter by profile GUID (e.g., {574e775e-...}).
    .PARAMETER IncludeFragments
        Also search fragment JSON files in LOCALAPPDATA and ProgramData.
        Enabled by default when searching by Id, since fragments may define
        profiles not present in settings.json. This does not select all profiles;
        use -Name '*' to enumerate profiles rather than the current profile.
    .EXAMPLE
        Get-WindowsTerminalProfile
        Returns the current session's terminal profile.
    .EXAMPLE
        Get-WindowsTerminalProfile -Name *Elevated*
        Returns all profiles with "Elevated" in the name.
    .EXAMPLE
        Get-WindowsTerminalProfile -Name PowerShell
        Returns the PowerShell profile.
    .EXAMPLE
        Get-WindowsTerminalProfile -Name '*' -IncludeFragments
        Returns all profiles including those from fragment files.
    .NOTES
        Windows only.
    #>
    [CmdletBinding(DefaultParameterSetName = 'Current', HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Windows/Get-WindowsTerminalProfile.html')]
    param(
        [Parameter(ParameterSetName = 'ByName', Position = 0)]
        [string]$Name,

        [Parameter(ParameterSetName = 'ById')]
        [string]$Id,

        [switch]$IncludeFragments
    )

    Assert-WindowsOnly -CommandName $MyInvocation.MyCommand.Name

    $profiles = @()

    # Collect profiles from settings.json
    $settings = Get-WindowsTerminalSettings
    if ($settings -and $settings.profiles -and $settings.profiles.list) {
        $profiles += @($settings.profiles.list)
    }

    # Collect profiles from fragment files
    if ($IncludeFragments -or $PSCmdlet.ParameterSetName -eq 'ById' -or $PSCmdlet.ParameterSetName -eq 'Current') {
        $fragmentDirs = @(
            Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\Fragments'
            Join-Path $env:ProgramData 'Microsoft\Windows Terminal\Fragments'
        )
        foreach ($dir in $fragmentDirs) {
            if (-not (Test-Path $dir)) { continue }
            foreach ($file in Get-ChildItem $dir -Recurse -Filter '*.json' -ErrorAction SilentlyContinue) {
                $fragment = Get-Content $file.FullName -Raw | ConvertFrom-Json -ErrorAction SilentlyContinue
                if ($fragment.profiles) {
                    $profiles += @($fragment.profiles)
                }
            }
        }
    }

    # Filter
    switch ($PSCmdlet.ParameterSetName) {
        'Current' {
            if ($env:WT_PROFILE_ID) {
                $profiles | Where-Object guid -eq $env:WT_PROFILE_ID | Select-Object -First 1
            } else {
                Write-Verbose "Not running in Windows Terminal (WT_PROFILE_ID not set)."
            }
        }
        'ByName' {
            $profiles | Where-Object { $_.name -like $Name }
        }
        'ById' {
            $profiles | Where-Object guid -eq $Id | Select-Object -First 1
        }
    }
}
