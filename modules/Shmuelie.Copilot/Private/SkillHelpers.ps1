function ConvertFrom-CopilotSkillListJson {
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$Output
    )

    $json = ($Output | ForEach-Object { "$_" }) -join [Environment]::NewLine
    if ([string]::IsNullOrWhiteSpace($json)) {
        return @()
    }

    try {
        $parsed = $json | ConvertFrom-Json -AsHashtable -NoEnumerate -Depth 16
    } catch {
        throw [System.IO.InvalidDataException]::new("copilot skill list --json returned invalid JSON. $($_.Exception.Message)", $_.Exception)
    }

    if ($parsed -isnot [System.Collections.IList]) {
        throw [System.IO.InvalidDataException]::new('copilot skill list --json must return a JSON array.')
    }

    foreach ($entry in $parsed) {
        if ($entry -isnot [System.Collections.IDictionary]) {
            throw [System.IO.InvalidDataException]::new('Each skill entry must be a JSON object.')
        }

        $name = Get-CopilotPluginJsonStringProperty -Entry $entry -Name 'name' -Required
        $description = Get-CopilotPluginJsonStringProperty -Entry $entry -Name 'description'
        $source = Get-CopilotPluginJsonStringProperty -Entry $entry -Name 'source'
        $path = Get-CopilotPluginJsonStringProperty -Entry $entry -Name 'path'
        if (-not $entry.Contains('enabled') -or $entry['enabled'] -isnot [bool]) {
            throw [System.IO.InvalidDataException]::new("Property 'enabled' must be a Boolean.")
        }

        [PSCustomObject]@{
            PSTypeName  = 'CopilotSkill'
            Name        = $name
            Description = $description
            Source      = $source
            Path        = $path
            Enabled     = [bool]$entry['enabled']
            Removable   = -not [string]::Equals($source, 'builtin', [System.StringComparison]::OrdinalIgnoreCase) -and
                -not [string]::Equals($source, 'plugin', [System.StringComparison]::OrdinalIgnoreCase)
        }
    }
}
