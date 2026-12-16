function Get-DscNuGetSources {
    [CmdletBinding()]
    param()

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
    return @($sources)
}

function Resolve-DscNuGetSourceFromList {
    [CmdletBinding()]
    param(
        [AllowEmptyCollection()]
        [object[]]$Sources = @(),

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

    foreach ($entry in @($Sources)) {
        if ([string]::Equals($entry.Name, $Name, [System.StringComparison]::OrdinalIgnoreCase)) {
            return [pscustomobject]@{
                Name      = $entry.Name
                Enabled   = [bool]$entry.Enabled
                Url       = [string]$entry.Url
                MatchedBy = 'Name'
            }
        }
    }
    if ($UrlPattern) {
        foreach ($entry in @($Sources)) {
            if ($entry.Url -match $UrlPattern) {
                return [pscustomobject]@{
                    Name      = $entry.Name
                    Enabled   = [bool]$entry.Enabled
                    Url       = [string]$entry.Url
                    MatchedBy = 'UrlPattern'
                }
            }
        }
    }
    return $null
}

function Test-DscNuGetSourceUrlEqual {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$Actual,
        [Parameter(Mandatory)][string]$Desired
    )

    $a = $Actual.Trim().TrimEnd('/')
    $d = $Desired.Trim().TrimEnd('/')
    return [string]::Equals($a, $d, [System.StringComparison]::OrdinalIgnoreCase)
}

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

    $sources = @(Get-DscNuGetSources)
    $match = Resolve-DscNuGetSourceFromList -Sources $sources -Name $Name -UrlPattern $UrlPattern
    if ($null -eq $match) { return $null }
    return [pscustomobject]@{
        Name    = $match.Name
        Enabled = $match.Enabled
        Url     = $match.Url
    }
}
