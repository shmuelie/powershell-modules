function Resolve-DscVsCodeUserDataDir {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()]
        [string]$UserDataDir = ''
    )

    if (-not [string]::IsNullOrWhiteSpace($UserDataDir)) {
        return (Resolve-DscFileSystemPath -Path $UserDataDir -Name 'UserDataDir')
    }
    if ($IsWindows) {
        $appData = $env:APPDATA
        if ([string]::IsNullOrWhiteSpace($appData)) {
            $appData = [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::ApplicationData)
        }
        return [System.IO.Path]::Combine($appData, 'Code', 'User')
    }
    if ($IsMacOS) {
        return [System.IO.Path]::Combine($HOME, 'Library', 'Application Support', 'Code', 'User')
    }
    $xdgConfig = [System.Environment]::GetEnvironmentVariable('XDG_CONFIG_HOME')
    $configRoot = if (-not [string]::IsNullOrWhiteSpace($xdgConfig)) { $xdgConfig } else { Join-Path $HOME '.config' }
    return [System.IO.Path]::Combine($configRoot, 'Code', 'User')
}

function Test-DscVsCodeProfileLocation {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string]$Location
    )

    if ([string]::IsNullOrWhiteSpace($Location)) { return $false }
    if ($Location -eq '.' -or $Location -eq '..') { return $false }
    if ($Location.IndexOfAny([char[]]'\/') -ge 0) { return $false }
    $invalidChars = [System.IO.Path]::GetInvalidFileNameChars()
    if ($Location.IndexOfAny($invalidChars) -ge 0) { return $false }
    return $true
}

function New-DscVsCodeProfileLocation {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Name,

        [AllowEmptyCollection()]
        [string[]]$ExistingLocations = @()
    )

    $existing = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($loc in $ExistingLocations) {
        if (-not [string]::IsNullOrWhiteSpace($loc)) {
            $null = $existing.Add($loc)
        }
    }

    $attempt = 0
    while ($true) {
        $seed = if ($attempt -eq 0) { $Name } else { "$Name#$attempt" }
        $bytes = [System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($seed))
        $candidate = ([System.Convert]::ToHexString($bytes)).Substring(0, 8).ToLowerInvariant()
        if (-not $existing.Contains($candidate)) {
            return $candidate
        }
        $attempt++
    }
}

function Get-DscVsCodeStorageDocument {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$StoragePath
    )

    if (-not (Test-Path -LiteralPath $StoragePath -PathType Leaf -ErrorAction Stop)) {
        return $null
    }
    $raw = Get-Content -LiteralPath $StoragePath -Raw -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($raw)) {
        throw [System.FormatException]::new("VS Code storage file '$StoragePath' is empty.")
    }
    try {
        $node = [System.Text.Json.Nodes.JsonNode]::Parse($raw)
    } catch {
        throw [System.FormatException]::new("VS Code storage file '$StoragePath' contains invalid JSON: $($_.Exception.Message)", $_.Exception)
    }
    if ($node -isnot [System.Text.Json.Nodes.JsonObject]) {
        throw [System.FormatException]::new("VS Code storage file '$StoragePath' must contain a JSON object.")
    }
    $PSCmdlet.WriteObject(([System.Text.Json.Nodes.JsonObject]$node), $false)
}

function Find-DscVsCodeProfileEntry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$StoragePath,

        [Parameter(Mandatory)]
        [string]$Name
    )

    $doc = Get-DscVsCodeStorageDocument -StoragePath $StoragePath
    if ($null -eq $doc) {
        return $null
    }
    $profilesNode = $doc['userDataProfiles']
    if ($null -eq $profilesNode) {
        return $null
    }
    if ($profilesNode -isnot [System.Text.Json.Nodes.JsonArray]) {
        throw [System.FormatException]::new("Property 'userDataProfiles' in '$StoragePath' must be a JSON array.")
    }
    foreach ($entry in $profilesNode) {
        if ($entry -isnot [System.Text.Json.Nodes.JsonObject]) { continue }
        $nameNode = $entry['name']
        $locNode = $entry['location']
        if ($nameNode -isnot [System.Text.Json.Nodes.JsonValue] -or $locNode -isnot [System.Text.Json.Nodes.JsonValue]) { continue }
        $entryName = $null
        $entryLocation = $null
        if (-not $nameNode.TryGetValue[string]([ref]$entryName) -or -not $locNode.TryGetValue[string]([ref]$entryLocation)) { continue }
        if ([string]::Equals($entryName, $Name, [System.StringComparison]::Ordinal)) {
            return [pscustomobject]@{
                Name     = $entryName
                Location = $entryLocation
            }
        }
    }
    return $null
}
