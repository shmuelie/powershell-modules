function Get-MicrosoftStoreApp {
    <#
    .SYNOPSIS
    Browse ranked Microsoft Store app lists.
    .DESCRIPTION
    Wraps the public `store.exe browse-apps` command with `--format jsonl` and
    returns typed `Shmuelie.MicrosoftStore.Product` objects.
    .PARAMETER ListingType
    Ranked app list to browse: 'top-free', 'top-paid', 'new-and-trending',
    'most-popular', or 'top-grossing'. Defaults to 'top-free'.
    .PARAMETER Category
    Optional app category filter (see `Get-MicrosoftStoreAppCategory`).
    .PARAMETER Subcategory
    Optional subcategory filter.
    .PARAMETER Page
    Optional 1-based page number for pagination.
    .PARAMETER OnlySale
    Filter results to apps currently on sale.
    .PARAMETER Market
    Optional two-letter ISO country code for the Store market.
    .PARAMETER Language
    Optional BCP-47 language code.
    .EXAMPLE
    Get-MicrosoftStoreApp -ListingType top-free -Category 'Developer tools'
    Lists top free developer tools in the Microsoft Store.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Get-MicrosoftStoreApp.html
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Get-MicrosoftStoreApp.html')]
    param(
        [Parameter(Position = 0)]
        [ValidateSet('top-free', 'top-paid', 'new-and-trending', 'most-popular', 'top-grossing')]
        [string]$ListingType = 'top-free',

        [string]$Category,
        [string]$Subcategory,

        [ValidateRange(1, [int]::MaxValue)]
        [int]$Page,

        [switch]$OnlySale,
        [string]$Market,
        [string]$Language
    )

    $args = [System.Collections.Generic.List[string]]::new()
    $args.Add('browse-apps')
    $args.Add($ListingType)
    if (-not [string]::IsNullOrEmpty($Category)) {
        Assert-MicrosoftStoreText -Value $Category -ParameterName 'Category' -DisallowLeadingDash
        $args.Add('--category')
        $args.Add($Category)
    }
    if (-not [string]::IsNullOrEmpty($Subcategory)) {
        Assert-MicrosoftStoreText -Value $Subcategory -ParameterName 'Subcategory' -DisallowLeadingDash
        $args.Add('--subcategory')
        $args.Add($Subcategory)
    }
    if ($PSBoundParameters.ContainsKey('Page')) {
        $args.Add('--page')
        $args.Add([string]$Page)
    }
    if ($OnlySale) {
        $args.Add('--only-sale')
        $args.Add('true')
    }
    Add-MicrosoftStoreLocaleArguments -Arguments $args -Market $Market -Language $Language

    $result = Invoke-MicrosoftStoreCli -Arguments $args.ToArray()
    foreach ($item in (ConvertFrom-MicrosoftStoreJsonLines -Output $result.StdOut -ExpectedType 'item')) {
        ConvertTo-MicrosoftStoreProduct -Data $item
    }
}
