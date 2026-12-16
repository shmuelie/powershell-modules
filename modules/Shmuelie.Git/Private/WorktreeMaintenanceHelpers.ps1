function Invoke-GitWorktreeMaintenance {
    <#
    .SYNOPSIS
    Run a git worktree maintenance command and capture its output.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]]$Arguments
    )

    $result = Invoke-GitProcess -Arguments $Arguments
    $messages = foreach ($block in @($result.StandardOutput, $result.StandardError)) {
        if ($block) {
            # Native line output omits the final newline, not internal blank lines.
            ($block -replace '\r?\n$', '') -split "\r?\n"
        }
    }

    [PSCustomObject]@{
        PSTypeName = 'GitWorktreeCommandResult'
        ExitCode   = $result.ExitCode
        Messages   = [string[]]@($messages)
    }
}
