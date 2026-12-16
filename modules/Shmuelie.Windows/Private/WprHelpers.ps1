function Invoke-WprNative {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]]$Arguments,
        [Parameter(Mandatory)]
        [string]$Operation
    )

    # Convert native failures ourselves, without changing caller preferences or exit state.
    $PSNativeCommandUseErrorActionPreference = $false
    $ErrorActionPreference = 'Stop'
    $previousExitCode = Get-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore
    $previousValue = if ($previousExitCode) { $previousExitCode.Value } else { $null }
    try {
        $global:LASTEXITCODE = $null
        try {
            $output = @(& sudo @Arguments 2>&1)
            $exitCode = $global:LASTEXITCODE
        }
        catch {
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                [System.InvalidOperationException]::new("WPR $Operation could not be invoked through sudo: $($_.Exception.Message)", $_.Exception),
                'WprInvocationFailed', [System.Management.Automation.ErrorCategory]::ResourceUnavailable, $Arguments))
        }
    }
    finally {
        if ($previousExitCode) { $global:LASTEXITCODE = $previousValue }
        else { Remove-Variable LASTEXITCODE -Scope Global -ErrorAction Stop -WhatIf:$false -Confirm:$false }
    }

    if ($exitCode -isnot [int]) {
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
            [System.InvalidOperationException]::new("WPR $Operation did not report a native exit code; the outcome is unknown."),
            'WprExitCodeUnavailable', [System.Management.Automation.ErrorCategory]::InvalidResult, $Arguments))
    }
    if ($exitCode -ne 0) {
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
            [System.InvalidOperationException]::new("WPR $Operation failed with sudo exit code $exitCode. $($output -join [Environment]::NewLine)"),
            'WprCommandFailed', [System.Management.Automation.ErrorCategory]::InvalidOperation, $Arguments))
    }

    $output
}
