$script:utilitiesNativeCliCommands = @(
    'ssh', 'ssh.exe',
    'scp', 'scp.exe',
    'sftp', 'sftp.exe',
    'ssh-add', 'ssh-add.exe',
    'ssh-keygen', 'ssh-keygen.exe'
)

Register-ArgumentCompleter -CommandName $script:utilitiesNativeCliCommands -Native -ScriptBlock {
    param($wordToComplete, $commandAst, $cursorPosition)

    $predictorType = 'UtilitiesCliPredictor.UtilitiesCliCommandPredictor' -as [type]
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

    [UtilitiesCliPredictor.UtilitiesCliCommandPredictor]::CompleteNativeCommand(
        $commandName,
        $wordToComplete,
        $commandAst,
        $cursorPosition,
        $currentDir
    )
}
