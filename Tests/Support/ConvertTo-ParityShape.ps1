# Normalizes a legacy captured body and a resolved body to one comparable shape.
# Only differences that are known and deliberate are normalized away:
#   - key casing: the legacy cmdlet bodies are PascalCase, REST is camelCase;
#   - casing of fixed Graph values (legacy 'Block', 'CompliantDevice', 'Android', 'Days');
#   - a scalar vs. a one-item array (legacy IncludeUserActions was a bare string);
#   - array order: these are sets to Graph;
#   - displayName and state, which change by design and are asserted separately.
# Anything else that differs is a parity failure.

$script:ParityListKeys = @(
    'includeUsers', 'excludeUsers', 'includeGroups', 'excludeGroups', 'includeRoles', 'excludeRoles',
    'includeApplications', 'excludeApplications', 'includeUserActions',
    'includePlatforms', 'excludePlatforms', 'includeLocations', 'excludeLocations',
    'clientAppTypes', 'signInRiskLevels', 'builtInControls'
)
$script:ParityValueKeys = @('builtInControls', 'includePlatforms', 'excludePlatforms', 'clientAppTypes', 'type')

function ConvertTo-LowerFirst {
    param([string]$Text)
    if (-not $Text) { return $Text }
    $Text.Substring(0, 1).ToLowerInvariant() + $Text.Substring(1)
}

function ConvertTo-ParityShape {
    param($Value, [string]$Key)

    if ($null -eq $Value) { return $null }

    $pairs = $null
    if ($Value -is [System.Collections.IDictionary]) {
        $pairs = foreach ($k in $Value.Keys) { [pscustomobject]@{ Key = [string]$k; Value = $Value[$k] } }
    } elseif ($Value -is [System.Management.Automation.PSCustomObject]) {
        $pairs = foreach ($p in $Value.PSObject.Properties) { [pscustomobject]@{ Key = $p.Name; Value = $p.Value } }
    }
    if ($null -ne $pairs) {
        $result = [ordered]@{}
        foreach ($pair in @($pairs) | Sort-Object { ConvertTo-LowerFirst $_.Key }) {
            $name = ConvertTo-LowerFirst $pair.Key
            $converted = ConvertTo-ParityShape -Value $pair.Value -Key $name
            if ($null -eq $converted) { continue }
            if ($converted -is [System.Collections.IDictionary] -and $converted.Count -eq 0) { continue }
            if ($converted -is [array] -and $converted.Count -eq 0) { continue }
            $result[$name] = $converted
        }
        return $result
    }

    $isList = $Key -in $script:ParityListKeys
    if ($isList -or ($Value -is [System.Collections.IEnumerable] -and $Value -isnot [string])) {
        $items = @($Value | Where-Object { $null -ne $_ } | ForEach-Object {
                if ($Key -in $script:ParityValueKeys) { ConvertTo-LowerFirst ([string]$_) } else { $_ }
            })
        return , @($items | Sort-Object)
    }
    if ($Key -in $script:ParityValueKeys -and $Value -is [string]) { return ConvertTo-LowerFirst $Value }
    $Value
}

function Get-ParityJson {
    param($Body)
    $shape = ConvertTo-ParityShape -Value $Body
    foreach ($ignored in 'displayName', 'state') { if ($shape.Contains($ignored)) { $shape.Remove($ignored) } }
    ConvertTo-Json -InputObject $shape -Depth 20 -Compress
}
