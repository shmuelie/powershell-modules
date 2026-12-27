function Update-NpmPackage {
    <#
    .SYNOPSIS
        Updates one or more NPM packages
    .DESCRIPTION
        Updates NPM packages by name. Supports pipeline input from Get-NpmPackage.
        Returns an NpmUpdateResult object per package with the name and success status.
        Validates each package name before invoking npm, including npm.cmd on Windows.
    .PARAMETER Name
        Registry package identifier, such as typescript or @scope/tool, at most
        214 characters. Accepts pipeline input by property name. Version/tag
        specifications, paths, URLs, options, whitespace, control characters,
        and shell metacharacters are not supported. Validation is per record;
        earlier valid pipeline records may already have been updated.
    .PARAMETER Global
        If specified, updates the package globally
    .EXAMPLE
        Update-NpmPackage -Name typescript
        Updates the typescript package locally
    .EXAMPLE
        Update-NpmPackage -Name typescript -Global
        Updates the typescript package globally
    .EXAMPLE
        Get-NpmPackage -Global | Update-NpmPackage
        Updates all globally installed packages
    .EXAMPLE
        Get-NpmPackage -Global | Update-NpmPackage | Where-Object Success -eq $false
        Shows only packages that failed to update
    #>
    [OutputType('NpmUpdateResult')]
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Node/Update-NpmPackage.html')]
    param(
        [Parameter(Mandatory = $true, Position = 0, ValueFromPipelineByPropertyName = $true)]
        [ValidateLength(1, 214)]
        [ValidatePattern('\A(?!-)(?:@[A-Za-z0-9_-][A-Za-z0-9._-]*/)?[A-Za-z0-9_-][A-Za-z0-9._-]*\z', Options = [System.Text.RegularExpressions.RegexOptions]::None,
            ErrorMessage = 'Use a registry package name such as typescript or @scope/tool, without versions, paths, options, or shell syntax.')]
        [string]$Name,

        [Parameter(ValueFromPipelineByPropertyName = $true)]
        [switch]$Global
    )

    process {
        # npm update -g doesn't reliably work for scoped packages from private registries.
        # Use npm install -g <name>@latest instead for global updates.
        if ($Global) {
            $arguments = @('install', '-g', "$Name@latest")
        } else {
            $arguments = @('update', $Name)
        }

        if ($PSCmdlet.ShouldProcess("$Name", "npm update")) {
            Write-Verbose "Updating $Name"
            & npm @arguments 2>&1 | ForEach-Object { Write-Verbose $_ }
            $success = ($LASTEXITCODE -eq 0)
            if ($success) {
                Reset-NodePredictorCache
            }
            [PSCustomObject]@{
                PSTypeName = 'NpmUpdateResult'
                Name       = $Name
                Global     = [bool]$Global
                Success    = $success
            }
        }
    }
}
