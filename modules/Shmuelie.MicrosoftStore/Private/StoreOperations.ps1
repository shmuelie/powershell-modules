function Add-MicrosoftStoreInstalledArguments {
    param(
        [Parameter(Mandatory)][System.Collections.Generic.List[string]]$Arguments,
        [AllowNull()][AllowEmptyString()][string]$Filter,
        [string]$Sort,
        [switch]$Reverse
    )

    if ($null -ne $Filter -and $Filter -ne '') {
        Assert-MicrosoftStoreText -Value $Filter -ParameterName 'Filter' -DisallowLeadingDash
        $Arguments.Add('--filter')
        $Arguments.Add($Filter)
    }
    if (-not [string]::IsNullOrEmpty($Sort)) {
        $Arguments.Add('--sort')
        $Arguments.Add($Sort.ToLowerInvariant())
    }
    if ($Reverse) {
        $Arguments.Add('--reverse')
        $Arguments.Add('true')
    }
}

function ConvertTo-MicrosoftStoreOperationObject {
    param(
        [Parameter(Mandatory)][psobject]$Data,
        [Parameter(Mandatory)][string]$TypeName
    )

    # Preserve operation-specific fields, including new fields in retail CLI releases.
    $properties = [ordered]@{ PSTypeName = "Shmuelie.MicrosoftStore.$TypeName" }
    foreach ($property in $Data.PSObject.Properties) {
        $name = [char]::ToUpperInvariant($property.Name[0]).ToString() + $property.Name.Substring(1)
        $properties[$name] = $property.Value
    }
    [PSCustomObject]$properties
}
