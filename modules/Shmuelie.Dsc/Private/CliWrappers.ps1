function Assert-DscCliResult {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowNull()][object]$Result,
        [Parameter(Mandatory)][string]$Operation,
        [switch]$AllowNonZeroExit
    )

    $exitCode = $null
    $output = $null
    if ($Result -is [System.Collections.IDictionary]) {
        $exitCode = $Result['ExitCode']
        $output = $Result['Output']
    } elseif ($null -ne $Result) {
        $exitProperty = $Result.PSObject.Properties['ExitCode']
        $outputProperty = $Result.PSObject.Properties['Output']
        if ($exitProperty) { $exitCode = $exitProperty.Value }
        if ($outputProperty) { $output = $outputProperty.Value }
    }
    if ($exitCode -is [int] -and ($AllowNonZeroExit -or $exitCode -eq 0)) {
        return
    }
    $knownExit = $exitCode -is [int]
    $message = if ($knownExit) {
        "$Operation failed (exit $exitCode)."
    } else {
        "$Operation did not report a valid native exit code."
    }
    if ($output) { $message += [Environment]::NewLine + ($output -join [Environment]::NewLine) }
    $exception = [System.InvalidOperationException]::new($message)
    $exception.Data['ExitCode'] = $exitCode
    $exception.Data['Output'] = $output
    $errorId = if ($knownExit) { 'DscCliCommandFailed' } else { 'DscCliCompletionUnknown' }
    $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
        $exception, $errorId, [System.Management.Automation.ErrorCategory]::InvalidResult, $Result))
}

function Resolve-DscCliCommand {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Command
    )

    Update-DscProcessPath
    return (Get-Command -Name $Command -ErrorAction SilentlyContinue | Select-Object -First 1)
}

function Test-DscCliNotFoundError {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [System.Management.Automation.ErrorRecord]$ErrorRecord
    )

    if ($ErrorRecord.FullyQualifiedErrorId -like 'DscCliNotFound*') {
        return $true
    }
    $exception = $ErrorRecord.Exception
    while ($null -ne $exception) {
        if ($exception -is [System.Management.Automation.CommandNotFoundException]) {
            return $true
        }
        $exception = $exception.InnerException
    }
    return $false
}

function Invoke-DscCliCommand {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('copilot', 'uv', 'dotnet', 'pymanager', 'claude')][string]$Command,
        [Parameter(Mandatory)][string[]]$Arguments
    )

    $resolved = Resolve-DscCliCommand -Command $Command
    if ($null -eq $resolved) {
        $exception = [System.Management.Automation.CommandNotFoundException]::new(
            "Required CLI executable '$Command' was not found on PATH after refreshing Machine and User environment variables.")
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
            $exception,
            'DscCliNotFound',
            [System.Management.Automation.ErrorCategory]::ObjectNotFound,
            $Command))
    }

    $previousExitCode = Get-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore
    $previousValue = if ($previousExitCode) { $previousExitCode.Value } else { $null }
    # Native invocation writes the global variable even when a local one exists.
    # Capture diagnostics ourselves, independent of the caller's native error policy.
    $PSNativeCommandUseErrorActionPreference = $false
    try {
        $global:LASTEXITCODE = $null
        $raw = @(& $Command @Arguments 2>&1)
        $exitCode = $global:LASTEXITCODE
    } finally {
        if ($previousExitCode) { $global:LASTEXITCODE = $previousValue }
        else { Remove-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore -WhatIf:$false -Confirm:$false }
    }
    $result = [pscustomobject]@{
        Output = @($raw | ForEach-Object { Remove-DscAnsiEscape ([string]$_) })
        ExitCode = $exitCode
    }
    Assert-DscCliResult -Result $result -Operation $Command -AllowNonZeroExit
    return $result
}

function Invoke-DscCopilot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]]$Arguments
    )

    $previousNoColor = $env:NO_COLOR
    $env:NO_COLOR = '1'
    try {
        Invoke-DscCliCommand -Command copilot -Arguments $Arguments
    } finally {
        if ($null -eq $previousNoColor) {
            Remove-Item Env:NO_COLOR -ErrorAction SilentlyContinue -WhatIf:$false -Confirm:$false
        } else {
            $env:NO_COLOR = $previousNoColor
        }
    }
}

function Invoke-DscUv {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]]$Arguments
    )

    $previousNoColor = $env:NO_COLOR
    $previousUvNoColor = $env:UV_NO_COLOR
    $env:NO_COLOR = '1'
    $env:UV_NO_COLOR = '1'
    try {
        Invoke-DscCliCommand -Command uv -Arguments $Arguments
    } finally {
        if ($null -eq $previousNoColor) {
            Remove-Item Env:NO_COLOR -ErrorAction SilentlyContinue -WhatIf:$false -Confirm:$false
        } else {
            $env:NO_COLOR = $previousNoColor
        }
        if ($null -eq $previousUvNoColor) {
            Remove-Item Env:UV_NO_COLOR -ErrorAction SilentlyContinue -WhatIf:$false -Confirm:$false
        } else {
            $env:UV_NO_COLOR = $previousUvNoColor
        }
    }
}

function Invoke-DscDotNet {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]]$Arguments
    )

    Invoke-DscCliCommand -Command dotnet -Arguments $Arguments
}

function Invoke-DscPyManager {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]]$Arguments
    )

    Invoke-DscCliCommand -Command pymanager -Arguments $Arguments
}

function Invoke-DscClaude {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]]$Arguments
    )

    $previousNoColor = $env:NO_COLOR
    $env:NO_COLOR = '1'
    try {
        Invoke-DscCliCommand -Command claude -Arguments $Arguments
    } finally {
        if ($null -eq $previousNoColor) {
            Remove-Item Env:NO_COLOR -ErrorAction SilentlyContinue -WhatIf:$false -Confirm:$false
        } else {
            $env:NO_COLOR = $previousNoColor
        }
    }
}
