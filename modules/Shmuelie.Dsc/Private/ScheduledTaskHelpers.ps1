function ConvertTo-DscScheduledTaskRunLevel {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()]
        [string]$RunLevel = ''
    )

    if ([string]::IsNullOrWhiteSpace($RunLevel)) {
        return ''
    }

    switch ($RunLevel.Trim().ToLowerInvariant()) {
        'limited'          { return 'Limited' }
        'leastprivilege'   { return 'Limited' }
        'highest'          { return 'Highest' }
        'highestavailable' { return 'Highest' }
        default {
            throw [System.ArgumentException]::new(
                "RunLevel must be 'Limited', 'LeastPrivilege', 'Highest', or 'HighestAvailable': '$RunLevel'.",
                'RunLevel'
            )
        }
    }
}

function Get-DscScheduledTask {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Name
    )

    Assert-DscWindowsPlatform -ResourceName 'ScheduledTask'
    Get-ScheduledTask -TaskName $Name -ErrorAction SilentlyContinue
}

function Set-DscScheduledTask {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Name,

        [string]$Xml = '',
        [string]$Execute = '',
        [string]$Arguments = '',
        [string]$GroupId = '',
        [string]$UserId = '',
        [string]$RunLevel = '',
        [bool]$TriggerAtLogOn = $false,
        [bool]$AllowStartIfOnBatteries = $false,
        [int]$ExecutionTimeLimitHours = 0
    )

    Assert-DscWindowsPlatform -ResourceName 'ScheduledTask'
    if ($Xml) {
        Register-ScheduledTask -TaskName $Name -Xml $Xml -Force -ErrorAction Stop | Out-Null
        return
    }

    $actionParams = @{ Execute = $Execute }
    if ($Arguments) { $actionParams['Argument'] = $Arguments }
    $action = New-ScheduledTaskAction @actionParams

    $registerParams = @{
        TaskName = $Name
        Action   = $action
        Force    = $true
    }
    if ($TriggerAtLogOn) {
        $registerParams['Trigger'] = New-ScheduledTaskTrigger -AtLogOn
    }
    if ($GroupId -or $UserId -or $RunLevel) {
        $principalParams = @{}
        if ($GroupId) { $principalParams['GroupId'] = $GroupId }
        elseif ($UserId) { $principalParams['UserId'] = $UserId }
        else { $principalParams['UserId'] = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name }
        if ($RunLevel) { $principalParams['RunLevel'] = ConvertTo-DscScheduledTaskRunLevel -RunLevel $RunLevel }
        $registerParams['Principal'] = New-ScheduledTaskPrincipal @principalParams
    }
    $settingsParams = @{}
    if ($AllowStartIfOnBatteries) {
        $settingsParams['AllowStartIfOnBatteries'] = $true
        $settingsParams['DontStopIfGoingOnBatteries'] = $true
    }
    if ($ExecutionTimeLimitHours -gt 0) {
        $settingsParams['ExecutionTimeLimit'] = [TimeSpan]::FromHours($ExecutionTimeLimitHours)
    }
    if ($settingsParams.Count -gt 0) {
        $registerParams['Settings'] = New-ScheduledTaskSettingsSet @settingsParams
    }

    Register-ScheduledTask @registerParams -ErrorAction Stop | Out-Null
}

function Assert-DscScheduledTaskArguments {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Name,

        [string]$XmlPath = '',
        [string]$Execute = '',
        [string]$GroupId = '',
        [string]$UserId = '',
        [string]$RunLevel = '',
        [int]$ExecutionTimeLimitHours = 0
    )

    if ([string]::IsNullOrWhiteSpace($Name)) {
        throw [System.ArgumentException]::new('Scheduled task Name must not be empty.', 'Name')
    }
    $hasXml = -not [string]::IsNullOrWhiteSpace($XmlPath)
    $hasExec = -not [string]::IsNullOrWhiteSpace($Execute)
    if ($hasXml -and $hasExec) {
        throw [System.ArgumentException]::new('Specify either XmlPath or Execute, not both.', 'XmlPath')
    }
    if (-not $hasXml -and -not $hasExec) {
        throw [System.ArgumentException]::new('Either XmlPath or Execute must be specified.', 'Execute')
    }
    if (-not [string]::IsNullOrWhiteSpace($GroupId) -and -not [string]::IsNullOrWhiteSpace($UserId)) {
        throw [System.ArgumentException]::new('Specify either GroupId or UserId, not both.', 'GroupId')
    }
    if ($RunLevel) {
        $null = ConvertTo-DscScheduledTaskRunLevel -RunLevel $RunLevel
    }
    if ($ExecutionTimeLimitHours -lt 0) {
        throw [System.ArgumentOutOfRangeException]::new('ExecutionTimeLimitHours', 'ExecutionTimeLimitHours must not be negative.')
    }
}
