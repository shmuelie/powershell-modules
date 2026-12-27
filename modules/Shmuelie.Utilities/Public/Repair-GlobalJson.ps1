function Repair-GlobalJson {
    <#
    .SYNOPSIS
    Reset global.json SDK rollForward policy to 'disable'.
    .DESCRIPTION
    Reads the global.json in the current directory, sets sdk.rollForward to 'disable', and writes it back.
    .EXAMPLE
    Repair-GlobalJson
    Resets the rollForward policy in the current directory's global.json.
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/Repair-GlobalJson.html')]
    param()
    if ($PSCmdlet.ShouldProcess('global.json', "Set sdk.rollForward to 'disable'")) {
        $a = Get-Content .\global.json | ConvertFrom-Json
        $a.sdk.rollForward = 'disable'
        $a | ConvertTo-Json | Set-Content .\global.json
    }
}
