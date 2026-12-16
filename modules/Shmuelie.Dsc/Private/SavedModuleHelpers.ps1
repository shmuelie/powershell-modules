function Test-DscSavedModuleFile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Directory,
        [Parameter(Mandatory)][string]$Entry,
        [ValidateSet('File', 'RootModule', 'NestedModule')]
        [string]$Kind = 'File'
    )

    if ([System.IO.Path]::IsPathRooted($Entry)) {
        Write-Verbose "Saved module entry must be relative to its module directory: '$Entry'."
        return $false
    }
    $suffixes = @('')
    if ($Kind -ne 'File') {
        $moduleExtensions = @('.psm1', '.dll', '.exe', '.cdxml', '.xaml')
        if ($Kind -eq 'NestedModule') { $moduleExtensions += '.psd1' }
        $extension = [System.IO.Path]::GetExtension($Entry)
        if (-not $extension) {
            $suffixes = $moduleExtensions
        } elseif ($extension -notin $moduleExtensions) {
            Write-Verbose "Unsupported saved module entry file: '$Entry'."
            return $false
        }
    }
    foreach ($suffix in $suffixes) {
        try {
            $file = [System.IO.Path]::GetFullPath((Join-Path $Directory "$Entry$suffix"))
        } catch [System.ArgumentException], [System.NotSupportedException] {
            Write-Verbose "Invalid saved module entry '$Entry': $_"
            return $false
        }
        $relative = [System.IO.Path]::GetRelativePath($Directory, $file)
        if ($relative -eq '..' -or $relative.StartsWith("..$([System.IO.Path]::DirectorySeparatorChar)") -or
            [System.IO.Path]::IsPathRooted($relative)) {
            Write-Verbose "Saved module entry is outside its module directory: '$Entry'."
            return $false
        }
        if (Test-Path -LiteralPath $file -PathType Leaf -ErrorAction Stop) {
            return $true
        }
    }
    Write-Verbose "Saved module entry is missing: '$Entry' in '$Directory'."
    return $false
}

function Test-DscSavedModule {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Directory,
        [Parameter(Mandatory)][string]$Name,
        [string]$Version
    )

    if (-not (Test-Path -LiteralPath $Directory -PathType Container -ErrorAction Stop)) {
        return $false
    }
    $manifestPath = Join-Path $Directory "$Name.psd1"
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf -ErrorAction Stop)) {
        return $false
    }
    try {
        $manifest = Import-PowerShellDataFile -LiteralPath $manifestPath -ErrorAction Stop
    } catch [System.InvalidOperationException] {
        Write-Verbose "Saved module manifest is not readable static data: '$manifestPath': $_"
        return $false
    }
    $manifestVersion = $null
    if ($manifest.ModuleVersion -isnot [string] -or
        -not [version]::TryParse($manifest.ModuleVersion, [ref]$manifestVersion)) {
        Write-Verbose "Saved module manifest has no valid ModuleVersion: '$manifestPath'."
        return $false
    }
    if ($Version) {
        $directoryVersion = $null
        if (-not [version]::TryParse($Version, [ref]$directoryVersion) -or
            $manifestVersion.Major -ne $directoryVersion.Major -or $manifestVersion.Minor -ne $directoryVersion.Minor -or
            [Math]::Max(0, $manifestVersion.Build) -ne [Math]::Max(0, $directoryVersion.Build) -or
            [Math]::Max(0, $manifestVersion.Revision) -ne [Math]::Max(0, $directoryVersion.Revision)) {
            Write-Verbose "Saved module manifest does not match version directory '$Version': '$manifestPath'."
            return $false
        }
    }

    $directoryPath = (Get-Item -LiteralPath $Directory -Force -ErrorAction Stop).FullName
    if ($manifest.ContainsKey('RootModule')) {
        $rootModule = $manifest.RootModule
    } else {
        $rootModule = $manifest.ModuleToProcess
    }
    if ($null -ne $rootModule) {
        if ($rootModule -isnot [string]) {
            Write-Verbose "Saved module manifest has an invalid root module value: '$manifestPath'."
            return $false
        }
        if ($rootModule.Length -gt 0 -and -not (Test-DscSavedModuleFile -Directory $directoryPath -Entry $rootModule -Kind RootModule)) {
            return $false
        }
    }
    # These are local startup files, not dependencies resolved through PSModulePath.
    foreach ($field in 'ScriptsToProcess', 'TypesToProcess', 'FormatsToProcess') {
        foreach ($entry in $manifest[$field]) {
            if ($entry -isnot [string] -or [string]::IsNullOrWhiteSpace($entry)) {
                Write-Verbose "Saved module manifest has an invalid $field entry: '$manifestPath'."
                return $false
            }
            if (-not (Test-DscSavedModuleFile -Directory $directoryPath -Entry $entry)) {
                return $false
            }
        }
    }
    foreach ($field in 'NestedModules', 'RequiredAssemblies') {
        foreach ($reference in $manifest[$field]) {
            $entry = $reference
            if ($field -eq 'NestedModules' -and $reference -is [hashtable]) {
                $entry = $reference.ModuleName
            }
            if ($entry -isnot [string] -or [string]::IsNullOrWhiteSpace($entry)) {
                Write-Verbose "Saved module manifest has an invalid $field entry: '$manifestPath'."
                return $false
            }
            # Bare dependency names remain unresolved, as with -SkipDependencyCheck.
            $localFile = $entry.IndexOfAny([char[]]'\/') -ge 0 -or
                [System.IO.Path]::GetExtension($entry) -in @('.psm1', '.psd1', '.dll', '.exe', '.cdxml', '.xaml')
            if ($localFile) {
                $kind = if ($field -eq 'NestedModules') { 'NestedModule' } else { 'File' }
                if (-not (Test-DscSavedModuleFile -Directory $directoryPath -Entry $entry -Kind $kind)) {
                    return $false
                }
            }
        }
    }
    return $true
}

function Test-DscSavedModulePresent {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Name,
        [string]$Version = ''
    )

    $modulePath = Join-Path $Path $Name
    if (-not (Test-Path -LiteralPath $modulePath -PathType Container -ErrorAction Stop)) {
        return $false
    }
    if ($Version) {
        return (Test-DscSavedModule -Directory (Join-Path $modulePath $Version) -Name $Name -Version $Version)
    }
    if (Test-DscSavedModule -Directory $modulePath -Name $Name) {
        return $true
    }
    foreach ($directory in Get-ChildItem -LiteralPath $modulePath -Directory -ErrorAction Stop) {
        if (Test-DscSavedModule -Directory $directory.FullName -Name $Name -Version $directory.Name) {
            return $true
        }
    }
    return $false
}
