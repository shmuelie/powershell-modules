function Test-VsCodeShimArgument {
    param([AllowEmptyString()][string]$Value)

    return [bool]($Value -and $Value -notmatch '[<>&|%!^`"()]')
}

function Assert-VsCodeShimArgument {
    param(
        [AllowEmptyString()]
        [string]$Value,

        [Parameter(Mandatory)]
        [string]$ParameterName
    )

    if (-not (Test-VsCodeShimArgument $Value)) {
        throw [System.ArgumentException]::new(
            "Unsafe $ParameterName value. Values passed to the code CLI must not contain cmd.exe metacharacters.",
            $ParameterName)
    }
}

function Assert-VsCodeIdentifierArgument {
    param(
        [AllowEmptyString()]
        [string]$Value,

        [Parameter(Mandatory)]
        [string]$ParameterName
    )

    if (-not (Test-VsCodeShimArgument $Value) -or $Value -notmatch '^[A-Za-z0-9][A-Za-z0-9._@-]*$') {
        throw [System.ArgumentException]::new(
            "Unsafe $ParameterName value. Values passed to the code CLI must use an allow-listed identifier format and must not contain cmd.exe metacharacters.",
            $ParameterName)
    }
}

function Assert-VsCodeExtensionInstallArgument {
    param([AllowEmptyString()][string]$Value)

    if ($Value -match '(?i)\.vsix$' -or
        $Value -match '[\\/]' -or
        $Value -match '^[A-Za-z]:') {
        Assert-VsCodeShimArgument -Value $Value -ParameterName 'InstallExtension'
        return
    }

    Assert-VsCodeIdentifierArgument -Value $Value -ParameterName 'InstallExtension'
}

function Assert-VsCodeGotoArgument {
    param([AllowEmptyString()][string]$Value)

    Assert-VsCodeShimArgument -Value $Value -ParameterName 'Goto'
    if ($Value -notmatch '^.+:\d+(?::\d+)?$') {
        throw [System.ArgumentException]::new(
            "Unsafe Goto value. Use file:line[:character] and avoid cmd.exe metacharacters.",
            'Goto')
    }
}

function Get-VsCodeStorageJsonPath {
    if ($IsWindows) {
        $appData = if ($env:APPDATA) {
            $env:APPDATA
        } else {
            [Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)
        }

        if ($appData) {
            return Join-Path $appData 'Code\User\globalStorage\storage.json'
        }

        return $null
    }

    $home = if ($env:HOME) { $env:HOME } else { [Environment]::GetFolderPath([Environment+SpecialFolder]::UserProfile) }
    if (-not $home) {
        return $null
    }

    if ($IsMacOS) {
        return Join-Path $home 'Library/Application Support/Code/User/globalStorage/storage.json'
    }

    $configRoot = if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else { Join-Path $home '.config' }
    return Join-Path $configRoot 'Code/User/globalStorage/storage.json'
}

function Get-VsCodeProfileNames {
    try {
        $storageFile = Get-VsCodeStorageJsonPath
        if (-not $storageFile -or -not (Test-Path -LiteralPath $storageFile)) {
            return @()
        }

        $storage = Get-Content -LiteralPath $storageFile -Raw | ConvertFrom-Json
        if ($null -eq $storage -or $null -eq $storage.userDataProfiles) {
            return @()
        }

        $profilesNode = $storage.userDataProfiles
        $profiles = if ($profilesNode -is [array]) {
            $profilesNode
        } elseif ($profilesNode.PSObject.Properties.Name -contains 'profiles' -and $profilesNode.profiles -is [array]) {
            $profilesNode.profiles
        } else {
            @()
        }

        return @(
            $profiles |
                ForEach-Object { $_.name } |
                Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
                Sort-Object -Unique
        )
    } catch {
        return @()
    }
}

function Invoke-VsCodePredictorCacheInvalidation {
    $predictorType = 'VsCodePredictor.VsCodeCommandPredictor' -as [type]
    if ($null -eq $predictorType) {
        return
    }

    $invalidateMethod = $predictorType.GetMethod('InvalidateCache', [Type]::EmptyTypes)
    if ($null -eq $invalidateMethod) {
        return
    }

    $predictorType::InvalidateCache()
}
