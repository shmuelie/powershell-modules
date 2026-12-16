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
