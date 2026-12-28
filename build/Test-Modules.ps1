[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path $PSScriptRoot -Parent
$modules = @('Shmuelie.Git', 'Shmuelie.Copilot', 'Shmuelie.Node', 'Shmuelie.DotNet', 'Shmuelie.Utilities', 'Shmuelie.Dsc', 'Shmuelie.VisualStudio', 'Shmuelie.Windows', 'Shmuelie.WinRT', 'Shmuelie.PackageManagement', 'Shmuelie.DevTunnel', 'Shmuelie.Tui', 'Shmuelie.Tui.Spectre')

$buildScript = Join-Path $PSScriptRoot 'Build-Module.ps1'
$artifactsRoot = Join-Path $repoRoot 'artifacts'
New-Item -Path $artifactsRoot -ItemType Directory -Force | Out-Null
$stalePredictorBuild = Join-Path $artifactsRoot '.predictor-build'
if (Test-Path -LiteralPath $stalePredictorBuild) {
    Remove-Item -LiteralPath $stalePredictorBuild -Recurse -Force
}

$stagedModules = @($modules | ForEach-Object -ThrottleLimit 4 -Parallel {
    $ErrorActionPreference = 'Stop'
    $module = $_
    Write-Information "Building $module" -InformationAction Continue
    # Isolate each parallel build in its own child pwsh process so per-build
    # TEMP/TMP/NUGET_SCRATCH overrides in Build-Module.ps1 never race across
    # concurrent runspaces.
    $buildOut = & pwsh -NoProfile -NonInteractive -File $using:buildScript -Module $module 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "Build-Module.ps1 failed for $module (exit $LASTEXITCODE):`n$($buildOut -join [System.Environment]::NewLine)"
    }
    $sourceManifest = Import-PowerShellDataFile -LiteralPath (Join-Path $using:repoRoot 'modules' $module "$module.psd1")
    $stagedPath = Join-Path $using:artifactsRoot $module $sourceManifest.ModuleVersion
    if (-not (Test-Path -LiteralPath $stagedPath -PathType Container)) {
        throw "Expected staged module directory '$stagedPath' for $module."
    }

    # Verify assembled class-based DSC resources are exposed via `using module`
    # on the staged artifact.
    $manifestData = Import-PowerShellDataFile -LiteralPath (Join-Path $stagedPath "$module.psd1")
    $dscResources = @($manifestData.DscResourcesToExport | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($dscResources.Count -gt 0) {
        $stagedManifest = Join-Path $stagedPath "$module.psd1"
        $escapedManifest = $stagedManifest.Replace("'", "''")
        $typeChecks = ($dscResources | ForEach-Object { "if (`$null -eq ('$_' -as [type])) { throw 'DSC resource class not exposed by using module: $_' }" }) -join "`n"
        $probeScript = "using module '$escapedManifest'`n`$ErrorActionPreference = 'Stop'`n$typeChecks"
        $probeOut = & pwsh -NoProfile -NonInteractive -Command $probeScript 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Staged DSC resource visibility check failed for ${module}:`n$($probeOut -join [System.Environment]::NewLine)"
        }
    }
    Get-Item -LiteralPath $stagedPath
})
if ($stagedModules.Count -ne $modules.Count) {
    throw "Expected $($modules.Count) built modules, got $($stagedModules.Count)."
}

# ---------------------------------------------------------------------------
# Module layout validation: one file per exported function under Public/,
# private helpers under Private/, per-resource classes under DscResources/,
# and thin .psm1 loaders with no inline command implementations.
# ---------------------------------------------------------------------------
foreach ($module in $modules) {
    $moduleDir = Join-Path $repoRoot 'modules' $module
    $manifestData = Import-PowerShellDataFile -LiteralPath (Join-Path $moduleDir "$module.psd1")
    $exportedFunctions = @($manifestData.FunctionsToExport | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $exportedDscResources = @($manifestData.DscResourcesToExport | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })

    $rootScripts = @(Get-ChildItem -LiteralPath $moduleDir -Filter '*.ps1' -File)
    if ($rootScripts.Count -gt 0) {
        throw "Module $module has root-level .ps1 files ($($rootScripts.Name -join ', ')); place commands in Public/ and helpers in Private/."
    }

    $psm1Path = Join-Path $moduleDir "$module.psm1"
    $tokens = $null
    $parseErrors = $null
    $psm1Ast = [System.Management.Automation.Language.Parser]::ParseFile($psm1Path, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) {
        throw "Parse errors in modules/$module/$module.psm1: $($parseErrors.Message -join '; ')"
    }
    $inlineFunctions = @($psm1Ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] })
    if ($inlineFunctions.Count -gt 0) {
        throw "Module $module defines inline functions in $module.psm1 ($($inlineFunctions.Name -join ', ')); keep .psm1 as a thin loader and move functions to Public/ or Private/."
    }
    $inlineTypes = @($psm1Ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.TypeDefinitionAst] })
    if ($inlineTypes.Count -gt 0) {
        throw "Module $module defines inline types in $module.psm1 ($($inlineTypes.Name -join ', ')); move classes to DscResources/ or Classes/."
    }

    $publicDir = Join-Path $moduleDir 'Public'
    $publicFiles = if (Test-Path -LiteralPath $publicDir -PathType Container) {
        @(Get-ChildItem -LiteralPath $publicDir -Filter '*.ps1' -File)
    } else {
        @()
    }
    if ($exportedFunctions.Count -gt 0 -and $publicFiles.Count -eq 0) {
        throw "Module $module exports functions ($($exportedFunctions -join ', ')) but has no Public/*.ps1 files."
    }
    $publicBaseNames = @($publicFiles | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_.Name) })
    foreach ($fn in $exportedFunctions) {
        if ($fn -notin $publicBaseNames) {
            throw "Module $module exports '$fn' but is missing modules/$module/Public/$fn.ps1."
        }
    }
    foreach ($file in $publicFiles) {
        $expectedName = [System.IO.Path]::GetFileNameWithoutExtension($file.Name)
        if ($expectedName -notin $exportedFunctions) {
            throw "modules/$module/Public/$($file.Name) is not listed in FunctionsToExport."
        }
        $fileTokens = $null
        $fileErrors = $null
        $fileAst = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$fileTokens, [ref]$fileErrors)
        if ($fileErrors.Count -gt 0) {
            throw "Parse errors in modules/$module/Public/$($file.Name): $($fileErrors.Message -join '; ')"
        }
        $defs = @($fileAst.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] })
        if ($defs.Count -ne 1 -or $defs[0].Name -cne $expectedName) {
            throw "modules/$module/Public/$($file.Name) must define exactly one top-level function named '$expectedName' (found: $($defs.Name -join ', '))."
        }
    }

    $privateDir = Join-Path $moduleDir 'Private'
    if (Test-Path -LiteralPath $privateDir -PathType Container) {
        foreach ($file in @(Get-ChildItem -LiteralPath $privateDir -Filter '*.ps1' -File -Recurse)) {
            $fileTokens = $null
            $fileErrors = $null
            $fileAst = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$fileTokens, [ref]$fileErrors)
            if ($fileErrors.Count -gt 0) {
                throw "Parse errors in modules/$module/Private/$($file.Name): $($fileErrors.Message -join '; ')"
            }
            $leaked = @($fileAst.EndBlock.Statements |
                Where-Object { $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -in $exportedFunctions })
            if ($leaked.Count -gt 0) {
                throw "modules/$module/Private/$($file.Name) defines exported function(s) ($($leaked.Name -join ', ')); move them to Public/."
            }
            $dscTypes = @($fileAst.EndBlock.Statements |
                Where-Object {
                    $_ -is [System.Management.Automation.Language.TypeDefinitionAst] -and
                    @($_.Attributes | Where-Object { $_.TypeName.Name -eq 'DscResource' }).Count -gt 0
                })
            if ($dscTypes.Count -gt 0) {
                throw "modules/$module/Private/$($file.Name) defines [DscResource()] class(es) ($($dscTypes.Name -join ', ')); move them to DscResources/."
            }
        }
    }

    $dscDir = Join-Path $moduleDir 'DscResources'
    $dscFiles = if (Test-Path -LiteralPath $dscDir -PathType Container) {
        @(Get-ChildItem -LiteralPath $dscDir -Filter '*.ps1' -File)
    } else {
        @()
    }
    if ($exportedDscResources.Count -gt 0) {
        $dscBaseNames = @($dscFiles | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_.Name) })
        foreach ($res in $exportedDscResources) {
            if ($res -notin $dscBaseNames) {
                throw "Module $module exports DSC resource '$res' but is missing modules/$module/DscResources/$res.ps1."
            }
        }
        foreach ($file in $dscFiles) {
            $expectedName = [System.IO.Path]::GetFileNameWithoutExtension($file.Name)
            if ($expectedName -notin $exportedDscResources) {
                throw "modules/$module/DscResources/$($file.Name) is not listed in DscResourcesToExport."
            }
            $fileTokens = $null
            $fileErrors = $null
            $fileAst = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$fileTokens, [ref]$fileErrors)
            if ($fileErrors.Count -gt 0) {
                throw "Parse errors in modules/$module/DscResources/$($file.Name): $($fileErrors.Message -join '; ')"
            }
            $dscTypes = @($fileAst.EndBlock.Statements | Where-Object {
                $_ -is [System.Management.Automation.Language.TypeDefinitionAst] -and
                @($_.Attributes | Where-Object { $_.TypeName.Name -eq 'DscResource' }).Count -gt 0
            })
            $funcs = @($fileAst.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] })
            if ($dscTypes.Count -ne 1 -or $dscTypes[0].Name -cne $expectedName -or $funcs.Count -gt 0) {
                throw "modules/$module/DscResources/$($file.Name) must define exactly one top-level [DscResource()] class named '$expectedName' and no top-level functions."
            }
        }
    } elseif ($dscFiles.Count -gt 0) {
        throw "Module $module has DscResources/*.ps1 files but DscResourcesToExport is empty."
    }
}

# ---------------------------------------------------------------------------
# Documentation checks: DocFX Markdown-only site with the expected pages,
# build-time cmdlet reference generation + HelpUri validation, and no broken
# local links.
# ---------------------------------------------------------------------------
$docsRoot = Join-Path $repoRoot 'docs'
$docsSitePattern = '^_site(?:[/\\]|$)'
foreach ($docFile in @('index.md', 'installation.md', 'contributing.md', 'docfx.json', 'toc.yml')) {
    if (-not (Test-Path (Join-Path $docsRoot $docFile))) {
        throw "Missing documentation site file: docs/$docFile"
    }
}
$modulesDocsRoot = Join-Path $docsRoot 'modules'
foreach ($moduleDocFile in @('index.md', 'toc.yml')) {
    if (-not (Test-Path (Join-Path $modulesDocsRoot $moduleDocFile))) {
        throw "Missing documentation site file: docs/modules/$moduleDocFile"
    }
}
if (-not (Test-Path (Join-Path $repoRoot '.config' 'dotnet-tools.json'))) {
    throw 'Missing .config/dotnet-tools.json tool manifest for DocFX.'
}

& (Join-Path $PSScriptRoot 'Build-CmdletDocs.ps1') -OutputRoot $modulesDocsRoot

$htmlDocFiles = @(Get-ChildItem -LiteralPath $docsRoot -Filter '*.html' -File -Recurse -ErrorAction SilentlyContinue |
    Where-Object {
        [System.IO.Path]::GetRelativePath($docsRoot, $_.FullName) -notmatch $docsSitePattern
    })
if ($htmlDocFiles.Count -gt 0) {
    throw 'Documentation must be authored in Markdown; remove HTML files from docs/.'
}

$modulesTocContent = Get-Content -LiteralPath (Join-Path $modulesDocsRoot 'toc.yml') -Raw
foreach ($module in $modules) {
    $moduleDocPath = Join-Path $modulesDocsRoot "$module.md"
    if (-not (Test-Path -LiteralPath $moduleDocPath -PathType Leaf)) {
        throw "Missing per-module documentation page: docs/modules/$module.md"
    }
    if ($modulesTocContent -notmatch "(?m)^\s*href:\s*$([regex]::Escape("$module.md"))\s*$") {
        throw "Module documentation page docs/modules/$module.md is missing from docs/modules/toc.yml."
    }
    if ($modulesTocContent -notmatch "(?m)^\s*href:\s*$([regex]::Escape("$module/toc.yml"))\s*$") {
        throw "Cmdlet reference TOC docs/modules/$module/toc.yml is missing from docs/modules/toc.yml."
    }
}

$markdownFiles = @()
$markdownFiles += Get-Item (Join-Path $repoRoot 'README.md')
$generatedDirPattern = '(?:^|[/\\])(?:\.nuget|bin|obj)(?:[/\\]|$)'
$markdownFiles += Get-ChildItem (Join-Path $repoRoot 'modules') -Recurse -Filter '*.md' -File |
    Where-Object {
        [System.IO.Path]::GetRelativePath((Join-Path $repoRoot 'modules'), $_.FullName) -notmatch $generatedDirPattern
    }
$markdownFiles += Get-ChildItem -LiteralPath $docsRoot -Filter '*.md' -File -Recurse |
    Where-Object {
        [System.IO.Path]::GetRelativePath($docsRoot, $_.FullName) -notmatch $docsSitePattern
    }
foreach ($markdown in $markdownFiles) {
    $content = Get-Content $markdown.FullName -Raw
    foreach ($match in [regex]::Matches($content, '\[[^\]]*\]\(([^)]+)\)')) {
        $target = $match.Groups[1].Value.Trim()
        if ($target -match '^(?:https?:|mailto:|#)') { continue }
        $localPath = ($target -split '#', 2)[0]
        if ($localPath -and -not (Test-Path (Join-Path $markdown.DirectoryName $localPath))) {
            throw "Broken local link in $($markdown.FullName): $target"
        }
    }
}

# ---------------------------------------------------------------------------
# Version consistency and per-module changelog: each module README header must
# match its manifest, each module must ship its own CHANGELOG.md, and every
# changelog (module + repository) must carry an [Unreleased] section so content
# changes land there instead of forcing a version bump between releases.
# ---------------------------------------------------------------------------
foreach ($module in $modules) {
    $moduleDir = Join-Path $repoRoot 'modules' $module
    $moduleChangelog = Join-Path $moduleDir 'CHANGELOG.md'
    if (-not (Test-Path $moduleChangelog)) {
        throw "Each module must have its own CHANGELOG.md: missing modules/$module/CHANGELOG.md"
    }
    if ((Get-Content $moduleChangelog -Raw) -notmatch '(?m)^##\s*\[Unreleased\]') {
        throw "Changelog is missing an [Unreleased] section: modules/$module/CHANGELOG.md"
    }
    $manifest = Test-ModuleManifest (Join-Path $moduleDir "$module.psd1")
    if ($manifest.ExportedAliases.Count -gt 0) {
        throw "Public modules must not export command aliases: $module exports $($manifest.ExportedAliases.Keys -join ', ')."
    }
    $readme = Get-Content (Join-Path $moduleDir 'README.md') -Raw
    if ($readme -notmatch '\*\*Version:\*\*\s+([0-9]+\.[0-9]+\.[0-9]+)') {
        throw "Missing README version for $module."
    }
    if ($Matches[1] -ne "$($manifest.Version)") {
        throw "README version mismatch for ${module}: README $($Matches[1]), manifest $($manifest.Version)."
    }
    $moduleDoc = Get-Content -LiteralPath (Join-Path $modulesDocsRoot "$module.md") -Raw
    if ($moduleDoc -notmatch '\*\*Version:\*\*\s+([0-9]+\.[0-9]+\.[0-9]+)') {
        throw "Missing docs page version for $module in docs/modules/$module.md."
    }
    if ($Matches[1] -ne "$($manifest.Version)") {
        throw "Docs page version mismatch for ${module}: docs/modules/$module.md $($Matches[1]), manifest $($manifest.Version)."
    }
}

if ((Get-Content (Join-Path $repoRoot 'CHANGELOG.md') -Raw) -notmatch '(?m)^##\s*\[Unreleased\]') {
    throw 'Repository CHANGELOG.md is missing an [Unreleased] section.'
}
