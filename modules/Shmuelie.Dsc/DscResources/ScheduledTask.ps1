<#
.SYNOPSIS
    Registers and verifies a Windows scheduled task.

.DESCRIPTION
    Class-based DSC v3 resource that registers and verifies Windows scheduled
    tasks either from an exported task XML file (XmlPath) or from explicit
    Execute/Arguments, principal, trigger, and settings properties, without
    relying on Windows PowerShell 5.1 MOF resources.

.PROPERTY Name
    Scheduled task name. This is the key property.

.PROPERTY XmlPath
    Optional path to an exported scheduled task XML file. Mutually exclusive
    with Execute.

.PROPERTY Execute
    Executable path or command for the task action when not using XmlPath.

.PROPERTY Arguments
    Arguments passed to Execute.

.PROPERTY GroupId
    Optional group SID or name for the task principal. Mutually exclusive with UserId.

.PROPERTY UserId
    Optional user account for the task principal. Mutually exclusive with GroupId.

.PROPERTY RunLevel
    Optional privilege level ('Limited' / 'LeastPrivilege' or 'Highest' /
    'HighestAvailable'). Normalized to Windows ScheduledTasks enum values
    ('Limited' or 'Highest') during verification and registration.

.PROPERTY TriggerAtLogOn
    When $true, verifies/configures a logon trigger.

.PROPERTY AllowStartIfOnBatteries
    When $true, allows starting on batteries and avoids stopping on battery switch.

.PROPERTY ExecutionTimeLimitHours
    Optional execution time limit in hours (positive integer).

.PROPERTY Registered
    Read-only. Reports whether the scheduled task is currently registered.

.EXAMPLE
    - name: Register logon setup task
      type: Shmuelie.Dsc/ScheduledTask
      properties:
        Name: UserSetup
        Execute: C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe
        Arguments: -NoProfile -File C:\Setup\Run.ps1
        GroupId: S-1-5-32-545
        RunLevel: Highest
        TriggerAtLogOn: true
#>
[DscResource()]
class ScheduledTask {
    [DscProperty(Key)]
    [string] $Name

    [DscProperty()]
    [string] $XmlPath = ''

    [DscProperty()]
    [string] $Execute = ''

    [DscProperty()]
    [string] $Arguments = ''

    [DscProperty()]
    [string] $GroupId = ''

    [DscProperty()]
    [string] $UserId = ''

    [DscProperty()]
    [string] $RunLevel = ''

    [DscProperty()]
    [bool] $TriggerAtLogOn = $false

    [DscProperty()]
    [bool] $AllowStartIfOnBatteries = $false

    [DscProperty()]
    [int] $ExecutionTimeLimitHours = 0

    [DscProperty(NotConfigurable)]
    [bool] $Registered

    [ScheduledTask] Get() {
        Assert-DscWindowsPlatform -ResourceName 'ScheduledTask'
        Assert-DscScheduledTaskArguments -Name $this.Name -XmlPath $this.XmlPath -Execute $this.Execute `
            -GroupId $this.GroupId -UserId $this.UserId -RunLevel $this.RunLevel `
            -ExecutionTimeLimitHours $this.ExecutionTimeLimitHours

        $task = Get-DscScheduledTask -Name $this.Name
        $isRegistered = ($null -ne $task)
        $actualExecute = ''
        $actualArguments = ''
        $actualGroupId = ''
        $actualUserId = ''
        $actualRunLevel = ''
        if ($task) {
            $firstAction = @($task.Actions) | Select-Object -First 1
            if ($firstAction) {
                $actualExecute = [string]$firstAction.Execute
                $actualArguments = [string]$firstAction.Arguments
            }
            if ($task.Principal) {
                $actualGroupId = [string]$task.Principal.GroupId
                $actualUserId = [string]$task.Principal.UserId
                $actualRunLevel = [string]$task.Principal.RunLevel
            }
        }
        return [ScheduledTask]@{
            Name                    = $this.Name
            XmlPath                 = $this.XmlPath
            Execute                 = $actualExecute
            Arguments               = $actualArguments
            GroupId                 = $actualGroupId
            UserId                  = $actualUserId
            RunLevel                = $actualRunLevel
            TriggerAtLogOn          = $this.TriggerAtLogOn
            AllowStartIfOnBatteries = $this.AllowStartIfOnBatteries
            ExecutionTimeLimitHours = $this.ExecutionTimeLimitHours
            Registered              = $isRegistered
        }
    }

    [bool] Test() {
        Assert-DscWindowsPlatform -ResourceName 'ScheduledTask'
        Assert-DscScheduledTaskArguments -Name $this.Name -XmlPath $this.XmlPath -Execute $this.Execute `
            -GroupId $this.GroupId -UserId $this.UserId -RunLevel $this.RunLevel `
            -ExecutionTimeLimitHours $this.ExecutionTimeLimitHours

        $task = Get-DscScheduledTask -Name $this.Name
        if ($null -eq $task) {
            return $false
        }

        if ($this.XmlPath) {
            $resolvedXml = Resolve-DscFileSystemPath -Path $this.XmlPath -Name 'XmlPath'
            if (-not (Test-Path -LiteralPath $resolvedXml -PathType Leaf -ErrorAction Stop)) {
                return $false
            }
            [xml]$doc = Get-Content -LiteralPath $resolvedXml -Raw -ErrorAction Stop
            $execNode = $doc.Task.Actions.Exec | Select-Object -First 1
            if ($execNode) {
                $expectedCmd = [string]$execNode.Command
                $expectedArgs = [string]$execNode.Arguments
                $matchingAction = @($task.Actions) | Where-Object {
                    [string]::Equals([string]$_.Execute, $expectedCmd, [System.StringComparison]::OrdinalIgnoreCase) -and
                    [string]::Equals([string]$_.Arguments, $expectedArgs, [System.StringComparison]::Ordinal)
                } | Select-Object -First 1
                if ($null -eq $matchingAction) { return $false }
            }
            $principalNode = $doc.Task.Principals.Principal | Select-Object -First 1
            if ($principalNode) {
                if ($principalNode.UserId -and -not [string]::Equals([string]$task.Principal.UserId, [string]$principalNode.UserId, [System.StringComparison]::OrdinalIgnoreCase)) {
                    return $false
                }
                if ($principalNode.GroupId -and -not [string]::Equals([string]$task.Principal.GroupId, [string]$principalNode.GroupId, [System.StringComparison]::OrdinalIgnoreCase)) {
                    return $false
                }
                if ($principalNode.RunLevel) {
                    $actualRunLevel = ConvertTo-DscScheduledTaskRunLevel -RunLevel ([string]$task.Principal.RunLevel)
                    $expectedRunLevel = ConvertTo-DscScheduledTaskRunLevel -RunLevel ([string]$principalNode.RunLevel)
                    if (-not [string]::Equals($actualRunLevel, $expectedRunLevel, [System.StringComparison]::OrdinalIgnoreCase)) {
                        return $false
                    }
                }
            }
            return $true
        }

        $matchingPropAction = @($task.Actions) | Where-Object {
            [string]::Equals([string]$_.Execute, $this.Execute, [System.StringComparison]::OrdinalIgnoreCase) -and
            [string]::Equals([string]$_.Arguments, $this.Arguments, [System.StringComparison]::Ordinal)
        } | Select-Object -First 1
        if ($null -eq $matchingPropAction) {
            return $false
        }

        if ($this.GroupId -and -not [string]::Equals([string]$task.Principal.GroupId, $this.GroupId, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $false
        }
        if ($this.UserId -and -not [string]::Equals([string]$task.Principal.UserId, $this.UserId, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $false
        }
        if ($this.RunLevel) {
            $actualRunLevel = ConvertTo-DscScheduledTaskRunLevel -RunLevel ([string]$task.Principal.RunLevel)
            $expectedRunLevel = ConvertTo-DscScheduledTaskRunLevel -RunLevel $this.RunLevel
            if (-not [string]::Equals($actualRunLevel, $expectedRunLevel, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $false
            }
        }
        if ($this.TriggerAtLogOn) {
            $hasLogon = @($task.Triggers) | Where-Object {
                ($_.CimClass -and $_.CimClass.CimClassName -eq 'MSFT_TaskLogonTrigger') -or
                ($_.PSObject.TypeNames -match 'MSFT_TaskLogonTrigger')
            } | Select-Object -First 1
            if ($null -eq $hasLogon) {
                return $false
            }
        }
        if ($this.AllowStartIfOnBatteries -and (-not $task.Settings -or -not $task.Settings.AllowStartIfOnBatteries)) {
            return $false
        }
        if ($this.ExecutionTimeLimitHours -gt 0) {
            if (-not $task.Settings -or -not $task.Settings.ExecutionTimeLimit) {
                return $false
            }
            try {
                $limit = [System.Xml.XmlConvert]::ToTimeSpan([string]$task.Settings.ExecutionTimeLimit)
                if ($limit -ne [TimeSpan]::FromHours($this.ExecutionTimeLimitHours)) {
                    return $false
                }
            } catch {
                return $false
            }
        }
        return $true
    }

    [void] Set() {
        Assert-DscWindowsPlatform -ResourceName 'ScheduledTask'
        Assert-DscScheduledTaskArguments -Name $this.Name -XmlPath $this.XmlPath -Execute $this.Execute `
            -GroupId $this.GroupId -UserId $this.UserId -RunLevel $this.RunLevel `
            -ExecutionTimeLimitHours $this.ExecutionTimeLimitHours

        if ($this.Test()) {
            return
        }

        if ($this.XmlPath) {
            $resolvedXml = Resolve-DscFileSystemPath -Path $this.XmlPath -Name 'XmlPath'
            if (-not (Test-Path -LiteralPath $resolvedXml -PathType Leaf -ErrorAction Stop)) {
                throw "Scheduled task XML file '$($this.XmlPath)' does not exist."
            }
            $xmlContent = Get-Content -LiteralPath $resolvedXml -Raw -ErrorAction Stop
            Set-DscScheduledTask -Name $this.Name -Xml $xmlContent
            return
        }

        Set-DscScheduledTask -Name $this.Name -Execute $this.Execute -Arguments $this.Arguments `
            -GroupId $this.GroupId -UserId $this.UserId -RunLevel $this.RunLevel `
            -TriggerAtLogOn $this.TriggerAtLogOn -AllowStartIfOnBatteries $this.AllowStartIfOnBatteries `
            -ExecutionTimeLimitHours $this.ExecutionTimeLimitHours
    }
}
