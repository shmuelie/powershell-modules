function Find-MicrosoftStoreProtocolApp {
    <#
    .SYNOPSIS
    Find Microsoft Store apps that handle a custom URL protocol scheme.
    .DESCRIPTION
    Wraps the public `store.exe protocol` command with `--format jsonl` and
    returns typed `Shmuelie.MicrosoftStore.Product` objects.
    .PARAMETER Protocol
    URL protocol scheme to search for (for example, 'mailto' or 'ms-settings').
    .PARAMETER Market
    Optional two-letter ISO country code for the Store market.
    .PARAMETER Language
    Optional BCP-47 language code.
    .EXAMPLE
    Find-MicrosoftStoreProtocolApp -Protocol mailto
    Lists Microsoft Store apps registered to handle the mailto protocol.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Find-MicrosoftStoreProtocolApp.html
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Find-MicrosoftStoreProtocolApp.html')]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline)]
        [string]$Protocol,

        [string]$Market,
        [string]$Language
    )

    process {
        $normalized = if ($null -ne $Protocol) { $Protocol.TrimEnd(':') } else { '' }
        if ([string]::IsNullOrWhiteSpace($normalized) -or
            -not [regex]::IsMatch($normalized, '\A[A-Za-z][A-Za-z0-9+.-]*\z', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)) {
            throw [System.ArgumentException]::new("Invalid protocol scheme '$Protocol'. Expected an RFC 3986 scheme name such as 'mailto' or 'ms-settings'.", 'Protocol')
        }

        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('protocol')
        $args.Add($normalized)
        Add-MicrosoftStoreLocaleArguments -Arguments $args -Market $Market -Language $Language

        $result = Invoke-MicrosoftStoreCli -Arguments $args.ToArray()
        foreach ($item in (ConvertFrom-MicrosoftStoreJsonLines -Output $result.StdOut -ExpectedType 'item')) {
            ConvertTo-MicrosoftStoreProduct -Data $item
        }
    }
}
