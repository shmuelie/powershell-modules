foreach ($folder in @('Private', 'Public')) {
    $folderPath = Join-Path $PSScriptRoot $folder
    if (Test-Path -LiteralPath $folderPath -PathType Container) {
        foreach ($script in Get-ChildItem -LiteralPath $folderPath -Filter '*.ps1' -File | Sort-Object Name) {
            . $script.FullName
        }
    }
}

Register-ArgumentCompleter -CommandName Start-DevShell -ParameterName Version -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)

    try {
        $channel = if ($fakeBoundParameters.ContainsKey('Channel')) { $fakeBoundParameters['Channel'] } else { 'Release' }
        Get-InstalledVsVersion -Channel $channel |
            Where-Object { "$_" -like "$wordToComplete*" } |
            ForEach-Object {
                [System.Management.Automation.CompletionResult]::new("$_", "$_", 'ParameterValue', "Visual Studio $_")
            }
    } catch {
        @()
    }
}

Export-ModuleMember -Function @('Get-InstalledVsVersion', 'Resolve-MSBuild', 'Set-VS2017', 'Set-VS2019', 'Set-VS2022', 'Set-VS2026', 'Start-DevShell')
