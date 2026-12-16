function Get-DscLocalGroupMember {
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [string]$GroupName
    )

    Assert-DscWindowsPlatform -ResourceName 'LocalGroupMember'
    @(Get-LocalGroupMember -Group $GroupName -ErrorAction Stop | ForEach-Object { [string]$_.Name })
}

function Add-DscLocalGroupMember {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$GroupName,

        [Parameter(Mandatory)]
        [string[]]$Members
    )

    Assert-DscWindowsPlatform -ResourceName 'LocalGroupMember'
    Add-LocalGroupMember -Group $GroupName -Member $Members -ErrorAction Stop
}

function Test-DscGroupMemberMatch {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [string]$DesiredMember,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$ExistingMembers
    )

    $isQualified = $DesiredMember.Contains('\')
    foreach ($existing in $ExistingMembers) {
        if ([string]::IsNullOrWhiteSpace($existing)) { continue }
        if ([string]::Equals($existing, $DesiredMember, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
        if (-not $isQualified) {
            $leaf = ($existing -split '\\')[-1]
            if ([string]::Equals($leaf, $DesiredMember, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $true
            }
        }
    }
    return $false
}
