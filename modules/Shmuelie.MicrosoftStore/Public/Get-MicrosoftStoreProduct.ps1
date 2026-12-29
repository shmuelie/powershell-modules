function Get-MicrosoftStoreProduct {
    <#
    .SYNOPSIS
    Get detailed product metadata and ratings from the Microsoft Store.
    .DESCRIPTION
    Wraps the public `store.exe show` command with `--format jsonl` and returns
    a typed `Shmuelie.MicrosoftStore.ProductDetail` object containing product
    details and rating summary.
    .PARAMETER Product
    Microsoft Store product ID (for example, '9NCBCSZSJRSB') or product name.
    Accepts pipeline input by value or by `ProductId` property name.
    .PARAMETER Market
    Optional two-letter ISO country code for the Store market.
    .PARAMETER Language
    Optional BCP-47 language code.
    .EXAMPLE
    Get-MicrosoftStoreProduct -Product 9NCBCSZSJRSB
    Displays details and ratings for product 9NCBCSZSJRSB.
    .EXAMPLE
    Search-MicrosoftStore 'Spotify' | Select-Object -First 1 | Get-MicrosoftStoreProduct
    Pipes a search result into Get-MicrosoftStoreProduct via ProductId.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Get-MicrosoftStoreProduct.html
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Get-MicrosoftStoreProduct.html')]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('ProductId', 'Id')]
        [string]$Product,

        [string]$Market,
        [string]$Language
    )

    process {
        Assert-MicrosoftStoreText -Value $Product -ParameterName 'Product' -DisallowLeadingDash

        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('show')
        $args.Add($Product)
        Add-MicrosoftStoreLocaleArguments -Arguments $args -Market $Market -Language $Language

        $result = Invoke-MicrosoftStoreCli -Arguments $args.ToArray()
        foreach ($entry in (ConvertFrom-MicrosoftStoreJsonLines -Output $result.StdOut -ExpectedType 'result')) {
            $details = $entry.productDetails
            if ($null -eq $details) { continue }
            $ratings = $entry.ratingSummary
            [PSCustomObject]@{
                PSTypeName           = 'Shmuelie.MicrosoftStore.ProductDetail'
                ProductId            = [string]$details.productId
                Name                 = [string]$details.name
                PublisherName        = [string]$details.publisherName
                PublisherId          = [string]$details.publisherId
                DeveloperName        = [string]$details.developerName
                Description          = [string]$details.description
                Categories           = if ($null -ne $details.categories) { @($details.categories | ForEach-Object { [string]$_ }) } else { @() }
                DisplayPrice         = [string]$details.displayPrice
                Price                = $details.price
                IncludedWithGamePass = [bool]$details.includedWithGamepass
                HasTrial             = [bool]$details.hasTrial
                InstallerType        = [string]$details.installerType
                InstallerKey         = [string]$details.installerKey
                ProductFamilyName    = [string]$details.productFamilyName
                PackageFamilyNames   = if ($null -ne $details.packageFamilyNames) { @($details.packageFamilyNames | ForEach-Object { [string]$_ }) } else { @() }
                RatingLabel          = [string]$details.ratingLabel
                RatingAge            = $details.ratingAge
                AverageRating        = if ($ratings) { $ratings.averageRating } else { $null }
                ReviewCount          = if ($ratings) { $ratings.reviewCount } else { $null }
                RatingSummary        = $ratings
                Logo                 = [string]$details.logo
                Screenshots          = if ($null -ne $details.screenshots) { @($details.screenshots | ForEach-Object { [string]$_ }) } else { @() }
                Notes                = [string]$details.notes
            }
        }
    }
}
