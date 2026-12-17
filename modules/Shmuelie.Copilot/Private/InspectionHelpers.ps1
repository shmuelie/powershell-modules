function ConvertFrom-CopilotInstructionListJson {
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
        throw [System.IO.InvalidDataException]::new("copilot instruction list --json returned invalid JSON. $($_.Exception.Message)", $_.Exception)
    }

    if ($parsed -isnot [System.Collections.IList]) {
        throw [System.IO.InvalidDataException]::new('copilot instruction list --json must return a JSON array.')
    }

    foreach ($entry in $parsed) {
        if ($entry -isnot [System.Collections.IDictionary]) {
            throw [System.IO.InvalidDataException]::new('Each instruction entry must be a JSON object.')
        }

        $id = Get-CopilotPluginJsonStringProperty -Entry $entry -Name 'id' -Required
        $label = Get-CopilotPluginJsonStringProperty -Entry $entry -Name 'label'
        $location = Get-CopilotPluginJsonStringProperty -Entry $entry -Name 'location'
        $type = Get-CopilotPluginJsonStringProperty -Entry $entry -Name 'type'
        $sourcePath = Get-CopilotPluginJsonStringProperty -Entry $entry -Name 'sourcePath'
        $defaultDisabled = $false
        if ($entry.Contains('defaultDisabled') -and $null -ne $entry['defaultDisabled']) {
            if ($entry['defaultDisabled'] -isnot [bool]) {
                throw [System.IO.InvalidDataException]::new("Property 'defaultDisabled' must be a Boolean.")
            }
            $defaultDisabled = [bool]$entry['defaultDisabled']
        }

        [PSCustomObject]@{
            PSTypeName      = 'CopilotInstruction'
            Id              = $id
            Label           = $label
            Location        = $location
            Type            = $type
            SourcePath      = $sourcePath
            DefaultDisabled = $defaultDisabled
        }
    }
}

function ConvertFrom-CopilotLspListJson {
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
        throw [System.IO.InvalidDataException]::new("copilot lsp list --json returned invalid JSON. $($_.Exception.Message)", $_.Exception)
    }

    if ($parsed -isnot [System.Collections.IList]) {
        throw [System.IO.InvalidDataException]::new('copilot lsp list --json must return a JSON array.')
    }

    foreach ($entry in $parsed) {
        if ($entry -isnot [System.Collections.IDictionary]) {
            throw [System.IO.InvalidDataException]::new('Each LSP server entry must be a JSON object.')
        }

        $name = Get-CopilotPluginJsonStringProperty -Entry $entry -Name 'name' -Required
        $command = Get-CopilotPluginJsonStringProperty -Entry $entry -Name 'command'
        $source = Get-CopilotPluginJsonStringProperty -Entry $entry -Name 'source'
        $plugin = if ($entry.Contains('plugin') -and $entry['plugin']) {
            Get-CopilotPluginJsonStringProperty -Entry $entry -Name 'plugin'
        } elseif ($entry.Contains('sourcePlugin') -and $entry['sourcePlugin']) {
            Get-CopilotPluginJsonStringProperty -Entry $entry -Name 'sourcePlugin'
        } else {
            ''
        }

        $rawExts = if ($entry.Contains('extensions')) { $entry['extensions'] }
                   elseif ($entry.Contains('fileExtensions')) { $entry['fileExtensions'] }
                   else { @() }
        $extensions = if ($null -eq $rawExts) {
            @()
        } elseif ($rawExts -is [string]) {
            @($rawExts)
        } elseif ($rawExts -is [System.Collections.IEnumerable]) {
            @($rawExts | ForEach-Object { "$_" })
        } else {
            throw [System.IO.InvalidDataException]::new("Property 'extensions' must be an array of strings.")
        }

        $enabled = $true
        if ($entry.Contains('enabled') -and $null -ne $entry['enabled']) {
            if ($entry['enabled'] -isnot [bool]) {
                throw [System.IO.InvalidDataException]::new("Property 'enabled' must be a Boolean.")
            }
            $enabled = [bool]$entry['enabled']
        }

        [PSCustomObject]@{
            PSTypeName = 'CopilotLspServer'
            Name       = $name
            Command    = $command
            Extensions = [string[]]$extensions
            Source     = $source
            Plugin     = $plugin
            Enabled    = $enabled
        }
    }
}
