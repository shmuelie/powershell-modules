function Get-SessionTitle {
    <#
    .SYNOPSIS
    Build a descriptive title for the current PowerShell session.
    .DESCRIPTION
    Returns a string like 'PowerShell 7.4.0 (X64)' with prefixes for Windows PowerShell and elevated sessions.
    .EXAMPLE
    Get-SessionTitle
    Returns 'Elevated: PowerShell 7.4.0 (X64)' when running as administrator.
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/Get-SessionTitle.html')]
    param()
    $title = "PowerShell $($PSVersionTable.PSVersion) ($([System.Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture))"
    if ($PSVersionTable.PSVersion.Major -le 5) {
        $title = "Windows $title"
    }
    if (Test-IsElevated) {
        $profileIsElevated = $global:WTProfile -and $global:WTProfile.name -match 'Elevated'
        if (-not $profileIsElevated) {
            $title = "🛡️ $title"
        }
    }
    return $title
}
