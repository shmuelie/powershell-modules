<#
.SYNOPSIS
    Serializes a JSON file as a compressed String value in the Windows registry.

.DESCRIPTION
    Class-based DSC v3 resource that reads JsonFile, compresses it while
    preserving single-element JSON arrays and full nesting depth, and writes it
    as a String registry value at KeyPath\ValueName (creating missing keys).

.PROPERTY KeyPath
    PowerShell registry path (for example, HKCU:\Software\Example). Part of the
    composite key.

.PROPERTY ValueName
    Registry value name under KeyPath. Part of the composite key.

.PROPERTY JsonFile
    Path to the source JSON file.

.PROPERTY InSync
    Read-only. Reports whether the registry value currently equals the
    compressed JSON from JsonFile.

.EXAMPLE
    - name: Configure taskbar layout JSON
      type: Shmuelie.Dsc/RegistryJsonString
      properties:
        KeyPath: HKCU:\Software\Policies\Microsoft\Windows\Explorer
        ValueName: StartLayout
        JsonFile: C:\dotfiles\start-layout.json
#>
[DscResource()]
class RegistryJsonString {
    [DscProperty(Key)]
    [string] $KeyPath

    [DscProperty(Key)]
    [string] $ValueName

    [DscProperty(Mandatory)]
    [string] $JsonFile

    [DscProperty(NotConfigurable)]
    [bool] $InSync

    [RegistryJsonString] Get() {
        return [RegistryJsonString]@{
            KeyPath   = $this.KeyPath
            ValueName = $this.ValueName
            JsonFile  = $this.JsonFile
            InSync    = $this.Test()
        }
    }

    [bool] Test() {
        Assert-DscWindowsPlatform -ResourceName 'RegistryJsonString'
        Assert-DscRegistryArguments -KeyPath $this.KeyPath -ValueName $this.ValueName
        $resolvedFile = Resolve-DscFileSystemPath -Path $this.JsonFile -Name 'JsonFile'
        if (-not (Test-Path -LiteralPath $resolvedFile -PathType Leaf -ErrorAction Stop)) {
            return $false
        }
        $expected = ConvertTo-DscCompressedJson -Path $resolvedFile
        $actual = Get-DscRegistryStringValue -KeyPath $this.KeyPath -ValueName $this.ValueName
        if ($null -eq $actual) {
            return $false
        }
        return [string]::Equals($actual, $expected, [System.StringComparison]::Ordinal)
    }

    [void] Set() {
        Assert-DscWindowsPlatform -ResourceName 'RegistryJsonString'
        Assert-DscRegistryArguments -KeyPath $this.KeyPath -ValueName $this.ValueName
        if ($this.Test()) {
            return
        }
        $expected = ConvertTo-DscCompressedJson -Path $this.JsonFile
        Set-DscRegistryStringValue -KeyPath $this.KeyPath -ValueName $this.ValueName -Value $expected
    }
}
