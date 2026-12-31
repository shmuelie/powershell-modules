function Start-WindowsPerformanceRecorder {
    <#
    .SYNOPSIS
    Starts WPR recording
    .DESCRIPTION
    Starts WPR through sudo. Invocation failures and nonzero exit codes produce
    PowerShell errors independently of the native-error preference. Use
    -ErrorAction Stop to catch them. Native output is returned only on success.
    .PARAMETER PerformanceProfile
    A built-in WPR profile name, registered alias name, or path to a user-defined profile.
    .PARAMETER FileMode
    Specifies that recording is done in file mode. (The default mode is memory.) By using this option, the data is recorded to an unbounded file, which can grow in size until it fills the disk.
    .EXAMPLE
    Start-WindowsPerformanceRecorder -PerformanceProfile C:\my.wprp -FileMode
    Starts a WPR recording with a custom profile in file mode.
    .LINK
    https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Windows/Start-WindowsPerformanceRecorder.html
    .NOTES
    Windows only. Preserves the caller's preferences and LASTEXITCODE.
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Windows/Start-WindowsPerformanceRecorder.html')]
    param(
        [Parameter(Mandatory)]
        [Alias('Profile')]
        [ArgumentCompleter({
                param($commandName, $parameterName, $wordToComplete, $commandAst, $boundParameters)
                $module = Get-Module -Name Shmuelie.Windows
                if ($module) {
                    & $module {
                        param($word)
                        Get-WprProfileAliasCompletions -WordToComplete $word
                    } $wordToComplete
                }
            })]
        [ValidateNotNullOrEmpty()]
        [string]$PerformanceProfile,
        [switch]$FileMode
    )
    process {
        Assert-WindowsOnly -CommandName $MyInvocation.MyCommand.Name

        $resolvedProfile = Resolve-WprPerformanceProfile -PerformanceProfile $PerformanceProfile

        $arguments = @('wpr', '-start', $resolvedProfile.ProfileArgument)

        if ($FileMode) {
            $arguments += '-filemode'
        }

        if ($PSCmdlet.ShouldProcess($resolvedProfile.ShouldProcessTarget, 'Start WPR recording')) {
            try {
                Invoke-WprNative -Arguments $arguments -Operation 'start'
            }
            catch {
                $PSCmdlet.WriteError($_)
            }
        }
    }
}
