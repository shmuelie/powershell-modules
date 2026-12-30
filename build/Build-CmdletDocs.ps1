<#
.SYNOPSIS
    Generate DocFX Markdown cmdlet reference pages and per-module TOCs from
    module manifests, PowerShell AST/comment-based help, and MAML XML help.
.DESCRIPTION
    Cross-platform build-time generator for the repository's DocFX site.
    Inspects PowerShell function files via the language parser AST (without
    importing modules) and compiled cmdlets via their MAML XML help files
    (without loading Windows-only WinRT assemblies), so it runs identically on
    Windows, Linux, and macOS.
.PARAMETER OutputRoot
    Root directory under which per-module reference folders (<Module>/) are
    written. Defaults to docs/modules.
.PARAMETER Module
    Optional subset of catalog module names to generate. Defaults to all 10
    catalog modules.
.PARAMETER BaseUrl
    Published DocFX base URL used to verify canonical HelpUri values.
#>
[CmdletBinding()]
param(
    [string]$OutputRoot,
    [string[]]$Module,
    [string]$BaseUrl = 'https://shmuelie.github.io/powershell-modules'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [System.IO.Path]::GetDirectoryName($PSScriptRoot)
$catalogModules = @(
    'Shmuelie.Git', 'Shmuelie.GitHub', 'Shmuelie.Copilot', 'Shmuelie.Node', 'Shmuelie.DotNet',
    'Shmuelie.Utilities', 'Shmuelie.Dsc', 'Shmuelie.VisualStudio',
    'Shmuelie.Windows', 'Shmuelie.WinRT', 'Shmuelie.MicrosoftStore', 'Shmuelie.PackageManagement', 'Shmuelie.DevTunnel', 'Shmuelie.Tui', 'Shmuelie.Tui.Spectre'
)
$targetModules = if ($Module -and $Module.Count -gt 0) { @($Module) } else { $catalogModules }
$docsModulesRoot = if ($OutputRoot) { $OutputRoot } else { Join-Path $repoRoot 'docs' 'modules' }
$cleanBaseUrl = $BaseUrl.TrimEnd('/')

function ConvertTo-YamlDoubleQuoted {
    param([AllowEmptyString()][string]$Value)
    $singleLine = (($Value -replace '\r?\n', ' ') -replace '\s+', ' ').Trim()
    $escaped = $singleLine.Replace('\', '\\').Replace('"', '\"')
    return "`"$escaped`""
}

function ConvertTo-MarkdownTableCell {
    param([AllowEmptyString()][string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return '' }
    return (($Value -replace '\r?\n', ' ') -replace '\|', '\|').Trim()
}

function Format-HelpTextBlock {
    param([AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    $lines = @($Text -split '\r?\n')
    $nonEmpty = @($lines | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($nonEmpty.Count -eq 0) { return '' }
    $minIndent = ($nonEmpty | ForEach-Object {
        if ($_ -match '^([ \t]*)') { $Matches[1].Length } else { 0 }
    } | Measure-Object -Minimum).Minimum
    $dedented = foreach ($line in $lines) {
        if ([string]::IsNullOrWhiteSpace($line)) {
            ''
        } elseif ($line.Length -ge $minIndent) {
            $line.Substring($minIndent).TrimEnd()
        } else {
            $line.TrimEnd()
        }
    }
    return ($dedented -join "`n").Trim()
}

function Get-AttributeNamedArgValue {
    param(
        [Parameter(Mandatory)][System.Management.Automation.Language.AttributeAst]$Attribute,
        [Parameter(Mandatory)][string]$ArgumentName
    )
    foreach ($arg in $Attribute.NamedArguments) {
        if ($arg.ArgumentName -ieq $ArgumentName) {
            if ($arg.ExpressionOmitted) { return $true }
            if ($arg.Argument -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
                return $arg.Argument.Value
            }
            if ($arg.Argument -is [System.Management.Automation.Language.ConstantExpressionAst]) {
                return $arg.Argument.Value
            }
            if ($arg.Argument -is [System.Management.Automation.Language.VariableExpressionAst]) {
                $varName = $arg.Argument.VariablePath.UserPath
                if ($varName -ieq 'true') { return $true }
                if ($varName -ieq 'false') { return $false }
            }
            return $arg.Argument.Extent.Text
        }
    }
    return $null
}

function Get-ScriptCommandDoc {
    param(
        [Parameter(Mandatory)][string]$ModuleName,
        [Parameter(Mandatory)][string]$CommandName,
        [Parameter(Mandatory)][string]$FilePath,
        [Parameter(Mandatory)][string]$ExpectedHelpUri
    )

    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($FilePath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) {
        throw "Parse errors in '$FilePath': $($parseErrors.Message -join '; ')"
    }
    $fnAst = $ast.EndBlock.Statements |
        Where-Object { $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -ceq $CommandName } |
        Select-Object -First 1
    if (-not $fnAst) {
        throw "Function '$CommandName' not found in '$FilePath'."
    }

    $help = $fnAst.GetHelpContent()
    $paramBlock = $fnAst.Body.ParamBlock
    $cbAttr = if ($paramBlock) {
        $paramBlock.Attributes | Where-Object { $_.TypeName.Name -eq 'CmdletBinding' } | Select-Object -First 1
    } else { $null }

    $helpUri = if ($cbAttr) { Get-AttributeNamedArgValue -Attribute $cbAttr -ArgumentName 'HelpUri' } else { $null }
    if ($helpUri -cne $ExpectedHelpUri) {
        throw "HelpUri mismatch on $ModuleName\$CommandName`: expected '$ExpectedHelpUri', found '$helpUri'."
    }

    $supportsShouldProcess = [bool]($cbAttr -and (Get-AttributeNamedArgValue -Attribute $cbAttr -ArgumentName 'SupportsShouldProcess'))
    $defaultParamSet = if ($cbAttr) { [string](Get-AttributeNamedArgValue -Attribute $cbAttr -ArgumentName 'DefaultParameterSetName') } else { '' }

    $outputTypes = [System.Collections.Generic.List[string]]::new()
    if ($paramBlock) {
        foreach ($attr in @($paramBlock.Attributes | Where-Object { $_.TypeName.Name -eq 'OutputType' })) {
            foreach ($posArg in $attr.PositionalArguments) {
                $val = if ($posArg -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
                    $posArg.Value
                } elseif ($posArg -is [System.Management.Automation.Language.TypeExpressionAst]) {
                    $posArg.TypeName.FullName
                } else {
                    $posArg.Extent.Text.Trim('[', ']', "'", '"')
                }
                if (-not [string]::IsNullOrWhiteSpace($val) -and -not $outputTypes.Contains($val)) {
                    $outputTypes.Add($val)
                }
            }
        }
    }

    $paramHelpMap = @{}
    if ($help -and $help.Parameters) {
        foreach ($key in $help.Parameters.Keys) {
            $paramHelpMap[$key.ToUpperInvariant()] = Format-HelpTextBlock -Text $help.Parameters[$key]
        }
    }

    $parameters = [System.Collections.Generic.List[object]]::new()
    $parameterSets = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    if ($paramBlock -and $paramBlock.Parameters) {
        foreach ($paramAst in $paramBlock.Parameters) {
            $pName = $paramAst.Name.VariablePath.UserPath
            $typeConstraints = @($paramAst.Attributes | Where-Object { $_ -is [System.Management.Automation.Language.TypeConstraintAst] })
            $pType = if ($typeConstraints.Count -gt 0) { $typeConstraints[-1].TypeName.Name } else { 'Object' }
            $isSwitch = $pType -ieq 'switch' -or $pType -ieq 'SwitchParameter'
            $defaultVal = if ($paramAst.DefaultValue) { $paramAst.DefaultValue.Extent.Text.Trim() } else { '' }

            $aliases = [System.Collections.Generic.List[string]]::new()
            $validateSet = [System.Collections.Generic.List[string]]::new()
            $acceptsWildcards = $false
            $paramAttrs = @($paramAst.Attributes | Where-Object { $_ -is [System.Management.Automation.Language.AttributeAst] })
            $setEntries = [System.Collections.Generic.List[object]]::new()

            foreach ($attr in $paramAttrs) {
                $attrName = $attr.TypeName.Name
                if ($attrName -ieq 'Alias') {
                    foreach ($pa in $attr.PositionalArguments) {
                        if ($pa -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
                            $aliases.Add($pa.Value)
                        }
                    }
                } elseif ($attrName -ieq 'ValidateSet') {
                    foreach ($pa in $attr.PositionalArguments) {
                        if ($pa -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
                            $validateSet.Add($pa.Value)
                        }
                    }
                } elseif ($attrName -ieq 'SupportsWildcards') {
                    $acceptsWildcards = $true
                } elseif ($attrName -ieq 'Parameter') {
                    $setName = [string](Get-AttributeNamedArgValue -Attribute $attr -ArgumentName 'ParameterSetName')
                    if ([string]::IsNullOrWhiteSpace($setName)) { $setName = '__AllParameterSets' }
                    else { $null = $parameterSets.Add($setName) }
                    $pos = Get-AttributeNamedArgValue -Attribute $attr -ArgumentName 'Position'
                    $mand = [bool](Get-AttributeNamedArgValue -Attribute $attr -ArgumentName 'Mandatory')
                    $byVal = [bool](Get-AttributeNamedArgValue -Attribute $attr -ArgumentName 'ValueFromPipeline')
                    $byProp = [bool](Get-AttributeNamedArgValue -Attribute $attr -ArgumentName 'ValueFromPipelineByPropertyName')
                    $setEntries.Add([pscustomobject]@{
                        SetName     = $setName
                        Position    = if ($null -ne $pos) { [string]$pos } else { 'Named' }
                        Mandatory   = $mand
                        ByValue     = $byVal
                        ByProperty  = $byProp
                    })
                }
            }

            if ($setEntries.Count -eq 0) {
                $setEntries.Add([pscustomobject]@{
                    SetName    = '__AllParameterSets'
                    Position   = 'Named'
                    Mandatory  = $false
                    ByValue    = $false
                    ByProperty = $false
                })
            }

            $pipelineModes = [System.Collections.Generic.List[string]]::new()
            if (@($setEntries | Where-Object { $_.ByValue }).Count -gt 0) { $pipelineModes.Add('ByValue') }
            if (@($setEntries | Where-Object { $_.ByProperty }).Count -gt 0) { $pipelineModes.Add('ByPropertyName') }
            $pipelineText = if ($pipelineModes.Count -gt 0) { "True ($($pipelineModes -join ', '))" } else { 'False' }

            $isMandatoryAny = @($setEntries | Where-Object { $_.Mandatory }).Count -gt 0
            $positions = @($setEntries | ForEach-Object { $_.Position } | Select-Object -Unique)
            $posText = $positions -join ', '
            $pDesc = if ($paramHelpMap.ContainsKey($pName.ToUpperInvariant())) { $paramHelpMap[$pName.ToUpperInvariant()] } else { '' }
            if ($validateSet.Count -gt 0 -and $pDesc -notmatch 'Accepted values:') {
                $formattedValues = @($validateSet | ForEach-Object { '`' + $_ + '`' }) -join ', '
                $setText = "Accepted values: $formattedValues."
                $pDesc = if ($pDesc) { "$pDesc`n`n$setText" } else { $setText }
            }

            $parameters.Add([pscustomobject]@{
                Name             = $pName
                Type             = $pType
                IsSwitch         = $isSwitch
                DefaultValue     = $defaultVal
                Required         = if ($isMandatoryAny) { 'True' } else { 'False' }
                Position         = $posText
                PipelineInput    = $pipelineText
                AcceptsWildcards = if ($acceptsWildcards) { 'True' } else { 'False' }
                Aliases          = @($aliases)
                Description      = $pDesc
                SetEntries       = @($setEntries)
            })
        }
    }

    if ($supportsShouldProcess) {
        $parameters.Add([pscustomobject]@{
            Name             = 'WhatIf'
            Type             = 'SwitchParameter'
            IsSwitch         = $true
            DefaultValue     = 'False'
            Required         = 'False'
            Position         = 'Named'
            PipelineInput    = 'False'
            AcceptsWildcards = 'False'
            Aliases          = @()
            Description      = 'Shows what would happen if the cmdlet runs. The cmdlet is not run.'
            SetEntries       = @([pscustomobject]@{ SetName = '__AllParameterSets'; Position = 'Named'; Mandatory = $false; ByValue = $false; ByProperty = $false })
        })
        $parameters.Add([pscustomobject]@{
            Name             = 'Confirm'
            Type             = 'SwitchParameter'
            IsSwitch         = $true
            DefaultValue     = 'False'
            Required         = 'False'
            Position         = 'Named'
            PipelineInput    = 'False'
            AcceptsWildcards = 'False'
            Aliases          = @()
            Description      = 'Prompts you for confirmation before running the cmdlet.'
            SetEntries       = @([pscustomobject]@{ SetName = '__AllParameterSets'; Position = 'Named'; Mandatory = $false; ByValue = $false; ByProperty = $false })
        })
    }

    # Build syntax strings per parameter set
    $orderedSets = [System.Collections.Generic.List[string]]::new()
    if ($parameterSets.Count -eq 0) {
        $orderedSets.Add('__AllParameterSets')
    } else {
        if ($defaultParamSet -and $parameterSets.Contains($defaultParamSet)) {
            $orderedSets.Add($defaultParamSet)
        }
        foreach ($s in @($parameterSets | Sort-Object)) {
            if (-not $orderedSets.Contains($s)) { $orderedSets.Add($s) }
        }
    }

    $syntaxBlocks = [System.Collections.Generic.List[object]]::new()
    foreach ($setName in $orderedSets) {
        $parts = [System.Collections.Generic.List[string]]::new()
        $parts.Add($CommandName)
        foreach ($p in $parameters) {
            $matchEntry = $p.SetEntries | Where-Object { $_.SetName -ieq $setName -or $_.SetName -eq '__AllParameterSets' } | Select-Object -First 1
            if (-not $matchEntry) { continue }
            $paramToken = if ($p.IsSwitch) {
                "-$($p.Name)"
            } elseif ($matchEntry.Position -ne 'Named') {
                "[-$($p.Name)] <$($p.Type)>"
            } else {
                "-$($p.Name) <$($p.Type)>"
            }
            if ($matchEntry.Mandatory) {
                $parts.Add($paramToken)
            } else {
                $parts.Add("[$paramToken]")
            }
        }
        $parts.Add('[<CommonParameters>]')
        $label = if ($setName -eq '__AllParameterSets') { '' } elseif ($setName -ieq $defaultParamSet) { "$setName (Default)" } else { $setName }
        $syntaxBlocks.Add([pscustomobject]@{
            SetName = $label
            Text    = ($parts -join ' ')
        })
    }

    # Parse examples
    $examples = [System.Collections.Generic.List[object]]::new()
    if ($help -and $help.Examples) {
        $exIdx = 0
        foreach ($rawExample in @($help.Examples)) {
            $exIdx++
            $clean = Format-HelpTextBlock -Text $rawExample
            if ([string]::IsNullOrWhiteSpace($clean)) { continue }
            $exLines = @($clean -split '\r?\n')
            $codeLines = [System.Collections.Generic.List[string]]::new()
            $remarkLines = [System.Collections.Generic.List[string]]::new()
            $inRemarks = $false
            foreach ($exLine in $exLines) {
                $trimmed = $exLine.Trim()
                if (-not $inRemarks) {
                    if ($trimmed -match '^(?:PS[^>]*>\s*)(.+)$') {
                        $codeLines.Add($Matches[1])
                    } elseif ($codeLines.Count -eq 0 -and -not [string]::IsNullOrWhiteSpace($trimmed)) {
                        $codeLines.Add($exLine)
                    } elseif ([string]::IsNullOrWhiteSpace($trimmed) -and $codeLines.Count -gt 0) {
                        $inRemarks = $true
                    } elseif ($codeLines.Count -gt 0 -and $exLine -match '^\s{2,}' -and $codeLines[-1] -match '[\{\(\|`]$') {
                        $codeLines.Add($exLine)
                    } elseif ($codeLines.Count -gt 0 -and $trimmed -match '^[\}\)]') {
                        $codeLines.Add($exLine)
                    } else {
                        $inRemarks = $true
                        $remarkLines.Add($exLine)
                    }
                } else {
                    $remarkLines.Add($exLine)
                }
            }
            $examples.Add([pscustomobject]@{
                Title   = "Example $exIdx"
                Code    = ($codeLines -join "`n").Trim()
                Remarks = ($remarkLines -join "`n").Trim()
            })
        }
    }

    # Links: check first .LINK if any external links exist
    $links = [System.Collections.Generic.List[object]]::new()
    $rawLinks = @(if ($help -and $help.Links) { $help.Links | ForEach-Object { $_.Trim() } | Where-Object { $_ } })
    if ($rawLinks.Count -gt 0) {
        if ($rawLinks[0] -cne $ExpectedHelpUri) {
            throw "First .LINK on $ModuleName\$CommandName must be '$ExpectedHelpUri' so Get-Help -Online is not shadowed (found '$($rawLinks[0])')."
        }
        foreach ($lnk in $rawLinks) {
            if ($lnk -ceq $ExpectedHelpUri) { continue }
            $links.Add([pscustomobject]@{ Text = $lnk; Uri = $lnk })
        }
    }

    $inputs = @(if ($help -and $help.Inputs) { $help.Inputs | ForEach-Object { Format-HelpTextBlock -Text $_ } | Where-Object { $_ } })
    $outputs = @(if ($help -and $help.Outputs) { $help.Outputs | ForEach-Object { Format-HelpTextBlock -Text $_ } | Where-Object { $_ } })
    if ($outputs.Count -eq 0 -and $outputTypes.Count -gt 0) {
        $outputs = @($outputTypes)
    }

    $synopsis = if ($help -and $help.Synopsis) { Format-HelpTextBlock -Text $help.Synopsis } else { '' }
    $description = if ($help -and $help.Description) { Format-HelpTextBlock -Text $help.Description } else { '' }
    $notes = if ($help -and $help.Notes) { Format-HelpTextBlock -Text $help.Notes } else { '' }
    if ([string]::IsNullOrWhiteSpace($synopsis)) {
        throw "Missing .SYNOPSIS comment-based help on $ModuleName\$CommandName ($FilePath)."
    }

    [pscustomobject]@{
        Module      = $ModuleName
        Name        = $CommandName
        Kind        = 'Function'
        HelpUri     = $helpUri
        Synopsis    = $synopsis
        Description = $description
        Syntax      = @($syntaxBlocks)
        Parameters  = @($parameters)
        Inputs      = $inputs
        Outputs     = $outputs
        Examples    = @($examples)
        Notes       = $notes
        Links       = @($links)
        SourcePath  = [System.IO.Path]::GetRelativePath($repoRoot, $FilePath).Replace('\', '/')
    }
}

function Get-CompiledModuleMamlIndex {
    param([Parameter(Mandatory)][string]$ModuleDir)

    $mamlIndex = @{}
    $xmlFiles = @(Get-ChildItem -LiteralPath $ModuleDir -Filter '*-Help.xml' -File -Recurse |
        Where-Object {
            $rel = [System.IO.Path]::GetRelativePath($ModuleDir, $_.FullName)
            $rel -notmatch '(?:^|[/\\])(?:bin|obj)(?:[/\\]|$)'
        })
    foreach ($xmlFile in $xmlFiles) {
        [xml]$doc = Get-Content -LiteralPath $xmlFile.FullName -Raw
        $ns = [System.Xml.XmlNamespaceManager]::new($doc.NameTable)
        $ns.AddNamespace('maml', 'http://schemas.microsoft.com/maml/2004/10')
        $ns.AddNamespace('command', 'http://schemas.microsoft.com/maml/dev/command/2004/10')
        $ns.AddNamespace('dev', 'http://schemas.microsoft.com/maml/dev/2004/10')
        foreach ($cmdNode in @($doc.SelectNodes('//command:command', $ns))) {
            $nameNode = $cmdNode.SelectSingleNode('command:details/command:name', $ns)
            if (-not $nameNode -or [string]::IsNullOrWhiteSpace($nameNode.InnerText)) { continue }
            $cmdName = $nameNode.InnerText.Trim()
            $mamlIndex[$cmdName] = [pscustomobject]@{
                Node     = $cmdNode
                Ns       = $ns
                FilePath = $xmlFile.FullName
            }
        }
    }
    return $mamlIndex
}

function Get-CompiledCmdletSourceHelpUri {
    param(
        [Parameter(Mandatory)][string]$ModuleDir,
        [Parameter(Mandatory)][string]$CommandName
    )

    $parts = $CommandName -split '-', 2
    if ($parts.Count -ne 2) { return $null }
    $verb = $parts[0]
    $noun = $parts[1]
    $csFiles = @(Get-ChildItem -LiteralPath $ModuleDir -Filter '*.cs' -File -Recurse |
        Where-Object {
            $rel = [System.IO.Path]::GetRelativePath($ModuleDir, $_.FullName)
            $rel -notmatch '(?:^|[/\\])(?:bin|obj)(?:[/\\]|$)'
        })
    foreach ($cs in $csFiles) {
        $text = Get-Content -LiteralPath $cs.FullName -Raw
        $pattern = "\[Cmdlet\(\s*(?:Verbs\w+\.$([regex]::Escape($verb))|`"" + [regex]::Escape($verb) + "`")\s*,\s*`"" + [regex]::Escape($noun) + "`"[^\]]*\)\]"
        $m = [regex]::Match($text, $pattern)
        if ($m.Success) {
            $uriMatch = [regex]::Match($m.Value, 'HelpUri\s*=\s*"([^"]+)"')
            if ($uriMatch.Success) {
                return [pscustomobject]@{
                    HelpUri    = $uriMatch.Groups[1].Value
                    SourcePath = [System.IO.Path]::GetRelativePath($repoRoot, $cs.FullName).Replace('\', '/')
                }
            }
            return [pscustomobject]@{
                HelpUri    = $null
                SourcePath = [System.IO.Path]::GetRelativePath($repoRoot, $cs.FullName).Replace('\', '/')
            }
        }
    }
    return $null
}

function Get-CompiledCommandDoc {
    param(
        [Parameter(Mandatory)][string]$ModuleName,
        [Parameter(Mandatory)][string]$CommandName,
        [Parameter(Mandatory)][string]$ModuleDir,
        [Parameter(Mandatory)][hashtable]$MamlIndex,
        [Parameter(Mandatory)][string]$ExpectedHelpUri
    )

    $sourceInfo = Get-CompiledCmdletSourceHelpUri -ModuleDir $ModuleDir -CommandName $CommandName
    if (-not $sourceInfo -or $sourceInfo.HelpUri -cne $ExpectedHelpUri) {
        $found = if ($sourceInfo) { $sourceInfo.HelpUri } else { '<not found>' }
        throw "Compiled cmdlet [Cmdlet(..., HelpUri = ...)] mismatch on $ModuleName\$CommandName`: expected '$ExpectedHelpUri', found '$found'."
    }
    if (-not $MamlIndex.ContainsKey($CommandName)) {
        throw "Missing MAML XML help entry for compiled cmdlet $ModuleName\$CommandName."
    }

    $entry = $MamlIndex[$CommandName]
    $node = $entry.Node
    $ns = $entry.Ns

    $synopsis = (@($node.SelectNodes('command:details/maml:description/maml:para', $ns) | ForEach-Object { $_.InnerText.Trim() }) -join "`n`n").Trim()
    $description = (@($node.SelectNodes('maml:description/maml:para', $ns) | ForEach-Object { $_.InnerText.Trim() }) -join "`n`n").Trim()
    if ([string]::IsNullOrWhiteSpace($synopsis)) {
        throw "Missing synopsis in MAML help for $ModuleName\$CommandName ($($entry.FilePath))."
    }

    $syntaxBlocks = [System.Collections.Generic.List[object]]::new()
    foreach ($synItem in @($node.SelectNodes('command:syntax/command:syntaxItem', $ns))) {
        $parts = [System.Collections.Generic.List[string]]::new()
        $parts.Add($CommandName)
        foreach ($sp in @($synItem.SelectNodes('command:parameter', $ns))) {
            $spName = $sp.SelectSingleNode('maml:name', $ns).InnerText.Trim()
            $valNode = $sp.SelectSingleNode('command:parameterValue', $ns)
            $isReq = $sp.GetAttribute('required') -ieq 'true'
            $posAttr = $sp.GetAttribute('position')
            $token = if ($valNode -and -not [string]::IsNullOrWhiteSpace($valNode.InnerText)) {
                $vType = $valNode.InnerText.Trim()
                if ($posAttr -and $posAttr -ine 'named') { "[-$spName] <$vType>" } else { "-$spName <$vType>" }
            } else {
                "-$spName"
            }
            $parts.Add($(if ($isReq) { $token } else { "[$token]" }))
        }
        $parts.Add('[<CommonParameters>]')
        $syntaxBlocks.Add([pscustomobject]@{ SetName = ''; Text = ($parts -join ' ') })
    }

    $parameters = [System.Collections.Generic.List[object]]::new()
    foreach ($pNode in @($node.SelectNodes('command:parameters/command:parameter', $ns))) {
        $pName = $pNode.SelectSingleNode('maml:name', $ns).InnerText.Trim()
        $pDesc = (@($pNode.SelectNodes('maml:description/maml:para', $ns) | ForEach-Object { $_.InnerText.Trim() }) -join "`n`n").Trim()
        $typeNode = $pNode.SelectSingleNode('dev:type/maml:name', $ns)
        $defNode = $pNode.SelectSingleNode('dev:defaultValue', $ns)
        $aliasAttr = $pNode.GetAttribute('aliases')
        $aliases = if (-not [string]::IsNullOrWhiteSpace($aliasAttr)) {
            @($aliasAttr -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        } else { @() }
        $posVal = $pNode.GetAttribute('position')
        $parameters.Add([pscustomobject]@{
            Name             = $pName
            Type             = if ($typeNode) { $typeNode.InnerText.Trim() } else { 'Object' }
            IsSwitch         = $false
            DefaultValue     = if ($defNode) { $defNode.InnerText.Trim() } else { '' }
            Required         = if ($pNode.GetAttribute('required') -ieq 'true') { 'True' } else { 'False' }
            Position         = if ($posVal -ieq 'named' -or [string]::IsNullOrWhiteSpace($posVal)) { 'Named' } else { $posVal }
            PipelineInput    = if ($pNode.GetAttribute('pipelineInput')) { $pNode.GetAttribute('pipelineInput') } else { 'False' }
            AcceptsWildcards = if ($pNode.GetAttribute('globbing') -ieq 'true') { 'True' } else { 'False' }
            Aliases          = $aliases
            Description      = $pDesc
            SetEntries       = @()
        })
    }

    $inputs = [System.Collections.Generic.List[string]]::new()
    foreach ($inNode in @($node.SelectNodes('command:inputTypes/command:inputType', $ns))) {
        $t = $inNode.SelectSingleNode('dev:type/maml:name', $ns)
        $d = (@($inNode.SelectNodes('maml:description/maml:para', $ns) | ForEach-Object { $_.InnerText.Trim() }) -join ' ').Trim()
        $typeText = if ($t) { $t.InnerText.Trim() } else { '' }
        $inputs.Add($(if ($typeText -and $d) { "**``$typeText``** — $d" } elseif ($typeText) { "**``$typeText``**" } else { $d }))
    }

    $outputs = [System.Collections.Generic.List[string]]::new()
    foreach ($outNode in @($node.SelectNodes('command:returnValues/command:returnValue', $ns))) {
        $t = $outNode.SelectSingleNode('dev:type/maml:name', $ns)
        $d = (@($outNode.SelectNodes('maml:description/maml:para', $ns) | ForEach-Object { $_.InnerText.Trim() }) -join ' ').Trim()
        $typeText = if ($t) { $t.InnerText.Trim() } else { '' }
        $outputs.Add($(if ($typeText -and $d) { "**``$typeText``** — $d" } elseif ($typeText) { "**``$typeText``**" } else { $d }))
    }

    $examples = [System.Collections.Generic.List[object]]::new()
    $exIdx = 0
    foreach ($exNode in @($node.SelectNodes('command:examples/command:example', $ns))) {
        $exIdx++
        $titleNode = $exNode.SelectSingleNode('maml:title', $ns)
        $codeNode = $exNode.SelectSingleNode('dev:code', $ns)
        $remarks = (@($exNode.SelectNodes('dev:remarks/maml:para', $ns) | ForEach-Object { $_.InnerText.Trim() }) -join "`n`n").Trim()
        $rawTitle = if ($titleNode) { $titleNode.InnerText.Trim(' ', '-') } else { "Example $exIdx" }
        $examples.Add([pscustomobject]@{
            Title   = $rawTitle
            Code    = if ($codeNode) { $codeNode.InnerText.Trim() } else { '' }
            Remarks = $remarks
        })
    }

    $links = [System.Collections.Generic.List[object]]::new()
    $navNodes = @($node.SelectNodes('command:relatedLinks/maml:navigationLink', $ns))
    if ($navNodes.Count -eq 0) {
        throw "MAML help for $ModuleName\$CommandName must include Online Version navigationLink matching '$ExpectedHelpUri'."
    }
    $firstUriNode = $navNodes[0].SelectSingleNode('maml:uri', $ns)
    $firstUri = if ($firstUriNode) { $firstUriNode.InnerText.Trim() } else { '' }
    if ($firstUri -cne $ExpectedHelpUri) {
        throw "First MAML navigationLink URI on $ModuleName\$CommandName must be '$ExpectedHelpUri' (found '$firstUri')."
    }
    foreach ($nav in $navNodes) {
        $uriNode = $nav.SelectSingleNode('maml:uri', $ns)
        $textNode = $nav.SelectSingleNode('maml:linkText', $ns)
        $uri = if ($uriNode) { $uriNode.InnerText.Trim() } else { '' }
        if ($uri -ceq $ExpectedHelpUri) { continue }
        $text = if ($textNode -and -not [string]::IsNullOrWhiteSpace($textNode.InnerText)) { $textNode.InnerText.Trim() } else { $uri }
        if ($uri) {
            $links.Add([pscustomobject]@{ Text = $text; Uri = $uri })
        }
    }

    [pscustomobject]@{
        Module      = $ModuleName
        Name        = $CommandName
        Kind        = 'Cmdlet'
        HelpUri     = $sourceInfo.HelpUri
        Synopsis    = $synopsis
        Description = $description
        Syntax      = @($syntaxBlocks)
        Parameters  = @($parameters)
        Inputs      = @($inputs)
        Outputs     = @($outputs)
        Examples    = @($examples)
        Notes       = ''
        Links       = @($links)
        SourcePath  = $sourceInfo.SourcePath
    }
}

function Get-ModuleParameterCompleterIndex {
    param(
        [Parameter(Mandatory)][string]$ModuleDir,
        [Parameter(Mandatory)][string]$ModuleName
    )

    $index = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    $psm1Path = Join-Path $ModuleDir "$ModuleName.psm1"
    if (Test-Path -LiteralPath $psm1Path -PathType Leaf) {
        $tokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($psm1Path, [ref]$tokens, [ref]$parseErrors)
        if ($parseErrors.Count -eq 0) {
            $calls = @($ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.CommandAst] -and
                $node.GetCommandName() -ieq 'Register-ArgumentCompleter'
            }, $true))
            foreach ($call in $calls) {
                $isNative = $false
                $cmdNames = [System.Collections.Generic.List[string]]::new()
                $paramNames = [System.Collections.Generic.List[string]]::new()
                $elems = $call.CommandElements
                for ($i = 1; $i -lt $elems.Count; $i++) {
                    if ($elems[$i] -is [System.Management.Automation.Language.CommandParameterAst]) {
                        $p = $elems[$i].ParameterName
                        if ($p -ieq 'Native') { $isNative = $true; continue }
                        if (($p -ieq 'CommandName' -or $p -ieq 'ParameterName') -and ($i + 1) -lt $elems.Count) {
                            $valAst = $elems[$i + 1]
                            $extracted = @($valAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) |
                                ForEach-Object { $_.Value })
                            if ($p -ieq 'CommandName') {
                                foreach ($v in $extracted) { $cmdNames.Add($v) }
                            } else {
                                if ($extracted.Count -gt 0) {
                                    foreach ($v in $extracted) { $paramNames.Add($v) }
                                } elseif ($valAst -is [System.Management.Automation.Language.VariableExpressionAst]) {
                                    # Handle `foreach ($var in 'A', 'B') { Register-ArgumentCompleter ... -ParameterName $var }`
                                    $varName = $valAst.VariablePath.UserPath
                                    $ancestor = $call.Parent
                                    while ($null -ne $ancestor) {
                                        if ($ancestor -is [System.Management.Automation.Language.ForEachStatementAst] -and
                                            $ancestor.Variable.VariablePath.UserPath -ieq $varName) {
                                            foreach ($s in @($ancestor.Condition.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true))) {
                                                $paramNames.Add($s.Value)
                                            }
                                            break
                                        }
                                        $ancestor = $ancestor.Parent
                                    }
                                }
                            }
                        }
                    }
                }
                if (-not $isNative) {
                    foreach ($c in $cmdNames) {
                        foreach ($pName in $paramNames) {
                            $null = $index.Add("$c`:$pName")
                        }
                    }
                }
            }
        }
    }

    $publicDir = Join-Path $ModuleDir 'Public'
    if (Test-Path -LiteralPath $publicDir -PathType Container) {
        foreach ($file in @(Get-ChildItem -LiteralPath $publicDir -Filter '*.ps1' -File)) {
            $cmdName = [System.IO.Path]::GetFileNameWithoutExtension($file.Name)
            $tokens = $null
            $parseErrors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$parseErrors)
            if ($parseErrors.Count -gt 0) { continue }
            $attrs = @($ast.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.AttributeAst] -and
                $n.TypeName.Name -ieq 'ArgumentCompleter'
            }, $true))
            foreach ($attr in $attrs) {
                if ($attr.Parent -is [System.Management.Automation.Language.ParameterAst]) {
                    $pName = $attr.Parent.Name.VariablePath.UserPath
                    $null = $index.Add("$cmdName`:$pName")
                }
            }
        }
    }

    return $index
}

function Parse-DscResourceCommentHelp {
    param([Parameter(Mandatory)][string]$RawContent)

    $blockMatch = [regex]::Match($RawContent, '(?s)<#(.*?)#>')
    $result = @{
        Synopsis    = ''
        Description = ''
        Notes       = ''
        Properties  = @{}
        Examples    = [System.Collections.Generic.List[string]]::new()
    }
    if (-not $blockMatch.Success) { return $result }

    $lines = @($blockMatch.Groups[1].Value -split '\r?\n')
    $currentSection = $null
    $currentKey = $null
    $buffer = [System.Collections.Generic.List[string]]::new()

    $flush = {
        $text = Format-HelpTextBlock -Text ($buffer -join "`n")
        if ($currentSection -and -not [string]::IsNullOrWhiteSpace($text)) {
            switch ($currentSection) {
                'SYNOPSIS'    { $result.Synopsis = $text }
                'DESCRIPTION' { $result.Description = $text }
                'NOTES'       { $result.Notes = $text }
                'PROPERTY'    { if ($currentKey) { $result.Properties[$currentKey.ToUpperInvariant()] = $text } }
                'EXAMPLE'     { $result.Examples.Add($text) }
            }
        }
        $buffer.Clear()
    }

    foreach ($line in $lines) {
        if ($line -match '^\s*\.(SYNOPSIS|DESCRIPTION|NOTES|EXAMPLE)\s*$') {
            & $flush
            $currentSection = $Matches[1].ToUpperInvariant()
            $currentKey = $null
        } elseif ($line -match '^\s*\.PROPERTY\s+([A-Za-z0-9_]+)\s*$') {
            & $flush
            $currentSection = 'PROPERTY'
            $currentKey = $Matches[1]
        } else {
            $buffer.Add($line)
        }
    }
    & $flush

    return $result
}

function Get-DscResourceDoc {
    param(
        [Parameter(Mandatory)][string]$ModuleName,
        [Parameter(Mandatory)][string]$ResourceName,
        [Parameter(Mandatory)][string]$FilePath
    )

    $raw = Get-Content -LiteralPath $FilePath -Raw
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($FilePath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) {
        throw "Parse errors in DSC resource '$FilePath': $($parseErrors.Message -join '; ')"
    }
    $typeAst = $ast.EndBlock.Statements |
        Where-Object {
            $_ -is [System.Management.Automation.Language.TypeDefinitionAst] -and
            $_.Name -ceq $ResourceName -and
            @($_.Attributes | Where-Object { $_.TypeName.Name -eq 'DscResource' }).Count -gt 0
        } | Select-Object -First 1
    if (-not $typeAst) {
        throw "DSC resource class '$ResourceName' not found in '$FilePath'."
    }

    $help = Parse-DscResourceCommentHelp -RawContent $raw
    if ([string]::IsNullOrWhiteSpace($help.Synopsis)) {
        throw "Missing .SYNOPSIS comment help on DSC resource $ModuleName/$ResourceName ($FilePath)."
    }
    if ($help.Examples.Count -eq 0) {
        throw "Missing .EXAMPLE comment help on DSC resource $ModuleName/$ResourceName ($FilePath)."
    }

    $properties = [System.Collections.Generic.List[object]]::new()
    foreach ($member in @($typeAst.Members | Where-Object { $_ -is [System.Management.Automation.Language.PropertyMemberAst] })) {
        $pName = $member.Name
        $pType = if ($member.PropertyType) { $member.PropertyType.TypeName.Name } else { 'Object' }
        $role = 'Optional'
        $constraints = [System.Collections.Generic.List[string]]::new()
        foreach ($attr in @($member.Attributes)) {
            $attrName = $attr.TypeName.Name
            if ($attrName -ieq 'DscProperty') {
                $roleArgs = @($attr.PositionalArguments | ForEach-Object { $_.Extent.Text.Trim() })
                $namedArgs = @($attr.NamedArguments | ForEach-Object { $_.ArgumentName })
                $allRoleTokens = @($roleArgs + $namedArgs)
                if ($allRoleTokens -contains 'Key') { $role = 'Key' }
                elseif ($allRoleTokens -contains 'Mandatory') { $role = 'Mandatory' }
                elseif ($allRoleTokens -contains 'NotConfigurable') { $role = 'Read-only (`NotConfigurable`)' }
                else { $role = 'Optional' }
            } elseif ($attrName -ieq 'ValidateSet') {
                $vals = @($attr.PositionalArguments | ForEach-Object {
                    if ($_ -is [System.Management.Automation.Language.StringConstantExpressionAst]) { "``$($_.Value)``" }
                    else { "``$($_.Extent.Text)``" }
                })
                if ($vals.Count -gt 0) { $constraints.Add("Allowed: $($vals -join ', ')") }
            } elseif ($attrName -ieq 'ValidateRange') {
                $vals = @($attr.PositionalArguments | ForEach-Object { $_.Extent.Text })
                if ($vals.Count -eq 2) { $constraints.Add("Range: ``$($vals[0])..$($vals[1])``") }
            } elseif ($attrName -ieq 'ValidateNotNullOrEmpty') {
                $constraints.Add('Non-empty')
            }
        }
        $defaultVal = if ($member.InitialValue) { $member.InitialValue.Extent.Text.Trim() } else { '' }
        $pDesc = if ($help.Properties.ContainsKey($pName.ToUpperInvariant())) { $help.Properties[$pName.ToUpperInvariant()] } else { '' }
        if ($constraints.Count -gt 0) {
            $cText = $constraints -join '; '
            $pDesc = if ($pDesc) { "$pDesc ($cText)" } else { $cText }
        }
        $properties.Add([pscustomobject]@{
            Name         = $pName
            Type         = $pType
            Role         = $role
            DefaultValue = $defaultVal
            Description  = $pDesc
        })
    }

    $methods = @($typeAst.Members | Where-Object { $_ -is [System.Management.Automation.Language.FunctionMemberAst] } | ForEach-Object { $_.Name })
    $windowsOnly = ($raw -match 'Assert-DscWindowsPlatform')

    [pscustomobject]@{
        Module       = $ModuleName
        Name         = $ResourceName
        ResourceType = "$ModuleName/$ResourceName"
        Synopsis     = $help.Synopsis
        Description  = $help.Description
        Notes        = $help.Notes
        Properties   = @($properties)
        Methods      = $methods
        Examples     = @($help.Examples)
        WindowsOnly  = $windowsOnly
        SourcePath   = [System.IO.Path]::GetRelativePath($repoRoot, $FilePath).Replace('\', '/')
    }
}

function ConvertTo-DscResourceMarkdown {
    param([Parameter(Mandatory)][psobject]$Doc)

    $sb = [System.Text.StringBuilder]::new()
    $null = $sb.AppendLine('---')
    $null = $sb.AppendLine("title: $(ConvertTo-YamlDoubleQuoted $Doc.ResourceType)")
    $null = $sb.AppendLine("description: $(ConvertTo-YamlDoubleQuoted $Doc.Synopsis)")
    $null = $sb.AppendLine('_disableContribution: true')
    $null = $sb.AppendLine('---')
    $null = $sb.AppendLine()
    $null = $sb.AppendLine("# $($Doc.ResourceType)")
    $null = $sb.AppendLine()
    $sourceUrl = "https://github.com/shmuelie/powershell-modules/blob/main/$($Doc.SourcePath)"
    $null = $sb.AppendLine("**Module:** [$($Doc.Module)](../../$($Doc.Module).md) · **Kind:** PowerShell class-based DSC v3 resource · **Source:** [``$($Doc.SourcePath)``]($sourceUrl)")
    $null = $sb.AppendLine()
    $null = $sb.AppendLine('## Synopsis')
    $null = $sb.AppendLine()
    $null = $sb.AppendLine($Doc.Synopsis)
    $null = $sb.AppendLine()

    if (-not [string]::IsNullOrWhiteSpace($Doc.Description)) {
        $null = $sb.AppendLine('## Description')
        $null = $sb.AppendLine()
        $null = $sb.AppendLine($Doc.Description)
        $null = $sb.AppendLine()
    }

    $propList = @($Doc.Properties)
    if ($propList.Count -gt 0) {
        $null = $sb.AppendLine('## Properties')
        $null = $sb.AppendLine()
        $null = $sb.AppendLine('| Property | Type | Role | Default | Description |')
        $null = $sb.AppendLine('|---|---|---|---|---|')
        foreach ($p in $propList) {
            $defCell = if (-not [string]::IsNullOrWhiteSpace($p.DefaultValue)) { "``$(ConvertTo-MarkdownTableCell $p.DefaultValue)``" } else { 'None' }
            $descCell = ConvertTo-MarkdownTableCell $p.Description
            $null = $sb.AppendLine("| ``$($p.Name)`` | ``$(ConvertTo-MarkdownTableCell $p.Type)`` | $($p.Role) | $defCell | $descCell |")
        }
        $null = $sb.AppendLine()
    }

    $null = $sb.AppendLine('## Operations (`Get` / `Test` / `Set`)')
    $null = $sb.AppendLine()
    $hasGet = $Doc.Methods -contains 'Get'
    $hasTest = $Doc.Methods -contains 'Test'
    $hasSet = $Doc.Methods -contains 'Set'
    if ($hasGet) {
        $null = $sb.AppendLine("- **`Get()`** — Inspects the current system state for the configured key/target properties and returns a populated ``$($Doc.Name)`` instance without mutating system state.")
    }
    if ($hasTest) {
        $null = $sb.AppendLine('- **`Test()`** — Evaluates whether the target matches the desired properties and returns `$true` when compliant or `$false` when `Set()` is required.')
    }
    if ($hasSet) {
        $null = $sb.AppendLine('- **`Set()`** — Applies the desired configuration idempotently, short-circuiting when `Test()` already reports compliance.')
    }
    $null = $sb.AppendLine()

    $exampleList = @($Doc.Examples)
    if ($exampleList.Count -gt 0) {
        $null = $sb.AppendLine('## Examples')
        $null = $sb.AppendLine()
        $idx = 0
        foreach ($ex in $exampleList) {
            $idx++
            $null = $sb.AppendLine("### Example $idx")
            $null = $sb.AppendLine()
            $null = $sb.AppendLine('```yaml')
            $null = $sb.AppendLine($ex)
            $null = $sb.AppendLine('```')
            $null = $sb.AppendLine()
        }
    }

    $null = $sb.AppendLine('## Requirements')
    $null = $sb.AppendLine()
    $null = $sb.AppendLine('- PowerShell 7.4+ with DSC v3 (`Microsoft.DSC/PowerShell` adapter) or `using module ' + $Doc.Module + '`.')
    if ($Doc.WindowsOnly) {
        $null = $sb.AppendLine('- **Windows only** — fails closed on non-Windows platforms.')
    } else {
        $null = $sb.AppendLine('- **Cross-platform** (Windows, Linux, and macOS where external CLI prerequisites are available).')
    }
    $null = $sb.AppendLine()

    if (-not [string]::IsNullOrWhiteSpace($Doc.Notes)) {
        $null = $sb.AppendLine('## Notes')
        $null = $sb.AppendLine()
        $null = $sb.AppendLine($Doc.Notes)
        $null = $sb.AppendLine()
    }

    $null = $sb.AppendLine('## Related Links')
    $null = $sb.AppendLine()
    $null = $sb.AppendLine("- [$($Doc.Module) module overview](../../$($Doc.Module).md)")

    return $sb.ToString()
}

function ConvertTo-CmdletMarkdown {
    param(
        [Parameter(Mandatory)][psobject]$Doc,
        [System.Collections.Generic.HashSet[string]]$CompleterIndex,
        [bool]$HasCompleterDoc = $false
    )

    $sb = [System.Text.StringBuilder]::new()
    $null = $sb.AppendLine('---')
    $null = $sb.AppendLine("title: $(ConvertTo-YamlDoubleQuoted $Doc.Name)")
    $null = $sb.AppendLine("description: $(ConvertTo-YamlDoubleQuoted $Doc.Synopsis)")
    $null = $sb.AppendLine('_disableContribution: true')
    $null = $sb.AppendLine('---')
    $null = $sb.AppendLine()
    $null = $sb.AppendLine("# $($Doc.Name)")
    $null = $sb.AppendLine()
    $sourceUrl = "https://github.com/shmuelie/powershell-modules/blob/main/$($Doc.SourcePath)"
    $null = $sb.AppendLine("**Module:** [$($Doc.Module)](../$($Doc.Module).md) · **Source:** [``$($Doc.SourcePath)``]($sourceUrl)")
    $null = $sb.AppendLine()
    $null = $sb.AppendLine('## Synopsis')
    $null = $sb.AppendLine()
    $null = $sb.AppendLine($Doc.Synopsis)
    $null = $sb.AppendLine()

    $syntaxList = @($Doc.Syntax)
    if ($syntaxList.Count -gt 0) {
        $null = $sb.AppendLine('## Syntax')
        $null = $sb.AppendLine()
        foreach ($syn in $syntaxList) {
            if (-not [string]::IsNullOrWhiteSpace($syn.SetName)) {
                $null = $sb.AppendLine("### $($syn.SetName)")
                $null = $sb.AppendLine()
            }
            $null = $sb.AppendLine('```powershell')
            $null = $sb.AppendLine($syn.Text)
            $null = $sb.AppendLine('```')
            $null = $sb.AppendLine()
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($Doc.Description)) {
        $null = $sb.AppendLine('## Description')
        $null = $sb.AppendLine()
        $null = $sb.AppendLine($Doc.Description)
        $null = $sb.AppendLine()
    }

    $exampleList = @($Doc.Examples)
    if ($exampleList.Count -gt 0) {
        $null = $sb.AppendLine('## Examples')
        $null = $sb.AppendLine()
        foreach ($ex in $exampleList) {
            $null = $sb.AppendLine("### $($ex.Title)")
            $null = $sb.AppendLine()
            if (-not [string]::IsNullOrWhiteSpace($ex.Code)) {
                $null = $sb.AppendLine('```powershell')
                $null = $sb.AppendLine($ex.Code)
                $null = $sb.AppendLine('```')
                $null = $sb.AppendLine()
            }
            if (-not [string]::IsNullOrWhiteSpace($ex.Remarks)) {
                $null = $sb.AppendLine($ex.Remarks)
                $null = $sb.AppendLine()
            }
        }
    }

    $hasAnyCompleter = $false
    $paramList = @($Doc.Parameters)
    if ($paramList.Count -gt 0) {
        $null = $sb.AppendLine('## Parameters')
        $null = $sb.AppendLine()
        foreach ($p in $paramList) {
            $null = $sb.AppendLine("### -$($p.Name)")
            $null = $sb.AppendLine()
            if (-not [string]::IsNullOrWhiteSpace($p.Description)) {
                $null = $sb.AppendLine($p.Description)
                $null = $sb.AppendLine()
            }
            $pAliases = @($p.Aliases)
            $aliasCell = if ($pAliases.Count -gt 0) { ($pAliases | ForEach-Object { "``$_``" }) -join ', ' } else { 'None' }
            $defaultCell = if (-not [string]::IsNullOrWhiteSpace($p.DefaultValue)) { "``$(ConvertTo-MarkdownTableCell $p.DefaultValue)``" } else { 'None' }
            $paramCompleted = ($null -ne $CompleterIndex) -and $CompleterIndex.Contains("$($Doc.Name)`:$($p.Name)")
            if ($paramCompleted) { $hasAnyCompleter = $true }
            $null = $sb.AppendLine('| Property | Value |')
            $null = $sb.AppendLine('|---|---|')
            $null = $sb.AppendLine("| Type | ``$(ConvertTo-MarkdownTableCell $p.Type)`` |")
            $null = $sb.AppendLine("| Position | $(ConvertTo-MarkdownTableCell $p.Position) |")
            $null = $sb.AppendLine("| Required | $(ConvertTo-MarkdownTableCell $p.Required) |")
            $null = $sb.AppendLine("| Pipeline input | $(ConvertTo-MarkdownTableCell $p.PipelineInput) |")
            $null = $sb.AppendLine("| Accept wildcard characters | $(ConvertTo-MarkdownTableCell $p.AcceptsWildcards) |")
            $null = $sb.AppendLine("| Default value | $defaultCell |")
            $null = $sb.AppendLine("| Aliases | $aliasCell |")
            if ($paramCompleted) {
                $compCell = if ($HasCompleterDoc) { "[Argument completer](../$($Doc.Module)-completers.md)" } else { 'Supported' }
                $null = $sb.AppendLine("| Tab completion | $compCell |")
            }
            $null = $sb.AppendLine()
        }
    }

    $inputList = @($Doc.Inputs)
    if ($inputList.Count -gt 0) {
        $null = $sb.AppendLine('## Inputs')
        $null = $sb.AppendLine()
        foreach ($item in $inputList) {
            $null = $sb.AppendLine("- $item")
        }
        $null = $sb.AppendLine()
    }

    $outputList = @($Doc.Outputs)
    if ($outputList.Count -gt 0) {
        $null = $sb.AppendLine('## Outputs')
        $null = $sb.AppendLine()
        foreach ($item in $outputList) {
            $null = $sb.AppendLine("- $item")
        }
        $null = $sb.AppendLine()
    }

    if (-not [string]::IsNullOrWhiteSpace($Doc.Notes)) {
        $null = $sb.AppendLine('## Notes')
        $null = $sb.AppendLine()
        $null = $sb.AppendLine($Doc.Notes)
        $null = $sb.AppendLine()
    }

    $null = $sb.AppendLine('## Related Links')
    $null = $sb.AppendLine()
    $null = $sb.AppendLine("- [$($Doc.Module) module overview](../$($Doc.Module).md)")
    if ($hasAnyCompleter -and $HasCompleterDoc) {
        $null = $sb.AppendLine("- [$($Doc.Module) argument completers](../$($Doc.Module)-completers.md)")
    }
    foreach ($lnk in @($Doc.Links)) {
        if ($lnk.Uri -match '^https?://') {
            $null = $sb.AppendLine("- [$($lnk.Text)]($($lnk.Uri))")
        } else {
            $null = $sb.AppendLine("- $($lnk.Text)")
        }
    }

    return $sb.ToString()
}

$totalCommands = 0
$totalDscResources = 0
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

foreach ($moduleName in $targetModules) {
    $moduleDir = Join-Path $repoRoot 'modules' $moduleName
    $manifestPath = Join-Path $moduleDir "$moduleName.psd1"
    $manifest = Import-PowerShellDataFile -LiteralPath $manifestPath

    $exportedFunctions = @(if ($manifest.ContainsKey('FunctionsToExport')) { $manifest.FunctionsToExport | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } })
    $exportedCmdlets = @(if ($manifest.ContainsKey('CmdletsToExport')) { $manifest.CmdletsToExport | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } })
    $exportedDscResources = @(if ($manifest.ContainsKey('DscResourcesToExport')) { $manifest.DscResourcesToExport | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } })
    $mamlIndex = if ($exportedCmdlets.Count -gt 0) { Get-CompiledModuleMamlIndex -ModuleDir $moduleDir } else { @{} }
    $completerIndex = Get-ModuleParameterCompleterIndex -ModuleDir $moduleDir -ModuleName $moduleName
    $hasCompleterDoc = Test-Path -LiteralPath (Join-Path $repoRoot 'docs' 'modules' "$moduleName-completers.md") -PathType Leaf

    $commandDocs = [System.Collections.Generic.List[object]]::new()
    foreach ($fnName in $exportedFunctions) {
        $fnPath = Join-Path $moduleDir 'Public' "$fnName.ps1"
        $expectedUri = "$cleanBaseUrl/modules/$moduleName/$fnName.html"
        $commandDocs.Add((Get-ScriptCommandDoc -ModuleName $moduleName -CommandName $fnName -FilePath $fnPath -ExpectedHelpUri $expectedUri))
    }
    foreach ($cmdletName in $exportedCmdlets) {
        $expectedUri = "$cleanBaseUrl/modules/$moduleName/$cmdletName.html"
        $commandDocs.Add((Get-CompiledCommandDoc -ModuleName $moduleName -CommandName $cmdletName -ModuleDir $moduleDir -MamlIndex $mamlIndex -ExpectedHelpUri $expectedUri))
    }

    $sortedDocs = @($commandDocs | Sort-Object Name)
    $moduleOutDir = Join-Path $docsModulesRoot $moduleName
    if (Test-Path -LiteralPath $moduleOutDir) {
        Remove-Item -LiteralPath $moduleOutDir -Recurse -Force
    }
    New-Item -Path $moduleOutDir -ItemType Directory -Force | Out-Null

    $tocSb = [System.Text.StringBuilder]::new()
    foreach ($doc in $sortedDocs) {
        $mdContent = ConvertTo-CmdletMarkdown -Doc $doc -CompleterIndex $completerIndex -HasCompleterDoc $hasCompleterDoc
        $mdPath = Join-Path $moduleOutDir "$($doc.Name).md"
        [System.IO.File]::WriteAllText($mdPath, $mdContent, $utf8NoBom)
        $null = $tocSb.AppendLine("- name: $($doc.Name)")
        $null = $tocSb.AppendLine("  href: $($doc.Name).md")
        $totalCommands++
    }
    $tocPath = Join-Path $moduleOutDir 'toc.yml'
    [System.IO.File]::WriteAllText($tocPath, $tocSb.ToString(), $utf8NoBom)

    if ($exportedDscResources.Count -gt 0) {
        $dscOutDir = Join-Path $moduleOutDir 'DscResources'
        New-Item -Path $dscOutDir -ItemType Directory -Force | Out-Null
        $dscTocSb = [System.Text.StringBuilder]::new()
        foreach ($resName in @($exportedDscResources | Sort-Object)) {
            $resPath = Join-Path $moduleDir 'DscResources' "$resName.ps1"
            $dscDoc = Get-DscResourceDoc -ModuleName $moduleName -ResourceName $resName -FilePath $resPath
            $dscMd = ConvertTo-DscResourceMarkdown -Doc $dscDoc
            [System.IO.File]::WriteAllText((Join-Path $dscOutDir "$resName.md"), $dscMd, $utf8NoBom)
            $null = $dscTocSb.AppendLine("- name: $resName")
            $null = $dscTocSb.AppendLine("  href: $resName.md")
            $totalDscResources++
        }
        [System.IO.File]::WriteAllText((Join-Path $dscOutDir 'toc.yml'), $dscTocSb.ToString(), $utf8NoBom)
    }
}

Write-Information "Generated $totalCommands cmdlet reference pages and $totalDscResources DSC resource reference pages across $($targetModules.Count) modules in '$docsModulesRoot'." -InformationAction Continue
