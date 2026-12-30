$script:storeCompleterCache = @{}
$script:storeCompleterCacheTtlSeconds = 60

$script:storePublicSubcommands = @(
    @{ Name = 'search'; Tooltip = 'Search Microsoft Store apps and games' }
    @{ Name = 'show'; Tooltip = 'Show product details and ratings' }
    @{ Name = 'similar'; Tooltip = 'Find similar Store apps or games' }
    @{ Name = 'browse-apps'; Tooltip = 'Browse ranked Store app lists' }
    @{ Name = 'browse-games'; Tooltip = 'Browse ranked Store game lists' }
    @{ Name = 'addons'; Tooltip = 'List add-ons for a game' }
    @{ Name = 'extension'; Tooltip = 'Find apps that open a file extension' }
    @{ Name = 'protocol'; Tooltip = 'Find apps that handle a URL protocol' }
    @{ Name = 'publisher'; Tooltip = 'Find products from a publisher' }
    @{ Name = 'app-categories'; Tooltip = 'List Store app categories' }
    @{ Name = 'game-categories'; Tooltip = 'List Store game categories' }
    @{ Name = 'installed'; Tooltip = 'List locally installed Microsoft Store apps' }
    @{ Name = 'install'; Tooltip = 'Install a Microsoft Store app' }
    @{ Name = 'update'; Tooltip = 'Check or apply updates for an installed Store app' }
    @{ Name = 'updates'; Tooltip = 'Check for available updates across installed Store apps' }
)

$script:storeSubcommandOptions = @{
    'search'          = @('--type', '--market', '--language', '--format')
    'show'            = @('--market', '--language', '--format')
    'similar'         = @('--market', '--language', '--format')
    'browse-apps'     = @('--category', '--subcategory', '--page', '--only-sale', '--market', '--language', '--format')
    'browse-games'    = @('--category', '--page', '--only-sale', '--only-game-pass', '--number-of-players', '--market', '--language', '--format')
    'addons'          = @('--market', '--language', '--format')
    'extension'       = @('--market', '--language', '--format')
    'protocol'        = @('--market', '--language', '--format')
    'publisher'       = @('--market', '--language', '--format')
    'app-categories'  = @('--market', '--language', '--format')
    'game-categories' = @('--market', '--language', '--format')
    'installed'       = @('--filter', '--sort', '--reverse', '--format')
    'install'         = @('--format')
    'update'          = @('--apply', '--format')
    'updates'         = @('--filter', '--sort', '--reverse', '--format')
}

function Clear-MicrosoftStoreCompleterCache {
    [CmdletBinding()]
    param()

    $script:storeCompleterCache = @{}
}

function Format-MicrosoftStoreCompletionText {
    param([Parameter(Mandatory)][string]$Value)

    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput("_ $Value", [ref]$tokens, [ref]$errors)
    if ($errors.Count -eq 0 -and
        $ast.EndBlock.Statements.Count -eq 1 -and
        $ast.EndBlock.Statements[0] -is [System.Management.Automation.Language.PipelineAst] -and
        $ast.EndBlock.Statements[0].PipelineElements.Count -eq 1 -and
        $ast.EndBlock.Statements[0].PipelineElements[0] -is [System.Management.Automation.Language.CommandAst] -and
        $ast.EndBlock.Statements[0].PipelineElements[0].CommandElements.Count -eq 2 -and
        $ast.EndBlock.Statements[0].PipelineElements[0].Redirections.Count -eq 0 -and
        $ast.EndBlock.Statements[0].PipelineElements[0].CommandElements[1] -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
        $ast.EndBlock.Statements[0].PipelineElements[0].CommandElements[1].StringConstantType -eq [System.Management.Automation.Language.StringConstantType]::BareWord -and
        $ast.EndBlock.Statements[0].PipelineElements[0].CommandElements[1].Value -ceq $Value) {
        return $Value
    }

    return "'" + [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($Value) + "'"
}

function Get-MicrosoftStoreCachedCompletionValue {
    param(
        [Parameter(Mandatory)][string]$Key,
        [Parameter(Mandatory)][scriptblock]$Loader
    )

    $now = [DateTimeOffset]::UtcNow
    if ($script:storeCompleterCache.ContainsKey($Key)) {
        $entry = $script:storeCompleterCache[$Key]
        if (($now - $entry.Timestamp).TotalSeconds -le $script:storeCompleterCacheTtlSeconds) {
            return $entry.Value
        }
    }

    try {
        $value = & $Loader
        $script:storeCompleterCache[$Key] = [PSCustomObject]@{
            Timestamp = $now
            Value     = $value
        }
        return $value
    } catch {
        return @()
    }
}

function Get-MicrosoftStoreListingTypeCompletion {
    param(
        [Parameter(Mandatory)][ValidateSet('App', 'Game')][string]$Kind,
        [string]$WordToComplete = ''
    )

    $items = if ($Kind -eq 'App') {
        @(
            @{ Value = 'top-free'; Tooltip = 'Top free Microsoft Store apps' }
            @{ Value = 'top-paid'; Tooltip = 'Top paid Microsoft Store apps' }
            @{ Value = 'new-and-trending'; Tooltip = 'New and trending Microsoft Store apps' }
            @{ Value = 'most-popular'; Tooltip = 'Most popular Microsoft Store apps' }
            @{ Value = 'top-grossing'; Tooltip = 'Top grossing Microsoft Store apps' }
        )
    } else {
        @(
            @{ Value = 'top-free'; Tooltip = 'Top free Microsoft Store games' }
            @{ Value = 'top-paid'; Tooltip = 'Top paid Microsoft Store games' }
            @{ Value = 'top-grossing'; Tooltip = 'Top grossing Microsoft Store games' }
        )
    }

    foreach ($item in $items) {
        if ($item.Value -like "$WordToComplete*") {
            [System.Management.Automation.CompletionResult]::new($item.Value, $item.Value, 'ParameterValue', $item.Tooltip)
        }
    }
}

function Get-MicrosoftStoreCategoryCompletion {
    param(
        [Parameter(Mandatory)][ValidateSet('App', 'Game')][string]$Kind,
        [string]$WordToComplete = '',
        [hashtable]$BoundParameters = @{}
    )

    try {
        if (-not (Test-MicrosoftStoreWindowsPlatform)) {
            return
        }

        $market = if ($BoundParameters -and $BoundParameters.ContainsKey('Market')) { [string]$BoundParameters['Market'] } else { '' }
        $language = if ($BoundParameters -and $BoundParameters.ContainsKey('Language')) { [string]$BoundParameters['Language'] } else { '' }
        $cacheKey = "categories:$Kind|$market|$language"

        $categories = @(Get-MicrosoftStoreCachedCompletionValue -Key $cacheKey -Loader {
            $params = @{}
            if (-not [string]::IsNullOrWhiteSpace($market)) { $params['Market'] = $market }
            if (-not [string]::IsNullOrWhiteSpace($language)) { $params['Language'] = $language }
            if ($Kind -eq 'App') {
                @(Get-MicrosoftStoreAppCategory @params)
            } else {
                @(Get-MicrosoftStoreGameCategory @params)
            }
        })

        $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($cat in $categories) {
            $name = if ($cat.PSObject.Properties['Name'] -and -not [string]::IsNullOrWhiteSpace([string]$cat.Name)) {
                [string]$cat.Name
            } elseif ($cat.PSObject.Properties['Id'] -and -not [string]::IsNullOrWhiteSpace([string]$cat.Id)) {
                [string]$cat.Id
            } else {
                ''
            }
            if ([string]::IsNullOrWhiteSpace($name)) { continue }
            if ($name -like "$WordToComplete*" -and $seen.Add($name)) {
                $formatted = Format-MicrosoftStoreCompletionText -Value $name
                [System.Management.Automation.CompletionResult]::new($formatted, $name, 'ParameterValue', "$Kind category: $name")
            }
        }
    } catch {
        return
    }
}

function Get-MicrosoftStoreInstalledAppCompletion {
    param(
        [string]$WordToComplete = ''
    )

    try {
        if (-not (Test-MicrosoftStoreWindowsPlatform)) {
            return
        }

        $apps = @(Get-MicrosoftStoreCachedCompletionValue -Key 'installed-apps' -Loader {
            @(Get-MicrosoftStoreInstalledApp)
        })

        $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($app in $apps) {
            $candidates = @()
            if ($app.PSObject.Properties['Name'] -and -not [string]::IsNullOrWhiteSpace([string]$app.Name)) {
                $candidates += [PSCustomObject]@{ Value = [string]$app.Name; Tooltip = "Installed app: $($app.Name)" }
            }
            if ($app.PSObject.Properties['ProductId'] -and -not [string]::IsNullOrWhiteSpace([string]$app.ProductId)) {
                $display = if ($app.PSObject.Properties['Name'] -and $app.Name) { "$($app.Name) ($($app.ProductId))" } else { [string]$app.ProductId }
                $candidates += [PSCustomObject]@{ Value = [string]$app.ProductId; Tooltip = "Installed product ID: $display" }
            }

            foreach ($cand in $candidates) {
                if ($cand.Value -like "$WordToComplete*" -and $seen.Add($cand.Value)) {
                    $formatted = Format-MicrosoftStoreCompletionText -Value $cand.Value
                    [System.Management.Automation.CompletionResult]::new($formatted, $cand.Value, 'ParameterValue', $cand.Tooltip)
                }
            }
        }
    } catch {
        return
    }
}

function Get-MicrosoftStoreNativeCompletion {
    param(
        [string]$WordToComplete = '',
        [System.Management.Automation.Language.CommandAst]$CommandAst,
        [int]$CursorPosition = 0
    )

    try {
        if (-not (Test-MicrosoftStoreWindowsPlatform)) {
            return
        }

        $tokens = [System.Collections.Generic.List[string]]::new()
        if ($null -ne $CommandAst -and $CommandAst.CommandElements.Count -gt 1) {
            for ($i = 1; $i -lt $CommandAst.CommandElements.Count; $i++) {
                $el = $CommandAst.CommandElements[$i]
                if ($CursorPosition -gt 0 -and $el.Extent.StartOffset -ge $CursorPosition) {
                    break
                }
                if ($el -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
                    $tokens.Add($el.Value)
                } else {
                    $tokens.Add($el.Extent.Text)
                }
            }
        }

        # Top-level subcommand completion
        if ($tokens.Count -eq 0 -or ($tokens.Count -eq 1 -and -not [string]::IsNullOrEmpty($WordToComplete) -and $tokens[0] -ceq $WordToComplete)) {
            foreach ($sub in $script:storePublicSubcommands) {
                if ($sub.Name -like "$WordToComplete*") {
                    [System.Management.Automation.CompletionResult]::new($sub.Name, $sub.Name, 'ParameterValue', $sub.Tooltip)
                }
            }
            return
        }

        $subcommand = $tokens[0].ToLowerInvariant()
        $prevToken = if ($tokens.Count -ge 2) {
            if (-not [string]::IsNullOrEmpty($WordToComplete) -and $tokens[$tokens.Count - 1] -ceq $WordToComplete) {
                $tokens[$tokens.Count - 2]
            } else {
                $tokens[$tokens.Count - 1]
            }
        } else {
            $tokens[0]
        }

        # Option name completion
        if ($WordToComplete.StartsWith('-')) {
            if ($script:storeSubcommandOptions.ContainsKey($subcommand)) {
                foreach ($opt in $script:storeSubcommandOptions[$subcommand]) {
                    if ($opt -like "$WordToComplete*") {
                        [System.Management.Automation.CompletionResult]::new($opt, $opt, 'ParameterName', "store $subcommand $opt")
                    }
                }
            }
            return
        }

        # Option value completion
        if ($prevToken -ieq '--category') {
            $kind = if ($subcommand -eq 'browse-games') { 'Game' } else { 'App' }
            Get-MicrosoftStoreCategoryCompletion -Kind $kind -WordToComplete $WordToComplete
            return
        }

        if ($prevToken -ieq '--format') {
            foreach ($fmt in @('jsonl', 'table')) {
                if ($fmt -like "$WordToComplete*") {
                    [System.Management.Automation.CompletionResult]::new($fmt, $fmt, 'ParameterValue', "Output format: $fmt")
                }
            }
            return
        }

        if ($prevToken -ieq '--sort' -and $subcommand -in @('installed', 'updates')) {
            foreach ($sortVal in @('name', 'publisher', 'date')) {
                if ($sortVal -like "$WordToComplete*") {
                    [System.Management.Automation.CompletionResult]::new($sortVal, $sortVal, 'ParameterValue', "Sort by $sortVal")
                }
            }
            return
        }

        if ($prevToken -ieq '--filter' -and $subcommand -in @('installed', 'updates')) {
            Get-MicrosoftStoreInstalledAppCompletion -WordToComplete $WordToComplete
            return
        }

        # First positional slot after subcommand
        if ($prevToken -ieq $subcommand) {
            if ($subcommand -eq 'browse-apps') {
                Get-MicrosoftStoreListingTypeCompletion -Kind 'App' -WordToComplete $WordToComplete
                return
            }
            if ($subcommand -eq 'browse-games') {
                Get-MicrosoftStoreListingTypeCompletion -Kind 'Game' -WordToComplete $WordToComplete
                return
            }
            if ($subcommand -eq 'update') {
                Get-MicrosoftStoreInstalledAppCompletion -WordToComplete $WordToComplete
                return
            }
        }
    } catch {
        return
    }
}
