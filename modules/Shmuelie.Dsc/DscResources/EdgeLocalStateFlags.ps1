<#
.SYNOPSIS
    Manages browser.enabled_labs_experiments flags in Microsoft Edge Local State.

.DESCRIPTION
    Class-based DSC v3 resource that reads an expected JSON array of experiment
    flag strings from FlagsFile and ensures browser.enabled_labs_experiments in
    LocalStatePath matches that set (case-sensitive, order-insensitive).

    Preserves all unrelated keys in Local State and writes UTF-8 without BOM.

.PROPERTY LocalStatePath
    Path to Microsoft Edge's Local State JSON file. This is the key property.

.PROPERTY FlagsFile
    Path to a JSON file containing an array of expected experiment flag strings.

.PROPERTY InSync
    Read-only. Reports whether browser.enabled_labs_experiments currently
    matches the expected set from FlagsFile.

.EXAMPLE
    - name: Configure Edge experiment flags
      type: Shmuelie.Dsc/EdgeLocalStateFlags
      properties:
        LocalStatePath: C:\Users\me\AppData\Local\Microsoft\Edge\User Data\Local State
        FlagsFile: C:\dotfiles\edge-flags.json
#>
[DscResource()]
class EdgeLocalStateFlags {
    [DscProperty(Key)]
    [string] $LocalStatePath

    [DscProperty(Mandatory)]
    [string] $FlagsFile

    [DscProperty(NotConfigurable)]
    [bool] $InSync

    [EdgeLocalStateFlags] Get() {
        return [EdgeLocalStateFlags]@{
            LocalStatePath = $this.LocalStatePath
            FlagsFile      = $this.FlagsFile
            InSync         = $this.Test()
        }
    }

    [bool] Test() {
        $resolvedLocalState = Resolve-DscFileSystemPath -Path $this.LocalStatePath -Name 'LocalStatePath'
        $expected = Get-DscEdgeExpectedFlags -Path $this.FlagsFile
        if ($null -eq $expected) {
            return $false
        }
        $doc = Get-DscEdgeLocalStateDocument -Path $resolvedLocalState
        if ($null -eq $doc) {
            return $false
        }
        $browser = $doc['browser']
        if ($null -eq $browser -or $browser -isnot [System.Text.Json.Nodes.JsonObject]) {
            return $false
        }
        $experiments = $browser['enabled_labs_experiments']
        if ($null -eq $experiments -or $experiments -isnot [System.Text.Json.Nodes.JsonArray]) {
            return $false
        }
        $actual = [System.Collections.Generic.List[string]]::new()
        foreach ($item in ([System.Text.Json.Nodes.JsonArray]$experiments)) {
            $val = $null
            if ($item -isnot [System.Text.Json.Nodes.JsonValue] -or -not $item.TryGetValue[string]([ref]$val)) {
                return $false
            }
            $actual.Add($val)
        }
        return (Test-DscEdgeFlagSetEqual -Actual $actual.ToArray() -Expected $expected)
    }

    [void] Set() {
        $resolvedLocalState = Resolve-DscFileSystemPath -Path $this.LocalStatePath -Name 'LocalStatePath'
        $resolvedFlags = Resolve-DscFileSystemPath -Path $this.FlagsFile -Name 'FlagsFile'
        $expected = Get-DscEdgeExpectedFlags -Path $resolvedFlags
        if ($null -eq $expected) {
            throw [System.IO.FileNotFoundException]::new("Edge flags file '$($this.FlagsFile)' does not exist.", $resolvedFlags)
        }
        if ($this.Test()) {
            return
        }

        [System.Text.Json.Nodes.JsonObject]$doc = $null
        if (Test-Path -LiteralPath $resolvedLocalState -PathType Leaf -ErrorAction Stop) {
            $doc = Get-DscEdgeLocalStateDocument -Path $resolvedLocalState
        } else {
            $doc = [System.Text.Json.Nodes.JsonObject]::new()
        }

        [System.Text.Json.Nodes.JsonObject]$browser = $null
        $existingBrowser = $doc['browser']
        if ($null -eq $existingBrowser) {
            $browser = [System.Text.Json.Nodes.JsonObject]::new()
            $doc['browser'] = $browser
        } elseif ($existingBrowser -is [System.Text.Json.Nodes.JsonObject]) {
            $browser = [System.Text.Json.Nodes.JsonObject]$existingBrowser
        } else {
            throw [System.FormatException]::new("Property 'browser' in '$($this.LocalStatePath)' must be a JSON object.")
        }

        $flagsArray = [System.Text.Json.Nodes.JsonArray]::new()
        foreach ($flag in $expected) {
            $flagsArray.Add([System.Text.Json.Nodes.JsonValue]::Create($flag)) | Out-Null
        }
        $browser['enabled_labs_experiments'] = $flagsArray

        $options = [System.Text.Json.JsonSerializerOptions]@{
            WriteIndented = $false
            Encoder       = [System.Text.Encodings.Web.JavaScriptEncoder]::UnsafeRelaxedJsonEscaping
        }
        Write-DscUtf8NoBomFile -Path $resolvedLocalState -Content $doc.ToJsonString($options)
    }
}
