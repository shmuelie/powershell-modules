function Update-MicrosoftStoreApp {
    <#
    .SYNOPSIS
    Update a Microsoft Store app or check its update status.
    .DESCRIPTION
    Wraps the public `store.exe update` command with `--format jsonl`.
    By default, passes `--apply true` only after ShouldProcess approval.
    -WhatIf or declined -Confirm never invokes store.exe for an update.
    Use -CheckOnly to check one app without applying updates.
    Returns typed `Shmuelie.MicrosoftStore.Update` objects, preserving CLI
    data fields with initial-uppercase property names.
    .PARAMETER Product
    Update identifier, product ID, or app name. Accepts pipeline strings or
    objects with UpdateId, ProductId, Id, or Name properties, in that preference
    order. UpdateId from Get-MicrosoftStoreUpdate is preferred when available.
    .PARAMETER CheckOnly
    Check the app without applying updates. Does not pass --apply or request
    mutation confirmation. -WhatIf also suppresses this CLI check.
    .INPUTS
    System.String
    Objects with an UpdateId, ProductId, Id, or Name property.
    .OUTPUTS
    Shmuelie.MicrosoftStore.Update
    .EXAMPLE
    Update-MicrosoftStoreApp -Product Spotify -CheckOnly
    Checks Spotify for updates without applying them.
    .EXAMPLE
    Get-MicrosoftStoreUpdate | Update-MicrosoftStoreApp -Confirm
    Applies reported updates with per-app PowerShell confirmation.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Update-MicrosoftStoreApp.html
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Update-MicrosoftStoreApp.html')]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('UpdateId', 'ProductId', 'Id', 'Name')]
        [string]$Product,

        [switch]$CheckOnly
    )

    process {
        Assert-MicrosoftStoreText -Value $Product -ParameterName 'Product' -DisallowLeadingDash

        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('update')
        $args.Add($Product)
        if ($CheckOnly) {
            if ($WhatIfPreference) { return }
        } else {
            if (-not $PSCmdlet.ShouldProcess($Product, 'Update Microsoft Store app')) { return }
            $args.Add('--apply')
            $args.Add('true')
        }

        $result = Invoke-MicrosoftStoreCli -Arguments $args.ToArray()
        foreach ($item in (ConvertFrom-MicrosoftStoreJsonLines -Output $result.StdOut -ExpectedType @('item', 'result'))) {
            ConvertTo-MicrosoftStoreOperationObject -Data $item -TypeName 'Update'
        }
    }
}
