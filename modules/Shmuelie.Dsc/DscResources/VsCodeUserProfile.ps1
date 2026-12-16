<#
.SYNOPSIS
    Manages a named Visual Studio Code user data profile and its config symlinks.

.DESCRIPTION
    Class-based DSC v3 resource that ensures a named VS Code profile entry
    exists in <UserDataDir>/globalStorage/storage.json under userDataProfiles,
    creates the profile's globalStorage and snippets subdirectories, and links
    settings.json, keybindings.json, and extensions.json inside
    <UserDataDir>/profiles/<location>/ to the corresponding files in SourceDir.

    Preserves unrelated properties and existing profiles in storage.json.
    On Windows, creating symbolic links requires Developer Mode or an elevated
    session.

.PROPERTY Name
    The display name of the VS Code user data profile. This is the key property.

.PROPERTY SourceDir
    Directory containing settings.json, keybindings.json, and extensions.json
    to link into the profile directory.

.PROPERTY UserDataDir
    Optional override for the VS Code User data directory. Defaults to the
    platform's standard VS Code User directory when omitted.

.PROPERTY Location
    Optional profile folder name under <UserDataDir>/profiles/. When omitted,
    reuses the existing profile entry's location or generates a deterministic
    8-character hex identifier.

.PROPERTY Configured
    Read-only. Reports whether the profile entry, subdirectories, and all
    expected configuration symlinks are currently in sync.

.EXAMPLE
    - name: Configure Work VS Code profile
      type: Shmuelie.Dsc/VsCodeUserProfile
      properties:
        Name: Work
        SourceDir: C:\dotfiles\vscode\work
#>
[DscResource()]
class VsCodeUserProfile {
    [DscProperty(Key)]
    [string] $Name

    [DscProperty(Mandatory)]
    [string] $SourceDir

    [DscProperty()]
    [string] $UserDataDir = ''

    [DscProperty()]
    [string] $Location = ''

    [DscProperty(NotConfigurable)]
    [bool] $Configured

    hidden static [string[]] $ProfileFiles = @('settings.json', 'keybindings.json', 'extensions.json')

    hidden [void] ValidateArguments() {
        if ([string]::IsNullOrWhiteSpace($this.Name)) {
            throw [System.ArgumentException]::new('Profile Name must not be empty.', 'Name')
        }
        $null = Resolve-DscFileSystemPath -Path $this.SourceDir -Name 'SourceDir'
        if (-not [string]::IsNullOrWhiteSpace($this.Location) -and -not (Test-DscVsCodeProfileLocation -Location $this.Location)) {
            throw [System.ArgumentException]::new("Location '$($this.Location)' must be a valid single directory name.", 'Location')
        }
    }

    [VsCodeUserProfile] Get() {
        $this.ValidateArguments()
        $resolvedUserData = Resolve-DscVsCodeUserDataDir -UserDataDir $this.UserDataDir
        $storagePath = [System.IO.Path]::Combine($resolvedUserData, 'globalStorage', 'storage.json')
        $entry = Find-DscVsCodeProfileEntry -StoragePath $storagePath -Name $this.Name
        $actualLocation = if ($null -ne $entry) { $entry.Location } else { $this.Location }
        return [VsCodeUserProfile]@{
            Name        = $this.Name
            SourceDir   = $this.SourceDir
            UserDataDir = $this.UserDataDir
            Location    = $actualLocation
            Configured  = $this.Test()
        }
    }

    [bool] Test() {
        $this.ValidateArguments()
        $resolvedSource = Resolve-DscFileSystemPath -Path $this.SourceDir -Name 'SourceDir'
        if (-not (Test-Path -LiteralPath $resolvedSource -PathType Container -ErrorAction Stop)) {
            return $false
        }
        foreach ($fileName in [VsCodeUserProfile]::ProfileFiles) {
            if (-not (Test-Path -LiteralPath (Join-Path $resolvedSource $fileName) -PathType Leaf -ErrorAction Stop)) {
                return $false
            }
        }

        $resolvedUserData = Resolve-DscVsCodeUserDataDir -UserDataDir $this.UserDataDir
        $storagePath = [System.IO.Path]::Combine($resolvedUserData, 'globalStorage', 'storage.json')
        $entry = Find-DscVsCodeProfileEntry -StoragePath $storagePath -Name $this.Name
        if ($null -eq $entry -or -not (Test-DscVsCodeProfileLocation -Location $entry.Location)) {
            return $false
        }
        if (-not [string]::IsNullOrWhiteSpace($this.Location) -and
            -not [string]::Equals($entry.Location, $this.Location, [System.StringComparison]::Ordinal)) {
            return $false
        }

        $profileDir = [System.IO.Path]::Combine($resolvedUserData, 'profiles', $entry.Location)
        foreach ($requiredDir in @($profileDir, (Join-Path $profileDir 'globalStorage'), (Join-Path $profileDir 'snippets'))) {
            if (-not (Test-Path -LiteralPath $requiredDir -PathType Container -ErrorAction Stop)) {
                return $false
            }
        }

        foreach ($fileName in [VsCodeUserProfile]::ProfileFiles) {
            $linkPath = Join-Path $profileDir $fileName
            $targetPath = Join-Path $resolvedSource $fileName
            $item = Get-DscSymbolicLinkItem -Path $linkPath
            if ($null -eq $item -or $item.LinkType -ne 'SymbolicLink') {
                return $false
            }
            if (-not (Test-DscSymbolicLinkTarget -LinkPath $linkPath -ActualTarget ([string]$item.Target) -DesiredTarget $targetPath)) {
                return $false
            }
        }
        return $true
    }

    [void] Set() {
        $this.ValidateArguments()
        $resolvedSource = Resolve-DscFileSystemPath -Path $this.SourceDir -Name 'SourceDir'
        if (-not (Test-Path -LiteralPath $resolvedSource -PathType Container -ErrorAction Stop)) {
            throw [System.IO.DirectoryNotFoundException]::new("VS Code profile source directory '$($this.SourceDir)' does not exist.")
        }
        foreach ($fileName in [VsCodeUserProfile]::ProfileFiles) {
            $sourceFile = Join-Path $resolvedSource $fileName
            if (-not (Test-Path -LiteralPath $sourceFile -PathType Leaf -ErrorAction Stop)) {
                throw [System.IO.FileNotFoundException]::new("Required VS Code profile source file '$sourceFile' does not exist.", $sourceFile)
            }
        }

        $resolvedUserData = Resolve-DscVsCodeUserDataDir -UserDataDir $this.UserDataDir
        $storagePath = [System.IO.Path]::Combine($resolvedUserData, 'globalStorage', 'storage.json')
        $storageExists = Test-Path -LiteralPath $storagePath -PathType Leaf -ErrorAction Stop
        [System.Text.Json.Nodes.JsonObject]$doc = $null
        if ($storageExists) {
            $doc = Get-DscVsCodeStorageDocument -StoragePath $storagePath
        } else {
            $doc = [System.Text.Json.Nodes.JsonObject]::new()
        }

        $profilesNode = $doc['userDataProfiles']
        $storageChanged = -not $storageExists
        if ($null -eq $profilesNode) {
            $profilesNode = [System.Text.Json.Nodes.JsonArray]::new()
            $doc['userDataProfiles'] = $profilesNode
            $storageChanged = $true
        } elseif ($profilesNode -isnot [System.Text.Json.Nodes.JsonArray]) {
            throw [System.FormatException]::new("Property 'userDataProfiles' in '$storagePath' must be a JSON array.")
        }

        $matchedEntry = $null
        $usedLocations = [System.Collections.Generic.List[string]]::new()
        foreach ($item in $profilesNode) {
            if ($item -isnot [System.Text.Json.Nodes.JsonObject]) { continue }
            $itemName = $null
            $itemLoc = $null
            $hasName = ($item['name'] -is [System.Text.Json.Nodes.JsonValue]) -and $item['name'].TryGetValue[string]([ref]$itemName)
            $hasLoc = ($item['location'] -is [System.Text.Json.Nodes.JsonValue]) -and $item['location'].TryGetValue[string]([ref]$itemLoc)
            if ($hasName -and [string]::Equals($itemName, $this.Name, [System.StringComparison]::Ordinal)) {
                $matchedEntry = $item
            } elseif ($hasLoc -and -not [string]::IsNullOrWhiteSpace($itemLoc)) {
                $usedLocations.Add($itemLoc)
            }
        }

        $resolvedLocation = ''
        if ($null -ne $matchedEntry) {
            $existingLoc = $null
            $hasExistingLoc = ($matchedEntry['location'] -is [System.Text.Json.Nodes.JsonValue]) -and $matchedEntry['location'].TryGetValue[string]([ref]$existingLoc)
            if (-not [string]::IsNullOrWhiteSpace($this.Location)) {
                if ($usedLocations -contains $this.Location) {
                    throw [System.InvalidOperationException]::new("VS Code profile location '$($this.Location)' is already used by another profile.")
                }
                $resolvedLocation = $this.Location
                if (-not $hasExistingLoc -or -not [string]::Equals($existingLoc, $resolvedLocation, [System.StringComparison]::Ordinal)) {
                    $matchedEntry['location'] = [System.Text.Json.Nodes.JsonValue]::Create($resolvedLocation)
                    $storageChanged = $true
                }
            } elseif ($hasExistingLoc -and (Test-DscVsCodeProfileLocation -Location $existingLoc)) {
                $resolvedLocation = $existingLoc
            } else {
                $resolvedLocation = New-DscVsCodeProfileLocation -Name $this.Name -ExistingLocations $usedLocations.ToArray()
                $matchedEntry['location'] = [System.Text.Json.Nodes.JsonValue]::Create($resolvedLocation)
                $storageChanged = $true
            }
        } else {
            if (-not [string]::IsNullOrWhiteSpace($this.Location)) {
                if ($usedLocations -contains $this.Location) {
                    throw [System.InvalidOperationException]::new("VS Code profile location '$($this.Location)' is already used by another profile.")
                }
                $resolvedLocation = $this.Location
            } else {
                $resolvedLocation = New-DscVsCodeProfileLocation -Name $this.Name -ExistingLocations $usedLocations.ToArray()
            }
            $newEntry = [System.Text.Json.Nodes.JsonObject]::new()
            $newEntry['location'] = [System.Text.Json.Nodes.JsonValue]::Create($resolvedLocation)
            $newEntry['name'] = [System.Text.Json.Nodes.JsonValue]::Create($this.Name)
            $profilesNode.Add($newEntry)
            $storageChanged = $true
        }

        if ($storageChanged) {
            $options = [System.Text.Json.JsonSerializerOptions]@{
                WriteIndented = $true
                Encoder       = [System.Text.Encodings.Web.JavaScriptEncoder]::UnsafeRelaxedJsonEscaping
            }
            Write-DscUtf8NoBomFile -Path $storagePath -Content ($doc.ToJsonString($options) + "`n")
        }

        $profileDir = [System.IO.Path]::Combine($resolvedUserData, 'profiles', $resolvedLocation)
        foreach ($dir in @($profileDir, (Join-Path $profileDir 'globalStorage'), (Join-Path $profileDir 'snippets'))) {
            if (-not (Test-Path -LiteralPath $dir -PathType Container -ErrorAction Stop)) {
                $null = [System.IO.Directory]::CreateDirectory($dir)
            }
        }

        foreach ($fileName in [VsCodeUserProfile]::ProfileFiles) {
            $linkPath = Join-Path $profileDir $fileName
            $targetPath = Join-Path $resolvedSource $fileName
            $item = Get-DscSymbolicLinkItem -Path $linkPath
            $inSync = ($null -ne $item -and $item.LinkType -eq 'SymbolicLink' -and
                (Test-DscSymbolicLinkTarget -LinkPath $linkPath -ActualTarget ([string]$item.Target) -DesiredTarget $targetPath))
            if (-not $inSync) {
                New-DscSymbolicLink -Path $linkPath -Target $targetPath
            }
        }
    }
}
