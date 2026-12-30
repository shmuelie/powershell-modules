function Update-DscProcessPath {
    [CmdletBinding()]
    param()

    if (-not $IsWindows) {
        return
    }

    $segments = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($candidate in @(
        [System.Environment]::GetEnvironmentVariable('Path', [System.EnvironmentVariableTarget]::Machine),
        [System.Environment]::GetEnvironmentVariable('Path', [System.EnvironmentVariableTarget]::User),
        $env:Path
    )) {
        if ([string]::IsNullOrWhiteSpace($candidate)) { continue }
        foreach ($entry in ($candidate -split ';')) {
            $trimmed = $entry.Trim()
            if ($trimmed -and $seen.Add($trimmed)) {
                $segments.Add($trimmed)
            }
        }
    }
    if ($segments.Count -gt 0) {
        $env:Path = $segments -join ';'
    }
}

function Resolve-DscFileSystemPath {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Path,

        [string]$Name = 'Path'
    )

    if ([string]::IsNullOrWhiteSpace($Path)) {
        throw [System.ArgumentException]::new("$Name must not be empty.", $Name)
    }

    $provider = $null
    $drive = $null
    $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path, [ref]$provider, [ref]$drive)
    if ($null -eq $provider -or $provider.Name -ne 'FileSystem') {
        throw [System.ArgumentException]::new("$Name must refer to a filesystem path: '$Path'.", $Name)
    }
    return $resolved
}

function Remove-DscAnsiEscape {
    # Strip ANSI/VT escape sequences from colorized CLI output.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Text
    )

    return ($Text -replace "$([char]27)\[[0-9;]*[A-Za-z]", '')
}

function Resolve-DscCliCommand {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Command
    )

    Update-DscProcessPath
    return (Get-Command -Name $Command -ErrorAction SilentlyContinue | Select-Object -First 1)
}

function Assert-DscWindowsPlatform {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ResourceName
    )

    if (-not $IsWindows) {
        throw [System.PlatformNotSupportedException]::new("$ResourceName DSC resource is only supported on Windows.")
    }
}

function Set-DscEnvironmentVariable {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter(Mandatory)]
        [string]$Value,

        [Parameter(Mandatory)]
        [System.EnvironmentVariableTarget]$Target
    )

    [System.Environment]::SetEnvironmentVariable($Name, $Value, $Target)
}
