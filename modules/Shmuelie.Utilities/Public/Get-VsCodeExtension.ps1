function Get-VsCodeExtension {
    <#
    .SYNOPSIS
        List installed VS Code extensions.
    .DESCRIPTION
        Parses the output of 'code --list-extensions --show-versions' into typed
        VsCodeExtension objects with Publisher, Name, FullId, and Version properties.
    .PARAMETER Name
        Filter by extension ID. Supports wildcards.
    .PARAMETER Category
        Filter by extension category (e.g., 'themes', 'linters').
    .PARAMETER Profile
        List extensions for a specific VS Code profile.
    .EXAMPLE
        Get-VsCodeExtension
        Lists all installed extensions.
    .EXAMPLE
        Get-VsCodeExtension -Name ms-python*
        Lists extensions matching the filter.
    .EXAMPLE
        Get-VsCodeExtension -Profile 'Backend'
        Lists extensions in a specific profile.
    #>
    [OutputType('VsCodeExtension')]
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/Get-VsCodeExtension.html')]
    param(
        [Parameter(Position = 0)]
        [string]$Name = '*',

        [string]$Category,

        [string]$Profile
    )
    if ($Category) { Assert-VsCodeIdentifierArgument -Value $Category -ParameterName 'Category' }
    if ($Profile) { Assert-VsCodeShimArgument -Value $Profile -ParameterName 'Profile' }

    $codeExe = (Get-Command code -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $listArgs = @('--list-extensions', '--show-versions')
    if ($Category) { $listArgs += '--category', $Category }
    if ($Profile) { $listArgs += '--profile', $Profile }

    & $codeExe @listArgs 2>$null | ForEach-Object {
        if ($_ -match '^(.+?)\.(.+?)@(.+)$') {
            $ext = [PSCustomObject]@{
                PSTypeName = 'VsCodeExtension'
                Publisher  = $Matches[1]
                Name       = $Matches[2]
                FullId     = "$($Matches[1]).$($Matches[2])"
                Version    = $Matches[3]
            }
            if ($ext.FullId -like $Name -or $ext.Name -like $Name) { $ext }
        }
    }
}
