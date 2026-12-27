function Invoke-CopilotSessionPicker {
    param(
        [Parameter(Mandatory)]
        [object[]]$Sessions,

        [switch]$NoTui
    )

    Invoke-CopilotSessionChoice -Sessions $Sessions -Caption 'Select Copilot session to resume' `
        -Message 'Choose a session from all matching sessions, or Cancel to return without resuming.' `
        -ExitLabel '&Cancel' -ExitHelp 'Return without resuming or launching a session.' `
        -NoTui:$NoTui
}
