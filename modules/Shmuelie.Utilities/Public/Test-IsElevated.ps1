function Test-IsElevated {
    <#
    .SYNOPSIS
    Check if current session is elevated.
    .DESCRIPTION
    Returns $true if the session is running with administrator privileges on Windows
    or as root on non-Windows platforms.
    .EXAMPLE
    Test-IsElevated
    Returns $true if the current session is elevated.
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/Test-IsElevated.html')]
    param()

	if ($PSVersionTable.PSVersion.Major -gt 5 -and -not $IsWindows) {
		return ((id -u) -eq 0)
	}
	return ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
