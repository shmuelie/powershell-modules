function Assert-CopilotMcpGitHubAuth {
    param(
        [string[]]$McpGitHubAuth,
        [string[]]$AdditionalMcpConfig
    )

    if (-not $AdditionalMcpConfig) {
        throw '-McpGitHubAuth requires -AdditionalMcpConfig with the named remote server.'
    }

    $servers = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    foreach ($source in $AdditionalMcpConfig) {
        try {
            if ($source.StartsWith('@', [StringComparison]::Ordinal)) {
                $path = $source.Substring(1)
                if ($path.StartsWith('~/', [StringComparison]::Ordinal)) {
                    $path = Join-Path (Get-CopilotHome) $path.Substring(2)
                }
                $json = Get-Content -LiteralPath $path -Raw -ErrorAction Stop
            } else {
                $json = $source
            }
            $config = ConvertFrom-Json -InputObject $json -ErrorAction Stop
        } catch {
            throw 'Cannot read or parse -AdditionalMcpConfig for -McpGitHubAuth. No authentication was enabled.'
        }
        if ($null -eq $config -or $null -eq $config.mcpServers) {
            throw '-AdditionalMcpConfig must contain mcpServers for -McpGitHubAuth.'
        }
        foreach ($server in $config.mcpServers.PSObject.Properties) {
            if ($servers.ContainsKey($server.Name)) {
                throw 'Duplicate explicit MCP server name in -AdditionalMcpConfig for -McpGitHubAuth.'
            }
            $servers.Add($server.Name, $server.Value)
        }
    }

    $scopedNames = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($entry in $McpGitHubAuth) {
        if ($entry -cnotmatch '\A([A-Za-z0-9][A-Za-z0-9._-]*)=(https?://(?:[A-Za-z0-9.-]+|\[::1\])(?::[0-9]{1,5})?)/?\z') {
            throw 'Invalid -McpGitHubAuth entry. Use server=https://host[:port] (or literal loopback HTTP); never include a token, path, or credentials.'
        }
        $name = $Matches[1]
        $originText = $Matches[2]
        if (-not $scopedNames.Add($name)) {
            throw "MCP server '$name' has more than one -McpGitHubAuth origin."
        }
        $origin = $null
        if (-not [uri]::TryCreate($originText, [UriKind]::Absolute, [ref]$origin) -or
            $origin.UserInfo -or
            ($origin.Scheme -eq 'http' -and $origin.Host -notin @('127.0.0.1', '[::1]'))) {
            throw 'Invalid -McpGitHubAuth origin. Use HTTPS or literal loopback HTTP without credentials, path, query, or fragment.'
        }
        if (-not $servers.ContainsKey($name)) {
            throw "MCP server '$name' must be defined in -AdditionalMcpConfig for -McpGitHubAuth."
        }
        $server = $servers[$name]
        $url = $null
        if (($server.type -and $server.type -notin @('http', 'sse')) -or
            $server.url -isnot [string] -or
            -not [uri]::TryCreate($server.url, [UriKind]::Absolute, [ref]$url) -or
            $url.UserInfo -or
            $url.Scheme -ne $origin.Scheme -or
            $url.IdnHost -ine $origin.IdnHost -or
            $url.Port -ne $origin.Port) {
            throw "MCP server '$name' must have a remote URL at the approved -McpGitHubAuth origin."
        }
    }
}

function Get-CopilotModelCompletion {
    param([string]$WordToComplete)

    # Native help documents auto but offers no non-interactive model inventory.
    @(
        'auto',
        'claude-sonnet-4.6', 'claude-sonnet-4.5', 'claude-haiku-4.5',
        'claude-opus-4.7', 'claude-opus-4.7-1m', 'claude-opus-4.6', 'claude-opus-4.5', 'claude-sonnet-4',
        'gpt-5.5', 'gpt-5.4', 'gpt-5.4-mini', 'gpt-5.3-codex', 'gpt-5.2-codex', 'gpt-5.2',
        'gpt-5-mini', 'gpt-4.1',
        'gemini-2.5-pro'
    ) | Where-Object { $_ -like "$WordToComplete*" }
}
