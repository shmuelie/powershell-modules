<#
.SYNOPSIS
    Ensures local Windows group membership additively.

.DESCRIPTION
    Class-based DSC v3 resource that verifies specified principals belong to a
    local Windows group and adds any missing members via Add-LocalGroupMember
    without removing existing members or relying on Windows PowerShell 5.1 /
    WinRM PSDscResources/Group.

    Supports matching both qualified (DOMAIN\user) and unqualified leaf names.

.PROPERTY GroupName
    The local Windows group name. This is the key property.

.PROPERTY Members
    Array of principals to ensure are members of GroupName.

.PROPERTY CurrentMembers
    Read-only. Current member names reported by Get-LocalGroupMember.

.EXAMPLE
    - name: Add user to Hyper-V Administrators
      type: Shmuelie.Dsc/LocalGroupMember
      properties:
        GroupName: Hyper-V Administrators
        Members:
          - alice
#>
[DscResource()]
class LocalGroupMember {
    [DscProperty(Key)]
    [string] $GroupName

    [DscProperty(Mandatory)]
    [string[]] $Members

    [DscProperty(NotConfigurable)]
    [string[]] $CurrentMembers

    hidden [string[]] ValidateAndNormalizeMembers() {
        if ([string]::IsNullOrWhiteSpace($this.GroupName)) {
            throw [System.ArgumentException]::new('GroupName must not be empty.', 'GroupName')
        }
        $normalized = @($this.Members | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        if ($normalized.Count -eq 0) {
            throw [System.ArgumentException]::new('Members must contain at least one non-empty principal.', 'Members')
        }
        return $normalized
    }

    [LocalGroupMember] Get() {
        Assert-DscWindowsPlatform -ResourceName 'LocalGroupMember'
        $desired = $this.ValidateAndNormalizeMembers()
        $current = @(Get-DscLocalGroupMember -GroupName $this.GroupName)
        return [LocalGroupMember]@{
            GroupName      = $this.GroupName
            Members        = $desired
            CurrentMembers = $current
        }
    }

    [bool] Test() {
        Assert-DscWindowsPlatform -ResourceName 'LocalGroupMember'
        $desired = $this.ValidateAndNormalizeMembers()
        $current = @(Get-DscLocalGroupMember -GroupName $this.GroupName)
        foreach ($member in $desired) {
            if (-not (Test-DscGroupMemberMatch -DesiredMember $member -ExistingMembers $current)) {
                return $false
            }
        }
        return $true
    }

    [void] Set() {
        Assert-DscWindowsPlatform -ResourceName 'LocalGroupMember'
        $desired = $this.ValidateAndNormalizeMembers()
        $current = @(Get-DscLocalGroupMember -GroupName $this.GroupName)
        $missing = [System.Collections.Generic.List[string]]::new()
        foreach ($member in $desired) {
            if (-not (Test-DscGroupMemberMatch -DesiredMember $member -ExistingMembers $current)) {
                $missing.Add($member)
            }
        }
        if ($missing.Count -gt 0) {
            Add-DscLocalGroupMember -GroupName $this.GroupName -Members $missing.ToArray()
        }
    }
}
