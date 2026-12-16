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
