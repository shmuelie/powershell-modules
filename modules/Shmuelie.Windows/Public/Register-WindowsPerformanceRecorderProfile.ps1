function Register-WindowsPerformanceRecorderProfile {
    <#
    .SYNOPSIS
    Registers a WPR profile alias.
    .DESCRIPTION
    Adds or updates a named WPR profile alias in the user configuration file.
    Alias paths must point to an existing .wprp file.
    .PARAMETER Name
    Alias name to register.
    .PARAMETER Path
    Existing .wprp file path to associate with the alias.
    .PARAMETER Force
    Overwrites an existing alias definition.
    .EXAMPLE
    Register-WindowsPerformanceRecorderProfile -Name TeamCpu -Path C:\Profiles\TeamCpu.wprp
    Registers a new alias.
    .EXAMPLE
    Register-WindowsPerformanceRecorderProfile -Name TeamCpu -Path C:\Profiles\TeamCpu.v2.wprp -Force
    Replaces an existing alias with a new path.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Windows/Register-WindowsPerformanceRecorderProfile.html
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Windows/Register-WindowsPerformanceRecorderProfile.html')]
    param(
        [Parameter(Mandatory, Position = 0)]
        [ValidateNotNullOrWhiteSpace()]
        [string]$Name,

        [Parameter(Mandatory, Position = 1)]
        [ValidateNotNullOrWhiteSpace()]
        [string]$Path,

        [switch]$Force
    )

    process {
        Assert-WprProfileAliasName -Name $Name

        if ($Path -notmatch '(?i)\.wprp$') {
            throw "Path '$Path' must end with the .wprp extension."
        }

        $resolved = Resolve-Path -LiteralPath $Path -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -eq $resolved -or -not (Test-Path -LiteralPath $resolved.ProviderPath -PathType Leaf)) {
            throw "Path '$Path' does not exist as a file."
        }

        $resolvedPath = [string]$resolved.ProviderPath
        if ($resolvedPath -notmatch '(?i)\.wprp$') {
            throw "Path '$resolvedPath' must end with the .wprp extension."
        }

        $aliases = Read-WprProfileAliases
        $alreadyExists = $aliases.Contains($Name)
        if ($alreadyExists -and -not $Force) {
            throw "WPR profile alias '$Name' already exists. Use -Force to overwrite it."
        }

        $operation = if ($alreadyExists) { 'Update WPR profile alias' } else { 'Register WPR profile alias' }
        $target = "$Name -> $resolvedPath"
        if ($PSCmdlet.ShouldProcess($target, $operation)) {
            $aliases[$Name] = $resolvedPath
            Write-WprProfileAliases -Aliases $aliases
            New-WprProfileAliasObject -Name $Name -Path $resolvedPath
        }
    }
}
