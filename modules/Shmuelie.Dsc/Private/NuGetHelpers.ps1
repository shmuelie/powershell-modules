function Find-DscNuGetSource {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Name,

        [string]$UrlPattern = ''
    )

    if ($UrlPattern) {
        try {
            $null = [regex]::new($UrlPattern)
        } catch {
            throw [System.ArgumentException]::new("Invalid UrlPattern regular expression '$UrlPattern': $($_.Exception.Message)", 'UrlPattern', $_.Exception)
        }
    }

    $result = Invoke-DscDotNet -Arguments @('nuget', 'list', 'source', '--format', 'Detailed')
    Assert-DscCliResult -Result $result -Operation 'NuGet source discovery'

    $sources = [System.Collections.Generic.List[pscustomobject]]::new()
    $current = $null
    foreach ($line in @($result.Output)) {
        if ($line -match '^\s*\d+\.\s+(.+?)\s+\[(Enabled|Disabled)\]\s*$') {
            if ($null -ne $current) {
                $sources.Add($current)
            }
            $current = [pscustomobject]@{
                Name    = $Matches[1].Trim()
                Enabled = ($Matches[2] -eq 'Enabled')
                Url     = ''
            }
        } elseif ($null -ne $current -and -not $current.Url -and $line -match '^\s+(\S.*)$') {
            $current.Url = $Matches[1].Trim()
        }
    }
    if ($null -ne $current) {
        $sources.Add($current)
    }

    foreach ($entry in $sources) {
        if ([string]::Equals($entry.Name, $Name, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $entry
        }
    }
    if ($UrlPattern) {
        foreach ($entry in $sources) {
            if ($entry.Url -match $UrlPattern) {
                return $entry
            }
        }
    }
    return $null
}
