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
