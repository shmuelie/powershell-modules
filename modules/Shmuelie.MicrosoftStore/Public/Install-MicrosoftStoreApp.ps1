function Install-MicrosoftStoreApp {
    <#
    .SYNOPSIS
    Install an app from the Microsoft Store.
    .DESCRIPTION
    Wraps the public `store.exe install` command with `--format jsonl` and
    returns typed `Shmuelie.MicrosoftStore.InstallResult` objects. CLI result
    fields are preserved with initial-uppercase property names. Installation
    runs only after ShouldProcess approval; -WhatIf or declined -Confirm
    never invokes store.exe.
    .PARAMETER Product
    Microsoft Store product ID or name. Accepts pipeline strings or objects
    with ProductId, Id, or Name properties, in that preference order.
    .INPUTS
    System.String
    Objects with a ProductId, Id, or Name property.
    .OUTPUTS
    Shmuelie.MicrosoftStore.InstallResult
    .EXAMPLE
    Install-MicrosoftStoreApp -Product 9NCBCSZSJRSB -WhatIf
    Previews installation without launching store.exe.
    .EXAMPLE
    Search-MicrosoftStore Spotify | Select-Object -First 1 | Install-MicrosoftStoreApp -Confirm
    Installs the selected search result after PowerShell confirmation.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Install-MicrosoftStoreApp.html
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Install-MicrosoftStoreApp.html')]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('ProductId', 'Id', 'Name')]
        [string]$Product
    )

    process {
        Assert-MicrosoftStoreText -Value $Product -ParameterName 'Product' -DisallowLeadingDash

        if ($PSCmdlet.ShouldProcess($Product, 'Install Microsoft Store app')) {
            $result = Invoke-MicrosoftStoreCli -Arguments @('install', $Product)
            foreach ($item in (ConvertFrom-MicrosoftStoreJsonLines -Output $result.StdOut -ExpectedType 'result')) {
                ConvertTo-MicrosoftStoreOperationObject -Data $item -TypeName 'InstallResult'
            }
        }
    }
}
