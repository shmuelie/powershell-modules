function Get-MicrosoftStoreAppCategory {
    <#
    .SYNOPSIS
    List Microsoft Store app categories and subcategories.
    .DESCRIPTION
    Wraps the public `store.exe app-categories` command with `--format jsonl`
    and returns typed `Shmuelie.MicrosoftStore.Category` objects.
    .EXAMPLE
    Get-MicrosoftStoreAppCategory
    Lists all Microsoft Store app categories and their subcategories.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Get-MicrosoftStoreAppCategory.html
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Get-MicrosoftStoreAppCategory.html')]
    param()

    $result = Invoke-MicrosoftStoreCli -Arguments @('app-categories')
    foreach ($item in (ConvertFrom-MicrosoftStoreJsonLines -Output $result.StdOut -ExpectedType 'item')) {
        [PSCustomObject]@{
            PSTypeName    = 'Shmuelie.MicrosoftStore.Category'
            Kind          = 'App'
            Id            = [string]$item.id
            Subcategories = if ($null -ne $item.subcategories) { @($item.subcategories | ForEach-Object { [string]$_ }) } else { @() }
        }
    }
}
