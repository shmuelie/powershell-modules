if ($IsWindows) {
    # Note: strictly register sc.exe (never bare `sc`, which is PowerShell's Set-Content alias).
    $script:windowsNativeCliCommands = @(
        'wsl', 'wsl.exe',
        'wt', 'wt.exe',
        'sc.exe',
        'net', 'net.exe',
        'taskkill', 'taskkill.exe',
        'tasklist', 'tasklist.exe',
        'reg', 'reg.exe',
        'schtasks', 'schtasks.exe',
        'netsh', 'netsh.exe',
        'robocopy', 'robocopy.exe',
        'icacls', 'icacls.exe',
        'certutil', 'certutil.exe',
        'dism', 'dism.exe'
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
