function Get-CopilotConfigScopeArguments {
    param(
        [ValidateSet('Global', 'Repo', 'Local')]
        [string]$Scope = 'Global'
    )

    switch ($Scope) {
        'Repo'  { @('--repo') }
        'Local' { @('--local') }
        default { @() }
    }
}

function ConvertFrom-CopilotConfigListJson {
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$Output,

        [string]$Scope = 'Global'
    )

    $json = ($Output | ForEach-Object { "$_" }) -join [Environment]::NewLine
    if ([string]::IsNullOrWhiteSpace($json)) {
        return @()
    }

    try {
        $parsed = $json | ConvertFrom-Json -AsHashtable -NoEnumerate -Depth 16
    } catch {
        throw [System.IO.InvalidDataException]::new("copilot config --list --json returned invalid JSON. $($_.Exception.Message)", $_.Exception)
    }

    if ($parsed -isnot [System.Collections.IDictionary]) {
        throw [System.IO.InvalidDataException]::new('copilot config --list --json did not return a JSON object.')
    }

    foreach ($key in ($parsed.Keys | Sort-Object)) {
        [PSCustomObject]@{
            PSTypeName = 'CopilotConfigSetting'
            Key        = [string]$key
            Value      = $parsed[$key]
            Scope      = $Scope
        }
    }
}
