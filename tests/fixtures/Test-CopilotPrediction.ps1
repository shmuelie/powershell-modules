param(
    [Parameter(Mandatory)][string]$AssemblyPath,
    [Parameter(Mandatory)][string]$HomePath
)

$ErrorActionPreference = 'Stop'
$env:COPILOT_HOME = $HomePath
$env:HOME = $HomePath

$copilotDir = Join-Path $HomePath '.copilot'
$sessionStateDir = Join-Path $copilotDir 'session-state'
New-Item -ItemType Directory -Path $sessionStateDir -Force | Out-Null

function New-FixtureSession {
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][string]$Summary,
        [Parameter(Mandatory)][string]$Branch
    )

    $sessionDir = Join-Path $sessionStateDir $Id
    New-Item -ItemType Directory -Path $sessionDir -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $sessionDir 'workspace.yaml') -Encoding UTF8 -Value @(
        "id: $Id"
        "name: $Summary"
        "summary: $Summary"
        "branch: $Branch"
        "updated_at: 2026-12-15T00:00:00.000Z"
        "created_at: 2026-12-15T00:00:00.000Z"
    )
}

New-FixtureSession -Id '11111111-1111-1111-1111-111111111111' -Summary 'Fix auth predictor' -Branch 'feature/auth-predictor'
New-FixtureSession -Id '22222222-2222-2222-2222-222222222222' -Summary 'MCP cleanup' -Branch 'chore/mcp'

Set-Content -LiteralPath (Join-Path $copilotDir 'mcp-config.json') -Encoding UTF8 -Value @'
{
  "mcpServers": {
    "alpha-server": { "type": "http", "url": "https://example.test/a" },
    "beta-tools": { "type": "stdio", "command": "node" },
    "team's-mcp": { "type": "stdio", "command": "node" }
  }
}
'@

Set-Content -LiteralPath (Join-Path $copilotDir 'config.json') -Encoding UTF8 -Value @'
{
  "installedPlugins": [
    { "name": "dotnet", "marketplace": "dotnet-agent-skills" },
    { "name": "copilot-playbook" }
  ],
  "recentModelIds": ["gpt-5.5-preview"]
}
'@

Set-Content -LiteralPath (Join-Path $copilotDir 'settings.json') -Encoding UTF8 -Value @'
{
  "model": "gpt-5.4-mini",
  "extraKnownMarketplaces": {
    "dotnet-agent-skills": "https://example.test/dotnet",
    "internal-market": "https://example.test/internal"
  }
}
'@

if ('CopilotPredictor.CopilotCommandPredictor' -as [type]) {
    throw 'Run this fixture in a fresh no-profile process without a predictor loaded.'
}

$null = [Reflection.Assembly]::LoadFrom($AssemblyPath)
$predictor = [CopilotPredictor.CopilotCommandPredictor]::new()
$predictorType = [CopilotPredictor.CopilotCommandPredictor]
$flags = [Reflection.BindingFlags]'Instance,NonPublic'
$ticksField = $predictorType.GetField('_cacheTimeTicks', $flags)
$client = [System.Management.Automation.Subsystem.Prediction.PredictionClient]::new(
    'CopilotPredictionFixture',
    [System.Management.Automation.Subsystem.Prediction.PredictionClientKind]::Terminal)

function Get-FixtureSuggestions {
    param([Parameter(Mandatory)][string]$InputText)
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($InputText, [ref]$tokens, [ref]$errors)
    $context = [System.Management.Automation.Subsystem.Prediction.PredictionContext]::new($ast, $tokens)
    $package = $predictor.GetSuggestion($client, $context, [Threading.CancellationToken]::None)
    if ($null -eq $package.SuggestionEntries) { return @() }
    @($package.SuggestionEntries)
}

function Wait-ForCacheRefresh {
    param([long]$AfterTicks = [datetime]::MinValue.Ticks)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt 5000) {
        Get-FixtureSuggestions -InputText 'Start-Copilot -Model gpt' | Out-Null
        $ticks = [long]$ticksField.GetValue($predictor)
        if ($ticks -gt $AfterTicks -and $ticks -ne [datetime]::MinValue.Ticks) {
            return $ticks
        }
        Start-Sleep -Milliseconds 50
    }

    throw 'Predictor cache did not refresh in time.'
}

function Assert-Contains {
    param(
        [Parameter(Mandatory)]$Items,
        [Parameter(Mandatory)][scriptblock]$Predicate,
        [Parameter(Mandatory)][string]$Message
    )

    if (-not (@($Items | Where-Object $Predicate)).Count) {
        throw $Message
    }
}

$null = Wait-ForCacheRefresh

$cases = 0

$resume = @(Get-FixtureSuggestions -InputText 'Start-Copilot -ResumeSession auth')
Assert-Contains $resume { $_.SuggestionText -match '11111111-1111-1111-1111-111111111111' -and $_.ToolTip -match 'Fix auth predictor' } 'Missing fuzzy resume-session suggestion with tooltip.'
$cases++

$sessionId = @(Get-FixtureSuggestions -InputText 'Get-CopilotSession -Id mcp')
Assert-Contains $sessionId { $_.SuggestionText -match '22222222-2222-2222-2222-222222222222' -and $_.ToolTip -match 'MCP cleanup' } 'Missing fuzzy session -Id suggestion.'
$cases++

$mcp = @(Get-FixtureSuggestions -InputText 'Start-Copilot -EnableMcpServer alp')
Assert-Contains $mcp { $_.SuggestionText -match 'alpha-server' } 'Missing MCP server suggestion.'
$cases++

$mcpArray = @(Get-FixtureSuggestions -InputText 'Start-Copilot -EnableMcpServer alpha-server,be')
Assert-Contains $mcpArray { $_.SuggestionText -match 'alpha-server,beta-tools' } 'Missing MCP comma-separated item suggestion.'
$cases++

$quotedLiteral = @(Get-FixtureSuggestions -InputText 'Unregister-CopilotMcpServer -Name tea')
Assert-Contains $quotedLiteral { $_.SuggestionText -match "Unregister-CopilotMcpServer -Name 'team''s-mcp'" } 'Missing single-quoted literal suggestion.'
$cases++

$plugins = @(Get-FixtureSuggestions -InputText 'Update-CopilotPlugin -Name dotnet')
Assert-Contains $plugins { $_.SuggestionText -match "dotnet@dotnet-agent-skills" } 'Missing plugin suggestion from local metadata.'
$cases++

$markets = @(Get-FixtureSuggestions -InputText 'Unregister-CopilotMarketplace -Name dotnet')
Assert-Contains $markets { $_.SuggestionText -match 'dotnet-agent-skills' } 'Missing marketplace suggestion from local metadata.'
$cases++

$models = @(Get-FixtureSuggestions -InputText 'Start-Copilot -Model preview')
Assert-Contains $models { $_.SuggestionText -match 'gpt-5.5-preview' } 'Missing fuzzy model suggestion.'
$cases++

if ((@(Get-FixtureSuggestions -InputText 'Start-Copilot -EnableMcpServer (Get-Thing)')).Count -ne 0) {
    throw 'Non-literal expression should not produce MCP suggestions.'
}
$cases++

if ((@(Get-FixtureSuggestions -InputText 'Start-Copilot -Agent demo')).Count -ne 0) {
    throw 'Unrelated parameter slot should not produce suggestions.'
}
$cases++

$cacheBefore = [long]$ticksField.GetValue($predictor)
Set-Content -LiteralPath (Join-Path $copilotDir 'mcp-config.json') -Encoding UTF8 -Value @'
{
  "mcpServers": {
    "alpha-server": { "type": "http", "url": "https://example.test/a" },
    "new-server": { "type": "stdio", "command": "node" }
  }
}
'@
$instanceProp = $predictorType.GetProperty('Instance', [Reflection.BindingFlags]'Static,NonPublic')
$instanceProp.SetValue($null, $predictor)
try {
    [CopilotPredictor.CopilotCommandPredictor]::InvalidateCache()
} finally {
    $instanceProp.SetValue($null, $null)
}
$null = Wait-ForCacheRefresh -AfterTicks $cacheBefore
$refreshed = @(Get-FixtureSuggestions -InputText 'Unregister-CopilotMcpServer -Name new')
Assert-Contains $refreshed { $_.SuggestionText -match 'new-server' } 'Cache invalidation did not refresh MCP suggestions.'
$cases++

[pscustomobject]@{
    Passed = $cases
    Failed = 0
} | ConvertTo-Json -Compress
