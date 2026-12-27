function Import-CopilotSession {
    <#
    .SYNOPSIS
        Import a semantic Copilot CLI session from a JSONL transcript file.
    .DESCRIPTION
        Wraps 'copilot sessions import <transcript.jsonl> --output json'.
        Validates that -Path refers to an existing filesystem file (and
        -WorkingDirectory, when supplied, refers to an existing filesystem
        directory) and checks arguments for shell-shim safety before invoking
        the native CLI. Use -DryRun to validate a transcript without writing a
        session, or -WhatIf to preview the operation without invoking the CLI.
    .PARAMETER Path
        Path to the semantic session JSONL transcript file to import.
    .PARAMETER Name
        Optional name override for the imported session (maps to --name).
    .PARAMETER WorkingDirectory
        Optional working directory override for the imported session (maps to
        --working-directory).
    .PARAMETER DryRun
        Validate the transcript without writing a session (maps to --dry-run).
    .EXAMPLE
        Import-CopilotSession -Path .\transcript.jsonl
        Imports a semantic session transcript into local Copilot session state.
    .EXAMPLE
        Import-CopilotSession -Path .\transcript.jsonl -Name 'Imported review' -WorkingDirectory C:\repo -DryRun
        Validates the transcript with overrides without writing a session.
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Copilot/Import-CopilotSession.html')]
    param(
        [Parameter(Position = 0, Mandatory)]
        [Alias('LiteralPath')]
        [ValidateNotNullOrEmpty()]
        [string]$Path,

        [ValidateNotNullOrEmpty()]
        [string]$Name,

        [ValidateNotNullOrEmpty()]
        [string]$WorkingDirectory,

        [switch]$DryRun
    )

    $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if ($item.PSProvider.Name -ne 'FileSystem' -or $item.PSIsContainer) {
        throw [System.ArgumentException]::new("Path must refer to an existing filesystem file: '$Path'.", 'Path')
    }
    $resolvedPath = $item.FullName
    Assert-CopilotShimTextArgument -Value $resolvedPath -ParameterName 'Path'

    if ($PSBoundParameters.ContainsKey('Name')) {
        Assert-CopilotShimTextArgument -Value $Name -ParameterName 'Name'
    }

    $resolvedWorkingDir = $null
    if ($PSBoundParameters.ContainsKey('WorkingDirectory')) {
        $dirItem = Get-Item -LiteralPath $WorkingDirectory -Force -ErrorAction Stop
        if ($dirItem.PSProvider.Name -ne 'FileSystem' -or -not $dirItem.PSIsContainer) {
            throw [System.ArgumentException]::new("WorkingDirectory must refer to an existing filesystem directory: '$WorkingDirectory'.", 'WorkingDirectory')
        }
        $resolvedWorkingDir = $dirItem.FullName
        Assert-CopilotShimTextArgument -Value $resolvedWorkingDir -ParameterName 'WorkingDirectory'
    }

    $importArgs = @('sessions', 'import', '--output', 'json')
    if ($DryRun) { $importArgs += '--dry-run' }
    if ($PSBoundParameters.ContainsKey('Name')) { $importArgs += '--name', $Name }
    if ($resolvedWorkingDir) { $importArgs += '--working-directory', $resolvedWorkingDir }
    $importArgs += $resolvedPath

    $action = if ($DryRun) { 'copilot sessions import --dry-run' } else { 'copilot sessions import' }
    if (-not $PSCmdlet.ShouldProcess($resolvedPath, $action)) {
        return
    }

    $result = Invoke-CopilotCliCapture -Arguments $importArgs
    if ($result.ExitCode -isnot [int] -or $result.ExitCode -ne 0) {
        Write-CopilotDiscoveryFailure -Arguments $importArgs -Result $result
        return
    }

    if (-not $DryRun) {
        Invoke-CopilotPredictorCacheInvalidation
    }

    $json = ($result.Output | ForEach-Object { "$_" }) -join [Environment]::NewLine
    if ([string]::IsNullOrWhiteSpace($json)) {
        return
    }

    try {
        $json | ConvertFrom-Json -ErrorAction Stop
    } catch {
        $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
            [System.IO.InvalidDataException]::new("copilot sessions import --output json returned invalid JSON. $($_.Exception.Message)", $_.Exception),
            'CopilotSessionImportInvalidResult',
            [System.Management.Automation.ErrorCategory]::InvalidData,
            $json))
    }
}
