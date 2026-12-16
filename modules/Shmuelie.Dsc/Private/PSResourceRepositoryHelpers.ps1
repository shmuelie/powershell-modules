function ConvertTo-DscNormalizedRepositoryUri {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Uri
    )

    if ([string]::IsNullOrWhiteSpace($Uri)) {
        throw [System.ArgumentException]::new('Repository Uri must not be empty.', 'Uri')
    }
    $trimmed = $Uri.Trim()
    $candidate = $trimmed
    if ($candidate -match '^\\\\([^\\\/]+)(?:[\\\/](.*))?$') {
        $hostPart = $Matches[1]
        $restPart = if ($Matches[2]) { ($Matches[2] -replace '\\', '/').TrimStart('/') } else { '' }
        $candidate = if ($restPart) { "file://$hostPart/$restPart" } else { "file://$hostPart" }
    } elseif ($candidate -match '^([A-Za-z]):[\\\/](.*)$') {
        $driveLetter = $Matches[1].ToUpperInvariant()
        $restPart = ($Matches[2] -replace '\\', '/').TrimStart('/')
        $candidate = "file:///${driveLetter}:/$restPart"
    }

    $parsed = $null
    if (-not [System.Uri]::TryCreate($candidate, [System.UriKind]::Absolute, [ref]$parsed)) {
        throw [System.ArgumentException]::new("Repository Uri '$Uri' is not a valid absolute URI or path.", 'Uri')
    }

    $normalized = $parsed.GetComponents(
        [System.UriComponents]::SchemeAndServer -bor [System.UriComponents]::Path -bor [System.UriComponents]::Query,
        [System.UriFormat]::Unescaped)
    if ($parsed.Scheme -eq 'file' -and $normalized -match '^file:///([a-z]):/') {
        $normalized = 'file:///' + $Matches[1].ToUpperInvariant() + $normalized.Substring(9)
    }
    while ($normalized.EndsWith('/') -and $normalized -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*:///?$' -and $normalized -notmatch '^file:///[A-Za-z]:/$') {
        $normalized = $normalized.Substring(0, $normalized.Length - 1)
    }
    return $normalized
}

function Test-DscRepositoryUriEqual {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [string]$Actual,

        [Parameter(Mandatory)]
        [string]$Desired
    )

    $normActual = ConvertTo-DscNormalizedRepositoryUri -Uri $Actual
    $normDesired = ConvertTo-DscNormalizedRepositoryUri -Uri $Desired
    $comparison = if ($normActual.StartsWith('file://', [System.StringComparison]::OrdinalIgnoreCase) -and
        $normDesired.StartsWith('file://', [System.StringComparison]::OrdinalIgnoreCase)) {
        [System.StringComparison]::OrdinalIgnoreCase
    } else {
        [System.StringComparison]::Ordinal
    }
    return [string]::Equals($normActual, $normDesired, $comparison)
}

function Get-DscPSResourceRepository {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Name
    )

    Get-PSResourceRepository -Name $Name -ErrorAction SilentlyContinue | Select-Object -First 1
}

function Get-DscAllPSResourceRepositories {
    [CmdletBinding()]
    param()

    @(Get-PSResourceRepository -ErrorAction SilentlyContinue)
}

function Test-DscPSResourceRepositoryMatch {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [AllowNull()]
        [object]$Existing,

        [Parameter(Mandatory)]
        [string]$Uri,

        [bool]$Trusted = $true,

        [int]$Priority = 50,

        [AllowEmptyString()]
        [string]$ApiVersion = ''
    )

    if ($null -eq $Existing) {
        return $false
    }
    if ([string]::IsNullOrWhiteSpace([string]$Existing.Uri) -or
        -not (Test-DscRepositoryUriEqual -Actual ([string]$Existing.Uri) -Desired $Uri)) {
        return $false
    }
    if ([bool]$Existing.Trusted -ne $Trusted) {
        return $false
    }
    if ([int]$Existing.Priority -ne $Priority) {
        return $false
    }
    if (-not [string]::IsNullOrWhiteSpace($ApiVersion) -and
        -not [string]::Equals([string]$Existing.ApiVersion, $ApiVersion, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $false
    }
    return $true
}

function Register-DscPSResourceRepository {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter(Mandatory)]
        [string]$Uri,

        [bool]$Trusted = $true,

        [int]$Priority = 50,

        [AllowEmptyString()]
        [string]$ApiVersion = '',

        [switch]$Force
    )

    $params = @{
        Name        = $Name
        Uri         = $Uri
        Trusted     = $Trusted
        Priority    = $Priority
        ErrorAction = 'Stop'
    }
    if (-not [string]::IsNullOrWhiteSpace($ApiVersion)) {
        $params['ApiVersion'] = $ApiVersion
    }
    if ($Force) {
        $params['Force'] = $true
    }
    Register-PSResourceRepository @params | Out-Null
}

function Set-DscPSResourceRepository {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter(Mandatory)]
        [string]$Uri,

        [bool]$Trusted = $true,

        [int]$Priority = 50
    )

    Set-PSResourceRepository -Name $Name -Uri $Uri -Trusted:$Trusted -Priority $Priority -ErrorAction Stop | Out-Null
}
