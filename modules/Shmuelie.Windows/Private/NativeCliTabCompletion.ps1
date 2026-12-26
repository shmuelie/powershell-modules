if ($IsWindows) {
    $script:windowsNativeCliCommands = @(
        'wsl', 'wsl.exe',
        'wt', 'wt.exe'
    )

    Register-ArgumentCompleter -CommandName $script:windowsNativeCliCommands -Native -ScriptBlock {
        param($wordToComplete, $commandAst, $cursorPosition)

        $predictorType = 'WindowsCliPredictor.WindowsCliCommandPredictor' -as [type]
        if ($null -eq $predictorType) {
            return
        }

        $commandName = if ($null -ne $commandAst) { $commandAst.GetCommandName() } else { $null }
        $currentDir = $null
        try {
            $currentDir = (Get-Location -PSProvider FileSystem -ErrorAction Stop).ProviderPath
        } catch {
            $currentDir = $null
        }

        [WindowsCliPredictor.WindowsCliCommandPredictor]::CompleteNativeCommand(
            $commandName,
            $wordToComplete,
            $commandAst,
            $cursorPosition,
            $currentDir
        )
    }
}
