function Stop-WindowsPerformanceRecorder {
    <#
    .SYNOPSIS
    Stops WPR recording and merges all the recording into the given file
    .DESCRIPTION
    Stops the active WPR recording session and merges all captured data into the specified ETL file.
    Invocation failures and nonzero exit codes produce PowerShell errors
    independently of the native-error preference. Use -ErrorAction Stop to
    catch them. Native output is returned only on success.
    .PARAMETER File
    Required nonblank event trace log (ETL) output filename.
    .EXAMPLE
    Stop-WindowsPerformanceRecorder -File C:\trace.etl
    Stops the recording and saves the trace to C:\trace.etl.
    .NOTES
    Windows only. Preserves the caller's preferences and LASTEXITCODE.
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Windows/Stop-WindowsPerformanceRecorder.html')]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrWhiteSpace()]
        [string]$File
    )
    process {
        Assert-WindowsOnly -CommandName $MyInvocation.MyCommand.Name

        if ($PSCmdlet.ShouldProcess($File, 'Stop WPR recording')) {
            try {
                Invoke-WprNative -Arguments @('wpr', '-stop', $File) -Operation 'stop'
            }
            catch {
                $PSCmdlet.WriteError($_)
            }
        }
    }
}
