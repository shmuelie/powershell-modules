function Get-MicrosoftStoreUpdate {
    <#
    .SYNOPSIS
    Report available updates for installed Microsoft Store apps.
    .DESCRIPTION
    Wraps the public `store.exe updates` command with `--format jsonl` and
    returns typed `Shmuelie.MicrosoftStore.Update` objects. This command is
    always read-only: it never passes --apply. Pipe results to
    Update-MicrosoftStoreApp to apply updates with per-app ShouldProcess
    confirmation. CLI data fields are preserved with initial-uppercase
    property names.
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
    Shmuelie.MicrosoftStore.Update
    .EXAMPLE
    Get-MicrosoftStoreUpdate -Filter Microsoft -Sort name
    Reports matching available updates without changing installed apps.
    .EXAMPLE
    Get-MicrosoftStoreUpdate | Update-MicrosoftStoreApp -WhatIf
    Reports available updates and previews applying each one.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Get-MicrosoftStoreUpdate.html
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.MicrosoftStore/Get-MicrosoftStoreUpdate.html')]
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
        $args.Add('updates')
        Add-MicrosoftStoreInstalledArguments -Arguments $args -Filter $Filter -Sort $Sort -Reverse:$Reverse

        $result = Invoke-MicrosoftStoreCli -Arguments $args.ToArray()
        foreach ($item in (ConvertFrom-MicrosoftStoreJsonLines -Output $result.StdOut -ExpectedType 'item')) {
            ConvertTo-MicrosoftStoreOperationObject -Data $item -TypeName 'Update'
        }
    }
}
