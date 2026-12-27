function Invoke-InLocation {
    <#
    .SYNOPSIS
    Invoke a script with a given current location
    .DESCRIPTION
    The script is run with the chosen location and will return to the current location after, even if the script is interrupted.
    Only existing containers are accepted. If entering the location fails, the script
    is not run, even under ErrorAction Continue. Cleanup follows successful entry.
    .PARAMETER Location
    The existing container to enter before running the script. Accepts provider paths
    and wildcards supported by Push-Location; the path must resolve to one location.
    .PARAMETER ScriptBlock
    The script to run in the location
    .EXAMPLE
    Invoke-InLocation -Location $HOME -ScriptBlock { ls }
    #>
    [CmdletBinding(HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/Invoke-InLocation.html')]
    param(
        [Alias('Path')]
        [ValidateScript({ Test-Path -Path $_ -PathType Container })]
        [string]$Location,
        [Alias('Process')]
        [scriptblock]$ScriptBlock
    )
    begin {
        $locationPushed = $false
        Push-Location -Path $Location -ErrorAction Stop
        $locationPushed = $true
    }
    process {
        & $ScriptBlock
    }
    clean {
        if ($locationPushed) { Pop-Location }
    }
}
