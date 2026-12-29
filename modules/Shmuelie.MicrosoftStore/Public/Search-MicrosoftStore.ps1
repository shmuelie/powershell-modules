function Search-MicrosoftStore {
    <#
    .SYNOPSIS
    Search the Microsoft Store for apps and games by keyword.
    .DESCRIPTION
    Wraps the public `store.exe search` command with `--format jsonl` and
    returns typed `Shmuelie.MicrosoftStore.Product` objects.
    .PARAMETER Query
    Search query text.
    .PARAMETER Type
    Optional product type filter ('all', 'apps', or 'games').
    .PARAMETER Market
    Optional two-letter ISO country code for the Store market (for example, 'US').
    .PARAMETER Language
    Optional BCP-47 language code (for example, 'en-US').
    .EXAMPLE
    Search-MicrosoftStore -Query 'Visual Studio Code' -Type apps -Market US
    Searches for matching apps in the US Microsoft Store.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Search-MicrosoftStore.html
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Search-MicrosoftStore.html')]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline)]
        [string]$Query,

        [ValidateSet('all', 'apps', 'games')]
        [string]$Type,

        [string]$Market,
        [string]$Language
    )

    process {
        Assert-MicrosoftStoreText -Value $Query -ParameterName 'Query' -DisallowLeadingDash

        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('search')
        $args.Add($Query)
        if (-not [string]::IsNullOrEmpty($Type)) {
            $args.Add('--type')
            $args.Add($Type)
        }
        Add-MicrosoftStoreLocaleArguments -Arguments $args -Market $Market -Language $Language

        $result = Invoke-MicrosoftStoreCli -Arguments $args.ToArray()
        foreach ($item in (ConvertFrom-MicrosoftStoreJsonLines -Output $result.StdOut -ExpectedType 'item')) {
            ConvertTo-MicrosoftStoreProduct -Data $item
        }
    }
}
