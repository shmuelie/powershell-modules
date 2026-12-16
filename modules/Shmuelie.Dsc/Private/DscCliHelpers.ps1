function Resolve-DscExecutablePath {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $resolved = Resolve-DscCliCommand -Command 'dsc'
    if ($null -eq $resolved) {
        $exception = [System.Management.Automation.CommandNotFoundException]::new(
            "Required CLI executable 'dsc' was not found on PATH after refreshing Machine and User environment variables.")
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
            $exception,
            'DscCliNotFound',
            [System.Management.Automation.ErrorCategory]::ObjectNotFound,
            'dsc'))
    }
    return $resolved.Source
}

function Remove-DscTranscriptArtifacts {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Text
    )

    $cleaned = Remove-DscAnsiEscape -Text $Text
    # Strip OSC sequences (such as OSC 9;4 terminal progress) and carriage returns.
    $cleaned = $cleaned -replace "$([char]27)\][^\x07\x1b]*(?:\x07|$([char]27)\\)", ''
    if ($cleaned.Contains("`r")) {
        $segments = @($cleaned -split "`r" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        $cleaned = if ($segments.Count -gt 0) { $segments[-1] } else { '' }
    }
    return $cleaned
}

function ConvertFrom-DscProgressLine {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Line
    )

    $trimmed = $Line.Trim()
    if (-not ($trimmed.StartsWith('{') -and $trimmed.EndsWith('}'))) {
        return $null
    }
    try {
        $node = [System.Text.Json.Nodes.JsonNode]::Parse($trimmed)
    } catch {
        return $null
    }
    if ($node -isnot [System.Text.Json.Nodes.JsonObject]) {
        return $null
    }
    $obj = [System.Text.Json.Nodes.JsonObject]$node
    $idNode = $obj['id']
    if ($null -eq $idNode -or $idNode -isnot [System.Text.Json.Nodes.JsonValue]) {
        return $null
    }
    $idText = $null
    if (-not $idNode.TryGetValue[string]([ref]$idText)) {
        $idInt = 0
        if ($idNode.TryGetValue[int]([ref]$idInt)) {
            $idText = [string]$idInt
        } else {
            return $null
        }
    }
    if ([string]::IsNullOrWhiteSpace($idText)) {
        return $null
    }

    $hasActivity = $null -ne $obj['activity']
    $hasTotal = $null -ne $obj['totalItems']
    $hasCompleted = $null -ne $obj['completedItems']
    if (-not ($hasActivity -or $hasTotal -or $hasCompleted)) {
        return $null
    }

    $activity = ''
    if ($obj['activity'] -is [System.Text.Json.Nodes.JsonValue]) {
        $null = $obj['activity'].TryGetValue[string]([ref]$activity)
    }

    $totalItems = $null
    if ($obj['totalItems'] -is [System.Text.Json.Nodes.JsonValue]) {
        $parsedTotal = 0
        if ($obj['totalItems'].TryGetValue[int]([ref]$parsedTotal)) {
            $totalItems = $parsedTotal
        }
    }

    $completedItems = $null
    if ($obj['completedItems'] -is [System.Text.Json.Nodes.JsonValue]) {
        $parsedCompleted = 0
        if ($obj['completedItems'].TryGetValue[int]([ref]$parsedCompleted)) {
            $completedItems = $parsedCompleted
        }
    }

    $resourceName = ''
    if ($obj['resourceName'] -is [System.Text.Json.Nodes.JsonValue]) {
        $null = $obj['resourceName'].TryGetValue[string]([ref]$resourceName)
    }

    $resourceType = ''
    if ($obj['resourceType'] -is [System.Text.Json.Nodes.JsonValue]) {
        $null = $obj['resourceType'].TryGetValue[string]([ref]$resourceType)
    }

    return [pscustomobject]@{
        Id             = $idText
        Activity       = $activity
        TotalItems     = $totalItems
        CompletedItems = $completedItems
        ResourceName   = $resourceName
        ResourceType   = $resourceType
    }
}

function Invoke-DscExecutableStream {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Executable,

        [Parameter(Mandatory)]
        [string[]]$Arguments,

        [Parameter(Mandatory)]
        [scriptblock]$OnStderrLine
    )

    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $Executable
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $psi.StandardErrorEncoding = [System.Text.UTF8Encoding]::new($false)
    foreach ($arg in $Arguments) {
        $null = $psi.ArgumentList.Add($arg)
    }

    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $psi
    $started = $false
    try {
        $started = $process.Start()
        if (-not $started) {
            throw [System.InvalidOperationException]::new("Failed to start DSC executable '$Executable'.")
        }
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        while ($null -ne ($stderrLine = $process.StandardError.ReadLine())) {
            & $OnStderrLine $stderrLine
        }
        $process.WaitForExit()
        $stdout = $stdoutTask.GetAwaiter().GetResult()
        return [pscustomobject]@{
            StdOut   = $stdout
            ExitCode = $process.ExitCode
        }
    } finally {
        if ($started) {
            try {
                if (-not $process.HasExited) {
                    $process.Kill($true)
                    $process.WaitForExit(5000) | Out-Null
                }
            } catch {
                # Best-effort cleanup on cancellation.
            }
        }
        $process.Dispose()
    }
}

function Get-DscFailingUnitSummaries {
    [CmdletBinding()]
    param(
        [AllowNull()]
        [object]$Document
    )

    $failures = [System.Collections.Generic.List[pscustomobject]]::new()
    if ($null -eq $Document) {
        $PSCmdlet.WriteObject($failures.ToArray(), $false)
        return
    }

    $queue = [System.Collections.Generic.Queue[object]]::new()
    $queue.Enqueue($Document)
    while ($queue.Count -gt 0) {
        $current = $queue.Dequeue()
        if ($null -eq $current) { continue }

        $messagesProp = $current.PSObject.Properties['messages']
        if ($messagesProp -and $null -ne $messagesProp.Value) {
            foreach ($msg in @($messagesProp.Value)) {
                if ($null -eq $msg) { continue }
                $levelProp = $msg.PSObject.Properties['level']
                $level = if ($levelProp) { [string]$levelProp.Value } else { '' }
                if ([string]::Equals($level, 'error', [System.StringComparison]::OrdinalIgnoreCase)) {
                    $nameProp = $msg.PSObject.Properties['name']
                    $typeProp = $msg.PSObject.Properties['type']
                    $textProp = $msg.PSObject.Properties['message']
                    $failures.Add([pscustomobject]@{
                        Name    = if ($nameProp) { [string]$nameProp.Value } else { '' }
                        Type    = if ($typeProp) { [string]$typeProp.Value } else { '' }
                        Level   = $level
                        Message = if ($textProp) { [string]$textProp.Value } else { '' }
                    })
                }
            }
        }

        $resultsProp = $current.PSObject.Properties['results']
        if ($resultsProp -and $null -ne $resultsProp.Value) {
            foreach ($entry in @($resultsProp.Value)) {
                if ($null -eq $entry) { continue }
                $entryName = if ($entry.PSObject.Properties['name']) { [string]$entry.name } else { '' }
                $entryType = if ($entry.PSObject.Properties['type']) { [string]$entry.type } else { '' }
                $errorProp = $entry.PSObject.Properties['error']
                if ($errorProp -and -not [string]::IsNullOrWhiteSpace([string]$errorProp.Value)) {
                    $failures.Add([pscustomobject]@{
                        Name    = $entryName
                        Type    = $entryType
                        Level   = 'error'
                        Message = [string]$errorProp.Value
                    })
                }
                $innerResultProp = $entry.PSObject.Properties['result']
                if ($innerResultProp -and $null -ne $innerResultProp.Value) {
                    $queue.Enqueue($innerResultProp.Value)
                }
            }
        }
    }

    $PSCmdlet.WriteObject($failures.ToArray(), $false)
}

function ConvertTo-DscSerializedInput {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [object]$Value,

        [Parameter(Mandatory)]
        [string]$ParameterName
    )

    if ($Value -is [System.Collections.IDictionary]) {
        return ($Value | ConvertTo-Json -Depth 100 -Compress)
    }
    if ($Value -is [string]) {
        if ([string]::IsNullOrWhiteSpace($Value)) {
            throw [System.ArgumentException]::new("$ParameterName must not be empty.", $ParameterName)
        }
        return $Value
    }
    throw [System.ArgumentException]::new("$ParameterName must be a hashtable/dictionary or a JSON/YAML string.", $ParameterName)
}

function Receive-DscStderrLine {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Context,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$RawLine
    )

    $clean = Remove-DscTranscriptArtifacts -Text $RawLine
    if ([string]::IsNullOrWhiteSpace($clean)) {
        return
    }

    $progress = ConvertFrom-DscProgressLine -Line $clean
    if ($null -ne $progress) {
        if (-not $Context.ProgressTracker.Contains($progress.Id)) {
            $Context.ProgressTracker[$progress.Id] = [pscustomobject]@{
                NumericId = $Context.NextProgressId++
                Activity  = if ($progress.Activity) { $progress.Activity } else { "DSC $($Context.Operation)" }
                Completed = $false
            }
        }
        $state = $Context.ProgressTracker[$progress.Id]
        if (-not [string]::IsNullOrWhiteSpace($progress.Activity)) {
            $state.Activity = $progress.Activity
        }

        $wpParams = @{
            Id       = $state.NumericId
            Activity = $state.Activity
        }

        $hasTotals = ($null -ne $progress.TotalItems -and $progress.TotalItems -gt 0 -and $null -ne $progress.CompletedItems)
        if ($hasTotals) {
            $percent = [Math]::Clamp([int][Math]::Round(([double]$progress.CompletedItems / [double]$progress.TotalItems) * 100.0), 0, 100)
            $wpParams['PercentComplete'] = $percent
            $wpParams['Status'] = "$($progress.CompletedItems) / $($progress.TotalItems)"
        } else {
            $wpParams['Status'] = 'In progress'
        }

        if ($progress.ResourceName -and $progress.ResourceType) {
            $wpParams['CurrentOperation'] = "$($progress.ResourceName) ($($progress.ResourceType))"
        } elseif ($progress.ResourceName) {
            $wpParams['CurrentOperation'] = $progress.ResourceName
        } elseif ($progress.ResourceType) {
            $wpParams['CurrentOperation'] = $progress.ResourceType
        }

        if ($hasTotals -and $progress.CompletedItems -ge $progress.TotalItems) {
            $wpParams['Completed'] = $true
            $state.Completed = $true
        } else {
            $state.Completed = $false
        }

        Write-Progress @wpParams
        return
    }

    $Context.StderrLines.Add($clean)
    if ($clean -match '^(?:WARN(?:ING)?|ERROR)\b') {
        Write-Warning $clean
    } else {
        Write-Verbose $clean
    }
}

function Invoke-DscCliOperation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Operation,

        [Parameter(Mandatory)]
        [string[]]$Arguments,

        [string]$TraceLevel = '',

        [switch]$ExpectJsonLines,

        [switch]$AllowEmptyJsonLines,

        [switch]$WhatIfMode
    )

    $executable = Resolve-DscExecutablePath
    $fullArgs = [System.Collections.Generic.List[string]]::new()
    $fullArgs.Add('--progress-format')
    $fullArgs.Add('json')
    if (-not [string]::IsNullOrWhiteSpace($TraceLevel)) {
        $fullArgs.Add('--trace-level')
        $fullArgs.Add($TraceLevel)
    }
    foreach ($arg in $Arguments) {
        $fullArgs.Add($arg)
    }

    $streamContext = [pscustomobject]@{
        Operation       = $Operation
        ProgressTracker = [System.Collections.Specialized.OrderedDictionary]::new([System.StringComparer]::Ordinal)
        NextProgressId  = 1
        StderrLines     = [System.Collections.Generic.List[string]]::new()
    }

    $onStderrLine = {
        param([string]$RawLine)
        Receive-DscStderrLine -Context $streamContext -RawLine $RawLine
    }

    $streamResult = $null
    try {
        $streamResult = Invoke-DscExecutableStream -Executable $executable -Arguments $fullArgs.ToArray() -OnStderrLine $onStderrLine
    } finally {
        foreach ($entry in $streamContext.ProgressTracker.Values) {
            if (-not $entry.Completed) {
                Write-Progress -Id $entry.NumericId -Activity $entry.Activity -Completed
                $entry.Completed = $true
            }
        }
    }

    $exitCode = $streamResult.ExitCode
    $stdoutText = if ($null -ne $streamResult.StdOut) { Remove-DscAnsiEscape -Text ([string]$streamResult.StdOut) } else { '' }
    $stderrArray = $streamContext.StderrLines.ToArray()

    $parsed = $null
    $parseError = $null
    if (-not [string]::IsNullOrWhiteSpace($stdoutText)) {
        if ($ExpectJsonLines) {
            $items = [System.Collections.Generic.List[object]]::new()
            foreach ($line in ($stdoutText -split "\r?\n")) {
                $trimmedLine = $line.Trim()
                if ([string]::IsNullOrEmpty($trimmedLine)) { continue }
                try {
                    $items.Add(($trimmedLine | ConvertFrom-Json -ErrorAction Stop))
                } catch {
                    $parseError = $_
                    break
                }
            }
            if ($null -eq $parseError) {
                $parsed = $items.ToArray()
            }
        } else {
            try {
                $parsed = $stdoutText | ConvertFrom-Json -ErrorAction Stop
            } catch {
                $parseError = $_
            }
        }
    }

    $hadErrors = $false
    $results = @()
    $messages = @()
    $failedUnits = @()
    if ($null -ne $parsed) {
        if ($ExpectJsonLines) {
            $results = @($parsed)
        } else {
            if ($parsed.PSObject.Properties['hadErrors']) {
                $hadErrors = [bool]$parsed.hadErrors
            }
            if ($parsed.PSObject.Properties['results'] -and $null -ne $parsed.results) {
                $results = @($parsed.results)
            } else {
                $results = @($parsed)
            }
            if ($parsed.PSObject.Properties['messages'] -and $null -ne $parsed.messages) {
                $messages = @($parsed.messages)
            }
            $failedUnits = @(Get-DscFailingUnitSummaries -Document $parsed)
        }
    }

    $resultObject = [pscustomobject]@{
        PSTypeName  = 'Shmuelie.Dsc.CommandResult'
        Operation   = $Operation
        ExitCode    = $exitCode
        HadErrors   = $hadErrors
        Results     = $results
        Messages    = $messages
        FailedUnits = $failedUnits
        Stderr      = $stderrArray
        RawResult   = $parsed
        WhatIf      = [bool]$WhatIfMode
    }

    $formatFailureDetails = {
        param([string]$Prefix)
        $parts = [System.Collections.Generic.List[string]]::new()
        $parts.Add($Prefix)
        if ($failedUnits.Count -gt 0) {
            foreach ($unit in $failedUnits) {
                $label = if ($unit.Name -and $unit.Type) { "$($unit.Name) ($($unit.Type))" }
                    elseif ($unit.Name) { $unit.Name }
                    elseif ($unit.Type) { $unit.Type }
                    else { 'DSC unit' }
                $parts.Add("  - ${label}: $($unit.Message)")
            }
        }
        if ($stderrArray.Count -gt 0) {
            $parts.Add(($stderrArray -join [Environment]::NewLine))
        }
        return ($parts -join [Environment]::NewLine)
    }

    if ($exitCode -isnot [int] -or $exitCode -ne 0) {
        $detail = & $formatFailureDetails "DSC '$Operation' failed (exit $exitCode)."
        $ex = [System.InvalidOperationException]::new($detail)
        $ex.Data['ExitCode'] = $exitCode
        $ex.Data['Result'] = $resultObject
        $ex.Data['FailedUnits'] = $failedUnits
        $ex.Data['Stderr'] = $stderrArray
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
            $ex, 'DscExecutionFailed', [System.Management.Automation.ErrorCategory]::InvalidResult, $resultObject))
    }

    if ($null -ne $parseError) {
        $detail = & $formatFailureDetails "DSC '$Operation' returned malformed JSON on stdout: $($parseError.Exception.Message)"
        $ex = [System.FormatException]::new($detail, $parseError.Exception)
        $ex.Data['ExitCode'] = $exitCode
        $ex.Data['StdOut'] = $stdoutText
        $ex.Data['Stderr'] = $stderrArray
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
            $ex, 'DscMalformedJson', [System.Management.Automation.ErrorCategory]::ParserError, $stdoutText))
    }

    if ([string]::IsNullOrWhiteSpace($stdoutText) -and -not ($ExpectJsonLines -and $AllowEmptyJsonLines)) {
        $detail = & $formatFailureDetails "DSC '$Operation' exited 0 but produced empty stdout."
        $ex = [System.InvalidOperationException]::new($detail)
        $ex.Data['ExitCode'] = $exitCode
        $ex.Data['Stderr'] = $stderrArray
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
            $ex, 'DscEmptyOutput', [System.Management.Automation.ErrorCategory]::InvalidResult, $Operation))
    }

    if ($hadErrors) {
        $detail = & $formatFailureDetails "DSC '$Operation' reported errors (hadErrors = true)."
        $ex = [System.InvalidOperationException]::new($detail)
        $ex.Data['ExitCode'] = $exitCode
        $ex.Data['Result'] = $resultObject
        $ex.Data['FailedUnits'] = $failedUnits
        $ex.Data['Stderr'] = $stderrArray
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
            $ex, 'DscHadErrors', [System.Management.Automation.ErrorCategory]::InvalidResult, $resultObject))
    }

    return $resultObject
}

function Build-DscConfigArguments {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('get', 'test', 'set', 'export', 'resolve')]
        [string]$Subcommand,

        [string]$File = '',
        [string]$Document = '',
        [object]$Parameters = $null,
        [string]$ParametersFile = '',
        [string]$SystemRoot = '',
        [switch]$WhatIfMode
    )

    if ($null -ne $Parameters -and -not [string]::IsNullOrWhiteSpace($ParametersFile)) {
        throw [System.ArgumentException]::new('Specify either Parameters or ParametersFile, not both.', 'Parameters')
    }

    $argsList = [System.Collections.Generic.List[string]]::new()
    $argsList.Add('config')
    if ($null -ne $Parameters) {
        $argsList.Add('--parameters')
        $argsList.Add((ConvertTo-DscSerializedInput -Value $Parameters -ParameterName 'Parameters'))
    }
    if (-not [string]::IsNullOrWhiteSpace($ParametersFile)) {
        $resolvedParamsFile = Resolve-DscFileSystemPath -Path $ParametersFile -Name 'ParametersFile'
        if (-not (Test-Path -LiteralPath $resolvedParamsFile -PathType Leaf -ErrorAction Stop)) {
            throw [System.IO.FileNotFoundException]::new("DSC parameters file '$ParametersFile' does not exist.", $resolvedParamsFile)
        }
        $argsList.Add('--parameters-file')
        $argsList.Add($resolvedParamsFile)
    }
    if (-not [string]::IsNullOrWhiteSpace($SystemRoot)) {
        $argsList.Add('--system-root')
        $argsList.Add($SystemRoot)
    }

    $argsList.Add($Subcommand)
    if (-not [string]::IsNullOrWhiteSpace($File)) {
        if ($File -eq '-') {
            $argsList.Add('--file')
            $argsList.Add('-')
        } else {
            $resolvedFile = Resolve-DscFileSystemPath -Path $File -Name 'File'
            if (-not (Test-Path -LiteralPath $resolvedFile -PathType Leaf -ErrorAction Stop)) {
                throw [System.IO.FileNotFoundException]::new("DSC configuration file '$File' does not exist.", $resolvedFile)
            }
            $argsList.Add('--file')
            $argsList.Add($resolvedFile)
        }
    } elseif (-not [string]::IsNullOrWhiteSpace($Document)) {
        $argsList.Add('--input')
        $argsList.Add($Document)
    } else {
        throw [System.ArgumentException]::new('Either File or Document must be specified.', 'File')
    }

    $argsList.Add('--output-format')
    $argsList.Add('json')
    if ($WhatIfMode) {
        $argsList.Add('--what-if')
    }
    $PSCmdlet.WriteObject($argsList.ToArray(), $false)
}

function Build-DscResourceArguments {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('get', 'test', 'set')]
        [string]$Subcommand,

        [Parameter(Mandatory)]
        [string]$Resource,

        [string]$RequiredVersion = '',
        [object]$Properties = $null,
        [string]$File = '',
        [switch]$All,
        [switch]$WhatIfMode
    )

    if ([string]::IsNullOrWhiteSpace($Resource)) {
        throw [System.ArgumentException]::new('Resource must not be empty.', 'Resource')
    }

    $argsList = [System.Collections.Generic.List[string]]::new()
    $argsList.Add('resource')
    $argsList.Add($Subcommand)
    $argsList.Add('--resource')
    $argsList.Add($Resource)

    if (-not [string]::IsNullOrWhiteSpace($RequiredVersion)) {
        $argsList.Add('--required-version')
        $argsList.Add($RequiredVersion)
    }
    if ($All) {
        $argsList.Add('--all')
    }
    if ($null -ne $Properties) {
        $argsList.Add('--input')
        $argsList.Add((ConvertTo-DscSerializedInput -Value $Properties -ParameterName 'Properties'))
    }
    if (-not [string]::IsNullOrWhiteSpace($File)) {
        if ($File -eq '-') {
            $argsList.Add('--file')
            $argsList.Add('-')
        } else {
            $resolvedFile = Resolve-DscFileSystemPath -Path $File -Name 'File'
            if (-not (Test-Path -LiteralPath $resolvedFile -PathType Leaf -ErrorAction Stop)) {
                throw [System.IO.FileNotFoundException]::new("DSC resource input file '$File' does not exist.", $resolvedFile)
            }
            $argsList.Add('--file')
            $argsList.Add($resolvedFile)
        }
    }

    $argsList.Add('--output-format')
    $argsList.Add('json')
    if ($WhatIfMode) {
        $argsList.Add('--what-if')
    }
    $PSCmdlet.WriteObject($argsList.ToArray(), $false)
}
