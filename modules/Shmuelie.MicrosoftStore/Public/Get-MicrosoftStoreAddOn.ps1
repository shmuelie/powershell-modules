function Get-MicrosoftStoreAddOn {
    <#
    .SYNOPSIS
    List Microsoft Store add-ons (DLC and consumables) for a game.
    .DESCRIPTION
    Wraps the public `store.exe addons` command with `--format jsonl` and
    returns typed `Shmuelie.MicrosoftStore.Product` objects.
    .PARAMETER Product
    Microsoft Store product ID of the parent game. Accepts pipeline input by `ProductId`.
    .PARAMETER ItemTypes
    Optional add-on item type filter: 'durable' (DLC) or 'consumable'.
    .PARAMETER Market
    Optional two-letter ISO country code for the Store market.
    .PARAMETER Language
    Optional BCP-47 language code.
    .EXAMPLE
    Get-MicrosoftStoreAddOn -Product 9PNCL2R6G8D0 -ItemTypes durable
    Lists durable DLC add-ons for product 9PNCL2R6G8D0.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Get-MicrosoftStoreAddOn.html
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Get-MicrosoftStoreAddOn.html')]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('ProductId', 'Id')]
        [string]$Product,

        [ValidateSet('durable', 'consumable')]
        [string]$ItemTypes,

        [string]$Market,
        [string]$Language
    )

    process {
        Assert-MicrosoftStoreText -Value $Product -ParameterName 'Product' -DisallowLeadingDash

        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('addons')
        $args.Add($Product)
        if (-not [string]::IsNullOrEmpty($ItemTypes)) {
            $args.Add('--item-types')
            $args.Add($ItemTypes)
        }
        Add-MicrosoftStoreLocaleArguments -Arguments $args -Market $Market -Language $Language

        $result = Invoke-MicrosoftStoreCli -Arguments $args.ToArray()
        foreach ($item in (ConvertFrom-MicrosoftStoreJsonLines -Output $result.StdOut -ExpectedType 'item')) {
            ConvertTo-MicrosoftStoreProduct -Data $item
        }
    }
}
