function Test-SshSession {
    <#
    .SYNOPSIS
    Check if the current session is connected over an inbound SSH session.
    .DESCRIPTION
    Returns $true when any standard OpenSSH server environment variable
    (SSH_CONNECTION, SSH_CLIENT, or SSH_TTY) is set to a non-whitespace value,
    and $false otherwise.

    Ignores SSH_AUTH_SOCK because it may be set locally for ssh-agent or
    outbound agent forwarding without an inbound SSH connection.
    .EXAMPLE
    Test-SshSession
    Returns $true if the current PowerShell session is running inside an inbound SSH session.
    .EXAMPLE
    if (Test-SshSession) {
        "[$env:COMPUTERNAME] "
    }
    Prefixes a prompt with the host name only when connected over SSH.
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/Test-SshSession.html')]
    [OutputType([bool])]
    param()

    foreach ($name in @('SSH_CONNECTION', 'SSH_CLIENT', 'SSH_TTY')) {
        $value = [System.Environment]::GetEnvironmentVariable($name)
        if (-not [string]::IsNullOrWhiteSpace($value)) {
            return $true
        }
    }

    return $false
}
