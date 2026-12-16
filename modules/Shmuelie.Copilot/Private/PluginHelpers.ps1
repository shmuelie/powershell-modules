function New-CopilotPluginRecord {
    param(
        [Parameter(Mandatory)]
        [string]$Name,

        [AllowEmptyString()]
        [string]$Marketplace = '',

        [AllowEmptyString()]
        [string]$Version = '',

        [Parameter(Mandatory)]
        [bool]$Enabled,

        [AllowEmptyString()]
        [string]$Source = '',

        [AllowEmptyString()]
        [string]$InstalledFrom = ''
    )

    $fullName = if ($Marketplace) { "$Name@$Marketplace" } else { $Name }
    [PSCustomObject]@{
        PSTypeName    = 'CopilotPlugin'
        Name          = $Name
        FullName      = $fullName
        Marketplace   = $Marketplace
        Version       = $Version
        Enabled       = $Enabled
        Source        = $Source
        InstalledFrom = $InstalledFrom
        Managed       = -not [string]::Equals($Source, 'builtin', [StringComparison]::OrdinalIgnoreCase) -and
            -not [string]::Equals($Source, 'plugin-dir', [StringComparison]::OrdinalIgnoreCase)
    }
}

function Get-CopilotPluginJsonStringProperty {
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Entry,

        [Parameter(Mandatory)]
        [string]$Name,

        [switch]$Required
    )

    if (-not $Entry.Contains($Name) -or $null -eq $Entry[$Name]) {
        if ($Required) {
            throw "Missing required '$Name' property."
        }
        return ''
    }

    if ($Entry[$Name] -isnot [string]) {
        throw "Property '$Name' must be a string."
    }

    $value = [string]$Entry[$Name]
    if ($Required -and [string]::IsNullOrWhiteSpace($value)) {
        throw "Property '$Name' must not be empty."
    }

    $value
}

function ConvertFrom-CopilotPluginJsonOutput {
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
        throw "Invalid JSON. $($_.Exception.Message)"
    }

    if ($parsed -isnot [System.Collections.IList]) {
        throw 'The JSON result must be an array.'
    }

    foreach ($entry in $parsed) {
        if ($entry -isnot [System.Collections.IDictionary]) {
            throw 'Each plugin row must be an object.'
        }

        if (-not $entry.Contains('enabled') -or $entry.enabled -isnot [bool]) {
            throw "Property 'enabled' must be a Boolean."
        }

        New-CopilotPluginRecord -Name (Get-CopilotPluginJsonStringProperty -Entry $entry -Name 'name' -Required) `
            -Marketplace (Get-CopilotPluginJsonStringProperty -Entry $entry -Name 'marketplace') `
            -Version (Get-CopilotPluginJsonStringProperty -Entry $entry -Name 'version') `
            -Enabled ([bool]$entry.enabled) `
            -Source (Get-CopilotPluginJsonStringProperty -Entry $entry -Name 'source' -Required) `
            -InstalledFrom (Get-CopilotPluginJsonStringProperty -Entry $entry -Name 'installedFrom')
    }
}

function ConvertFrom-CopilotPluginTextOutput {
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$Output
    )

    $section = 'managed'
    foreach ($line in $Output) {
        switch -Regex ($line) {
            '^\s*Built-in plugins:\s*$' {
                $section = 'builtin'
                continue
            }
            '^\s*External Plugins \(via --plugin-dir\):\s*$' {
                $section = 'plugin-dir'
                continue
            }
            '^\s*$' {
                $section = 'managed'
                continue
            }
        }

        if ($line -match '^\s+[•]\s+(.+?)\s+\(v(.+?)\)(?:\s+\[(disabled)\])?\s*$') {
            $fullName = $Matches[1]
            $version = $Matches[2]
            $enabled = $Matches[3] -ne 'disabled'
            $pluginName = $fullName
            $marketplace = ''
            if ($fullName -match '^(.+)@(.+)$') {
                $pluginName = $Matches[1]
                $marketplace = $Matches[2]
            }
            $source = if ($section -eq 'managed' -and $marketplace) { 'marketplace' } else { $section }
            New-CopilotPluginRecord -Name $pluginName -Marketplace $marketplace -Version $version -Enabled $enabled -Source $source
        }
    }
}

function Test-CopilotPluginListJsonUnsupported {
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Result
    )

    if ($Result.ExitCode -isnot [int] -or $Result.ExitCode -eq 0) {
        return $false
    }

    $diagnostics = ($Result.Output | ForEach-Object { "$_" }) -join [Environment]::NewLine
    [bool]($diagnostics -match '(?is)(?:unexpected|unknown|unrecognized|invalid)[^\r\n]*--json|--json[^\r\n]*(?:unexpected|unknown|unrecognized|invalid)')
}

function Get-CopilotPluginInstallCheckName {
    param(
        [Parameter(Mandatory)]
        [string]$Source
    )

    if ($Source -match '^[^@]+@[^@]+$') {
        return ($Source -split '@', 2)[0]
    }

    if ($Source -match '^[^:]+/[^:]+:(.+)$') {
        $pluginPath = $Matches[1].TrimEnd('\', '/')
        $leaf = [IO.Path]::GetFileName($pluginPath)
        if ($leaf) {
            return $leaf
        }
    }

    $uri = $null
    if ([Uri]::TryCreate($Source, [UriKind]::Absolute, [ref]$uri)) {
        $fileName = [IO.Path]::GetFileName($uri.AbsolutePath.TrimEnd('/'))
        if ($fileName) {
            return ($fileName -replace '\.(zip|tgz|tar\.gz|git)$', '')
        }
    }

    $trimmedSource = $Source.TrimEnd('\', '/')
    $fileLeaf = [IO.Path]::GetFileName($trimmedSource)
    if ($fileLeaf) {
        return ($fileLeaf -replace '\.(zip|tgz|tar\.gz|git)$', '')
    }

    if ($Source -match '/([^/#]+?)(?:\.git)?(?:#|$)') {
        return $Matches[1]
    }

    $Source
}

function Resolve-CopilotPluginInstallRequest {
    param(
        [Parameter(Mandatory)]
        [string]$Source
    )

    if ($Source -match '^(?<name>[^@]+)@(?<marketplace>[^@]+)$') {
        return [pscustomobject]@{
            Kind        = 'Marketplace'
            Name        = $Matches['name']
            FullName    = $Source
            Marketplace = $Matches['marketplace']
        }
    }

    [pscustomobject]@{
        Kind          = 'Direct'
        Name          = Get-CopilotPluginInstallCheckName -Source $Source
        FullName      = $Source
        Marketplace   = ''
        InstalledFrom = $Source
    }
}

function Get-CopilotUnmanagedPluginMessage {
    param(
        [Parameter(Mandatory)]
        [string]$Name,

        [AllowEmptyString()]
        [string]$Source
    )

    $reason = if ([string]::Equals($Source, 'plugin-dir', [StringComparison]::OrdinalIgnoreCase)) {
        'it is mounted via --plugin-dir'
    } elseif ([string]::Equals($Source, 'builtin', [StringComparison]::OrdinalIgnoreCase)) {
        'it is built into the Copilot CLI'
    } else {
        "its source '$Source' is not a managed installation"
    }

    "Cannot manage plugin '$Name' with this cmdlet because $reason."
}
