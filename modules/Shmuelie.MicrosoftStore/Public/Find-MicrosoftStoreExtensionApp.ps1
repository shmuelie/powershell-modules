function Find-MicrosoftStoreExtensionApp {
    <#
    .SYNOPSIS
    Find Microsoft Store apps that open a specified file extension.
    .DESCRIPTION
    Wraps the public `store.exe extension` command with `--format jsonl` and
    returns typed `Shmuelie.MicrosoftStore.Product` objects. Leading dots (such
    as '.pdf') are stripped automatically before invoking `store.exe`.
    .PARAMETER Extension
    File extension to search for (for example, 'pdf' or '.zip').
    .PARAMETER Market
    Optional two-letter ISO country code for the Store market.
    .PARAMETER Language
    Optional BCP-47 language code.
    .EXAMPLE
    Find-MicrosoftStoreExtensionApp -Extension pdf
    Lists Microsoft Store apps registered to open PDF files.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Find-MicrosoftStoreExtensionApp.html
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Find-MicrosoftStoreExtensionApp.html')]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline)]
        [string]$Extension,

        [string]$Market,
        [string]$Language
    )

    process {
        $normalized = if ($null -ne $Extension) { $Extension.TrimStart('.') } else { '' }
        if ([string]::IsNullOrWhiteSpace($normalized) -or
            -not [regex]::IsMatch($normalized, '\A[A-Za-z0-9][A-Za-z0-9._+-]*\z', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)) {
            throw [System.ArgumentException]::new("Invalid file extension '$Extension'. Expected an alphanumeric extension such as 'pdf' or '.zip'.", 'Extension')
        }

        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('extension')
        $args.Add($normalized)
        Add-MicrosoftStoreLocaleArguments -Arguments $args -Market $Market -Language $Language

        $result = Invoke-MicrosoftStoreCli -Arguments $args.ToArray()
        foreach ($item in (ConvertFrom-MicrosoftStoreJsonLines -Output $result.StdOut -ExpectedType 'item')) {
            ConvertTo-MicrosoftStoreProduct -Data $item
        }
    }
}
