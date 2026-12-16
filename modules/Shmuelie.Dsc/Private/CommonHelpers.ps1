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
    # Strip ANSI/VT escape sequences so colorized CLI output does not defeat the
    # presence checks (e.g. uv colorizes `uv tool list` by default).
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Text
    )

    return ($Text -replace "$([char]27)\[[0-9;]*[A-Za-z]", '')
}

function Test-DscListContainsToken {
    # Whole-token (whitespace-delimited) membership test against CLI list output.
    # Using exact token equality avoids the substring false positives a bare
    # `-match` would produce (e.g. 'mcp' matching 'fast-agent-mcp').
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$Lines,

        [Parameter(Mandatory)]
        [string]$Token
    )

    foreach ($line in $Lines) {
        $tokens = $line -split '\s+' | Where-Object { $_ -ne '' }
        if ($tokens -contains $Token) {
            return $true
        }
    }
    return $false
}

function Assert-DscSafeArgument {
    # Reject values containing characters that cmd.exe would re-parse when a CLI
    # resolves to a .cmd/.bat shim on Windows (BatBadBut / CVE-2024-1874 class).
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Value,

        [Parameter(Mandatory)]
        [string]$Name
    )

    if ($Value -match '[&|<>^"%!()\x60\r\n]') {
        throw "$Name contains characters that are not allowed for a shell-safe argument: '$Value'"
    }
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

function ConvertTo-DscCompressedJson {
        [CmdletBinding()]
        [OutputType([string])]
        param(
            [Parameter(Mandatory)]
            [string]$Path
        )

        $resolved = Resolve-DscFileSystemPath -Path $Path -Name 'JsonFile'
        if (-not (Test-Path -LiteralPath $resolved -PathType Leaf -ErrorAction Stop)) {
            throw [System.IO.FileNotFoundException]::new("JSON source file '$Path' does not exist.", $resolved)
        }

        $raw = Get-Content -LiteralPath $resolved -Raw -ErrorAction Stop
        if ([string]::IsNullOrWhiteSpace($raw)) {
            throw [System.FormatException]::new("JSON source file '$Path' is empty.")
        }

        $node = [System.Text.Json.Nodes.JsonNode]::Parse($raw)
        if ($null -eq $node) {
            return 'null'
        }
        $options = [System.Text.Json.JsonSerializerOptions]@{
            WriteIndented = $false
            Encoder       = [System.Text.Encodings.Web.JavaScriptEncoder]::UnsafeRelaxedJsonEscaping
        }
        return $node.ToJsonString($options)
}

function Write-DscUtf8NoBomFile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Content
    )

    $parent = [System.IO.Path]::GetDirectoryName($Path)
    if ($parent -and -not (Test-Path -LiteralPath $parent -PathType Container -ErrorAction Stop)) {
        $null = [System.IO.Directory]::CreateDirectory($parent)
    }
    [System.IO.File]::WriteAllText($Path, $Content, [System.Text.UTF8Encoding]::new($false))
}

function Read-DscTextLines {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $raw = [System.IO.File]::ReadAllText($Path)
    $newline = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
    if ($raw.Length -eq 0) {
        return [pscustomobject]@{ Lines = [string[]]@(); NewLine = $newline }
    }
    $split = $raw -split "\r?\n"
    if ($split.Count -gt 0 -and $split[$split.Count - 1] -eq '' -and ($raw.EndsWith("`n") -or $raw.EndsWith("`r"))) {
        $split = if ($split.Count -eq 1) { [string[]]@() } else { [string[]]$split[0..($split.Count - 2)] }
    }
    return [pscustomobject]@{ Lines = [string[]]$split; NewLine = $newline }
}
