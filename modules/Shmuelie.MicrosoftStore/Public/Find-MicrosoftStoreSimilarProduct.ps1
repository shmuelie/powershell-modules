function Find-MicrosoftStoreSimilarProduct {
    <#
    .SYNOPSIS
    Find Microsoft Store products similar to a specified app or game.
    .DESCRIPTION
    Wraps the public `store.exe similar` command with `--format jsonl` and
    returns typed `Shmuelie.MicrosoftStore.Product` objects.
    .PARAMETER Product
    Microsoft Store product ID or name. Accepts pipeline input by `ProductId`.
    .PARAMETER Category
    Optional category filter.
    .PARAMETER Market
    Optional two-letter ISO country code for the Store market.
    .PARAMETER Language
    Optional BCP-47 language code.
    .EXAMPLE
    Find-MicrosoftStoreSimilarProduct -Product 9NXP44L49SHJ
    Lists products similar to 9NXP44L49SHJ.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Find-MicrosoftStoreSimilarProduct.html
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Find-MicrosoftStoreSimilarProduct.html')]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('ProductId', 'Id')]
        [string]$Product,

        [string]$Category,
        [string]$Market,
        [string]$Language
    )

    process {
        Assert-MicrosoftStoreText -Value $Product -ParameterName 'Product' -DisallowLeadingDash

        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('similar')
        $args.Add($Product)
        if (-not [string]::IsNullOrEmpty($Category)) {
            Assert-MicrosoftStoreText -Value $Category -ParameterName 'Category' -DisallowLeadingDash
            $args.Add('--category')
            $args.Add($Category)
        }
        Add-MicrosoftStoreLocaleArguments -Arguments $args -Market $Market -Language $Language

        $result = Invoke-MicrosoftStoreCli -Arguments $args.ToArray()
        foreach ($item in (ConvertFrom-MicrosoftStoreJsonLines -Output $result.StdOut -ExpectedType 'item')) {
            ConvertTo-MicrosoftStoreProduct -Data $item
        }
    }
}
