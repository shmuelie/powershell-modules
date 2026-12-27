function Update-VsCodeExtension {
    <#
    .SYNOPSIS
        Update all installed VS Code extensions to the latest version.
    .DESCRIPTION
        Wraps VS Code extension update operations.
        If -Id is omitted, runs the bulk 'code --update-extensions' operation.
        If -Id is provided, each extension is refreshed using
        'code --install-extension' (which updates existing installs).
    .PARAMETER Id
        One or more extension IDs (publisher.name) to update explicitly.
        Alias: Name.
    .PARAMETER Profile
        Update extensions in a specific VS Code profile. Omit to use the default
        profile. Profile names must not contain cmd.exe metacharacters.
    .EXAMPLE
        Update-VsCodeExtension
        Updates all installed extensions.
    .EXAMPLE
        Update-VsCodeExtension -Profile 'Backend'
        Updates all extensions in the Backend profile.
    .EXAMPLE
        Update-VsCodeExtension -Id ms-dotnettools.csharp -Profile 'Backend'
        Updates the csharp extension in the Backend profile.
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shmuelie.github.io/powershell-modules/modules/Shmuelie.Utilities/Update-VsCodeExtension.html')]
    param(
        [Alias('Name')]
        [string[]]$Id,

        [ValidateNotNullOrEmpty()]
        [string]$Profile
    )

    if ($Id) {
        foreach ($extensionId in $Id) {
            Assert-VsCodeIdentifierArgument -Value $extensionId -ParameterName 'Id'
        }
    }

    if ($PSBoundParameters.ContainsKey('Profile')) {
        Assert-VsCodeShimArgument -Value $Profile -ParameterName 'Profile'
        if ([string]::IsNullOrWhiteSpace($Profile) -or $Profile.StartsWith('-') -or $Profile -match '[\x00-\x1f\x7f]') {
            throw [System.ArgumentException]::new('Unsafe Profile value. Use a nonempty profile name without leading hyphens or control characters.', 'Profile')
        }
    }

    $codeExe = (Get-Command code -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $didMutate = $false

    if ($Id) {
        foreach ($extensionId in $Id) {
            $target = if ($Profile) {
                "$extensionId in profile '$Profile'"
            } else {
                $extensionId
            }

            if ($PSCmdlet.ShouldProcess($target, 'code --install-extension (update)')) {
                $updateArgs = @('--install-extension', $extensionId)
                if ($Profile) { $updateArgs += '--profile', $Profile }
                & $codeExe @updateArgs 2>&1 | ForEach-Object { Write-Verbose $_ }
                if ($LASTEXITCODE -eq 0) {
                    $didMutate = $true
                }
            }
        }
    } else {
        $target = if ($Profile) { "all extensions in profile '$Profile'" } else { 'all extensions' }
        if ($PSCmdlet.ShouldProcess($target, 'code --update-extensions')) {
            $updateArgs = @('--update-extensions')
            if ($Profile) { $updateArgs += '--profile', $Profile }
            & $codeExe @updateArgs 2>&1 | ForEach-Object { Write-Verbose $_ }
            if ($LASTEXITCODE -eq 0) {
                $didMutate = $true
            }
        }
    }

    if ($didMutate) {
        Invoke-VsCodePredictorCacheInvalidation
    }
}
