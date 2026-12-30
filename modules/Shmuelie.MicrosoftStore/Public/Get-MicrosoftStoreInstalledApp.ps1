function Get-MicrosoftStoreInstalledApp {
    <#
    .SYNOPSIS
    List installed Microsoft Store apps.
    .DESCRIPTION
    Wraps the public `store.exe installed` command with `--format jsonl` and
    returns typed `Shmuelie.MicrosoftStore.InstalledApp` objects. CLI data fields
    are preserved with initial-uppercase property names. This command is read-only.
    .PARAMETER Filter
    Optional app name or publisher filter. Accepts pipeline strings or objects
    with a Name property.
    .PARAMETER Sort
    Sort by name, publisher, or most recent install/update date.
    .PARAMETER Reverse
    Reverse the sorting order.
    .INPUTS
    System.String
    Objects with a Name property.
    .OUTPUTS
    Shmuelie.MicrosoftStore.InstalledApp
    .EXAMPLE
    Get-MicrosoftStoreInstalledApp -Filter Microsoft -Sort date -Reverse
    Lists matching installed apps in reverse date order.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Get-MicrosoftStoreInstalledApp.html
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Get-MicrosoftStoreInstalledApp.html')]
    param(
        [Parameter(Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('Name')]
        [string]$Filter,

        [ValidateSet('name', 'publisher', 'date')]
        [string]$Sort,

        [switch]$Reverse
    )

    process {
        if ($PSBoundParameters.ContainsKey('Filter')) {
            Assert-MicrosoftStoreText -Value $Filter -ParameterName 'Filter' -DisallowLeadingDash
        }
        $args = [System.Collections.Generic.List[string]]::new()
        $args.Add('installed')
        Add-MicrosoftStoreInstalledArguments -Arguments $args -Filter $Filter -Sort $Sort -Reverse:$Reverse

        $result = Invoke-MicrosoftStoreCli -Arguments $args.ToArray()
        foreach ($item in (ConvertFrom-MicrosoftStoreJsonLines -Output $result.StdOut -ExpectedType 'item')) {
            ConvertTo-MicrosoftStoreOperationObject -Data $item -TypeName 'InstalledApp'
        }
    }
}
