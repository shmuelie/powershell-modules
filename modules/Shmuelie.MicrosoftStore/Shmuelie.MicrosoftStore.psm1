foreach ($folder in @('Private', 'Public')) {
    $folderPath = Join-Path $PSScriptRoot $folder
    if (Test-Path -LiteralPath $folderPath -PathType Container) {
        foreach ($script in Get-ChildItem -LiteralPath $folderPath -Filter '*.ps1' -File | Sort-Object Name) {
            . $script.FullName
        }
    }
}

Export-ModuleMember -Function @(
    'Search-MicrosoftStore',
    'Get-MicrosoftStoreProduct',
    'Find-MicrosoftStoreSimilarProduct',
    'Get-MicrosoftStoreApp',
    'Get-MicrosoftStoreGame',
    'Get-MicrosoftStoreAddOn',
    'Find-MicrosoftStoreExtensionApp',
    'Find-MicrosoftStoreProtocolApp',
    'Get-MicrosoftStorePublisherProduct',
    'Get-MicrosoftStoreAppCategory',
    'Get-MicrosoftStoreGameCategory',
    'Get-MicrosoftStoreInstalledApp',
    'Install-MicrosoftStoreApp',
    'Update-MicrosoftStoreApp',
    'Get-MicrosoftStoreUpdate'
)
