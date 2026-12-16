function Resolve-DotNetToolCommand {
    param([string]$Name)

    # Source imports use the sibling checkout; installed modules use normal discovery.
    $siblingManifest = Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'Shmuelie.DotNet' 'Shmuelie.DotNet.psd1'
    if (Test-Path -LiteralPath $siblingManifest -PathType Leaf) {
        $module = Import-Module $siblingManifest -Scope Local -PassThru -ErrorAction Stop -Verbose:$false
    } else {
        $module = Get-Module -Name Shmuelie.DotNet | Select-Object -First 1
        if (-not $module) {
            if (-not (Get-Module -ListAvailable -Name Shmuelie.DotNet)) {
                throw "The Utilities .NET tool compatibility commands require Shmuelie.DotNet. Run 'Install-PSResource Shmuelie.DotNet' explicitly, or add its installed module directory to PSModulePath, then retry. Use Shmuelie.DotNet\$Name in new scripts; Utilities wrappers will be removed in Utilities 1.0."
            }
            $module = Import-Module Shmuelie.DotNet -Scope Local -PassThru -ErrorAction Stop -Verbose:$false
        }
    }

    # Export keys can include an import prefix; CommandInfo retains the original name.
    $command = $module.ExportedCommands.Values | Where-Object Name -EQ $Name | Select-Object -First 1
    if (-not $command) {
        throw "Shmuelie.DotNet does not export '$Name'. Reinstall or update Shmuelie.DotNet explicitly, then retry in a new PowerShell session."
    }
    $command
}
