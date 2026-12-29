function Get-MicrosoftStoreGame {
    <#
    .SYNOPSIS
    Browse ranked Microsoft Store game lists.
    .DESCRIPTION
    Wraps the public `store.exe browse-games` command with `--format jsonl` and
    returns typed `Shmuelie.MicrosoftStore.Product` objects.
    .PARAMETER ListingType
    Ranked game list to browse: 'top-free', 'top-paid', or 'top-grossing'.
    Defaults to 'top-free'.
    .PARAMETER Category
    Optional game category filter (see `Get-MicrosoftStoreGameCategory`).
    .PARAMETER Page
    Optional 1-based page number for pagination.
    .PARAMETER OnlySale
    Filter results to games currently on sale.
    .PARAMETER OnlyGamePass
    Filter results to games included with Game Pass.
    .PARAMETER NumberOfPlayers
    Optional multiplayer/player-count filter: 'all', 'single-player',
    'online-multiplayer', 'local-multiplayer', 'online-coop', or 'local-coop'.
    .PARAMETER Market
    Optional two-letter ISO country code for the Store market.
    .PARAMETER Language
    Optional BCP-47 language code.
    .EXAMPLE
    Get-MicrosoftStoreGame -ListingType top-free -OnlyGamePass
    Lists top free Game Pass titles.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Get-MicrosoftStoreGame.html
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Get-MicrosoftStoreGame.html')]
    param(
        [Parameter(Position = 0)]
        [ValidateSet('top-free', 'top-paid', 'top-grossing')]
        [string]$ListingType = 'top-free',

        [string]$Category,

        [ValidateRange(1, [int]::MaxValue)]
        [int]$Page,

        [switch]$OnlySale,
        [switch]$OnlyGamePass,

        [ValidateSet('all', 'single-player', 'online-multiplayer', 'local-multiplayer', 'online-coop', 'local-coop')]
        [string]$NumberOfPlayers,

        [string]$Market,
        [string]$Language
    )

    $args = [System.Collections.Generic.List[string]]::new()
    $args.Add('browse-games')
    $args.Add($ListingType)
    if (-not [string]::IsNullOrEmpty($Category)) {
        Assert-MicrosoftStoreText -Value $Category -ParameterName 'Category' -DisallowLeadingDash
        $args.Add('--category')
        $args.Add($Category)
    }
    if ($PSBoundParameters.ContainsKey('Page')) {
        $args.Add('--page')
        $args.Add([string]$Page)
    }
    if ($OnlySale) {
        $args.Add('--only-sale')
        $args.Add('true')
    }
    if ($OnlyGamePass) {
        $args.Add('--only-game-pass')
        $args.Add('true')
    }
    if (-not [string]::IsNullOrEmpty($NumberOfPlayers)) {
        $args.Add('--number-of-players')
        $args.Add($NumberOfPlayers)
    }
    Add-MicrosoftStoreLocaleArguments -Arguments $args -Market $Market -Language $Language

    $result = Invoke-MicrosoftStoreCli -Arguments $args.ToArray()
    foreach ($item in (ConvertFrom-MicrosoftStoreJsonLines -Output $result.StdOut -ExpectedType 'item')) {
        ConvertTo-MicrosoftStoreProduct -Data $item
    }
}
