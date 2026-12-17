function Assert-CopilotMcpConfigNotSymbolicLink {
    [CmdletBinding()]
    param()

    $configDirectory = Join-Path (Get-CopilotHome) '.copilot'
    $configPath = Join-Path $configDirectory 'mcp-config.json'
    try {
        # Inspect the link itself, including dangling links, without resolving its target.
        $config = Get-Item -LiteralPath $configPath -Force -ErrorAction Stop
    } catch [System.Management.Automation.ItemNotFoundException] {
        return
    }

    if ($config.LinkType -eq 'SymbolicLink') {
        throw "Cannot modify Copilot MCP configuration '$configPath': it is a symbolic link to '$($config.LinkTarget)'. Manage the target file directly or use the tool that manages the link. Relative targets are based at '$configDirectory'. Native 'copilot mcp add/remove' would replace the link and was not run."
    }
}

function Assert-CopilotMcpToolFilter {
    [CmdletBinding()]
    param(
        [AllowEmptyString()]
        [string]$Tools,

        [Parameter(Mandatory)]
        [string]$ParameterName
    )

    if ($null -eq $Tools -or $Tools -eq '' -or $Tools -eq '*') {
        return
    }

    $filters = $Tools.Split(',', [System.StringSplitOptions]::None)
    if ($filters.Count -eq 0 -or ($filters | Where-Object { $_ -eq '' }).Count -gt 0) {
        throw [System.ArgumentException]::new(
            "Tools must be '*', an empty string, or a comma-separated list of non-empty tool names.",
            $ParameterName)
    }

    foreach ($filter in $filters) {
        if (-not (Test-CopilotShimArgument -Value $filter -Pattern '^[A-Za-z0-9][A-Za-z0-9._:-]*$')) {
            throw [System.ArgumentException]::new(
                "Unsafe $ParameterName value. Tool names passed to the copilot CLI may only contain allow-listed characters, and Tools must be '*', an empty string, or a comma-separated list.",
                $ParameterName)
        }
    }
}

function Get-CopilotMcpServerStringField {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Server,

        [Parameter(Mandatory)]
        [string]$Name,

        [switch]$Required,

        [switch]$AllowEmpty
    )

    if (-not $Server.Contains($Name) -or $null -eq $Server[$Name]) {
        if ($Required) {
            throw [System.IO.InvalidDataException]::new("copilot mcp list --json returned server metadata without a '$Name' field.")
        }

        return ''
    }

    $value = $Server[$Name]
    if ($value -isnot [string]) {
        throw [System.IO.InvalidDataException]::new("copilot mcp list --json returned a non-string '$Name' field.")
    }

    if (-not $AllowEmpty -and [string]::IsNullOrEmpty($value)) {
        throw [System.IO.InvalidDataException]::new("copilot mcp list --json returned an empty '$Name' field.")
    }

    $value
}

function Get-CopilotMcpServerBooleanField {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Server,

        [Parameter(Mandatory)]
        [string]$Name
    )

    if (-not $Server.Contains($Name) -or $Server[$Name] -isnot [bool]) {
        throw [System.IO.InvalidDataException]::new("copilot mcp list --json returned server metadata without a Boolean '$Name' field.")
    }

    $Server[$Name]
}

function Get-CopilotMcpServerArgsText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Server
    )

    if (-not $Server.Contains('args') -or $null -eq $Server['args']) {
        return ''
    }

    $value = $Server['args']
    if ($value -is [string] -or $value -isnot [System.Collections.IEnumerable]) {
        throw [System.IO.InvalidDataException]::new("copilot mcp list --json returned a non-array 'args' field.")
    }

    $args = @($value)
    foreach ($arg in $args) {
        if ($arg -isnot [string]) {
            throw [System.IO.InvalidDataException]::new("copilot mcp list --json returned a non-string MCP argument.")
        }
    }

    $args -join ' '
}

function ConvertFrom-CopilotMcpServerListJson {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Json
    )

    if ([string]::IsNullOrWhiteSpace($Json)) {
        throw [System.IO.InvalidDataException]::new('copilot mcp list --json returned an empty response.')
    }

    try {
        $data = $Json | ConvertFrom-Json -AsHashtable -ErrorAction Stop
    } catch {
        throw [System.IO.InvalidDataException]::new("copilot mcp list --json returned invalid JSON.", $_.Exception)
    }

    if ($data -isnot [System.Collections.IDictionary] -or -not $data.Contains('mcpServers') -or $data['mcpServers'] -isnot [System.Collections.IDictionary]) {
        throw [System.IO.InvalidDataException]::new("copilot mcp list --json did not return an object with an 'mcpServers' map.")
    }

    foreach ($entry in $data['mcpServers'].GetEnumerator()) {
        if ([string]::IsNullOrEmpty($entry.Key)) {
            throw [System.IO.InvalidDataException]::new('copilot mcp list --json returned an MCP server entry without a name.')
        }

        $server = $entry.Value
        if ($server -isnot [System.Collections.IDictionary]) {
            throw [System.IO.InvalidDataException]::new("copilot mcp list --json returned non-object metadata for MCP server '$($entry.Key)'.")
        }

        [PSCustomObject]@{
            PSTypeName = 'CopilotMcpServer'
            Name       = $entry.Key
            Type       = Get-CopilotMcpServerStringField -Server $server -Name type -Required
            Command    = Get-CopilotMcpServerStringField -Server $server -Name command
            Args       = Get-CopilotMcpServerArgsText -Server $server
            Url        = Get-CopilotMcpServerStringField -Server $server -Name url
            Source     = Get-CopilotMcpServerStringField -Server $server -Name source -Required
            Enabled    = Get-CopilotMcpServerBooleanField -Server $server -Name enabled
            Tools      = Get-CopilotMcpServerStringField -Server $server -Name tools -Required -AllowEmpty
        }
    }
}

function ConvertFrom-CopilotMcpServerDetailJson {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Json,

        [Parameter(Mandatory)]
        [string]$Name
    )

    if ([string]::IsNullOrWhiteSpace($Json)) {
        throw [System.IO.InvalidDataException]::new('copilot mcp get --json returned an empty response.')
    }

    try {
        $data = $Json | ConvertFrom-Json -AsHashtable -ErrorAction Stop
    } catch {
        throw [System.IO.InvalidDataException]::new('copilot mcp get --json returned invalid JSON.', $_.Exception)
    }

    if ($data -isnot [System.Collections.IDictionary] -or $data.Count -eq 0) {
        throw [System.IO.InvalidDataException]::new('copilot mcp get --json did not return a server object.')
    }

    $serverName = $Name
    $server = $null
    if ($data.Contains($Name) -and $data[$Name] -is [System.Collections.IDictionary]) {
        $server = $data[$Name]
    } elseif ($data.Count -eq 1) {
        foreach ($kv in $data.GetEnumerator()) {
            if ($kv.Value -is [System.Collections.IDictionary]) {
                $serverName = [string]$kv.Key
                $server = $kv.Value
            }
        }
    }
    if ($null -eq $server) {
        $server = $data
    }

    $toolsText = ''
    if ($server.Contains('tools') -and $null -ne $server['tools']) {
        if ($server['tools'] -is [string]) {
            $toolsText = [string]$server['tools']
        } elseif ($server['tools'] -is [System.Collections.IEnumerable]) {
            $toolsText = (@($server['tools']) | ForEach-Object { "$_" }) -join ','
        } else {
            throw [System.IO.InvalidDataException]::new("copilot mcp get --json returned an invalid 'tools' field.")
        }
    }

    $typeValue = Get-CopilotMcpServerStringField -Server $server -Name 'type' -AllowEmpty
    if (-not $typeValue) {
        $typeValue = if ($server.Contains('url') -and $server['url']) { 'http' } elseif ($server.Contains('command') -and $server['command']) { 'stdio' } else { '' }
    }

    $enabledValue = $true
    if ($server.Contains('enabled') -and $null -ne $server['enabled']) {
        if ($server['enabled'] -isnot [bool]) {
            throw [System.IO.InvalidDataException]::new("copilot mcp get --json returned a non-Boolean 'enabled' field.")
        }
        $enabledValue = [bool]$server['enabled']
    }

    [PSCustomObject]@{
        PSTypeName   = 'CopilotMcpServerDetail'
        Name         = $serverName
        Type         = $typeValue
        Command      = Get-CopilotMcpServerStringField -Server $server -Name 'command' -AllowEmpty
        Args         = Get-CopilotMcpServerArgsText -Server $server
        Url          = Get-CopilotMcpServerStringField -Server $server -Name 'url' -AllowEmpty
        Cwd          = Get-CopilotMcpServerStringField -Server $server -Name 'cwd' -AllowEmpty
        Source       = Get-CopilotMcpServerStringField -Server $server -Name 'source' -AllowEmpty
        SourcePlugin = Get-CopilotMcpServerStringField -Server $server -Name 'sourcePlugin' -AllowEmpty
        Enabled      = $enabledValue
        Tools        = $toolsText
        Env          = if ($server.Contains('env') -and $server['env'] -is [System.Collections.IDictionary]) { $server['env'] } else { @{} }
        Headers      = if ($server.Contains('headers') -and $server['headers'] -is [System.Collections.IDictionary]) { $server['headers'] } else { @{} }
        Timeout      = if ($server.Contains('timeout')) { $server['timeout'] } else { $null }
    }
}
