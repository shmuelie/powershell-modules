function Get-NpmPackage {
    <#
    .SYNOPSIS
        Gets installed NPM packages
    .DESCRIPTION
        Returns objects representing globally or locally installed NPM packages
        with Name, Version, and Description properties. Use -Outdated to return
        only packages that have a newer version available.
    .PARAMETER Global
        If specified, lists globally installed packages instead of local
    .PARAMETER Outdated
        If specified, returns only packages with available updates, including
        Current and Latest version properties.
    .EXAMPLE
        Get-NpmPackage
        Lists locally installed NPM packages as objects
    .EXAMPLE
        Get-NpmPackage -Global
        Lists globally installed NPM packages as objects
    .EXAMPLE
        Get-NpmPackage -Global -Outdated
        Lists only globally installed packages that have updates available
    .EXAMPLE
        Get-NpmPackage -Global -Outdated | Update-NpmPackage -Global
        Updates only outdated globally installed packages
    #>
    [OutputType('NpmPackage')]
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Node/Get-NpmPackage.html')]
    param(
        [Parameter()]
        [switch]$Global,

        [Parameter()]
        [switch]$Outdated
    )

    if ($Outdated) {
        $arguments = @('outdated', '--json')
        if ($Global) {
            $arguments += '--global'
        }

        $jsonOutput = & npm @arguments 2>$null | Out-String
        $parsed = $jsonOutput | ConvertFrom-NpmJsonOutput
        if (-not $parsed) { return }

        $parsed.PSObject.Properties | ForEach-Object {
            [PSCustomObject]@{
                PSTypeName  = 'NpmPackage'
                Name        = $_.Name
                Version     = $_.Value.current
                Latest      = $_.Value.latest
                Global      = [bool]$Global
            }
        }
    } else {
        $arguments = @('list', '--json', '--depth=0')
        if ($Global) {
            $arguments += '--global'
        }

        $jsonOutput = & npm @arguments 2>$null | Out-String
        $parsed = $jsonOutput | ConvertFrom-NpmJsonOutput

        if ($parsed -and $parsed.dependencies) {
            $parsed.dependencies.PSObject.Properties | ForEach-Object {
                [PSCustomObject]@{
                    PSTypeName  = 'NpmPackage'
                    Name        = $_.Name
                    Version     = $_.Value.version
                    Description = $_.Value.description
                    Global      = [bool]$Global
                }
            }
        }
    }
}
