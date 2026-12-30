function Get-MicrosoftStoreGameCategory {
    <#
    .SYNOPSIS
    List Microsoft Store game categories and subcategories.
    .DESCRIPTION
    Wraps the public `store.exe game-categories` command with `--format jsonl`
    and returns typed `Shmuelie.MicrosoftStore.Category` objects.
    .EXAMPLE
    Get-MicrosoftStoreGameCategory
    Lists all Microsoft Store game categories.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Get-MicrosoftStoreGameCategory.html
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Get-MicrosoftStoreGameCategory.html')]
    param()

    $result = Invoke-MicrosoftStoreCli -Arguments @('game-categories')
    foreach ($item in (ConvertFrom-MicrosoftStoreJsonLines -Output $result.StdOut -ExpectedType 'item')) {
        [PSCustomObject]@{
            PSTypeName    = 'Shmuelie.MicrosoftStore.Category'
            Kind          = 'Game'
            Id            = [string]$item.id
            Subcategories = if ($null -ne $item.subcategories) { @($item.subcategories | ForEach-Object { [string]$_ }) } else { @() }
        }
    }
}
