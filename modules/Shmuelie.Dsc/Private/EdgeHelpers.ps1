function Get-DscEdgeExpectedFlags {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $resolved = Resolve-DscFileSystemPath -Path $Path -Name 'FlagsFile'
    if (-not (Test-Path -LiteralPath $resolved -PathType Leaf -ErrorAction Stop)) {
        return $null
    }
    $raw = Get-Content -LiteralPath $resolved -Raw -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($raw)) {
        throw [System.FormatException]::new("Edge flags file '$Path' is empty.")
    }
    try {
        $node = [System.Text.Json.Nodes.JsonNode]::Parse($raw)
    } catch {
        throw [System.FormatException]::new("Edge flags file '$Path' contains invalid JSON: $($_.Exception.Message)", $_.Exception)
    }
    if ($node -isnot [System.Text.Json.Nodes.JsonArray]) {
        throw [System.FormatException]::new("Edge flags file '$Path' must contain a JSON array of strings.")
    }

    $flags = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($item in ([System.Text.Json.Nodes.JsonArray]$node)) {
        $value = $null
        if ($item -isnot [System.Text.Json.Nodes.JsonValue] -or -not $item.TryGetValue[string]([ref]$value) -or [string]::IsNullOrWhiteSpace($value)) {
            throw [System.FormatException]::new("Edge flags file '$Path' must contain only non-empty string entries.")
        }
        if ($seen.Add($value)) {
            $flags.Add($value)
        }
    }
    $PSCmdlet.WriteObject($flags.ToArray(), $false)
}

function Get-DscEdgeLocalStateDocument {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf -ErrorAction Stop)) {
        return $null
    }
    $raw = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($raw)) {
        throw [System.FormatException]::new("Edge Local State file '$Path' is empty.")
    }
    try {
        $node = [System.Text.Json.Nodes.JsonNode]::Parse($raw)
    } catch {
        throw [System.FormatException]::new("Edge Local State file '$Path' contains invalid JSON: $($_.Exception.Message)", $_.Exception)
    }
    if ($node -isnot [System.Text.Json.Nodes.JsonObject]) {
        throw [System.FormatException]::new("Edge Local State file '$Path' must contain a JSON object.")
    }
    $PSCmdlet.WriteObject(([System.Text.Json.Nodes.JsonObject]$node), $false)
}

function Test-DscEdgeFlagSetEqual {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$Actual,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$Expected
    )

    if ($Actual.Count -ne $Expected.Count) {
        return $false
    }
    $sortedActual = [string[]]::new($Actual.Count)
    $sortedExpected = [string[]]::new($Expected.Count)
    [System.Array]::Copy($Actual, $sortedActual, $Actual.Count)
    [System.Array]::Copy($Expected, $sortedExpected, $Expected.Count)
    [System.Array]::Sort($sortedActual, [System.StringComparer]::Ordinal)
    [System.Array]::Sort($sortedExpected, [System.StringComparer]::Ordinal)
    for ($i = 0; $i -lt $sortedActual.Count; $i++) {
        if (-not [string]::Equals($sortedActual[$i], $sortedExpected[$i], [System.StringComparison]::Ordinal)) {
            return $false
        }
    }
    return $true
}
