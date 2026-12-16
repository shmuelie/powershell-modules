<#
.SYNOPSIS
    Manages a user's .npmrc default registry and required feed/auth lines.

.DESCRIPTION
    Class-based DSC v3 resource that ensures the target .npmrc file contains
    registry=<Registry> and each required line in AuthLines (for example,
    scoped registry mappings or environment-variable token references such as
    //feed/registry/:_authToken=${TOKEN}).

    Preserves unrelated lines when updating an existing .npmrc and writes UTF-8
    without BOM when creating or updating the file.

.PROPERTY Path
    Path to the target .npmrc file. This is the key property.

.PROPERTY Registry
    Default npm registry URL (written as registry=<Registry>).

.PROPERTY AuthLines
    Optional list of additional required .npmrc lines (such as scoped
    registries or environment-variable token references).

.PROPERTY InSync
    Read-only. Reports whether .npmrc currently exists with the desired
    registry setting and all required AuthLines.

.EXAMPLE
    - name: Configure user .npmrc
      type: Shmuelie.Dsc/NpmUserConfig
      properties:
        Path: C:\Users\me\.npmrc
        Registry: https://registry.npmjs.org/
        AuthLines:
          - '@contoso:registry=https://pkgs.example.invalid/npm/registry/'
          - '//pkgs.example.invalid/npm/registry/:_authToken=${NPM_TOKEN}'
#>
[DscResource()]
class NpmUserConfig {
    [DscProperty(Key)]
    [string] $Path

    [DscProperty(Mandatory)]
    [string] $Registry

    [DscProperty()]
    [string[]] $AuthLines = @()

    [DscProperty(NotConfigurable)]
    [bool] $InSync

    hidden [string] ValidateRegistry() {
        if ([string]::IsNullOrWhiteSpace($this.Registry)) {
            throw [System.ArgumentException]::new('Registry must not be empty.', 'Registry')
        }
        if ($this.Registry -match '[\r\n]') {
            throw [System.ArgumentException]::new('Registry must not contain line breaks.', 'Registry')
        }
        return $this.Registry.Trim()
    }

    [NpmUserConfig] Get() {
        return [NpmUserConfig]@{
            Path      = $this.Path
            Registry  = $this.Registry
            AuthLines = @($this.AuthLines)
            InSync    = $this.Test()
        }
    }

    [bool] Test() {
        $resolvedPath = Resolve-DscFileSystemPath -Path $this.Path -Name 'Path'
        $desiredRegistry = $this.ValidateRegistry()
        $requiredAuth = Get-DscNpmNormalizedAuthLines -AuthLines $this.AuthLines

        if (-not (Test-Path -LiteralPath $resolvedPath -PathType Leaf -ErrorAction Stop)) {
            return $false
        }

        $parsed = Read-DscTextLines -Path $resolvedPath
        $foundRegistry = $false
        $presentLines = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($line in $parsed.Lines) {
            $trimmed = $line.Trim()
            $null = $presentLines.Add($trimmed)
            if ($line -cmatch '^\s*registry\s*=\s*(.*)$') {
                $foundRegistry = $true
                if (-not [string]::Equals($Matches[1].Trim(), $desiredRegistry, [System.StringComparison]::Ordinal)) {
                    return $false
                }
            }
        }
        if (-not $foundRegistry) {
            return $false
        }
        foreach ($authLine in $requiredAuth) {
            if (-not $presentLines.Contains($authLine)) {
                return $false
            }
        }
        return $true
    }

    [void] Set() {
        $resolvedPath = Resolve-DscFileSystemPath -Path $this.Path -Name 'Path'
        $desiredRegistry = $this.ValidateRegistry()
        $requiredAuth = Get-DscNpmNormalizedAuthLines -AuthLines $this.AuthLines

        if (Test-Path -LiteralPath $resolvedPath -PathType Container -ErrorAction Stop) {
            throw [System.IO.IOException]::new("Cannot write .npmrc at '$($this.Path)' because a directory exists at that path.")
        }

        if ($this.Test()) {
            return
        }

        $existingLines = [string[]]@()
        $newline = "`n"
        if (Test-Path -LiteralPath $resolvedPath -PathType Leaf -ErrorAction Stop) {
            $parsed = Read-DscTextLines -Path $resolvedPath
            $existingLines = $parsed.Lines
            $newline = $parsed.NewLine
        }

        $output = [System.Collections.Generic.List[string]]::new()
        $wroteRegistry = $false
        foreach ($line in $existingLines) {
            if ($line -cmatch '^\s*registry\s*=') {
                if (-not $wroteRegistry) {
                    $output.Add("registry=$desiredRegistry")
                    $wroteRegistry = $true
                }
                continue
            }
            $output.Add($line)
        }
        if (-not $wroteRegistry) {
            $output.Insert(0, "registry=$desiredRegistry")
        }

        $presentLines = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($line in $output) {
            $null = $presentLines.Add($line.Trim())
        }
        foreach ($authLine in $requiredAuth) {
            if ($presentLines.Add($authLine)) {
                $output.Add($authLine)
            }
        }

        $content = ($output -join $newline) + $newline
        Write-DscUtf8NoBomFile -Path $resolvedPath -Content $content
    }
}
