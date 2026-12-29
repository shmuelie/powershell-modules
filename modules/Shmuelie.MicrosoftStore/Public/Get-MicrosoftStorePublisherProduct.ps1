function Get-MicrosoftStorePublisherProduct {
    <#
    .SYNOPSIS
    Find Microsoft Store products published by a specific publisher.
    .DESCRIPTION
    Wraps the public `store.exe publisher` command with `--format jsonl` and
    returns typed `Shmuelie.MicrosoftStore.Product` objects.
    .PARAMETER Publisher
    Publisher name or publisher ID. Accepts pipeline input by `PublisherName` or `PublisherId`.
    .PARAMETER Market
    Optional two-letter ISO country code for the Store market.
    .PARAMETER Language
    Optional BCP-47 language code.
    .EXAMPLE
    Get-MicrosoftStorePublisherProduct -Publisher 'Microsoft Corporation'
    Lists Microsoft Store products published by Microsoft Corporation.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Get-MicrosoftStorePublisherProduct.html
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Get-MicrosoftStorePublisherProduct.html')]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('PublisherName', 'PublisherId')]
        [string]$Publisher,

        [string]$Market,
        [string]$Language
    )

    process {
        Assert-MicrosoftStoreText -Value $Publisher -ParameterName 'Publisher' -DisallowLeadingDash

        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('publisher')
        $args.Add($Publisher)
        Add-MicrosoftStoreLocaleArguments -Arguments $args -Market $Market -Language $Language

        $result = Invoke-MicrosoftStoreCli -Arguments $args.ToArray()
        foreach ($item in (ConvertFrom-MicrosoftStoreJsonLines -Output $result.StdOut -ExpectedType 'item')) {
            ConvertTo-MicrosoftStoreProduct -Data $item
        }
    }
}
