foreach ($folder in @('Private', 'Public')) {
    $folderPath = Join-Path $PSScriptRoot $folder
    if (Test-Path -LiteralPath $folderPath -PathType Container) {
        foreach ($script in Get-ChildItem -LiteralPath $folderPath -Filter '*.ps1' -File | Sort-Object Name) {
            . $script.FullName
        }
    }
}

Register-ArgumentCompleter -CommandName 'Get-MicrosoftStoreApp' -ParameterName 'Category' -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    Get-MicrosoftStoreCategoryCompletion -Kind 'App' -WordToComplete $wordToComplete -BoundParameters $fakeBoundParameters
}

Register-ArgumentCompleter -CommandName 'Get-MicrosoftStoreApp' -ParameterName 'ListingType' -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    Get-MicrosoftStoreListingTypeCompletion -Kind 'App' -WordToComplete $wordToComplete
}

Register-ArgumentCompleter -CommandName 'Get-MicrosoftStoreGame' -ParameterName 'Category' -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    Get-MicrosoftStoreCategoryCompletion -Kind 'Game' -WordToComplete $wordToComplete -BoundParameters $fakeBoundParameters
}

Register-ArgumentCompleter -CommandName 'Get-MicrosoftStoreGame' -ParameterName 'ListingType' -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    Get-MicrosoftStoreListingTypeCompletion -Kind 'Game' -WordToComplete $wordToComplete
}

Register-ArgumentCompleter -CommandName 'Update-MicrosoftStoreApp' -ParameterName 'Product' -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    Get-MicrosoftStoreInstalledAppCompletion -WordToComplete $wordToComplete
}

Register-ArgumentCompleter -CommandName @('Get-MicrosoftStoreInstalledApp', 'Get-MicrosoftStoreUpdate') -ParameterName 'Filter' -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    Get-MicrosoftStoreInstalledAppCompletion -WordToComplete $wordToComplete
}

if ($IsWindows) {
    Register-ArgumentCompleter -Native -CommandName @('store', 'store.exe') -ScriptBlock {
        param($wordToComplete, $commandAst, $cursorPosition)
        Get-MicrosoftStoreNativeCompletion -WordToComplete $wordToComplete -CommandAst $commandAst -CursorPosition $cursorPosition
    }
}

$script:microsoftStorePredictorModule = $null
$script:microsoftStorePredictorId = [guid]'c3e7a914-6d28-4f1b-9a52-8e4c1b70d3f9'
$predictorPath = Join-Path $PSScriptRoot 'bin' 'MicrosoftStorePredictor.dll'
if ($IsWindows -and (Test-Path -LiteralPath $predictorPath)) {
    $registeredIds = @((Get-PSSubsystem -Kind CommandPredictor).Implementations.Id)
    if ($registeredIds -notcontains $script:microsoftStorePredictorId) {
        $script:microsoftStorePredictorModule = Import-Module -Name $predictorPath -Force -PassThru -ErrorAction Stop
    }
}

$ExecutionContext.SessionState.Module.OnRemove = {
    if ($script:microsoftStorePredictorModule) {
        Remove-Module -ModuleInfo $script:microsoftStorePredictorModule -Force -ErrorAction Ignore
        $script:microsoftStorePredictorModule = $null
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
