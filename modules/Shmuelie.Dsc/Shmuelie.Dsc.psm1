# Private helpers -------------------------------------------------------------
# These support the resource classes and are intentionally not exported
# (FunctionsToExport is empty in the manifest). The CLI wrappers exist so the
# resource classes can be unit-tested by mocking them.

function Update-DscProcessPath {
    [CmdletBinding()]
    param()

    if (-not $IsWindows) {
        return
    }

    $segments = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($candidate in @(
        [System.Environment]::GetEnvironmentVariable('Path', [System.EnvironmentVariableTarget]::Machine),
        [System.Environment]::GetEnvironmentVariable('Path', [System.EnvironmentVariableTarget]::User),
        $env:Path
    )) {
        if ([string]::IsNullOrWhiteSpace($candidate)) { continue }
        foreach ($entry in ($candidate -split ';')) {
            $trimmed = $entry.Trim()
            if ($trimmed -and $seen.Add($trimmed)) {
                $segments.Add($trimmed)
            }
        }
    }
    if ($segments.Count -gt 0) {
        $env:Path = $segments -join ';'
    }
}

function Resolve-DscFileSystemPath {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Path,

        [string]$Name = 'Path'
    )

    if ([string]::IsNullOrWhiteSpace($Path)) {
        throw [System.ArgumentException]::new("$Name must not be empty.", $Name)
    }

    $provider = $null
    $drive = $null
    $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path, [ref]$provider, [ref]$drive)
    if ($null -eq $provider -or $provider.Name -ne 'FileSystem') {
        throw [System.ArgumentException]::new("$Name must refer to a filesystem path: '$Path'.", $Name)
    }
    return $resolved
}

function Remove-DscAnsiEscape {
    # Strip ANSI/VT escape sequences so colorized CLI output does not defeat the
    # presence checks (e.g. uv colorizes `uv tool list` by default).
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Text
    )

    return ($Text -replace "$([char]27)\[[0-9;]*[A-Za-z]", '')
}

function Test-DscListContainsToken {
    # Whole-token (whitespace-delimited) membership test against CLI list output.
    # Using exact token equality avoids the substring false positives a bare
    # `-match` would produce (e.g. 'mcp' matching 'fast-agent-mcp').
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$Lines,

        [Parameter(Mandatory)]
        [string]$Token
    )

    foreach ($line in $Lines) {
        $tokens = $line -split '\s+' | Where-Object { $_ -ne '' }
        if ($tokens -contains $Token) {
            return $true
        }
    }
    return $false
}

function Assert-DscSafeArgument {
    # Reject values containing characters that cmd.exe would re-parse when a CLI
    # resolves to a .cmd/.bat shim on Windows (BatBadBut / CVE-2024-1874 class).
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Value,

        [Parameter(Mandatory)]
        [string]$Name
    )

    if ($Value -match '[&|<>^"%!()\x60\r\n]') {
        throw "$Name contains characters that are not allowed for a shell-safe argument: '$Value'"
    }
}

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

function Resolve-DscClaudeConfigPath {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()]
        [string]$ClaudeConfigPath = ''
    )

    if (-not [string]::IsNullOrWhiteSpace($ClaudeConfigPath)) {
        return (Resolve-DscFileSystemPath -Path $ClaudeConfigPath -Name 'ClaudeConfigPath')
    }
    return (Join-Path $HOME '.claude.json')
}

function ConvertTo-DscCanonicalJsonNode {
    [CmdletBinding()]
    param(
        [AllowNull()]
        [System.Text.Json.Nodes.JsonNode]$Node
    )

    if ($null -eq $Node) {
        return $null
    }
    if ($Node -is [System.Text.Json.Nodes.JsonObject]) {
        $sorted = [System.Text.Json.Nodes.JsonObject]::new()
        $keys = [System.Collections.Generic.List[string]]::new()
        foreach ($kvp in ([System.Text.Json.Nodes.JsonObject]$Node)) {
            $keys.Add($kvp.Key)
        }
        $keys.Sort([System.StringComparer]::Ordinal)
        foreach ($key in $keys) {
            $child = ConvertTo-DscCanonicalJsonNode -Node $Node[$key]
            $sorted[$key] = $child
        }
        $PSCmdlet.WriteObject($sorted, $false)
        return
    }
    if ($Node -is [System.Text.Json.Nodes.JsonArray]) {
        $arr = [System.Text.Json.Nodes.JsonArray]::new()
        foreach ($element in ([System.Text.Json.Nodes.JsonArray]$Node)) {
            $child = ConvertTo-DscCanonicalJsonNode -Node $element
            $arr.Add($child) | Out-Null
        }
        $PSCmdlet.WriteObject($arr, $false)
        return
    }
    $PSCmdlet.WriteObject($Node.DeepClone(), $false)
}

function ConvertTo-DscNormalizedMcpServerJson {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [System.Text.Json.Nodes.JsonObject]$ServerConfig
    )

    $normalized = [System.Text.Json.Nodes.JsonObject]::new()
    $hasType = $false
    $hasCommand = $false
    $hasUrl = $false
    foreach ($kvp in $ServerConfig) {
        if ([string]::Equals($kvp.Key, 'args', [System.StringComparison]::Ordinal)) {
            if ($null -eq $kvp.Value) { continue }
            if ($kvp.Value -is [System.Text.Json.Nodes.JsonArray] -and ([System.Text.Json.Nodes.JsonArray]$kvp.Value).Count -eq 0) {
                continue
            }
        }
        if ([string]::Equals($kvp.Key, 'type', [System.StringComparison]::Ordinal)) {
            if ($null -eq $kvp.Value) { continue }
            $hasType = $true
        }
        if ([string]::Equals($kvp.Key, 'command', [System.StringComparison]::Ordinal)) {
            $hasCommand = $true
        }
        if ([string]::Equals($kvp.Key, 'url', [System.StringComparison]::Ordinal)) {
            $hasUrl = $true
        }
        $normalized[$kvp.Key] = ConvertTo-DscCanonicalJsonNode -Node $kvp.Value
    }
    if (-not $hasType -and ($hasCommand -or -not $hasUrl)) {
        $normalized['type'] = [System.Text.Json.Nodes.JsonValue]::Create('stdio')
    }

    $canonical = ConvertTo-DscCanonicalJsonNode -Node $normalized
    $options = [System.Text.Json.JsonSerializerOptions]@{
        WriteIndented = $false
        Encoder       = [System.Text.Encodings.Web.JavaScriptEncoder]::UnsafeRelaxedJsonEscaping
    }
    return $canonical.ToJsonString($options)
}

function Get-DscClaudeDesiredMcpServers {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $resolved = Resolve-DscFileSystemPath -Path $Path -Name 'SourceFile'
    if (-not (Test-Path -LiteralPath $resolved -PathType Leaf -ErrorAction Stop)) {
        return $null
    }
    $raw = Get-Content -LiteralPath $resolved -Raw -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($raw)) {
        throw [System.FormatException]::new("MCP servers source file '$Path' is empty.")
    }
    try {
        $node = [System.Text.Json.Nodes.JsonNode]::Parse($raw)
    } catch {
        throw [System.FormatException]::new("MCP servers source file '$Path' contains invalid JSON: $($_.Exception.Message)", $_.Exception)
    }
    if ($node -isnot [System.Text.Json.Nodes.JsonObject]) {
        throw [System.FormatException]::new("MCP servers source file '$Path' must contain a JSON object.")
    }
    $serversNode = $node['servers']
    if ($null -eq $serversNode -or $serversNode -isnot [System.Text.Json.Nodes.JsonObject]) {
        throw [System.FormatException]::new("MCP servers source file '$Path' must contain a 'servers' JSON object.")
    }

    $servers = [System.Collections.Specialized.OrderedDictionary]::new([System.StringComparer]::Ordinal)
    foreach ($kvp in ([System.Text.Json.Nodes.JsonObject]$serversNode)) {
        if ([string]::IsNullOrWhiteSpace($kvp.Key)) {
            throw [System.FormatException]::new("MCP server name in '$Path' must not be empty.")
        }
        if ($kvp.Value -isnot [System.Text.Json.Nodes.JsonObject]) {
            throw [System.FormatException]::new("MCP server '$($kvp.Key)' in '$Path' must be a JSON object.")
        }
        $servers[$kvp.Key] = [System.Text.Json.Nodes.JsonObject]$kvp.Value
    }
    $PSCmdlet.WriteObject($servers, $false)
}

function Get-DscClaudeRegisteredMcpConfigs {
    [CmdletBinding()]
    param(
        [AllowEmptyString()]
        [string]$ClaudeConfigPath = ''
    )

    $resolved = Resolve-DscClaudeConfigPath -ClaudeConfigPath $ClaudeConfigPath
    $configs = @{}
    if (-not (Test-Path -LiteralPath $resolved -PathType Leaf -ErrorAction Stop)) {
        $PSCmdlet.WriteObject($configs, $false)
        return
    }
    $raw = Get-Content -LiteralPath $resolved -Raw -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($raw)) {
        $PSCmdlet.WriteObject($configs, $false)
        return
    }
    try {
        $node = [System.Text.Json.Nodes.JsonNode]::Parse($raw)
    } catch {
        throw [System.FormatException]::new("Claude config file '$resolved' contains invalid JSON: $($_.Exception.Message)", $_.Exception)
    }
    if ($node -isnot [System.Text.Json.Nodes.JsonObject]) {
        throw [System.FormatException]::new("Claude config file '$resolved' must contain a JSON object.")
    }
    $mcpNode = $node['mcpServers']
    if ($null -ne $mcpNode -and $mcpNode -is [System.Text.Json.Nodes.JsonObject]) {
        foreach ($kvp in ([System.Text.Json.Nodes.JsonObject]$mcpNode)) {
            if ($kvp.Value -is [System.Text.Json.Nodes.JsonObject]) {
                $configs[$kvp.Key] = [System.Text.Json.Nodes.JsonObject]$kvp.Value
            }
        }
    }
    $PSCmdlet.WriteObject($configs, $false)
}

function Get-DscClaudeListedMcpServers {
    [CmdletBinding()]
    param()

    $result = Invoke-DscClaude -Arguments @('mcp', 'list', '--scope', 'user')
    Assert-DscCliResult -Result $result -Operation 'Claude MCP server discovery'

    $names = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($line in @($result.Output)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        if ($line -match '^\s*(?:[-*]\s+)?([^\s:]+)\s*:') {
            $null = $names.Add($Matches[1])
        } elseif ($line -match '^\s*([^\s:]+)(?:\s{2,}|\s*$)') {
            $null = $names.Add($Matches[1])
        }
    }
    $PSCmdlet.WriteObject($names, $false)
}

function Find-DscPythonRuntime {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Version
    )

    if ($Version -notmatch '^\d+\.\d+$') {
        throw [System.ArgumentException]::new("Version must be a major.minor tag such as '3.14': '$Version'.", 'Version')
    }

    $result = Invoke-DscPyManager -Arguments @('list', '--only-managed', '-f=jsonl', $Version)
    Assert-DscCliResult -Result $result -Operation 'Python runtime discovery'

    $tagPattern = "^$([regex]::Escape($Version))(?:\.|-|$)"
    foreach ($line in @($result.Output)) {
        if ([string]::IsNullOrWhiteSpace($line) -or -not $line.TrimStart().StartsWith('{')) {
            continue
        }
        try {
            $runtime = $line | ConvertFrom-Json -ErrorAction Stop
        } catch {
            continue
        }
        if ($runtime.company -eq 'PythonCore' -and ([string]$runtime.tag) -match $tagPattern -and
            -not [string]::IsNullOrWhiteSpace([string]$runtime.executable)) {
            return $runtime
        }
    }
    return $null
}

function Find-DscNuGetSource {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Name,

        [string]$UrlPattern = ''
    )

    if ($UrlPattern) {
        try {
            $null = [regex]::new($UrlPattern)
        } catch {
            throw [System.ArgumentException]::new("Invalid UrlPattern regular expression '$UrlPattern': $($_.Exception.Message)", 'UrlPattern', $_.Exception)
        }
    }

    $result = Invoke-DscDotNet -Arguments @('nuget', 'list', 'source', '--format', 'Detailed')
    Assert-DscCliResult -Result $result -Operation 'NuGet source discovery'

    $sources = [System.Collections.Generic.List[pscustomobject]]::new()
    $current = $null
    foreach ($line in @($result.Output)) {
        if ($line -match '^\s*\d+\.\s+(.+?)\s+\[(Enabled|Disabled)\]\s*$') {
            if ($null -ne $current) {
                $sources.Add($current)
            }
            $current = [pscustomobject]@{
                Name    = $Matches[1].Trim()
                Enabled = ($Matches[2] -eq 'Enabled')
                Url     = ''
            }
        } elseif ($null -ne $current -and -not $current.Url -and $line -match '^\s+(\S.*)$') {
            $current.Url = $Matches[1].Trim()
        }
    }
    if ($null -ne $current) {
        $sources.Add($current)
    }

    foreach ($entry in $sources) {
        if ([string]::Equals($entry.Name, $Name, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $entry
        }
    }
    if ($UrlPattern) {
        foreach ($entry in $sources) {
            if ($entry.Url -match $UrlPattern) {
                return $entry
            }
        }
    }
    return $null
}

function Assert-DscWindowsPlatform {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ResourceName
    )

    if (-not $IsWindows) {
        throw [System.PlatformNotSupportedException]::new("$ResourceName DSC resource is only supported on Windows.")
    }
}

function Get-DscScheduledTask {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Name
    )

    Assert-DscWindowsPlatform -ResourceName 'ScheduledTask'
    Get-ScheduledTask -TaskName $Name -ErrorAction SilentlyContinue
}

function Set-DscScheduledTask {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Name,

        [string]$Xml = '',
        [string]$Execute = '',
        [string]$Arguments = '',
        [string]$GroupId = '',
        [string]$UserId = '',
        [string]$RunLevel = '',
        [bool]$TriggerAtLogOn = $false,
        [bool]$AllowStartIfOnBatteries = $false,
        [int]$ExecutionTimeLimitHours = 0
    )

    Assert-DscWindowsPlatform -ResourceName 'ScheduledTask'
    if ($Xml) {
        Register-ScheduledTask -TaskName $Name -Xml $Xml -Force -ErrorAction Stop | Out-Null
        return
    }

    $actionParams = @{ Execute = $Execute }
    if ($Arguments) { $actionParams['Argument'] = $Arguments }
    $action = New-ScheduledTaskAction @actionParams

    $registerParams = @{
        TaskName = $Name
        Action   = $action
        Force    = $true
    }
    if ($TriggerAtLogOn) {
        $registerParams['Trigger'] = New-ScheduledTaskTrigger -AtLogOn
    }
    if ($GroupId -or $UserId -or $RunLevel) {
        $principalParams = @{}
        if ($GroupId) { $principalParams['GroupId'] = $GroupId }
        elseif ($UserId) { $principalParams['UserId'] = $UserId }
        else { $principalParams['UserId'] = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name }
        if ($RunLevel) { $principalParams['RunLevel'] = $RunLevel }
        $registerParams['Principal'] = New-ScheduledTaskPrincipal @principalParams
    }
    $settingsParams = @{}
    if ($AllowStartIfOnBatteries) {
        $settingsParams['AllowStartIfOnBatteries'] = $true
        $settingsParams['DontStopIfGoingOnBatteries'] = $true
    }
    if ($ExecutionTimeLimitHours -gt 0) {
        $settingsParams['ExecutionTimeLimit'] = [TimeSpan]::FromHours($ExecutionTimeLimitHours)
    }
    if ($settingsParams.Count -gt 0) {
        $registerParams['Settings'] = New-ScheduledTaskSettingsSet @settingsParams
    }

    Register-ScheduledTask @registerParams -ErrorAction Stop | Out-Null
}

function Assert-DscScheduledTaskArguments {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Name,

        [string]$XmlPath = '',
        [string]$Execute = '',
        [string]$GroupId = '',
        [string]$UserId = '',
        [string]$RunLevel = '',
        [int]$ExecutionTimeLimitHours = 0
    )

    if ([string]::IsNullOrWhiteSpace($Name)) {
        throw [System.ArgumentException]::new('Scheduled task Name must not be empty.', 'Name')
    }
    $hasXml = -not [string]::IsNullOrWhiteSpace($XmlPath)
    $hasExec = -not [string]::IsNullOrWhiteSpace($Execute)
    if ($hasXml -and $hasExec) {
        throw [System.ArgumentException]::new('Specify either XmlPath or Execute, not both.', 'XmlPath')
    }
    if (-not $hasXml -and -not $hasExec) {
        throw [System.ArgumentException]::new('Either XmlPath or Execute must be specified.', 'Execute')
    }
    if (-not [string]::IsNullOrWhiteSpace($GroupId) -and -not [string]::IsNullOrWhiteSpace($UserId)) {
        throw [System.ArgumentException]::new('Specify either GroupId or UserId, not both.', 'GroupId')
    }
    if ($RunLevel -and $RunLevel -notin @('LeastPrivilege', 'Highest')) {
        throw [System.ArgumentException]::new("RunLevel must be 'LeastPrivilege' or 'Highest': '$RunLevel'.", 'RunLevel')
    }
    if ($ExecutionTimeLimitHours -lt 0) {
        throw [System.ArgumentOutOfRangeException]::new('ExecutionTimeLimitHours', 'ExecutionTimeLimitHours must not be negative.')
    }
}

function Get-DscLocalGroupMember {
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [string]$GroupName
    )

    Assert-DscWindowsPlatform -ResourceName 'LocalGroupMember'
    @(Get-LocalGroupMember -Group $GroupName -ErrorAction Stop | ForEach-Object { [string]$_.Name })
}

function Add-DscLocalGroupMember {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$GroupName,

        [Parameter(Mandatory)]
        [string[]]$Members
    )

    Assert-DscWindowsPlatform -ResourceName 'LocalGroupMember'
    Add-LocalGroupMember -Group $GroupName -Member $Members -ErrorAction Stop
}

function Test-DscGroupMemberMatch {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [string]$DesiredMember,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$ExistingMembers
    )

    $isQualified = $DesiredMember.Contains('\')
    foreach ($existing in $ExistingMembers) {
        if ([string]::IsNullOrWhiteSpace($existing)) { continue }
        if ([string]::Equals($existing, $DesiredMember, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
        if (-not $isQualified) {
            $leaf = ($existing -split '\\')[-1]
            if ([string]::Equals($leaf, $DesiredMember, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $true
            }
        }
    }
    return $false
}

function Set-DscEnvironmentVariable {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)]
            [string]$Name,

            [Parameter(Mandatory)]
            [string]$Value,

            [Parameter(Mandatory)]
            [System.EnvironmentVariableTarget]$Target
        )

        [System.Environment]::SetEnvironmentVariable($Name, $Value, $Target)
}

function Invoke-DscChocolateyInstaller {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)]
            [string]$InstallDir
        )

        Assert-DscWindowsPlatform -ResourceName 'ChocoInstaller'
        $previousTls = [System.Net.ServicePointManager]::SecurityProtocol
        $scriptPath = Join-Path ([System.IO.Path]::GetTempPath()) "choco-install-$([guid]::NewGuid().ToString('N')).ps1"
        try {
            [System.Net.ServicePointManager]::SecurityProtocol = $previousTls -bor [System.Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -Uri 'https://community.chocolatey.org/install.ps1' -OutFile $scriptPath -UseBasicParsing -ErrorAction Stop
            if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf -ErrorAction Stop) -or (Get-Item -LiteralPath $scriptPath -ErrorAction Stop).Length -eq 0) {
                throw 'Downloaded Chocolatey installer script is empty.'
            }
            & $scriptPath
        } finally {
            [System.Net.ServicePointManager]::SecurityProtocol = $previousTls
            if (Test-Path -LiteralPath $scriptPath -ErrorAction SilentlyContinue) {
                Remove-Item -LiteralPath $scriptPath -Force -ErrorAction SilentlyContinue
            }
        }
}

function ConvertTo-DscCompressedJson {
        [CmdletBinding()]
        [OutputType([string])]
        param(
            [Parameter(Mandatory)]
            [string]$Path
        )

        $resolved = Resolve-DscFileSystemPath -Path $Path -Name 'JsonFile'
        if (-not (Test-Path -LiteralPath $resolved -PathType Leaf -ErrorAction Stop)) {
            throw [System.IO.FileNotFoundException]::new("JSON source file '$Path' does not exist.", $resolved)
        }

        $raw = Get-Content -LiteralPath $resolved -Raw -ErrorAction Stop
        if ([string]::IsNullOrWhiteSpace($raw)) {
            throw [System.FormatException]::new("JSON source file '$Path' is empty.")
        }

        $node = [System.Text.Json.Nodes.JsonNode]::Parse($raw)
        if ($null -eq $node) {
            return 'null'
        }
        $options = [System.Text.Json.JsonSerializerOptions]@{
            WriteIndented = $false
            Encoder       = [System.Text.Encodings.Web.JavaScriptEncoder]::UnsafeRelaxedJsonEscaping
        }
        return $node.ToJsonString($options)
}

function Assert-DscRegistryArguments {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)]
            [AllowEmptyString()]
            [string]$KeyPath,

            [Parameter(Mandatory)]
            [AllowEmptyString()]
            [string]$ValueName
        )

        if ([string]::IsNullOrWhiteSpace($KeyPath)) {
            throw [System.ArgumentException]::new('KeyPath must not be empty.', 'KeyPath')
        }
        if ([string]::IsNullOrWhiteSpace($ValueName)) {
            throw [System.ArgumentException]::new('ValueName must not be empty.', 'ValueName')
        }
}

function Get-DscRegistryStringValue {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)]
            [string]$KeyPath,

            [Parameter(Mandatory)]
            [string]$ValueName
        )

        Assert-DscWindowsPlatform -ResourceName 'RegistryJsonString'
        if (-not (Test-Path -LiteralPath $KeyPath -ErrorAction Stop)) {
            return $null
        }
        $item = Get-ItemProperty -LiteralPath $KeyPath -Name $ValueName -ErrorAction SilentlyContinue
        if ($null -eq $item) {
            return $null
        }
        $prop = $item.PSObject.Properties[$ValueName]
        if ($null -eq $prop -or $prop.Value -isnot [string]) {
            return $null
        }
        return [string]$prop.Value
}

function Set-DscRegistryStringValue {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)]
            [string]$KeyPath,

            [Parameter(Mandatory)]
            [string]$ValueName,

            [Parameter(Mandatory)]
            [string]$Value
        )

        Assert-DscWindowsPlatform -ResourceName 'RegistryJsonString'
        if (-not (Test-Path -LiteralPath $KeyPath -ErrorAction Stop)) {
            New-Item -Path $KeyPath -Force -ErrorAction Stop | Out-Null
        }
        Set-ItemProperty -LiteralPath $KeyPath -Name $ValueName -Value $Value -Type String -ErrorAction Stop
}

function Get-DscSymbolicLinkItem {
    # Thin wrapper around Get-Item for symlink inspection so resources managing
    # multiple symlinks can be unit-tested without shadowing directory reads.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
}

function New-DscSymbolicLink {
    # Wraps New-Item's symbolic-link creation. The -Target parameter is a dynamic
    # provider parameter, so isolating it here keeps the SymbolicLink resource
    # unit-testable (tests mock this function).
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [string]$Target
    )

    New-Item -ItemType SymbolicLink -Path $Path -Target $Target -Force -ErrorAction Stop | Out-Null
}

function Write-DscUtf8NoBomFile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Content
    )

    $parent = [System.IO.Path]::GetDirectoryName($Path)
    if ($parent -and -not (Test-Path -LiteralPath $parent -PathType Container -ErrorAction Stop)) {
        $null = [System.IO.Directory]::CreateDirectory($parent)
    }
    [System.IO.File]::WriteAllText($Path, $Content, [System.Text.UTF8Encoding]::new($false))
}

function Resolve-DscVsCodeUserDataDir {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()]
        [string]$UserDataDir = ''
    )

    if (-not [string]::IsNullOrWhiteSpace($UserDataDir)) {
        return (Resolve-DscFileSystemPath -Path $UserDataDir -Name 'UserDataDir')
    }
    if ($IsWindows) {
        $appData = $env:APPDATA
        if ([string]::IsNullOrWhiteSpace($appData)) {
            $appData = [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::ApplicationData)
        }
        return [System.IO.Path]::Combine($appData, 'Code', 'User')
    }
    if ($IsMacOS) {
        return [System.IO.Path]::Combine($HOME, 'Library', 'Application Support', 'Code', 'User')
    }
    $xdgConfig = [System.Environment]::GetEnvironmentVariable('XDG_CONFIG_HOME')
    $configRoot = if (-not [string]::IsNullOrWhiteSpace($xdgConfig)) { $xdgConfig } else { Join-Path $HOME '.config' }
    return [System.IO.Path]::Combine($configRoot, 'Code', 'User')
}

function Test-DscVsCodeProfileLocation {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string]$Location
    )

    if ([string]::IsNullOrWhiteSpace($Location)) { return $false }
    if ($Location -eq '.' -or $Location -eq '..') { return $false }
    if ($Location.IndexOfAny([char[]]'\/') -ge 0) { return $false }
    $invalidChars = [System.IO.Path]::GetInvalidFileNameChars()
    if ($Location.IndexOfAny($invalidChars) -ge 0) { return $false }
    return $true
}

function New-DscVsCodeProfileLocation {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Name,

        [AllowEmptyCollection()]
        [string[]]$ExistingLocations = @()
    )

    $existing = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($loc in $ExistingLocations) {
        if (-not [string]::IsNullOrWhiteSpace($loc)) {
            $null = $existing.Add($loc)
        }
    }

    $attempt = 0
    while ($true) {
        $seed = if ($attempt -eq 0) { $Name } else { "$Name#$attempt" }
        $bytes = [System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($seed))
        $candidate = ([System.Convert]::ToHexString($bytes)).Substring(0, 8).ToLowerInvariant()
        if (-not $existing.Contains($candidate)) {
            return $candidate
        }
        $attempt++
    }
}

function Get-DscVsCodeStorageDocument {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$StoragePath
    )

    if (-not (Test-Path -LiteralPath $StoragePath -PathType Leaf -ErrorAction Stop)) {
        return $null
    }
    $raw = Get-Content -LiteralPath $StoragePath -Raw -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($raw)) {
        throw [System.FormatException]::new("VS Code storage file '$StoragePath' is empty.")
    }
    try {
        $node = [System.Text.Json.Nodes.JsonNode]::Parse($raw)
    } catch {
        throw [System.FormatException]::new("VS Code storage file '$StoragePath' contains invalid JSON: $($_.Exception.Message)", $_.Exception)
    }
    if ($node -isnot [System.Text.Json.Nodes.JsonObject]) {
        throw [System.FormatException]::new("VS Code storage file '$StoragePath' must contain a JSON object.")
    }
    $PSCmdlet.WriteObject(([System.Text.Json.Nodes.JsonObject]$node), $false)
}

function Find-DscVsCodeProfileEntry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$StoragePath,

        [Parameter(Mandatory)]
        [string]$Name
    )

    $doc = Get-DscVsCodeStorageDocument -StoragePath $StoragePath
    if ($null -eq $doc) {
        return $null
    }
    $profilesNode = $doc['userDataProfiles']
    if ($null -eq $profilesNode) {
        return $null
    }
    if ($profilesNode -isnot [System.Text.Json.Nodes.JsonArray]) {
        throw [System.FormatException]::new("Property 'userDataProfiles' in '$StoragePath' must be a JSON array.")
    }
    foreach ($entry in $profilesNode) {
        if ($entry -isnot [System.Text.Json.Nodes.JsonObject]) { continue }
        $nameNode = $entry['name']
        $locNode = $entry['location']
        if ($nameNode -isnot [System.Text.Json.Nodes.JsonValue] -or $locNode -isnot [System.Text.Json.Nodes.JsonValue]) { continue }
        $entryName = $null
        $entryLocation = $null
        if (-not $nameNode.TryGetValue[string]([ref]$entryName) -or -not $locNode.TryGetValue[string]([ref]$entryLocation)) { continue }
        if ([string]::Equals($entryName, $Name, [System.StringComparison]::Ordinal)) {
            return [pscustomobject]@{
                Name     = $entryName
                Location = $entryLocation
            }
        }
    }
    return $null
}

function Test-DscSymbolicLinkTarget {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$LinkPath,
        [Parameter(Mandatory)][string]$ActualTarget,
        [Parameter(Mandatory)][string]$DesiredTarget
    )

    $provider = $null
    $drive = $null
    $link = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($LinkPath, [ref]$provider, [ref]$drive)
    if ($provider.Name -ne 'FileSystem') {
        throw 'Symbolic-link comparison requires a filesystem path.'
    }
    $parent = [IO.Path]::GetDirectoryName($link)
    $actual = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($ActualTarget, $parent))
    $desired = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($DesiredTarget, $parent))
    # Drive letters are namespace syntax, not directory-entry case policy.
    if ($actual -cmatch '^[a-z]:\\') { $actual = $actual.Substring(0, 1).ToUpperInvariant() + $actual.Substring(1) }
    if ($desired -cmatch '^[a-z]:\\') { $desired = $desired.Substring(0, 1).ToUpperInvariant() + $desired.Substring(1) }
    if ([string]::Equals($actual, $desired, [StringComparison]::Ordinal)) { return $true }
    if (-not [string]::Equals($actual, $desired, [StringComparison]::OrdinalIgnoreCase)) { return $false }

    try {
        $root = [IO.Path]::GetPathRoot($actual)
        if (-not [string]::Equals($root, [IO.Path]::GetPathRoot($desired), [StringComparison]::Ordinal)) {
            throw 'The target roots have different spellings and cannot be compared as directory entries.'
        }
        $separators = [char[]]@([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
        $actualParts = $actual.Substring($root.Length).Split($separators, [StringSplitOptions]::RemoveEmptyEntries)
        $desiredParts = $desired.Substring($root.Length).Split($separators, [StringSplitOptions]::RemoveEmptyEntries)
        $directory = $root
        for ($index = 0; $index -lt $actualParts.Count; $index++) {
            if ([string]::Equals($actualParts[$index], $desiredParts[$index], [StringComparison]::Ordinal)) {
                $directory = Join-Path $directory $actualParts[$index]
                continue
            }
            $entries = @(Get-ChildItem -LiteralPath $directory -Force -ErrorAction Stop)
            $names = [System.Collections.Generic.List[string]]::new()
            foreach ($part in $actualParts[$index], $desiredParts[$index]) {
                # Enumeration supplies stored spelling; a literal lookup proves that
                # the filesystem accepts the requested spelling, not an OS heuristic.
                $lookup = @(Get-Item -LiteralPath (Join-Path $directory $part) -Force -ErrorAction Stop)
                if ($lookup.Count -ne 1) { throw "Literal lookup did not identify one entry for '$part'." }
                $exact = @($entries | Where-Object { [string]::Equals($_.Name, $part, [StringComparison]::Ordinal) })
                $matches = if ($exact.Count) { $exact } else {
                    @($entries | Where-Object { [string]::Equals($_.Name, $part, [StringComparison]::OrdinalIgnoreCase) })
                }
                if (@($matches).Count -ne 1) {
                    throw "No unambiguous directory entry for '$part' in '$directory'."
                }
                $names.Add(@($matches)[0].Name)
            }
            if (-not [string]::Equals($names[0], $names[1], [StringComparison]::Ordinal)) { return $false }
            $directory = Join-Path $directory $names[0]
        }
        return $true
    } catch {
        $exception = [InvalidOperationException]::new(
            "Cannot determine symbolic-link target case equivalence for '$LinkPath': '$ActualTarget' and '$DesiredTarget'. $($_.Exception.Message)",
            $_.Exception)
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
            $exception, 'DscSymbolicLinkComparisonUnknown', [System.Management.Automation.ErrorCategory]::InvalidResult, $LinkPath))
    }
}

function Test-DscSavedModuleFile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Directory,
        [Parameter(Mandatory)][string]$Entry,
        [ValidateSet('File', 'RootModule', 'NestedModule')]
        [string]$Kind = 'File'
    )

    if ([System.IO.Path]::IsPathRooted($Entry)) {
        Write-Verbose "Saved module entry must be relative to its module directory: '$Entry'."
        return $false
    }
    $suffixes = @('')
    if ($Kind -ne 'File') {
        $moduleExtensions = @('.psm1', '.dll', '.exe', '.cdxml', '.xaml')
        if ($Kind -eq 'NestedModule') { $moduleExtensions += '.psd1' }
        $extension = [System.IO.Path]::GetExtension($Entry)
        if (-not $extension) {
            $suffixes = $moduleExtensions
        } elseif ($extension -notin $moduleExtensions) {
            Write-Verbose "Unsupported saved module entry file: '$Entry'."
            return $false
        }
    }
    foreach ($suffix in $suffixes) {
        try {
            $file = [System.IO.Path]::GetFullPath((Join-Path $Directory "$Entry$suffix"))
        } catch [System.ArgumentException], [System.NotSupportedException] {
            Write-Verbose "Invalid saved module entry '$Entry': $_"
            return $false
        }
        $relative = [System.IO.Path]::GetRelativePath($Directory, $file)
        if ($relative -eq '..' -or $relative.StartsWith("..$([System.IO.Path]::DirectorySeparatorChar)") -or
            [System.IO.Path]::IsPathRooted($relative)) {
            Write-Verbose "Saved module entry is outside its module directory: '$Entry'."
            return $false
        }
        if (Test-Path -LiteralPath $file -PathType Leaf -ErrorAction Stop) {
            return $true
        }
    }
    Write-Verbose "Saved module entry is missing: '$Entry' in '$Directory'."
    return $false
}

function Test-DscSavedModule {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Directory,
        [Parameter(Mandatory)][string]$Name,
        [string]$Version
    )

    if (-not (Test-Path -LiteralPath $Directory -PathType Container -ErrorAction Stop)) {
        return $false
    }
    $manifestPath = Join-Path $Directory "$Name.psd1"
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf -ErrorAction Stop)) {
        return $false
    }
    try {
        $manifest = Import-PowerShellDataFile -LiteralPath $manifestPath -ErrorAction Stop
    } catch [System.InvalidOperationException] {
        Write-Verbose "Saved module manifest is not readable static data: '$manifestPath': $_"
        return $false
    }
    $manifestVersion = $null
    if ($manifest.ModuleVersion -isnot [string] -or
        -not [version]::TryParse($manifest.ModuleVersion, [ref]$manifestVersion)) {
        Write-Verbose "Saved module manifest has no valid ModuleVersion: '$manifestPath'."
        return $false
    }
    if ($Version) {
        $directoryVersion = $null
        if (-not [version]::TryParse($Version, [ref]$directoryVersion) -or
            $manifestVersion.Major -ne $directoryVersion.Major -or $manifestVersion.Minor -ne $directoryVersion.Minor -or
            [Math]::Max(0, $manifestVersion.Build) -ne [Math]::Max(0, $directoryVersion.Build) -or
            [Math]::Max(0, $manifestVersion.Revision) -ne [Math]::Max(0, $directoryVersion.Revision)) {
            Write-Verbose "Saved module manifest does not match version directory '$Version': '$manifestPath'."
            return $false
        }
    }

    $directoryPath = (Get-Item -LiteralPath $Directory -Force -ErrorAction Stop).FullName
    if ($manifest.ContainsKey('RootModule')) {
        $rootModule = $manifest.RootModule
    } else {
        $rootModule = $manifest.ModuleToProcess
    }
    if ($null -ne $rootModule) {
        if ($rootModule -isnot [string]) {
            Write-Verbose "Saved module manifest has an invalid root module value: '$manifestPath'."
            return $false
        }
        if ($rootModule.Length -gt 0 -and -not (Test-DscSavedModuleFile -Directory $directoryPath -Entry $rootModule -Kind RootModule)) {
            return $false
        }
    }
    # These are local startup files, not dependencies resolved through PSModulePath.
    foreach ($field in 'ScriptsToProcess', 'TypesToProcess', 'FormatsToProcess') {
        foreach ($entry in $manifest[$field]) {
            if ($entry -isnot [string] -or [string]::IsNullOrWhiteSpace($entry)) {
                Write-Verbose "Saved module manifest has an invalid $field entry: '$manifestPath'."
                return $false
            }
            if (-not (Test-DscSavedModuleFile -Directory $directoryPath -Entry $entry)) {
                return $false
            }
        }
    }
    foreach ($field in 'NestedModules', 'RequiredAssemblies') {
        foreach ($reference in $manifest[$field]) {
            $entry = $reference
            if ($field -eq 'NestedModules' -and $reference -is [hashtable]) {
                $entry = $reference.ModuleName
            }
            if ($entry -isnot [string] -or [string]::IsNullOrWhiteSpace($entry)) {
                Write-Verbose "Saved module manifest has an invalid $field entry: '$manifestPath'."
                return $false
            }
            # Bare dependency names remain unresolved, as with -SkipDependencyCheck.
            $localFile = $entry.IndexOfAny([char[]]'\/') -ge 0 -or
                [System.IO.Path]::GetExtension($entry) -in @('.psm1', '.psd1', '.dll', '.exe', '.cdxml', '.xaml')
            if ($localFile) {
                $kind = if ($field -eq 'NestedModules') { 'NestedModule' } else { 'File' }
                if (-not (Test-DscSavedModuleFile -Directory $directoryPath -Entry $entry -Kind $kind)) {
                    return $false
                }
            }
        }
    }
    return $true
}

function Get-DscEdgeExpectedFlags {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $resolved = Resolve-DscFileSystemPath -Path $Path -Name 'FlagsFile'
    if (-not (Test-Path -LiteralPath $resolved -PathType Leaf -ErrorAction Stop)) {
        return $null
    }
    $raw = Get-Content -LiteralPath $resolved -Raw -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($raw)) {
        throw [System.FormatException]::new("Edge flags file '$Path' is empty.")
    }
    try {
        $node = [System.Text.Json.Nodes.JsonNode]::Parse($raw)
    } catch {
        throw [System.FormatException]::new("Edge flags file '$Path' contains invalid JSON: $($_.Exception.Message)", $_.Exception)
    }
    if ($node -isnot [System.Text.Json.Nodes.JsonArray]) {
        throw [System.FormatException]::new("Edge flags file '$Path' must contain a JSON array of strings.")
    }

    $flags = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($item in ([System.Text.Json.Nodes.JsonArray]$node)) {
        $value = $null
        if ($item -isnot [System.Text.Json.Nodes.JsonValue] -or -not $item.TryGetValue[string]([ref]$value) -or [string]::IsNullOrWhiteSpace($value)) {
            throw [System.FormatException]::new("Edge flags file '$Path' must contain only non-empty string entries.")
        }
        if ($seen.Add($value)) {
            $flags.Add($value)
        }
    }
    $PSCmdlet.WriteObject($flags.ToArray(), $false)
}

function Get-DscEdgeLocalStateDocument {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf -ErrorAction Stop)) {
        return $null
    }
    $raw = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($raw)) {
        throw [System.FormatException]::new("Edge Local State file '$Path' is empty.")
    }
    try {
        $node = [System.Text.Json.Nodes.JsonNode]::Parse($raw)
    } catch {
        throw [System.FormatException]::new("Edge Local State file '$Path' contains invalid JSON: $($_.Exception.Message)", $_.Exception)
    }
    if ($node -isnot [System.Text.Json.Nodes.JsonObject]) {
        throw [System.FormatException]::new("Edge Local State file '$Path' must contain a JSON object.")
    }
    $PSCmdlet.WriteObject(([System.Text.Json.Nodes.JsonObject]$node), $false)
}

function Test-DscEdgeFlagSetEqual {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$Actual,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$Expected
    )

    if ($Actual.Count -ne $Expected.Count) {
        return $false
    }
    $sortedActual = [string[]]::new($Actual.Count)
    $sortedExpected = [string[]]::new($Expected.Count)
    [System.Array]::Copy($Actual, $sortedActual, $Actual.Count)
    [System.Array]::Copy($Expected, $sortedExpected, $Expected.Count)
    [System.Array]::Sort($sortedActual, [System.StringComparer]::Ordinal)
    [System.Array]::Sort($sortedExpected, [System.StringComparer]::Ordinal)
    for ($i = 0; $i -lt $sortedActual.Count; $i++) {
        if (-not [string]::Equals($sortedActual[$i], $sortedExpected[$i], [System.StringComparison]::Ordinal)) {
            return $false
        }
    }
    return $true
}

function Get-DscNpmNormalizedAuthLines {
    [CmdletBinding()]
    param(
        [AllowNull()]
        [AllowEmptyCollection()]
        [string[]]$AuthLines = @()
    )

    $result = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($line in @($AuthLines)) {
        if ($null -eq $line) { continue }
        if ($line -match '[\r\n]') {
            throw [System.ArgumentException]::new('AuthLines entries must not contain line breaks.', 'AuthLines')
        }
        $trimmed = $line.Trim()
        if ($trimmed.Length -gt 0 -and $seen.Add($trimmed)) {
            $result.Add($trimmed)
        }
    }
    $PSCmdlet.WriteObject($result.ToArray(), $false)
}

function Read-DscTextLines {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $raw = [System.IO.File]::ReadAllText($Path)
    $newline = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
    if ($raw.Length -eq 0) {
        return [pscustomobject]@{ Lines = [string[]]@(); NewLine = $newline }
    }
    $split = $raw -split "\r?\n"
    if ($split.Count -gt 0 -and $split[$split.Count - 1] -eq '' -and ($raw.EndsWith("`n") -or $raw.EndsWith("`r"))) {
        $split = if ($split.Count -eq 1) { [string[]]@() } else { [string[]]$split[0..($split.Count - 2)] }
    }
    return [pscustomobject]@{ Lines = [string[]]$split; NewLine = $newline }
}

function ConvertTo-DscNormalizedRepositoryUri {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Uri
    )

    if ([string]::IsNullOrWhiteSpace($Uri)) {
        throw [System.ArgumentException]::new('Repository Uri must not be empty.', 'Uri')
    }
    $trimmed = $Uri.Trim()
    $candidate = $trimmed
    if ($candidate -match '^\\\\([^\\\/]+)(?:[\\\/](.*))?$') {
        $hostPart = $Matches[1]
        $restPart = if ($Matches[2]) { ($Matches[2] -replace '\\', '/').TrimStart('/') } else { '' }
        $candidate = if ($restPart) { "file://$hostPart/$restPart" } else { "file://$hostPart" }
    } elseif ($candidate -match '^([A-Za-z]):[\\\/](.*)$') {
        $driveLetter = $Matches[1].ToUpperInvariant()
        $restPart = ($Matches[2] -replace '\\', '/').TrimStart('/')
        $candidate = "file:///${driveLetter}:/$restPart"
    }

    $parsed = $null
    if (-not [System.Uri]::TryCreate($candidate, [System.UriKind]::Absolute, [ref]$parsed)) {
        throw [System.ArgumentException]::new("Repository Uri '$Uri' is not a valid absolute URI or path.", 'Uri')
    }

    $normalized = $parsed.GetComponents(
        [System.UriComponents]::SchemeAndServer -bor [System.UriComponents]::Path -bor [System.UriComponents]::Query,
        [System.UriFormat]::Unescaped)
    if ($parsed.Scheme -eq 'file' -and $normalized -match '^file:///([a-z]):/') {
        $normalized = 'file:///' + $Matches[1].ToUpperInvariant() + $normalized.Substring(9)
    }
    while ($normalized.EndsWith('/') -and $normalized -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*:///?$' -and $normalized -notmatch '^file:///[A-Za-z]:/$') {
        $normalized = $normalized.Substring(0, $normalized.Length - 1)
    }
    return $normalized
}

function Test-DscRepositoryUriEqual {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [string]$Actual,

        [Parameter(Mandatory)]
        [string]$Desired
    )

    $normActual = ConvertTo-DscNormalizedRepositoryUri -Uri $Actual
    $normDesired = ConvertTo-DscNormalizedRepositoryUri -Uri $Desired
    $comparison = if ($normActual.StartsWith('file://', [System.StringComparison]::OrdinalIgnoreCase) -and
        $normDesired.StartsWith('file://', [System.StringComparison]::OrdinalIgnoreCase)) {
        [System.StringComparison]::OrdinalIgnoreCase
    } else {
        [System.StringComparison]::Ordinal
    }
    return [string]::Equals($normActual, $normDesired, $comparison)
}

function Get-DscPSResourceRepository {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Name
    )

    Get-PSResourceRepository -Name $Name -ErrorAction SilentlyContinue | Select-Object -First 1
}

function Register-DscPSResourceRepository {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter(Mandatory)]
        [string]$Uri,

        [bool]$Trusted = $true,

        [int]$Priority = 50,

        [AllowEmptyString()]
        [string]$ApiVersion = '',

        [switch]$Force
    )

    $params = @{
        Name        = $Name
        Uri         = $Uri
        Trusted     = $Trusted
        Priority    = $Priority
        ErrorAction = 'Stop'
    }
    if (-not [string]::IsNullOrWhiteSpace($ApiVersion)) {
        $params['ApiVersion'] = $ApiVersion
    }
    if ($Force) {
        $params['Force'] = $true
    }
    Register-PSResourceRepository @params | Out-Null
}

function Set-DscPSResourceRepository {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter(Mandatory)]
        [string]$Uri,

        [bool]$Trusted = $true,

        [int]$Priority = 50
    )

    Set-PSResourceRepository -Name $Name -Uri $Uri -Trusted:$Trusted -Priority $Priority -ErrorAction Stop | Out-Null
}

function Get-DscVsWherePath {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $programFilesX86 = ${env:ProgramFiles(x86)}
    if (-not [string]::IsNullOrWhiteSpace($programFilesX86)) {
        $candidate = [System.IO.Path]::Combine($programFilesX86, 'Microsoft Visual Studio', 'Installer', 'vswhere.exe')
        if (Test-Path -LiteralPath $candidate -PathType Leaf -ErrorAction SilentlyContinue) {
            return $candidate
        }
    }
    $resolved = Resolve-DscCliCommand -Command 'vswhere'
    if ($null -ne $resolved) {
        return $resolved.Source
    }
    return $null
}

function Invoke-DscVsWhere {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ProductId
    )

    Assert-DscWindowsPlatform -ResourceName 'VsSettings'
    Assert-DscSafeArgument -Value $ProductId -Name 'ProductId'
    $vsWhere = Get-DscVsWherePath
    if ([string]::IsNullOrWhiteSpace($vsWhere)) {
        $PSCmdlet.WriteObject([object[]]@(), $false)
        return
    }

    $previousExitCode = Get-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore
    $previousValue = if ($previousExitCode) { $previousExitCode.Value } else { $null }
    $PSNativeCommandUseErrorActionPreference = $false
    try {
        $global:LASTEXITCODE = $null
        $raw = @(& $vsWhere -products $ProductId -prerelease -format json -utf8 2>&1)
        $exitCode = $global:LASTEXITCODE
    } finally {
        if ($previousExitCode) { $global:LASTEXITCODE = $previousValue }
        else { Remove-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore -WhatIf:$false -Confirm:$false }
    }
    $result = [pscustomobject]@{
        Output   = @($raw | ForEach-Object { Remove-DscAnsiEscape ([string]$_) })
        ExitCode = $exitCode
    }
    Assert-DscCliResult -Result $result -Operation 'Visual Studio instance discovery'

    $jsonText = ($result.Output -join "`n").Trim()
    if ([string]::IsNullOrWhiteSpace($jsonText)) {
        $PSCmdlet.WriteObject([object[]]@(), $false)
        return
    }
    $parsed = ConvertFrom-Json -InputObject $jsonText -NoEnumerate -ErrorAction Stop
    $PSCmdlet.WriteObject(@($parsed), $false)
}

function Find-DscVsInstance {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ProductId,

        [Parameter(Mandatory)]
        [string]$ChannelId
    )

    $instances = @(Invoke-DscVsWhere -ProductId $ProductId)
    $isVersionPrefix = $ChannelId -match '^(\d+)(?:\.(\d+))?$'
    $matchesList = [System.Collections.Generic.List[pscustomobject]]::new()

    foreach ($inst in $instances) {
        if ($null -eq $inst) { continue }
        $instanceId = [string]$inst.instanceId
        $installPath = [string]$inst.installationPath
        $installVerText = [string]$inst.installationVersion
        $parsedVer = $null
        if ([string]::IsNullOrWhiteSpace($instanceId) -or
            [string]::IsNullOrWhiteSpace($installPath) -or
            -not [version]::TryParse($installVerText, [ref]$parsedVer)) {
            continue
        }

        $instChannel = [string]$inst.channelId
        $matched = [string]::Equals($instChannel, $ChannelId, [System.StringComparison]::OrdinalIgnoreCase)
        if (-not $matched -and $isVersionPrefix) {
            $prefixPattern = "^$([regex]::Escape($ChannelId))(?:\.|$)"
            $matched = $installVerText -match $prefixPattern
        }
        if (-not $matched) { continue }

        $productPath = [string]$inst.productPath
        if ([string]::IsNullOrWhiteSpace($productPath)) {
            $productPath = [System.IO.Path]::Combine($installPath, 'Common7', 'IDE', 'devenv.exe')
        }
        $matchesList.Add([pscustomobject]@{
            InstanceId          = $instanceId
            InstallationPath    = $installPath
            InstallationVersion = $parsedVer
            MajorVersion        = $parsedVer.Major
            ChannelId           = $instChannel
            ProductPath         = $productPath
        })
    }

    if ($matchesList.Count -eq 0) {
        return $null
    }
    return ($matchesList | Sort-Object -Property InstallationVersion -Descending | Select-Object -First 1)
}

function Get-DscVsSettingsPaths {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Instance,

        [AllowEmptyString()]
        [string]$LocalAppDataDir = ''
    )

    $localAppData = if (-not [string]::IsNullOrWhiteSpace($LocalAppDataDir)) {
        Resolve-DscFileSystemPath -Path $LocalAppDataDir -Name 'LocalAppDataDir'
    } else {
        if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
            $env:LOCALAPPDATA
        } else {
            [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::LocalApplicationData)
        }
    }
    $settingsDir = [System.IO.Path]::Combine($localAppData, 'Microsoft', 'VisualStudio', "$($Instance.MajorVersion).0_$($Instance.InstanceId)", 'Settings')
    return [pscustomobject]@{
        SettingsDir         = $settingsDir
        CurrentSettingsPath = Join-Path $settingsDir 'CurrentSettings.vssettings'
        StampPath           = Join-Path $settingsDir 'Shmuelie.Dsc.vssettings.sha256'
    }
}

function Test-DscVsDevenvRunning {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [string]$DevenvPath
    )

    $targetFull = [System.IO.Path]::GetFullPath($DevenvPath)
    foreach ($proc in @(Get-Process -Name 'devenv' -ErrorAction SilentlyContinue)) {
        try {
            $procPath = $proc.Path
            if (-not [string]::IsNullOrWhiteSpace($procPath) -and
                [string]::Equals([System.IO.Path]::GetFullPath($procPath), $targetFull, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $true
            }
        } catch {
            # Ignore inaccessible processes owned by other sessions.
        }
    }
    return $false
}

function Invoke-DscVsDevenvImport {
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)]
        [string]$DevenvPath,

        [Parameter(Mandatory)]
        [string]$SettingsFile,

        [Parameter(Mandatory)]
        [int]$TimeoutSeconds
    )

    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $DevenvPath
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    foreach ($arg in @('/NoSplash', '/ResetSettings', $SettingsFile, '/Command', 'File.Exit')) {
        $null = $psi.ArgumentList.Add($arg)
    }

    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $psi
    $started = $false
    try {
        $started = $process.Start()
        if (-not $started) {
            throw [System.InvalidOperationException]::new("Failed to start Visual Studio executable '$DevenvPath'.")
        }
        $exited = $process.WaitForExit($TimeoutSeconds * 1000)
        if (-not $exited) {
            try {
                $process.Kill($true)
                $process.WaitForExit(5000) | Out-Null
            } catch {
                # Best-effort termination after timeout.
            }
            throw [System.TimeoutException]::new("Visual Studio settings import timed out after $TimeoutSeconds seconds for '$SettingsFile'.")
        }
        return [int]$process.ExitCode
    } finally {
        $process.Dispose()
    }
}

# Resources -------------------------------------------------------------------

<#
.SYNOPSIS
    Saves a PowerShell module to a local path using Save-PSResource.

.DESCRIPTION
    DSC resource that ensures a PowerShell module is saved (not installed) to a
    specified directory. Tests for a readable, correctly named manifest with a
    valid ModuleVersion and any declared root module and local startup files.
    Accepts a flat module directory or at least one matching version directory.
    Presence checks read data only; they do not import candidate module code or
    resolve dependencies, and do not prove runtime compatibility.
    Uses Save-PSResource with -TrustRepository, -IncludeXml, -AcceptLicense, and
    -SkipDependencyCheck so it runs non-interactively.

    Depends only on the public Microsoft.PowerShell.PSResourceGet module (which
    ships with PowerShell 7.4+).

.PROPERTY Name
    The name of the PowerShell module to save. This is the key property.

.PROPERTY Path
    The directory to save the module into (e.g. a local modules directory).

.PROPERTY Repository
    The PSResourceRepository to save from. Defaults to 'PSGallery'.

.PROPERTY Version
    Optional specific version to save. When set, Test() checks only that exact
    subfolder and requires its manifest version to match. Set() passes the value
    unchanged to Save-PSResource -Version; Test() does not resolve version ranges.

.PROPERTY Installed
    Read-only. Reports whether the saved module layout passes the read-only
    presence check (and matches the version directory, if specified).

.EXAMPLE
    - name: Save Pester
      type: Shmuelie.Dsc/SavePSResource
      properties:
        Name: Pester
        Path: C:\Modules
#>
[DscResource()]
class SavePSResource {
    [DscProperty(Key)]
    [string] $Name

    [DscProperty(Mandatory)]
    [string] $Path

    [DscProperty()]
    [string] $Repository = 'PSGallery'

    [DscProperty()]
    [string] $Version = ''

    [DscProperty(NotConfigurable)]
    [bool] $Installed

    [SavePSResource] Get() {
        $state = [SavePSResource]@{
            Name       = $this.Name
            Path       = $this.Path
            Repository = $this.Repository
            Version    = $this.Version
        }
        $state.Installed = $this.Test()
        return $state
    }

    [bool] Test() {
        $modulePath = Join-Path $this.Path $this.Name
        if (-not (Test-Path -LiteralPath $modulePath -PathType Container -ErrorAction Stop)) {
            return $false
        }
        if ($this.Version) {
            return (Test-DscSavedModule -Directory (Join-Path $modulePath $this.Version) -Name $this.Name -Version $this.Version)
        }
        if (Test-DscSavedModule -Directory $modulePath -Name $this.Name) {
            return $true
        }
        foreach ($directory in Get-ChildItem -LiteralPath $modulePath -Directory -ErrorAction Stop) {
            if (Test-DscSavedModule -Directory $directory.FullName -Name $this.Name -Version $directory.Name) {
                return $true
            }
        }
        return $false
    }

    [void] Set() {
        if ($this.Test()) {
            return
        }
        $params = @{
            Name                = $this.Name
            Path                = $this.Path
            Repository          = $this.Repository
            TrustRepository     = $true
            IncludeXml          = $true
            AcceptLicense       = $true
            SkipDependencyCheck = $true
        }
        if ($this.Version) {
            $params['Version'] = $this.Version
        }
        Save-PSResource @params
    }
}

<#
.SYNOPSIS
    Creates or verifies a symbolic link at a specified path.

.DESCRIPTION
    DSC resource that ensures a symbolic link exists pointing to the correct
    target. Creates parent directories if they do not exist and replaces an
    existing item at Path when the link is missing or points elsewhere.
    Test() normalizes relative targets against the link's parent. Case-only
    differences require unambiguous directory entries and successful literal
    lookups; unknown equivalence raises an error instead of requesting replacement.
    Exact normalized matches remain compliant even when the target is absent.

    On Windows, creating symbolic links requires Developer Mode or an elevated
    session.

.PROPERTY Path
    The full path where the symbolic link should exist. This is the key property.

.PROPERTY Target
    The target path the symbolic link should point to. Get() reports the actual
    current target (empty when Path is absent or is not a symbolic link).

.EXAMPLE
    - name: Symlink .gitconfig
      type: Shmuelie.Dsc/SymbolicLink
      properties:
        Path: C:\Users\me\.gitconfig
        Target: C:\dotfiles\.gitconfig
#>
[DscResource()]
class SymbolicLink {
    [DscProperty(Key)]
    [string] $Path

    [DscProperty(Mandatory)]
    [string] $Target

    [SymbolicLink] Get() {
        $item = Get-Item -LiteralPath $this.Path -ErrorAction SilentlyContinue
        $current = if ($item -and $item.LinkType -eq 'SymbolicLink') { [string]$item.Target } else { '' }
        return [SymbolicLink]@{
            Path   = $this.Path
            Target = $current
        }
    }

    [bool] Test() {
        $item = Get-Item -LiteralPath $this.Path -ErrorAction SilentlyContinue
        if ($null -eq $item -or $item.LinkType -ne 'SymbolicLink') {
            return $false
        }
        return (Test-DscSymbolicLinkTarget -LinkPath $this.Path -ActualTarget ([string]$item.Target) -DesiredTarget $this.Target)
    }

    [void] Set() {
        if ($this.Test()) {
            return
        }
        $parentDir = Split-Path -Path $this.Path -Parent
        if ($parentDir -and -not (Test-Path -LiteralPath $parentDir)) {
            New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
        }
        New-DscSymbolicLink -Path $this.Path -Target $this.Target
    }
}

<#
.SYNOPSIS
    Installs a GitHub Copilot CLI plugin.

.DESCRIPTION
    DSC resource that ensures a Copilot CLI plugin is installed. Tests by
    checking whether the plugin's name appears as a whole token in
    'copilot plugin list' output. Supports the owner/repo, plugin@marketplace,
    and market:plugin@marketplace source formats accepted by the Copilot CLI.
    Failed discovery or unknown native completion raises an error instead of
    reporting the plugin as installed or absent.

    For a URL source (or any source whose installed plugin name cannot be
    derived from the source spec), set the Name property so Test() can match the
    installed plugin; otherwise the plugin is re-installed on every apply.

    Depends only on the public GitHub Copilot CLI (copilot) on PATH.

.PROPERTY Source
    The plugin source to install (owner/repo, plugin@marketplace,
    market:plugin@marketplace, or a URL). This is the key property.

.PROPERTY Name
    Optional. The installed plugin name used for the presence check. Defaults to
    the name derived from Source. Set this for URL sources.

.PROPERTY Installed
    Read-only. Reports whether the plugin is installed.

.EXAMPLE
    - name: Install a plugin
      type: Shmuelie.Dsc/CopilotPlugin
      properties:
        Source: owner/repo
#>
[DscResource()]
class CopilotPlugin {
    [DscProperty(Key)]
    [string] $Source

    [DscProperty()]
    [string] $Name = ''

    [DscProperty(NotConfigurable)]
    [bool] $Installed

    hidden [string] ResolveName() {
        if ($this.Name) {
            return $this.Name
        }
        $spec = (($this.Source -split '@')[0]) -replace '^market:', ''
        return ($spec -split '/' | Where-Object { $_ -ne '' } | Select-Object -Last 1)
    }

    [CopilotPlugin] Get() {
        $state = [CopilotPlugin]@{
            Source = $this.Source
            Name   = $this.Name
        }
        $state.Installed = $this.Test()
        return $state
    }

    [bool] Test() {
        try {
            $result = Invoke-DscCopilot -Arguments @('plugin', 'list')
        } catch {
            if (Test-DscCliNotFoundError -ErrorRecord $_) {
                return $false
            }
            throw
        }
        Assert-DscCliResult -Result $result -Operation 'Copilot plugin discovery'
        return Test-DscListContainsToken -Lines $result.Output -Token $this.ResolveName()
    }

    [void] Set() {
        Assert-DscSafeArgument -Value $this.Source -Name 'Source'
        if ($this.Test()) {
            return
        }
        $result = Invoke-DscCopilot -Arguments @('plugin', 'install', $this.Source)
        if ($result.ExitCode -ne 0) {
            throw "Failed to install Copilot plugin '$($this.Source)': $($result.Output -join '; ')"
        }
    }
}

<#
.SYNOPSIS
    Registers a GitHub Copilot CLI plugin marketplace.

.DESCRIPTION
    DSC resource that ensures a Copilot CLI plugin marketplace is registered.
    Registers Repository as the single source argument to
    'copilot plugin marketplace add'. The source's marketplace.json name becomes
    its registered identity; the CLI does not support a custom local name.
    Tests by checking whether the marketplace name appears as a whole token in
    'copilot plugin marketplace list' output. This is a presence check, not a
    comparison or replacement of an existing registration's source.
    Failed discovery or unknown native completion raises an error instead of
    reporting the marketplace as registered or absent.

    Depends only on the public GitHub Copilot CLI (copilot) on PATH.

.PROPERTY Name
    The actual marketplace name declared in the source's marketplace.json and
    shown by 'copilot plugin marketplace list'. This is the key property used by
    Test() and Get(), not a custom alias or a name derived from Repository.
    If it differs from the source's identity, Test() remains false after Set().

.PROPERTY Repository
    The marketplace source (GitHub owner/repo, URL, or local path). Passed
    unchanged as the single source argument to 'copilot plugin marketplace add'.

.PROPERTY Installed
    Read-only. Reports whether the marketplace is registered.

.EXAMPLE
    - name: Register a marketplace
      type: Shmuelie.Dsc/CopilotMarketplace
      properties:
        Name: team-tools
        Repository: example-org/plugin-catalog

    The source's marketplace.json must declare its name as 'team-tools'.
#>
[DscResource()]
class CopilotMarketplace {
    [DscProperty(Key)]
    [string] $Name

    [DscProperty(Mandatory)]
    [string] $Repository

    [DscProperty(NotConfigurable)]
    [bool] $Installed

    [CopilotMarketplace] Get() {
        $state = [CopilotMarketplace]@{
            Name       = $this.Name
            Repository = $this.Repository
        }
        $state.Installed = $this.Test()
        return $state
    }

    [bool] Test() {
        try {
            $result = Invoke-DscCopilot -Arguments @('plugin', 'marketplace', 'list')
        } catch {
            if (Test-DscCliNotFoundError -ErrorRecord $_) {
                return $false
            }
            throw
        }
        Assert-DscCliResult -Result $result -Operation 'Copilot marketplace discovery'
        return Test-DscListContainsToken -Lines $result.Output -Token $this.Name
    }

    [void] Set() {
        Assert-DscSafeArgument -Value $this.Name -Name 'Name'
        Assert-DscSafeArgument -Value $this.Repository -Name 'Repository'
        if ($this.Test()) {
            return
        }
        $result = Invoke-DscCopilot -Arguments @('plugin', 'marketplace', 'add', $this.Repository)
        if ($result.ExitCode -ne 0) {
            throw "Failed to register Copilot marketplace '$($this.Name)': $($result.Output -join '; ')"
        }
    }
}

<#
.SYNOPSIS
    Installs a Python tool via uv.

.DESCRIPTION
    DSC resource that ensures a Python tool is installed via 'uv tool install'.
    Tests by checking whether the tool name appears as a whole token in
    'uv tool list' output.
    Failed discovery or unknown native completion raises an error instead of
    reporting the tool as installed or absent.

    Depends only on the public uv CLI on PATH.

.PROPERTY Name
    The name of the Python tool to install. This is the key property.

.PROPERTY Installed
    Read-only. Reports whether the tool is installed.

.EXAMPLE
    - name: Install a tool
      type: Shmuelie.Dsc/UvTool
      properties:
        Name: fast-agent-mcp
#>
[DscResource()]
class UvTool {
    [DscProperty(Key)]
    [string] $Name

    [DscProperty(NotConfigurable)]
    [bool] $Installed

    [UvTool] Get() {
        $state = [UvTool]@{
            Name = $this.Name
        }
        $state.Installed = $this.Test()
        return $state
    }

    [bool] Test() {
        try {
            $result = Invoke-DscUv -Arguments @('tool', 'list')
        } catch {
            if (Test-DscCliNotFoundError -ErrorRecord $_) {
                return $false
            }
            throw
        }
        Assert-DscCliResult -Result $result -Operation 'uv tool discovery'
        return Test-DscListContainsToken -Lines $result.Output -Token $this.Name
    }

    [void] Set() {
        Assert-DscSafeArgument -Value $this.Name -Name 'Name'
        if ($this.Test()) {
            return
        }
        $result = Invoke-DscUv -Arguments @('tool', 'install', $this.Name)
        if ($result.ExitCode -ne 0) {
            throw "Failed to install uv tool '$($this.Name)': $($result.Output -join '; ')"
        }
    }
}

<#
.SYNOPSIS
    Ensures a directory exists or is absent.

.DESCRIPTION
    Class-based DSC v3 resource that ensures a directory exists when Ensure is
    $true or is removed recursively when Ensure is $false, without relying on
    Windows PowerShell 5.1 / WinRM PSDesiredStateConfiguration/File.

    Creates missing parent directories when creating a directory. Refuses to
    overwrite or delete a non-directory file at Path.

.PROPERTY Path
    The directory path to manage. This is the key property.

.PROPERTY Ensure
    Indicates whether the directory should exist ($true, default) or be absent
    ($false).

.PROPERTY Exists
    Read-only. Reports whether a directory currently exists at Path.

.EXAMPLE
    - name: Ensure projects directory exists
      type: Shmuelie.Dsc/Directory
      properties:
        Path: C:\repos
        Ensure: true
#>
[DscResource()]
class Directory {
    [DscProperty(Key)]
    [string] $Path

    [DscProperty()]
    [bool] $Ensure = $true

    [DscProperty(NotConfigurable)]
    [bool] $Exists

    [Directory] Get() {
        $resolved = Resolve-DscFileSystemPath -Path $this.Path -Name 'Path'
        return [Directory]@{
            Path   = $this.Path
            Ensure = $this.Ensure
            Exists = [bool](Test-Path -LiteralPath $resolved -PathType Container -ErrorAction Stop)
        }
    }

    [bool] Test() {
        $resolved = Resolve-DscFileSystemPath -Path $this.Path -Name 'Path'
        if ($this.Ensure) {
            return [bool](Test-Path -LiteralPath $resolved -PathType Container -ErrorAction Stop)
        }
        return -not (Test-Path -LiteralPath $resolved -ErrorAction Stop)
    }

    [void] Set() {
        $resolved = Resolve-DscFileSystemPath -Path $this.Path -Name 'Path'
        if ($this.Ensure) {
            if (Test-Path -LiteralPath $resolved -PathType Leaf -ErrorAction Stop) {
                throw "Cannot create directory '$($this.Path)' because a file already exists at that path."
            }
            if (-not (Test-Path -LiteralPath $resolved -PathType Container -ErrorAction Stop)) {
                $null = [System.IO.Directory]::CreateDirectory($resolved)
            }
        } else {
            if (Test-Path -LiteralPath $resolved -PathType Leaf -ErrorAction Stop) {
                throw "Cannot remove directory '$($this.Path)' because the existing item is not a directory."
            }
            if (Test-Path -LiteralPath $resolved -PathType Container -ErrorAction Stop) {
                Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction Stop
            }
        }
    }
}

<#
.SYNOPSIS
    Copies a file when missing or when its SHA-256 hash differs from Source.

.DESCRIPTION
    Class-based DSC v3 resource that compares the SHA-256 hash of Source and
    Destination, creating missing parent directories and copying Source when the
    target is absent or differs. Supports moving a differing existing
    destination file to a timestamped backup before overwriting.

.PROPERTY Destination
    The target file path. This is the key property.

.PROPERTY Source
    The source file path to copy from.

.PROPERTY BackupExisting
    When $true, moves an existing differing Destination file to a timestamped
    backup path before copying Source. Defaults to $false.

.PROPERTY InSync
    Read-only. Reports whether Source and Destination currently exist as files
    with matching SHA-256 hashes.

.EXAMPLE
    - name: Deploy profile config
      type: Shmuelie.Dsc/FileCopy
      properties:
        Destination: C:\Users\me\AppData\Local\Tool\config.dat
        Source: C:\dotfiles\config.dat
        BackupExisting: true
#>
[DscResource()]
class FileCopy {
    [DscProperty(Key)]
    [string] $Destination

    [DscProperty(Mandatory)]
    [string] $Source

    [DscProperty()]
    [bool] $BackupExisting = $false

    [DscProperty(NotConfigurable)]
    [bool] $InSync

    [FileCopy] Get() {
        $inSyncValue = $this.Test()
        return [FileCopy]@{
            Destination    = $this.Destination
            Source         = $this.Source
            BackupExisting = $this.BackupExisting
            InSync         = $inSyncValue
        }
    }

    [bool] Test() {
        $dst = Resolve-DscFileSystemPath -Path $this.Destination -Name 'Destination'
        $src = Resolve-DscFileSystemPath -Path $this.Source -Name 'Source'
        if (-not (Test-Path -LiteralPath $src -PathType Leaf -ErrorAction Stop)) {
            return $false
        }
        if (-not (Test-Path -LiteralPath $dst -PathType Leaf -ErrorAction Stop)) {
            return $false
        }
        $srcHash = (Get-FileHash -LiteralPath $src -Algorithm SHA256 -ErrorAction Stop).Hash
        $dstHash = (Get-FileHash -LiteralPath $dst -Algorithm SHA256 -ErrorAction Stop).Hash
        return [string]::Equals($srcHash, $dstHash, [StringComparison]::OrdinalIgnoreCase)
    }

    [void] Set() {
        $dst = Resolve-DscFileSystemPath -Path $this.Destination -Name 'Destination'
        $src = Resolve-DscFileSystemPath -Path $this.Source -Name 'Source'
        if (-not (Test-Path -LiteralPath $src -PathType Leaf -ErrorAction Stop)) {
            throw "Source file '$($this.Source)' does not exist or is not a file."
        }
        if (Test-Path -LiteralPath $dst -PathType Container -ErrorAction Stop) {
            throw "Cannot copy to '$($this.Destination)' because a directory exists at that path."
        }
        $dstExists = Test-Path -LiteralPath $dst -PathType Leaf -ErrorAction Stop
        if ($dstExists) {
            $srcHash = (Get-FileHash -LiteralPath $src -Algorithm SHA256 -ErrorAction Stop).Hash
            $dstHash = (Get-FileHash -LiteralPath $dst -Algorithm SHA256 -ErrorAction Stop).Hash
            if ([string]::Equals($srcHash, $dstHash, [StringComparison]::OrdinalIgnoreCase)) {
                return
            }
            if ($this.BackupExisting) {
                $timestamp = Get-Date -Format 'yyyyMMddHHmmssfff'
                $backupPath = "$dst.bak.$timestamp"
                $suffix = 0
                while (Test-Path -LiteralPath $backupPath -ErrorAction Stop) {
                    $suffix++
                    $backupPath = "$dst.bak.$timestamp.$suffix"
                }
                Move-Item -LiteralPath $dst -Destination $backupPath -ErrorAction Stop
            }
        }
        $parent = [System.IO.Path]::GetDirectoryName($dst)
        if ($parent -and -not (Test-Path -LiteralPath $parent -PathType Container -ErrorAction Stop)) {
            $null = [System.IO.Directory]::CreateDirectory($parent)
        }
        Copy-Item -LiteralPath $src -Destination $dst -Force -ErrorAction Stop
    }
}

<#
.SYNOPSIS
    Adds, enables, or disables a NuGet package source via dotnet nuget.

.DESCRIPTION
    Class-based DSC v3 resource that manages NuGet package sources using
    'dotnet nuget'. Refreshes process PATH on Windows before querying sources,
    recognizes equivalent registered URLs under another name via UrlPattern, and
    enables, disables, or adds sources as needed.

    When Enabled is $false and no matching source is registered, Test() returns
    $true without adding a disabled source.

.PROPERTY Name
    The NuGet source name. This is the key property.

.PROPERTY Source
    Optional. The NuGet source URL. Required when adding a missing source.

.PROPERTY UrlPattern
    Optional. Regular expression matched against registered source URLs to
    recognize an equivalent source registered under another name.

.PROPERTY Enabled
    Indicates whether the NuGet source should be enabled ($true, default) or
    disabled ($false).

.EXAMPLE
    - name: Ensure corporate NuGet feed is enabled
      type: Shmuelie.Dsc/NuGetSource
      properties:
        Name: nuget.org
        Enabled: false
#>
[DscResource()]
class NuGetSource {
    [DscProperty(Key)]
    [string] $Name

    [DscProperty()]
    [string] $Source = ''

    [DscProperty()]
    [string] $UrlPattern = ''

    [DscProperty()]
    [bool] $Enabled = $true

    [NuGetSource] Get() {
        $match = $null
        try {
            $match = Find-DscNuGetSource -Name $this.Name -UrlPattern $this.UrlPattern
        } catch {
            if (-not (Test-DscCliNotFoundError -ErrorRecord $_)) {
                throw
            }
        }
        if ($null -eq $match) {
            return [NuGetSource]@{
                Name       = $this.Name
                Source     = ''
                UrlPattern = $this.UrlPattern
                Enabled    = $false
            }
        }
        return [NuGetSource]@{
            Name       = $match.Name
            Source     = $match.Url
            UrlPattern = $this.UrlPattern
            Enabled    = $match.Enabled
        }
    }

    [bool] Test() {
        try {
            $match = Find-DscNuGetSource -Name $this.Name -UrlPattern $this.UrlPattern
        } catch {
            if (Test-DscCliNotFoundError -ErrorRecord $_) {
                return $false
            }
            throw
        }
        if ($null -eq $match) {
            return (-not $this.Enabled)
        }
        return ($match.Enabled -eq $this.Enabled)
    }

    [void] Set() {
        $match = Find-DscNuGetSource -Name $this.Name -UrlPattern $this.UrlPattern
        if ($this.Enabled) {
            if ($null -ne $match) {
                if (-not $match.Enabled) {
                    Assert-DscSafeArgument -Value $match.Name -Name 'Name'
                    $result = Invoke-DscDotNet -Arguments @('nuget', 'enable', 'source', $match.Name)
                    if ($result.ExitCode -ne 0) {
                        throw "Failed to enable NuGet source '$($match.Name)': $($result.Output -join '; ')"
                    }
                }
                return
            }
            if ([string]::IsNullOrWhiteSpace($this.Source)) {
                throw "Source URL is required to add missing NuGet source '$($this.Name)'."
            }
            Assert-DscSafeArgument -Value $this.Name -Name 'Name'
            Assert-DscSafeArgument -Value $this.Source -Name 'Source'
            $result = Invoke-DscDotNet -Arguments @('nuget', 'add', 'source', $this.Source, '--name', $this.Name)
            if ($result.ExitCode -ne 0) {
                throw "Failed to add NuGet source '$($this.Name)': $($result.Output -join '; ')"
            }
        } elseif ($null -ne $match -and $match.Enabled) {
            Assert-DscSafeArgument -Value $match.Name -Name 'Name'
            $result = Invoke-DscDotNet -Arguments @('nuget', 'disable', 'source', $match.Name)
            if ($result.ExitCode -ne 0) {
                throw "Failed to disable NuGet source '$($match.Name)': $($result.Output -join '; ')"
            }
        }
    }
}

<#
.SYNOPSIS
    Installs and verifies a managed Python runtime via pymanager.

.DESCRIPTION
    Class-based DSC v3 resource that queries Python Install Manager
    (pymanager.exe) for a managed PythonCore runtime matching Version
    (major.minor, e.g. '3.14') and installs it when missing.

.PROPERTY Version
    Target Python major.minor tag matching ^\d+\.\d+$ (e.g. '3.14'). This is
    the key property.

.PROPERTY Executable
    Read-only. Resolved Python executable path reported by pymanager.

.EXAMPLE
    - name: Install Python 3.14
      type: Shmuelie.Dsc/PythonRuntime
      properties:
        Version: '3.14'
#>
[DscResource()]
class PythonRuntime {
    [DscProperty(Key)]
    [string] $Version

    [DscProperty(NotConfigurable)]
    [string] $Executable

    [PythonRuntime] Get() {
        $runtime = $null
        try {
            $runtime = Find-DscPythonRuntime -Version $this.Version
        } catch {
            if (-not (Test-DscCliNotFoundError -ErrorRecord $_)) {
                throw
            }
        }
        $exe = if ($runtime) { [string]$runtime.executable } else { '' }
        return [PythonRuntime]@{
            Version    = $this.Version
            Executable = $exe
        }
    }

    [bool] Test() {
        try {
            $runtime = Find-DscPythonRuntime -Version $this.Version
        } catch {
            if (Test-DscCliNotFoundError -ErrorRecord $_) {
                return $false
            }
            throw
        }
        return ($null -ne $runtime)
    }

    [void] Set() {
        if ($this.Version -notmatch '^\d+\.\d+$') {
            throw [System.ArgumentException]::new("Version must be a major.minor tag such as '3.14': '$($this.Version)'.", 'Version')
        }
        if ($this.Test()) {
            return
        }
        $result = Invoke-DscPyManager -Arguments @('install', '-y', $this.Version)
        if ($result.ExitCode -ne 0) {
            throw "Failed to install Python $($this.Version): $($result.Output -join '; ')"
        }
        $runtime = Find-DscPythonRuntime -Version $this.Version
        if ($null -eq $runtime) {
            throw "Python Install Manager reported success, but no managed Python $($this.Version) runtime was found."
        }
    }
}

<#
.SYNOPSIS
    Registers and verifies a Windows scheduled task.

.DESCRIPTION
    Class-based DSC v3 resource that registers and verifies Windows scheduled
    tasks either from an exported task XML file (XmlPath) or from explicit
    Execute/Arguments, principal, trigger, and settings properties, without
    relying on Windows PowerShell 5.1 MOF resources.

.PROPERTY Name
    Scheduled task name. This is the key property.

.PROPERTY XmlPath
    Optional path to an exported scheduled task XML file. Mutually exclusive
    with Execute.

.PROPERTY Execute
    Executable path or command for the task action when not using XmlPath.

.PROPERTY Arguments
    Arguments passed to Execute.

.PROPERTY GroupId
    Optional group SID or name for the task principal. Mutually exclusive with UserId.

.PROPERTY UserId
    Optional user account for the task principal. Mutually exclusive with GroupId.

.PROPERTY RunLevel
    Optional privilege level ('LeastPrivilege' or 'Highest').

.PROPERTY TriggerAtLogOn
    When $true, verifies/configures a logon trigger.

.PROPERTY AllowStartIfOnBatteries
    When $true, allows starting on batteries and avoids stopping on battery switch.

.PROPERTY ExecutionTimeLimitHours
    Optional execution time limit in hours (positive integer).

.PROPERTY Registered
    Read-only. Reports whether the scheduled task is currently registered.

.EXAMPLE
    - name: Register logon setup task
      type: Shmuelie.Dsc/ScheduledTask
      properties:
        Name: UserSetup
        Execute: C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe
        Arguments: -NoProfile -File C:\Setup\Run.ps1
        GroupId: S-1-5-32-545
        RunLevel: Highest
        TriggerAtLogOn: true
#>
[DscResource()]
class ScheduledTask {
    [DscProperty(Key)]
    [string] $Name

    [DscProperty()]
    [string] $XmlPath = ''

    [DscProperty()]
    [string] $Execute = ''

    [DscProperty()]
    [string] $Arguments = ''

    [DscProperty()]
    [string] $GroupId = ''

    [DscProperty()]
    [string] $UserId = ''

    [DscProperty()]
    [string] $RunLevel = ''

    [DscProperty()]
    [bool] $TriggerAtLogOn = $false

    [DscProperty()]
    [bool] $AllowStartIfOnBatteries = $false

    [DscProperty()]
    [int] $ExecutionTimeLimitHours = 0

    [DscProperty(NotConfigurable)]
    [bool] $Registered

    [ScheduledTask] Get() {
        Assert-DscWindowsPlatform -ResourceName 'ScheduledTask'
        Assert-DscScheduledTaskArguments -Name $this.Name -XmlPath $this.XmlPath -Execute $this.Execute `
            -GroupId $this.GroupId -UserId $this.UserId -RunLevel $this.RunLevel `
            -ExecutionTimeLimitHours $this.ExecutionTimeLimitHours

        $task = Get-DscScheduledTask -Name $this.Name
        $isRegistered = ($null -ne $task)
        $actualExecute = ''
        $actualArguments = ''
        $actualGroupId = ''
        $actualUserId = ''
        $actualRunLevel = ''
        if ($task) {
            $firstAction = @($task.Actions) | Select-Object -First 1
            if ($firstAction) {
                $actualExecute = [string]$firstAction.Execute
                $actualArguments = [string]$firstAction.Arguments
            }
            if ($task.Principal) {
                $actualGroupId = [string]$task.Principal.GroupId
                $actualUserId = [string]$task.Principal.UserId
                $actualRunLevel = [string]$task.Principal.RunLevel
            }
        }
        return [ScheduledTask]@{
            Name                    = $this.Name
            XmlPath                 = $this.XmlPath
            Execute                 = $actualExecute
            Arguments               = $actualArguments
            GroupId                 = $actualGroupId
            UserId                  = $actualUserId
            RunLevel                = $actualRunLevel
            TriggerAtLogOn          = $this.TriggerAtLogOn
            AllowStartIfOnBatteries = $this.AllowStartIfOnBatteries
            ExecutionTimeLimitHours = $this.ExecutionTimeLimitHours
            Registered              = $isRegistered
        }
    }

    [bool] Test() {
        Assert-DscWindowsPlatform -ResourceName 'ScheduledTask'
        Assert-DscScheduledTaskArguments -Name $this.Name -XmlPath $this.XmlPath -Execute $this.Execute `
            -GroupId $this.GroupId -UserId $this.UserId -RunLevel $this.RunLevel `
            -ExecutionTimeLimitHours $this.ExecutionTimeLimitHours

        $task = Get-DscScheduledTask -Name $this.Name
        if ($null -eq $task) {
            return $false
        }

        if ($this.XmlPath) {
            $resolvedXml = Resolve-DscFileSystemPath -Path $this.XmlPath -Name 'XmlPath'
            if (-not (Test-Path -LiteralPath $resolvedXml -PathType Leaf -ErrorAction Stop)) {
                return $false
            }
            [xml]$doc = Get-Content -LiteralPath $resolvedXml -Raw -ErrorAction Stop
            $execNode = $doc.Task.Actions.Exec | Select-Object -First 1
            if ($execNode) {
                $expectedCmd = [string]$execNode.Command
                $expectedArgs = [string]$execNode.Arguments
                $matchingAction = @($task.Actions) | Where-Object {
                    [string]::Equals([string]$_.Execute, $expectedCmd, [System.StringComparison]::OrdinalIgnoreCase) -and
                    [string]::Equals([string]$_.Arguments, $expectedArgs, [System.StringComparison]::Ordinal)
                } | Select-Object -First 1
                if ($null -eq $matchingAction) { return $false }
            }
            $principalNode = $doc.Task.Principals.Principal | Select-Object -First 1
            if ($principalNode) {
                if ($principalNode.UserId -and -not [string]::Equals([string]$task.Principal.UserId, [string]$principalNode.UserId, [System.StringComparison]::OrdinalIgnoreCase)) {
                    return $false
                }
                if ($principalNode.GroupId -and -not [string]::Equals([string]$task.Principal.GroupId, [string]$principalNode.GroupId, [System.StringComparison]::OrdinalIgnoreCase)) {
                    return $false
                }
                if ($principalNode.RunLevel -and -not [string]::Equals([string]$task.Principal.RunLevel, [string]$principalNode.RunLevel, [System.StringComparison]::OrdinalIgnoreCase)) {
                    return $false
                }
            }
            return $true
        }

        $matchingPropAction = @($task.Actions) | Where-Object {
            [string]::Equals([string]$_.Execute, $this.Execute, [System.StringComparison]::OrdinalIgnoreCase) -and
            [string]::Equals([string]$_.Arguments, $this.Arguments, [System.StringComparison]::Ordinal)
        } | Select-Object -First 1
        if ($null -eq $matchingPropAction) {
            return $false
        }

        if ($this.GroupId -and -not [string]::Equals([string]$task.Principal.GroupId, $this.GroupId, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $false
        }
        if ($this.UserId -and -not [string]::Equals([string]$task.Principal.UserId, $this.UserId, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $false
        }
        if ($this.RunLevel -and -not [string]::Equals([string]$task.Principal.RunLevel, $this.RunLevel, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $false
        }
        if ($this.TriggerAtLogOn) {
            $hasLogon = @($task.Triggers) | Where-Object {
                ($_.CimClass -and $_.CimClass.CimClassName -eq 'MSFT_TaskLogonTrigger') -or
                ($_.PSObject.TypeNames -match 'MSFT_TaskLogonTrigger')
            } | Select-Object -First 1
            if ($null -eq $hasLogon) {
                return $false
            }
        }
        if ($this.AllowStartIfOnBatteries -and (-not $task.Settings -or -not $task.Settings.AllowStartIfOnBatteries)) {
            return $false
        }
        if ($this.ExecutionTimeLimitHours -gt 0) {
            if (-not $task.Settings -or -not $task.Settings.ExecutionTimeLimit) {
                return $false
            }
            try {
                $limit = [System.Xml.XmlConvert]::ToTimeSpan([string]$task.Settings.ExecutionTimeLimit)
                if ($limit -ne [TimeSpan]::FromHours($this.ExecutionTimeLimitHours)) {
                    return $false
                }
            } catch {
                return $false
            }
        }
        return $true
    }

    [void] Set() {
        Assert-DscWindowsPlatform -ResourceName 'ScheduledTask'
        Assert-DscScheduledTaskArguments -Name $this.Name -XmlPath $this.XmlPath -Execute $this.Execute `
            -GroupId $this.GroupId -UserId $this.UserId -RunLevel $this.RunLevel `
            -ExecutionTimeLimitHours $this.ExecutionTimeLimitHours

        if ($this.Test()) {
            return
        }

        if ($this.XmlPath) {
            $resolvedXml = Resolve-DscFileSystemPath -Path $this.XmlPath -Name 'XmlPath'
            if (-not (Test-Path -LiteralPath $resolvedXml -PathType Leaf -ErrorAction Stop)) {
                throw "Scheduled task XML file '$($this.XmlPath)' does not exist."
            }
            $xmlContent = Get-Content -LiteralPath $resolvedXml -Raw -ErrorAction Stop
            Set-DscScheduledTask -Name $this.Name -Xml $xmlContent
            return
        }

        Set-DscScheduledTask -Name $this.Name -Execute $this.Execute -Arguments $this.Arguments `
            -GroupId $this.GroupId -UserId $this.UserId -RunLevel $this.RunLevel `
            -TriggerAtLogOn $this.TriggerAtLogOn -AllowStartIfOnBatteries $this.AllowStartIfOnBatteries `
            -ExecutionTimeLimitHours $this.ExecutionTimeLimitHours
    }
}

<#
.SYNOPSIS
    Ensures local Windows group membership additively.

.DESCRIPTION
    Class-based DSC v3 resource that verifies specified principals belong to a
    local Windows group and adds any missing members via Add-LocalGroupMember
    without removing existing members or relying on Windows PowerShell 5.1 /
    WinRM PSDscResources/Group.

    Supports matching both qualified (DOMAIN\user) and unqualified leaf names.

.PROPERTY GroupName
    The local Windows group name. This is the key property.

.PROPERTY Members
    Array of principals to ensure are members of GroupName.

.PROPERTY CurrentMembers
    Read-only. Current member names reported by Get-LocalGroupMember.

.EXAMPLE
    - name: Add user to Hyper-V Administrators
      type: Shmuelie.Dsc/LocalGroupMember
      properties:
        GroupName: Hyper-V Administrators
        Members:
          - alice
#>
[DscResource()]
class LocalGroupMember {
    [DscProperty(Key)]
    [string] $GroupName

    [DscProperty(Mandatory)]
    [string[]] $Members

    [DscProperty(NotConfigurable)]
    [string[]] $CurrentMembers

    hidden [string[]] ValidateAndNormalizeMembers() {
        if ([string]::IsNullOrWhiteSpace($this.GroupName)) {
            throw [System.ArgumentException]::new('GroupName must not be empty.', 'GroupName')
        }
        $normalized = @($this.Members | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        if ($normalized.Count -eq 0) {
            throw [System.ArgumentException]::new('Members must contain at least one non-empty principal.', 'Members')
        }
        return $normalized
    }

    [LocalGroupMember] Get() {
        Assert-DscWindowsPlatform -ResourceName 'LocalGroupMember'
        $desired = $this.ValidateAndNormalizeMembers()
        $current = @(Get-DscLocalGroupMember -GroupName $this.GroupName)
        return [LocalGroupMember]@{
            GroupName      = $this.GroupName
            Members        = $desired
            CurrentMembers = $current
        }
    }

    [bool] Test() {
        Assert-DscWindowsPlatform -ResourceName 'LocalGroupMember'
        $desired = $this.ValidateAndNormalizeMembers()
        $current = @(Get-DscLocalGroupMember -GroupName $this.GroupName)
        foreach ($member in $desired) {
            if (-not (Test-DscGroupMemberMatch -DesiredMember $member -ExistingMembers $current)) {
                return $false
            }
        }
        return $true
    }

    [void] Set() {
        Assert-DscWindowsPlatform -ResourceName 'LocalGroupMember'
        $desired = $this.ValidateAndNormalizeMembers()
        $current = @(Get-DscLocalGroupMember -GroupName $this.GroupName)
        $missing = [System.Collections.Generic.List[string]]::new()
        foreach ($member in $desired) {
            if (-not (Test-DscGroupMemberMatch -DesiredMember $member -ExistingMembers $current)) {
                $missing.Add($member)
            }
        }
        if ($missing.Count -gt 0) {
            Add-DscLocalGroupMember -GroupName $this.GroupName -Members $missing.ToArray()
        }
    }
}

<#
.SYNOPSIS
    Installs Chocolatey in PowerShell 7+ without legacy cChoco/cChocoInstaller.

.DESCRIPTION
    Class-based DSC v3 resource that verifies Chocolatey is installed at
    InstallDir (checking <InstallDir>\bin\choco.exe) and installs it via the
    official Chocolatey install script when absent.

    Sets ChocolateyInstall in the current process and persists it at Machine
    scope when InstallDir differs from C:\ProgramData\chocolatey.

.PROPERTY InstallDir
    Target Chocolatey installation directory. Defaults to
    C:\ProgramData\chocolatey. This is the key property.

.PROPERTY Installed
    Read-only. Reports whether choco.exe exists under InstallDir\bin.

.EXAMPLE
    - name: Install Chocolatey
      type: Shmuelie.Dsc/ChocoInstaller
      properties:
        InstallDir: C:\ProgramData\chocolatey
#>
[DscResource()]
class ChocoInstaller {
    [DscProperty(Key)]
    [string] $InstallDir = 'C:\ProgramData\chocolatey'

    [DscProperty(NotConfigurable)]
    [bool] $Installed

    [ChocoInstaller] Get() {
        return [ChocoInstaller]@{
            InstallDir = $this.InstallDir
            Installed  = $this.Test()
        }
    }

    [bool] Test() {
        Assert-DscWindowsPlatform -ResourceName 'ChocoInstaller'
        $resolved = Resolve-DscFileSystemPath -Path $this.InstallDir -Name 'InstallDir'
        return [bool](Test-Path -LiteralPath (Join-Path $resolved 'bin' 'choco.exe') -PathType Leaf -ErrorAction Stop)
    }

    [void] Set() {
        Assert-DscWindowsPlatform -ResourceName 'ChocoInstaller'
        $resolved = [System.IO.Path]::TrimEndingDirectorySeparator((Resolve-DscFileSystemPath -Path $this.InstallDir -Name 'InstallDir'))
        $chocoExe = Join-Path $resolved 'bin' 'choco.exe'
        if (Test-Path -LiteralPath $chocoExe -PathType Leaf -ErrorAction Stop) {
            return
        }
        Set-DscEnvironmentVariable -Name 'ChocolateyInstall' -Value $resolved -Target ([System.EnvironmentVariableTarget]::Process)
        if (-not [string]::Equals($resolved, 'C:\ProgramData\chocolatey', [System.StringComparison]::OrdinalIgnoreCase)) {
            Set-DscEnvironmentVariable -Name 'ChocolateyInstall' -Value $resolved -Target ([System.EnvironmentVariableTarget]::Machine)
        }
        Invoke-DscChocolateyInstaller -InstallDir $resolved
        if (-not (Test-Path -LiteralPath $chocoExe -PathType Leaf -ErrorAction Stop)) {
            throw "Chocolatey installation completed, but '$chocoExe' was not found."
        }
    }
}

<#
.SYNOPSIS
    Serializes a JSON file as a compressed String value in the Windows registry.

.DESCRIPTION
    Class-based DSC v3 resource that reads JsonFile, compresses it while
    preserving single-element JSON arrays and full nesting depth, and writes it
    as a String registry value at KeyPath\ValueName (creating missing keys).

.PROPERTY KeyPath
    PowerShell registry path (for example, HKCU:\Software\Example). Part of the
    composite key.

.PROPERTY ValueName
    Registry value name under KeyPath. Part of the composite key.

.PROPERTY JsonFile
    Path to the source JSON file.

.PROPERTY InSync
    Read-only. Reports whether the registry value currently equals the
    compressed JSON from JsonFile.

.EXAMPLE
    - name: Configure taskbar layout JSON
      type: Shmuelie.Dsc/RegistryJsonString
      properties:
        KeyPath: HKCU:\Software\Policies\Microsoft\Windows\Explorer
        ValueName: StartLayout
        JsonFile: C:\dotfiles\start-layout.json
#>
[DscResource()]
class RegistryJsonString {
    [DscProperty(Key)]
    [string] $KeyPath

    [DscProperty(Key)]
    [string] $ValueName

    [DscProperty(Mandatory)]
    [string] $JsonFile

    [DscProperty(NotConfigurable)]
    [bool] $InSync

    [RegistryJsonString] Get() {
        return [RegistryJsonString]@{
            KeyPath   = $this.KeyPath
            ValueName = $this.ValueName
            JsonFile  = $this.JsonFile
            InSync    = $this.Test()
        }
    }

    [bool] Test() {
        Assert-DscWindowsPlatform -ResourceName 'RegistryJsonString'
        Assert-DscRegistryArguments -KeyPath $this.KeyPath -ValueName $this.ValueName
        $resolvedFile = Resolve-DscFileSystemPath -Path $this.JsonFile -Name 'JsonFile'
        if (-not (Test-Path -LiteralPath $resolvedFile -PathType Leaf -ErrorAction Stop)) {
            return $false
        }
        $expected = ConvertTo-DscCompressedJson -Path $resolvedFile
        $actual = Get-DscRegistryStringValue -KeyPath $this.KeyPath -ValueName $this.ValueName
        if ($null -eq $actual) {
            return $false
        }
        return [string]::Equals($actual, $expected, [System.StringComparison]::Ordinal)
    }

    [void] Set() {
        Assert-DscWindowsPlatform -ResourceName 'RegistryJsonString'
        Assert-DscRegistryArguments -KeyPath $this.KeyPath -ValueName $this.ValueName
        if ($this.Test()) {
            return
        }
        $expected = ConvertTo-DscCompressedJson -Path $this.JsonFile
        Set-DscRegistryStringValue -KeyPath $this.KeyPath -ValueName $this.ValueName -Value $expected
    }
}

<#
.SYNOPSIS
    Manages a named Visual Studio Code user data profile and its config symlinks.

.DESCRIPTION
    Class-based DSC v3 resource that ensures a named VS Code profile entry
    exists in <UserDataDir>/globalStorage/storage.json under userDataProfiles,
    creates the profile's globalStorage and snippets subdirectories, and links
    settings.json, keybindings.json, and extensions.json inside
    <UserDataDir>/profiles/<location>/ to the corresponding files in SourceDir.

    Preserves unrelated properties and existing profiles in storage.json.
    On Windows, creating symbolic links requires Developer Mode or an elevated
    session.

.PROPERTY Name
    The display name of the VS Code user data profile. This is the key property.

.PROPERTY SourceDir
    Directory containing settings.json, keybindings.json, and extensions.json
    to link into the profile directory.

.PROPERTY UserDataDir
    Optional override for the VS Code User data directory. Defaults to the
    platform's standard VS Code User directory when omitted.

.PROPERTY Location
    Optional profile folder name under <UserDataDir>/profiles/. When omitted,
    reuses the existing profile entry's location or generates a deterministic
    8-character hex identifier.

.PROPERTY Configured
    Read-only. Reports whether the profile entry, subdirectories, and all
    expected configuration symlinks are currently in sync.

.EXAMPLE
    - name: Configure Work VS Code profile
      type: Shmuelie.Dsc/VsCodeUserProfile
      properties:
        Name: Work
        SourceDir: C:\dotfiles\vscode\work
#>
[DscResource()]
class VsCodeUserProfile {
    [DscProperty(Key)]
    [string] $Name

    [DscProperty(Mandatory)]
    [string] $SourceDir

    [DscProperty()]
    [string] $UserDataDir = ''

    [DscProperty()]
    [string] $Location = ''

    [DscProperty(NotConfigurable)]
    [bool] $Configured

    hidden static [string[]] $ProfileFiles = @('settings.json', 'keybindings.json', 'extensions.json')

    hidden [void] ValidateArguments() {
        if ([string]::IsNullOrWhiteSpace($this.Name)) {
            throw [System.ArgumentException]::new('Profile Name must not be empty.', 'Name')
        }
        $null = Resolve-DscFileSystemPath -Path $this.SourceDir -Name 'SourceDir'
        if (-not [string]::IsNullOrWhiteSpace($this.Location) -and -not (Test-DscVsCodeProfileLocation -Location $this.Location)) {
            throw [System.ArgumentException]::new("Location '$($this.Location)' must be a valid single directory name.", 'Location')
        }
    }

    [VsCodeUserProfile] Get() {
        $this.ValidateArguments()
        $resolvedUserData = Resolve-DscVsCodeUserDataDir -UserDataDir $this.UserDataDir
        $storagePath = [System.IO.Path]::Combine($resolvedUserData, 'globalStorage', 'storage.json')
        $entry = Find-DscVsCodeProfileEntry -StoragePath $storagePath -Name $this.Name
        $actualLocation = if ($null -ne $entry) { $entry.Location } else { $this.Location }
        return [VsCodeUserProfile]@{
            Name        = $this.Name
            SourceDir   = $this.SourceDir
            UserDataDir = $this.UserDataDir
            Location    = $actualLocation
            Configured  = $this.Test()
        }
    }

    [bool] Test() {
        $this.ValidateArguments()
        $resolvedSource = Resolve-DscFileSystemPath -Path $this.SourceDir -Name 'SourceDir'
        if (-not (Test-Path -LiteralPath $resolvedSource -PathType Container -ErrorAction Stop)) {
            return $false
        }
        foreach ($fileName in [VsCodeUserProfile]::ProfileFiles) {
            if (-not (Test-Path -LiteralPath (Join-Path $resolvedSource $fileName) -PathType Leaf -ErrorAction Stop)) {
                return $false
            }
        }

        $resolvedUserData = Resolve-DscVsCodeUserDataDir -UserDataDir $this.UserDataDir
        $storagePath = [System.IO.Path]::Combine($resolvedUserData, 'globalStorage', 'storage.json')
        $entry = Find-DscVsCodeProfileEntry -StoragePath $storagePath -Name $this.Name
        if ($null -eq $entry -or -not (Test-DscVsCodeProfileLocation -Location $entry.Location)) {
            return $false
        }
        if (-not [string]::IsNullOrWhiteSpace($this.Location) -and
            -not [string]::Equals($entry.Location, $this.Location, [System.StringComparison]::Ordinal)) {
            return $false
        }

        $profileDir = [System.IO.Path]::Combine($resolvedUserData, 'profiles', $entry.Location)
        foreach ($requiredDir in @($profileDir, (Join-Path $profileDir 'globalStorage'), (Join-Path $profileDir 'snippets'))) {
            if (-not (Test-Path -LiteralPath $requiredDir -PathType Container -ErrorAction Stop)) {
                return $false
            }
        }

        foreach ($fileName in [VsCodeUserProfile]::ProfileFiles) {
            $linkPath = Join-Path $profileDir $fileName
            $targetPath = Join-Path $resolvedSource $fileName
            $item = Get-DscSymbolicLinkItem -Path $linkPath
            if ($null -eq $item -or $item.LinkType -ne 'SymbolicLink') {
                return $false
            }
            if (-not (Test-DscSymbolicLinkTarget -LinkPath $linkPath -ActualTarget ([string]$item.Target) -DesiredTarget $targetPath)) {
                return $false
            }
        }
        return $true
    }

    [void] Set() {
        $this.ValidateArguments()
        $resolvedSource = Resolve-DscFileSystemPath -Path $this.SourceDir -Name 'SourceDir'
        if (-not (Test-Path -LiteralPath $resolvedSource -PathType Container -ErrorAction Stop)) {
            throw [System.IO.DirectoryNotFoundException]::new("VS Code profile source directory '$($this.SourceDir)' does not exist.")
        }
        foreach ($fileName in [VsCodeUserProfile]::ProfileFiles) {
            $sourceFile = Join-Path $resolvedSource $fileName
            if (-not (Test-Path -LiteralPath $sourceFile -PathType Leaf -ErrorAction Stop)) {
                throw [System.IO.FileNotFoundException]::new("Required VS Code profile source file '$sourceFile' does not exist.", $sourceFile)
            }
        }

        $resolvedUserData = Resolve-DscVsCodeUserDataDir -UserDataDir $this.UserDataDir
        $storagePath = [System.IO.Path]::Combine($resolvedUserData, 'globalStorage', 'storage.json')
        $storageExists = Test-Path -LiteralPath $storagePath -PathType Leaf -ErrorAction Stop
        [System.Text.Json.Nodes.JsonObject]$doc = $null
        if ($storageExists) {
            $doc = Get-DscVsCodeStorageDocument -StoragePath $storagePath
        } else {
            $doc = [System.Text.Json.Nodes.JsonObject]::new()
        }

        $profilesNode = $doc['userDataProfiles']
        $storageChanged = -not $storageExists
        if ($null -eq $profilesNode) {
            $profilesNode = [System.Text.Json.Nodes.JsonArray]::new()
            $doc['userDataProfiles'] = $profilesNode
            $storageChanged = $true
        } elseif ($profilesNode -isnot [System.Text.Json.Nodes.JsonArray]) {
            throw [System.FormatException]::new("Property 'userDataProfiles' in '$storagePath' must be a JSON array.")
        }

        $matchedEntry = $null
        $usedLocations = [System.Collections.Generic.List[string]]::new()
        foreach ($item in $profilesNode) {
            if ($item -isnot [System.Text.Json.Nodes.JsonObject]) { continue }
            $itemName = $null
            $itemLoc = $null
            $hasName = ($item['name'] -is [System.Text.Json.Nodes.JsonValue]) -and $item['name'].TryGetValue[string]([ref]$itemName)
            $hasLoc = ($item['location'] -is [System.Text.Json.Nodes.JsonValue]) -and $item['location'].TryGetValue[string]([ref]$itemLoc)
            if ($hasName -and [string]::Equals($itemName, $this.Name, [System.StringComparison]::Ordinal)) {
                $matchedEntry = $item
            } elseif ($hasLoc -and -not [string]::IsNullOrWhiteSpace($itemLoc)) {
                $usedLocations.Add($itemLoc)
            }
        }

        $resolvedLocation = ''
        if ($null -ne $matchedEntry) {
            $existingLoc = $null
            $hasExistingLoc = ($matchedEntry['location'] -is [System.Text.Json.Nodes.JsonValue]) -and $matchedEntry['location'].TryGetValue[string]([ref]$existingLoc)
            if (-not [string]::IsNullOrWhiteSpace($this.Location)) {
                if ($usedLocations -contains $this.Location) {
                    throw [System.InvalidOperationException]::new("VS Code profile location '$($this.Location)' is already used by another profile.")
                }
                $resolvedLocation = $this.Location
                if (-not $hasExistingLoc -or -not [string]::Equals($existingLoc, $resolvedLocation, [System.StringComparison]::Ordinal)) {
                    $matchedEntry['location'] = [System.Text.Json.Nodes.JsonValue]::Create($resolvedLocation)
                    $storageChanged = $true
                }
            } elseif ($hasExistingLoc -and (Test-DscVsCodeProfileLocation -Location $existingLoc)) {
                $resolvedLocation = $existingLoc
            } else {
                $resolvedLocation = New-DscVsCodeProfileLocation -Name $this.Name -ExistingLocations $usedLocations.ToArray()
                $matchedEntry['location'] = [System.Text.Json.Nodes.JsonValue]::Create($resolvedLocation)
                $storageChanged = $true
            }
        } else {
            if (-not [string]::IsNullOrWhiteSpace($this.Location)) {
                if ($usedLocations -contains $this.Location) {
                    throw [System.InvalidOperationException]::new("VS Code profile location '$($this.Location)' is already used by another profile.")
                }
                $resolvedLocation = $this.Location
            } else {
                $resolvedLocation = New-DscVsCodeProfileLocation -Name $this.Name -ExistingLocations $usedLocations.ToArray()
            }
            $newEntry = [System.Text.Json.Nodes.JsonObject]::new()
            $newEntry['location'] = [System.Text.Json.Nodes.JsonValue]::Create($resolvedLocation)
            $newEntry['name'] = [System.Text.Json.Nodes.JsonValue]::Create($this.Name)
            $profilesNode.Add($newEntry)
            $storageChanged = $true
        }

        if ($storageChanged) {
            $options = [System.Text.Json.JsonSerializerOptions]@{
                WriteIndented = $true
                Encoder       = [System.Text.Encodings.Web.JavaScriptEncoder]::UnsafeRelaxedJsonEscaping
            }
            Write-DscUtf8NoBomFile -Path $storagePath -Content ($doc.ToJsonString($options) + "`n")
        }

        $profileDir = [System.IO.Path]::Combine($resolvedUserData, 'profiles', $resolvedLocation)
        foreach ($dir in @($profileDir, (Join-Path $profileDir 'globalStorage'), (Join-Path $profileDir 'snippets'))) {
            if (-not (Test-Path -LiteralPath $dir -PathType Container -ErrorAction Stop)) {
                $null = [System.IO.Directory]::CreateDirectory($dir)
            }
        }

        foreach ($fileName in [VsCodeUserProfile]::ProfileFiles) {
            $linkPath = Join-Path $profileDir $fileName
            $targetPath = Join-Path $resolvedSource $fileName
            $item = Get-DscSymbolicLinkItem -Path $linkPath
            $inSync = ($null -ne $item -and $item.LinkType -eq 'SymbolicLink' -and
                (Test-DscSymbolicLinkTarget -LinkPath $linkPath -ActualTarget ([string]$item.Target) -DesiredTarget $targetPath))
            if (-not $inSync) {
                New-DscSymbolicLink -Path $linkPath -Target $targetPath
            }
        }
    }
}

<#
.SYNOPSIS
    Synchronizes MCP server definitions into Claude Code user scope.

.DESCRIPTION
    Class-based DSC v3 resource that reads MCP server entries from a shared JSON
    file (.servers map) and ensures each server is registered in Claude Code
    user scope via 'claude mcp add-json <name> <json> --scope user'.

    Detects missing servers via 'claude mcp list --scope user' and configuration
    drift against ~/.claude.json (or ClaudeConfigPath) using key-order-insensitive
    JSON normalization that treats implicit type: "stdio" and empty args
    equivalently. Replaces drifted servers with 'claude mcp remove' followed by
    'claude mcp add-json'.

.PROPERTY SourceFile
    Path to the shared MCP servers JSON file containing a top-level 'servers'
    object. This is the key property.

.PROPERTY ClaudeConfigPath
    Optional path override for Claude Code's user configuration file. Defaults
    to ~/.claude.json when omitted.

.PROPERTY InSync
    Read-only. Reports whether all desired MCP servers are registered in Claude
    Code user scope with matching normalized configuration.

.EXAMPLE
    - name: Sync Claude Code MCP servers
      type: Shmuelie.Dsc/ClaudeMcpServers
      properties:
        SourceFile: C:\dotfiles\mcp-servers.json
#>
[DscResource()]
class ClaudeMcpServers {
    [DscProperty(Key)]
    [string] $SourceFile

    [DscProperty()]
    [string] $ClaudeConfigPath = ''

    [DscProperty(NotConfigurable)]
    [bool] $InSync

    [ClaudeMcpServers] Get() {
        return [ClaudeMcpServers]@{
            SourceFile       = $this.SourceFile
            ClaudeConfigPath = $this.ClaudeConfigPath
            InSync           = $this.Test()
        }
    }

    [bool] Test() {
        $desired = Get-DscClaudeDesiredMcpServers -Path $this.SourceFile
        if ($null -eq $desired) {
            return $false
        }
        try {
            $listed = Get-DscClaudeListedMcpServers
        } catch {
            if (Test-DscCliNotFoundError -ErrorRecord $_) {
                return $false
            }
            throw
        }

        $registered = Get-DscClaudeRegisteredMcpConfigs -ClaudeConfigPath $this.ClaudeConfigPath
        foreach ($name in $desired.Keys) {
            if (-not $listed.Contains($name)) {
                return $false
            }
            if (-not $registered.ContainsKey($name)) {
                return $false
            }
            $expectedJson = ConvertTo-DscNormalizedMcpServerJson -ServerConfig $desired[$name]
            $actualJson = ConvertTo-DscNormalizedMcpServerJson -ServerConfig $registered[$name]
            if (-not [string]::Equals($expectedJson, $actualJson, [System.StringComparison]::Ordinal)) {
                return $false
            }
        }
        return $true
    }

    [void] Set() {
        $resolvedSource = Resolve-DscFileSystemPath -Path $this.SourceFile -Name 'SourceFile'
        $desired = Get-DscClaudeDesiredMcpServers -Path $resolvedSource
        if ($null -eq $desired) {
            throw [System.IO.FileNotFoundException]::new("MCP servers source file '$($this.SourceFile)' does not exist.", $resolvedSource)
        }

        $listed = Get-DscClaudeListedMcpServers
        $registered = Get-DscClaudeRegisteredMcpConfigs -ClaudeConfigPath $this.ClaudeConfigPath
        $jsonOptions = [System.Text.Json.JsonSerializerOptions]@{
            WriteIndented = $false
            Encoder       = [System.Text.Encodings.Web.JavaScriptEncoder]::UnsafeRelaxedJsonEscaping
        }

        foreach ($name in $desired.Keys) {
            Assert-DscSafeArgument -Value $name -Name 'ServerName'
            if ($name -match '\s') {
                throw [System.ArgumentException]::new("MCP server name '$name' must not contain whitespace.", 'ServerName')
            }

            $isListed = $listed.Contains($name)
            $expectedJson = ConvertTo-DscNormalizedMcpServerJson -ServerConfig $desired[$name]
            $isMatch = $isListed -and $registered.ContainsKey($name) -and
                [string]::Equals($expectedJson, (ConvertTo-DscNormalizedMcpServerJson -ServerConfig $registered[$name]), [System.StringComparison]::Ordinal)
            if ($isMatch) {
                continue
            }

            if ($isListed) {
                $removeResult = Invoke-DscClaude -Arguments @('mcp', 'remove', $name, '--scope', 'user')
                Assert-DscCliResult -Result $removeResult -Operation "Removing drifted Claude MCP server '$name'"
            }

            $payloadJson = $desired[$name].ToJsonString($jsonOptions)
            $addResult = Invoke-DscClaude -Arguments @('mcp', 'add-json', $name, $payloadJson, '--scope', 'user')
            Assert-DscCliResult -Result $addResult -Operation "Adding Claude MCP server '$name'"
        }
    }
}

<#
.SYNOPSIS
    Manages browser.enabled_labs_experiments flags in Microsoft Edge Local State.

.DESCRIPTION
    Class-based DSC v3 resource that reads an expected JSON array of experiment
    flag strings from FlagsFile and ensures browser.enabled_labs_experiments in
    LocalStatePath matches that set (case-sensitive, order-insensitive).

    Preserves all unrelated keys in Local State and writes UTF-8 without BOM.

.PROPERTY LocalStatePath
    Path to Microsoft Edge's Local State JSON file. This is the key property.

.PROPERTY FlagsFile
    Path to a JSON file containing an array of expected experiment flag strings.

.PROPERTY InSync
    Read-only. Reports whether browser.enabled_labs_experiments currently
    matches the expected set from FlagsFile.

.EXAMPLE
    - name: Configure Edge experiment flags
      type: Shmuelie.Dsc/EdgeLocalStateFlags
      properties:
        LocalStatePath: C:\Users\me\AppData\Local\Microsoft\Edge\User Data\Local State
        FlagsFile: C:\dotfiles\edge-flags.json
#>
[DscResource()]
class EdgeLocalStateFlags {
    [DscProperty(Key)]
    [string] $LocalStatePath

    [DscProperty(Mandatory)]
    [string] $FlagsFile

    [DscProperty(NotConfigurable)]
    [bool] $InSync

    [EdgeLocalStateFlags] Get() {
        return [EdgeLocalStateFlags]@{
            LocalStatePath = $this.LocalStatePath
            FlagsFile      = $this.FlagsFile
            InSync         = $this.Test()
        }
    }

    [bool] Test() {
        $resolvedLocalState = Resolve-DscFileSystemPath -Path $this.LocalStatePath -Name 'LocalStatePath'
        $expected = Get-DscEdgeExpectedFlags -Path $this.FlagsFile
        if ($null -eq $expected) {
            return $false
        }
        $doc = Get-DscEdgeLocalStateDocument -Path $resolvedLocalState
        if ($null -eq $doc) {
            return $false
        }
        $browser = $doc['browser']
        if ($null -eq $browser -or $browser -isnot [System.Text.Json.Nodes.JsonObject]) {
            return $false
        }
        $experiments = $browser['enabled_labs_experiments']
        if ($null -eq $experiments -or $experiments -isnot [System.Text.Json.Nodes.JsonArray]) {
            return $false
        }
        $actual = [System.Collections.Generic.List[string]]::new()
        foreach ($item in ([System.Text.Json.Nodes.JsonArray]$experiments)) {
            $val = $null
            if ($item -isnot [System.Text.Json.Nodes.JsonValue] -or -not $item.TryGetValue[string]([ref]$val)) {
                return $false
            }
            $actual.Add($val)
        }
        return (Test-DscEdgeFlagSetEqual -Actual $actual.ToArray() -Expected $expected)
    }

    [void] Set() {
        $resolvedLocalState = Resolve-DscFileSystemPath -Path $this.LocalStatePath -Name 'LocalStatePath'
        $resolvedFlags = Resolve-DscFileSystemPath -Path $this.FlagsFile -Name 'FlagsFile'
        $expected = Get-DscEdgeExpectedFlags -Path $resolvedFlags
        if ($null -eq $expected) {
            throw [System.IO.FileNotFoundException]::new("Edge flags file '$($this.FlagsFile)' does not exist.", $resolvedFlags)
        }
        if ($this.Test()) {
            return
        }

        [System.Text.Json.Nodes.JsonObject]$doc = $null
        if (Test-Path -LiteralPath $resolvedLocalState -PathType Leaf -ErrorAction Stop) {
            $doc = Get-DscEdgeLocalStateDocument -Path $resolvedLocalState
        } else {
            $doc = [System.Text.Json.Nodes.JsonObject]::new()
        }

        [System.Text.Json.Nodes.JsonObject]$browser = $null
        $existingBrowser = $doc['browser']
        if ($null -eq $existingBrowser) {
            $browser = [System.Text.Json.Nodes.JsonObject]::new()
            $doc['browser'] = $browser
        } elseif ($existingBrowser -is [System.Text.Json.Nodes.JsonObject]) {
            $browser = [System.Text.Json.Nodes.JsonObject]$existingBrowser
        } else {
            throw [System.FormatException]::new("Property 'browser' in '$($this.LocalStatePath)' must be a JSON object.")
        }

        $flagsArray = [System.Text.Json.Nodes.JsonArray]::new()
        foreach ($flag in $expected) {
            $flagsArray.Add([System.Text.Json.Nodes.JsonValue]::Create($flag)) | Out-Null
        }
        $browser['enabled_labs_experiments'] = $flagsArray

        $options = [System.Text.Json.JsonSerializerOptions]@{
            WriteIndented = $false
            Encoder       = [System.Text.Encodings.Web.JavaScriptEncoder]::UnsafeRelaxedJsonEscaping
        }
        Write-DscUtf8NoBomFile -Path $resolvedLocalState -Content $doc.ToJsonString($options)
    }
}

<#
.SYNOPSIS
    Manages a user's .npmrc default registry and required feed/auth lines.

.DESCRIPTION
    Class-based DSC v3 resource that ensures the target .npmrc file contains
    registry=<Registry> and each required line in AuthLines (for example,
    scoped registry mappings or environment-variable token references such as
    //feed/registry/:_authToken=${TOKEN}).

    Preserves unrelated lines when updating an existing .npmrc and writes UTF-8
    without BOM when creating or updating the file.

.PROPERTY Path
    Path to the target .npmrc file. This is the key property.

.PROPERTY Registry
    Default npm registry URL (written as registry=<Registry>).

.PROPERTY AuthLines
    Optional list of additional required .npmrc lines (such as scoped
    registries or environment-variable token references).

.PROPERTY InSync
    Read-only. Reports whether .npmrc currently exists with the desired
    registry setting and all required AuthLines.

.EXAMPLE
    - name: Configure user .npmrc
      type: Shmuelie.Dsc/NpmUserConfig
      properties:
        Path: C:\Users\me\.npmrc
        Registry: https://registry.npmjs.org/
        AuthLines:
          - '@contoso:registry=https://pkgs.example.invalid/npm/registry/'
          - '//pkgs.example.invalid/npm/registry/:_authToken=${NPM_TOKEN}'
#>
[DscResource()]
class NpmUserConfig {
    [DscProperty(Key)]
    [string] $Path

    [DscProperty(Mandatory)]
    [string] $Registry

    [DscProperty()]
    [string[]] $AuthLines = @()

    [DscProperty(NotConfigurable)]
    [bool] $InSync

    hidden [string] ValidateRegistry() {
        if ([string]::IsNullOrWhiteSpace($this.Registry)) {
            throw [System.ArgumentException]::new('Registry must not be empty.', 'Registry')
        }
        if ($this.Registry -match '[\r\n]') {
            throw [System.ArgumentException]::new('Registry must not contain line breaks.', 'Registry')
        }
        return $this.Registry.Trim()
    }

    [NpmUserConfig] Get() {
        return [NpmUserConfig]@{
            Path      = $this.Path
            Registry  = $this.Registry
            AuthLines = @($this.AuthLines)
            InSync    = $this.Test()
        }
    }

    [bool] Test() {
        $resolvedPath = Resolve-DscFileSystemPath -Path $this.Path -Name 'Path'
        $desiredRegistry = $this.ValidateRegistry()
        $requiredAuth = Get-DscNpmNormalizedAuthLines -AuthLines $this.AuthLines

        if (-not (Test-Path -LiteralPath $resolvedPath -PathType Leaf -ErrorAction Stop)) {
            return $false
        }

        $parsed = Read-DscTextLines -Path $resolvedPath
        $foundRegistry = $false
        $presentLines = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($line in $parsed.Lines) {
            $trimmed = $line.Trim()
            $null = $presentLines.Add($trimmed)
            if ($line -cmatch '^\s*registry\s*=\s*(.*)$') {
                $foundRegistry = $true
                if (-not [string]::Equals($Matches[1].Trim(), $desiredRegistry, [System.StringComparison]::Ordinal)) {
                    return $false
                }
            }
        }
        if (-not $foundRegistry) {
            return $false
        }
        foreach ($authLine in $requiredAuth) {
            if (-not $presentLines.Contains($authLine)) {
                return $false
            }
        }
        return $true
    }

    [void] Set() {
        $resolvedPath = Resolve-DscFileSystemPath -Path $this.Path -Name 'Path'
        $desiredRegistry = $this.ValidateRegistry()
        $requiredAuth = Get-DscNpmNormalizedAuthLines -AuthLines $this.AuthLines

        if (Test-Path -LiteralPath $resolvedPath -PathType Container -ErrorAction Stop) {
            throw [System.IO.IOException]::new("Cannot write .npmrc at '$($this.Path)' because a directory exists at that path.")
        }

        if ($this.Test()) {
            return
        }

        $existingLines = [string[]]@()
        $newline = "`n"
        if (Test-Path -LiteralPath $resolvedPath -PathType Leaf -ErrorAction Stop) {
            $parsed = Read-DscTextLines -Path $resolvedPath
            $existingLines = $parsed.Lines
            $newline = $parsed.NewLine
        }

        $output = [System.Collections.Generic.List[string]]::new()
        $wroteRegistry = $false
        foreach ($line in $existingLines) {
            if ($line -cmatch '^\s*registry\s*=') {
                if (-not $wroteRegistry) {
                    $output.Add("registry=$desiredRegistry")
                    $wroteRegistry = $true
                }
                continue
            }
            $output.Add($line)
        }
        if (-not $wroteRegistry) {
            $output.Insert(0, "registry=$desiredRegistry")
        }

        $presentLines = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($line in $output) {
            $null = $presentLines.Add($line.Trim())
        }
        foreach ($authLine in $requiredAuth) {
            if ($presentLines.Add($authLine)) {
                $output.Add($authLine)
            }
        }

        $content = ($output -join $newline) + $newline
        Write-DscUtf8NoBomFile -Path $resolvedPath -Content $content
    }
}

<#
.SYNOPSIS
    Registers and verifies a Microsoft.PowerShell.PSResourceGet repository.

.DESCRIPTION
    Class-based DSC v3 resource that ensures a named PSResourceGet repository
    is registered with the desired Uri, Trusted flag, Priority (0..100), and
    optional ApiVersion on PowerShell 7.4+.

    Normalizes equivalent URIs (such as UNC paths vs file:// URIs and trailing
    slashes) to avoid false drift. Registers missing repositories via
    Register-PSResourceRepository, updates drifted Uri/Trusted/Priority via
    Set-PSResourceRepository, and re-registers with -Force when ApiVersion
    drifts.

.PROPERTY Name
    The repository name. This is the key property.

.PROPERTY Uri
    The repository URI (https://, file://, local path, or UNC path).

.PROPERTY Trusted
    Whether the repository should be trusted. Defaults to $true.

.PROPERTY Priority
    Repository priority between 0 and 100. Defaults to 50.

.PROPERTY ApiVersion
    Optional PSResourceGet API version (for example, Local, V2, or V3).

.PROPERTY Configured
    Read-only. Reports whether the repository currently exists with all
    desired properties matching.

.EXAMPLE
    - name: Register internal PSResourceGet feed
      type: Shmuelie.Dsc/PSResourceRepository
      properties:
        Name: ContosoModules
        Uri: https://pkgs.example.invalid/nuget/v3/index.json
        Trusted: true
        Priority: 50
        ApiVersion: V3
#>
[DscResource()]
class PSResourceRepository {
    [DscProperty(Key)]
    [string] $Name

    [DscProperty(Mandatory)]
    [string] $Uri

    [DscProperty()]
    [bool] $Trusted = $true

    [DscProperty()]
    [int] $Priority = 50

    [DscProperty()]
    [string] $ApiVersion = ''

    [DscProperty(NotConfigurable)]
    [bool] $Configured

    hidden [void] ValidateArguments() {
        if ([string]::IsNullOrWhiteSpace($this.Name)) {
            throw [System.ArgumentException]::new('Repository Name must not be empty.', 'Name')
        }
        $null = ConvertTo-DscNormalizedRepositoryUri -Uri $this.Uri
        if ($this.Priority -lt 0 -or $this.Priority -gt 100) {
            throw [System.ArgumentOutOfRangeException]::new('Priority', 'Priority must be between 0 and 100.')
        }
    }

    hidden [bool] TestRepositoryMatch([object]$Existing) {
        if ($null -eq $Existing) {
            return $false
        }
        if ([string]::IsNullOrWhiteSpace([string]$Existing.Uri) -or
            -not (Test-DscRepositoryUriEqual -Actual ([string]$Existing.Uri) -Desired $this.Uri)) {
            return $false
        }
        if ([bool]$Existing.Trusted -ne $this.Trusted) {
            return $false
        }
        if ([int]$Existing.Priority -ne $this.Priority) {
            return $false
        }
        if (-not [string]::IsNullOrWhiteSpace($this.ApiVersion) -and
            -not [string]::Equals([string]$Existing.ApiVersion, $this.ApiVersion, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $false
        }
        return $true
    }

    [PSResourceRepository] Get() {
        $this.ValidateArguments()
        $existing = Get-DscPSResourceRepository -Name $this.Name
        if ($null -eq $existing) {
            return [PSResourceRepository]@{
                Name       = $this.Name
                Uri        = ''
                Trusted    = $false
                Priority   = 0
                ApiVersion = ''
                Configured = $false
            }
        }
        return [PSResourceRepository]@{
            Name       = [string]$existing.Name
            Uri        = [string]$existing.Uri
            Trusted    = [bool]$existing.Trusted
            Priority   = [int]$existing.Priority
            ApiVersion = [string]$existing.ApiVersion
            Configured = $this.TestRepositoryMatch($existing)
        }
    }

    [bool] Test() {
        $this.ValidateArguments()
        $existing = Get-DscPSResourceRepository -Name $this.Name
        return $this.TestRepositoryMatch($existing)
    }

    [void] Set() {
        $this.ValidateArguments()
        $existing = Get-DscPSResourceRepository -Name $this.Name
        if ($null -eq $existing) {
            Register-DscPSResourceRepository -Name $this.Name -Uri $this.Uri -Trusted $this.Trusted -Priority $this.Priority -ApiVersion $this.ApiVersion
            return
        }
        if ($this.TestRepositoryMatch($existing)) {
            return
        }
        $apiVersionDrifted = -not [string]::IsNullOrWhiteSpace($this.ApiVersion) -and
            -not [string]::Equals([string]$existing.ApiVersion, $this.ApiVersion, [System.StringComparison]::OrdinalIgnoreCase)
        if ($apiVersionDrifted) {
            Register-DscPSResourceRepository -Name $this.Name -Uri $this.Uri -Trusted $this.Trusted -Priority $this.Priority -ApiVersion $this.ApiVersion -Force
            return
        }
        Set-DscPSResourceRepository -Name $this.Name -Uri $this.Uri -Trusted $this.Trusted -Priority $this.Priority
    }
}

<#
.SYNOPSIS
    Idempotently imports a Visual Studio .vssettings file for a target instance.

.DESCRIPTION
    Class-based DSC v3 resource (Windows-only) that locates a Visual Studio
    installation via vswhere.exe using ProductId and ChannelId (or major-version
    prefix), verifies whether CurrentSettings.vssettings exists and matches a
    per-instance SHA-256 stamp of SettingsFile, refuses to disrupt a running
    devenv.exe for that installation, and imports settings via
    'devenv.exe /NoSplash /ResetSettings "<SettingsFile>" /Command "File.Exit"'
    with a bounded timeout.

    Writes the per-instance SHA-256 stamp only after devenv.exe exits cleanly
    with code 0.

.PROPERTY ProductId
    Visual Studio product ID passed to vswhere -products (for example,
    Microsoft.VisualStudio.Product.Enterprise). Part of the composite key.

.PROPERTY ChannelId
    Visual Studio channel ID (for example, VisualStudio.18.Release) or
    major-version prefix (for example, 18 or 18.0). Part of the composite key.

.PROPERTY SettingsFile
    Path to the source .vssettings file to import.

.PROPERTY TimeoutSeconds
    Maximum number of seconds to wait for devenv.exe to finish importing and
    exiting. Defaults to 180.

.PROPERTY LocalAppDataDir
    Optional override for the LOCALAPPDATA directory used to locate the target
    instance's Settings folder. Defaults to $env:LOCALAPPDATA.

.PROPERTY InSync
    Read-only. Reports whether CurrentSettings.vssettings exists for the target
    instance and its recorded SHA-256 stamp matches SettingsFile.

.EXAMPLE
    - name: Import Visual Studio Enterprise settings
      type: Shmuelie.Dsc/VsSettings
      properties:
        ProductId: Microsoft.VisualStudio.Product.Enterprise
        ChannelId: VisualStudio.18.Release
        SettingsFile: C:\dotfiles\vs\settings.vssettings
#>
[DscResource()]
class VsSettings {
    [DscProperty(Key)]
    [string] $ProductId

    [DscProperty(Key)]
    [string] $ChannelId

    [DscProperty(Mandatory)]
    [string] $SettingsFile

    [DscProperty()]
    [int] $TimeoutSeconds = 180

    [DscProperty()]
    [string] $LocalAppDataDir = ''

    [DscProperty(NotConfigurable)]
    [bool] $InSync

    hidden [void] ValidateArguments() {
        if ([string]::IsNullOrWhiteSpace($this.ProductId)) {
            throw [System.ArgumentException]::new('ProductId must not be empty.', 'ProductId')
        }
        if ([string]::IsNullOrWhiteSpace($this.ChannelId)) {
            throw [System.ArgumentException]::new('ChannelId must not be empty.', 'ChannelId')
        }
        $null = Resolve-DscFileSystemPath -Path $this.SettingsFile -Name 'SettingsFile'
        if ($this.TimeoutSeconds -le 0) {
            throw [System.ArgumentOutOfRangeException]::new('TimeoutSeconds', 'TimeoutSeconds must be greater than zero.')
        }
    }

    [VsSettings] Get() {
        return [VsSettings]@{
            ProductId       = $this.ProductId
            ChannelId       = $this.ChannelId
            SettingsFile    = $this.SettingsFile
            TimeoutSeconds  = $this.TimeoutSeconds
            LocalAppDataDir = $this.LocalAppDataDir
            InSync          = $this.Test()
        }
    }

    [bool] Test() {
        Assert-DscWindowsPlatform -ResourceName 'VsSettings'
        $this.ValidateArguments()

        $resolvedSettings = Resolve-DscFileSystemPath -Path $this.SettingsFile -Name 'SettingsFile'
        if (-not (Test-Path -LiteralPath $resolvedSettings -PathType Leaf -ErrorAction Stop)) {
            return $false
        }

        $instance = Find-DscVsInstance -ProductId $this.ProductId -ChannelId $this.ChannelId
        if ($null -eq $instance) {
            return $false
        }

        $paths = Get-DscVsSettingsPaths -Instance $instance -LocalAppDataDir $this.LocalAppDataDir
        if (-not (Test-Path -LiteralPath $paths.CurrentSettingsPath -PathType Leaf -ErrorAction Stop)) {
            return $false
        }
        if (-not (Test-Path -LiteralPath $paths.StampPath -PathType Leaf -ErrorAction Stop)) {
            return $false
        }

        $expectedHash = (Get-FileHash -LiteralPath $resolvedSettings -Algorithm SHA256 -ErrorAction Stop).Hash
        $recordedHash = (Get-Content -LiteralPath $paths.StampPath -Raw -ErrorAction Stop).Trim()
        return [string]::Equals($recordedHash, $expectedHash, [System.StringComparison]::OrdinalIgnoreCase)
    }

    [void] Set() {
        Assert-DscWindowsPlatform -ResourceName 'VsSettings'
        $this.ValidateArguments()

        $resolvedSettings = Resolve-DscFileSystemPath -Path $this.SettingsFile -Name 'SettingsFile'
        if (-not (Test-Path -LiteralPath $resolvedSettings -PathType Leaf -ErrorAction Stop)) {
            throw [System.IO.FileNotFoundException]::new("Visual Studio settings file '$($this.SettingsFile)' does not exist.", $resolvedSettings)
        }

        $instance = Find-DscVsInstance -ProductId $this.ProductId -ChannelId $this.ChannelId
        if ($null -eq $instance) {
            throw [System.InvalidOperationException]::new("No installed Visual Studio instance matched ProductId '$($this.ProductId)' and ChannelId '$($this.ChannelId)'.")
        }

        $paths = Get-DscVsSettingsPaths -Instance $instance -LocalAppDataDir $this.LocalAppDataDir
        $expectedHash = (Get-FileHash -LiteralPath $resolvedSettings -Algorithm SHA256 -ErrorAction Stop).Hash
        if ((Test-Path -LiteralPath $paths.CurrentSettingsPath -PathType Leaf -ErrorAction Stop) -and
            (Test-Path -LiteralPath $paths.StampPath -PathType Leaf -ErrorAction Stop)) {
            $recordedHash = (Get-Content -LiteralPath $paths.StampPath -Raw -ErrorAction Stop).Trim()
            if ([string]::Equals($recordedHash, $expectedHash, [System.StringComparison]::OrdinalIgnoreCase)) {
                return
            }
        }

        if (-not (Test-Path -LiteralPath $instance.ProductPath -PathType Leaf -ErrorAction Stop)) {
            throw [System.IO.FileNotFoundException]::new("Visual Studio executable '$($instance.ProductPath)' was not found.", $instance.ProductPath)
        }

        if (Test-DscVsDevenvRunning -DevenvPath $instance.ProductPath) {
            throw [System.InvalidOperationException]::new("Cannot import Visual Studio settings while devenv.exe is running for '$($instance.InstallationPath)'. Close Visual Studio and retry.")
        }

        $exitCode = Invoke-DscVsDevenvImport -DevenvPath $instance.ProductPath -SettingsFile $resolvedSettings -TimeoutSeconds $this.TimeoutSeconds
        if ($exitCode -ne 0) {
            throw [System.InvalidOperationException]::new("Visual Studio devenv.exe failed to import '$($this.SettingsFile)' (exit $exitCode).")
        }

        Write-DscUtf8NoBomFile -Path $paths.StampPath -Content ($expectedHash + "`n")
    }
}

Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.ps1' -File | ForEach-Object {
    . $_.FullName
}

$script:dscResourcePredictorModule = $null
$dscResourcePredictorPath = Join-Path $PSScriptRoot 'bin' 'DscResourcePredictor.dll'
if (Test-Path -LiteralPath $dscResourcePredictorPath) {
    $predictorRegistered = (Get-PSSubsystem -Kind CommandPredictor).Implementations.Name -contains 'DscResource'
    if (-not $predictorRegistered) {
        $script:dscResourcePredictorModule = Import-Module -Name $dscResourcePredictorPath -Force -PassThru -ErrorAction Stop
    }
}

$ExecutionContext.SessionState.Module.OnRemove = {
    if ($script:dscResourcePredictorModule) {
        Remove-Module -ModuleInfo $script:dscResourcePredictorModule -Force -ErrorAction Ignore
        $script:dscResourcePredictorModule = $null
    }
}

Export-ModuleMember -Function @(
    'Get-DscConfig',
    'Test-DscConfig',
    'Set-DscConfig',
    'Export-DscConfig',
    'Resolve-DscConfig',
    'Find-DscResource',
    'Get-DscResourceState',
    'Test-DscResourceState',
    'Set-DscResourceState'
)
