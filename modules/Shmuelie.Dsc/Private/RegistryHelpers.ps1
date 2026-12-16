function Assert-DscRegistryArguments {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)]
            [AllowEmptyString()]
            [string]$KeyPath,

            [Parameter(Mandatory)]
            [AllowEmptyString()]
            [string]$ValueName
        )

        if ([string]::IsNullOrWhiteSpace($KeyPath)) {
            throw [System.ArgumentException]::new('KeyPath must not be empty.', 'KeyPath')
        }
        if ([string]::IsNullOrWhiteSpace($ValueName)) {
            throw [System.ArgumentException]::new('ValueName must not be empty.', 'ValueName')
        }
}

function Get-DscRegistryStringValue {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)]
            [string]$KeyPath,

            [Parameter(Mandatory)]
            [string]$ValueName
        )

        Assert-DscWindowsPlatform -ResourceName 'RegistryJsonString'
        if (-not (Test-Path -LiteralPath $KeyPath -ErrorAction Stop)) {
            return $null
        }
        $item = Get-ItemProperty -LiteralPath $KeyPath -Name $ValueName -ErrorAction SilentlyContinue
        if ($null -eq $item) {
            return $null
        }
        $prop = $item.PSObject.Properties[$ValueName]
        if ($null -eq $prop -or $prop.Value -isnot [string]) {
            return $null
        }
        return [string]$prop.Value
}

function Set-DscRegistryStringValue {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)]
            [string]$KeyPath,

            [Parameter(Mandatory)]
            [string]$ValueName,

            [Parameter(Mandatory)]
            [string]$Value
        )

        Assert-DscWindowsPlatform -ResourceName 'RegistryJsonString'
        if (-not (Test-Path -LiteralPath $KeyPath -ErrorAction Stop)) {
            New-Item -Path $KeyPath -Force -ErrorAction Stop | Out-Null
        }
        Set-ItemProperty -LiteralPath $KeyPath -Name $ValueName -Value $Value -Type String -ErrorAction Stop
}
