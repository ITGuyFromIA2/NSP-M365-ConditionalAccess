function Get-NSPConditionalAccessInventory {
    <#
    .SYNOPSIS
        Read-only snapshot of a tenant's Conditional Access state and the directory objects policies depend on.
    .DESCRIPTION
        Makes GET requests only. Requires a session for the tenant from
        Connect-NSPConditionalAccessGraph. Captures:
          - organization identity and hybrid state (onPremisesSyncEnabled);
          - every Conditional Access policy and named location;
          - security groups, with sync state (used to bind group slots and spot duplicate names);
          - breakglass candidates (display name or UPN starting with 'breakglass');
          - directory role templates, cross-checked against the module's role table;
          - service principals for each application name the definitions reference.

        The result's Directory property is the -Directory input for
        Resolve-NSPConditionalAccessPolicy. Only names matching exactly one service principal are
        included; ambiguous and missing names are listed separately.

        -Save writes the snapshot under .nsp-conditionalaccess\inventory\<TenantId>\ (Git-ignored).
        It contains client identifiers and must never be committed.
    .EXAMPLE
        Connect-NSPConditionalAccessGraph -Tenant contoso.onmicrosoft.com
        $inventory = Get-NSPConditionalAccessInventory -Save
    #>
    [CmdletBinding()]
    param(
        [string[]]$ApplicationName,
        [switch]$Save,
        [string]$ConfigRoot
    )

    Import-NSPM365Graph
    $context = Connect-NSPGraph -Scopes @(Get-NSPConditionalAccessGraphScopes) -Optional
    if (-not $context) { throw 'No Graph session. Run Connect-NSPConditionalAccessGraph -Tenant <tenant> first.' }
    $missing = @(Get-NSPConditionalAccessGraphScopes | Where-Object { $_ -notin @($context.Scopes) })
    if ($missing.Count) { throw "The Graph session lacks $($missing -join ', '). Run Connect-NSPConditionalAccessGraph -Tenant <tenant>." }

    if (-not $PSBoundParameters.ContainsKey('ApplicationName')) {
        $ApplicationName = @(Get-NSPConditionalAccessDefinition | ForEach-Object {
                foreach ($section in 'Include', 'Exclude') {
                    if ($_['Applications'] -is [System.Collections.IDictionary]) { $_['Applications'][$section] }
                }
            } | Where-Object { $_ -match '^\{App:(.+)\}$' } | ForEach-Object { $Matches[1] } | Sort-Object -Unique)
    }

    function Get-Query {
        param([string]$Path, [string]$Filter, [string]$Select)
        $query = @()
        if ($Filter) { $query += "`$filter=$([uri]::EscapeDataString($Filter))" }
        if ($Select) { $query += "`$select=$Select" }
        if ($query) { "$Path`?$($query -join '&')" } else { $Path }
    }

    $organization = @((Invoke-NSPGraphRequest -Uri (Get-Query 'organization' -Select 'id,displayName,verifiedDomains,onPremisesSyncEnabled,countryLetterCode'))['value'])[0]
    if ($organization['id'] -ne $context.TenantId) {
        throw "Organization $($organization['id']) does not match the session tenant $($context.TenantId)."
    }
    $defaultDomain = @($organization['verifiedDomains'] | Where-Object { $_ -and $_['isDefault'] })[0]

    $policies = @(Invoke-NSPGraphCollection -Uri 'identity/conditionalAccess/policies')
    $namedLocations = @(Invoke-NSPGraphCollection -Uri 'identity/conditionalAccess/namedLocations')
    $groups = @(Invoke-NSPGraphCollection -Uri (Get-Query 'groups' "securityEnabled eq true" 'id,displayName,onPremisesSyncEnabled,mailEnabled,securityEnabled,groupTypes'))
    $breakGlass = @(Invoke-NSPGraphCollection -Uri (Get-Query 'users' "startswith(displayName,'breakglass') or startswith(userPrincipalName,'breakglass')" 'id,displayName,userPrincipalName,accountEnabled,onPremisesSyncEnabled'))
    $roleTemplates = @(Invoke-NSPGraphCollection -Uri (Get-Query 'directoryRoleTemplates' -Select 'id,displayName'))

    $applications = [ordered]@{}
    $ambiguous = [System.Collections.Generic.List[object]]::new()
    $notFound = [System.Collections.Generic.List[string]]::new()
    foreach ($name in $ApplicationName) {
        $matched = @(Invoke-NSPGraphCollection -Uri (Get-Query 'servicePrincipals' "displayName eq '$($name -replace "'", "''")'" 'id,appId,displayName'))
        switch ($matched.Count) {
            0 { $notFound.Add($name) }
            1 { $applications[$name] = $matched[0]['appId'] }
            default { $ambiguous.Add([pscustomobject]@{ Name = $name; AppIds = @($matched | ForEach-Object { $_['appId'] }) }) }
        }
    }

    $roleTableCheck = foreach ($entry in (Get-NSPConditionalAccessRoleTable).GetEnumerator() | Sort-Object Key) {
        $template = @($roleTemplates | Where-Object { $_['id'] -eq $entry.Value })[0]
        $status = if (-not $template) { 'Missing' }
        elseif (($template['displayName'] -replace '[^A-Za-z]', '') -eq $entry.Key) { 'Match' }
        else { 'NameDiffers' }
        [pscustomobject]@{
            Name = $entry.Key
            TemplateId = $entry.Value
            TenantDisplayName = if ($template) { $template['displayName'] } else { $null }
            Status = $status
        }
    }

    $inventory = [pscustomobject][ordered]@{
        SchemaVersion = 1
        CapturedAtUtc = (Get-Date).ToUniversalTime().ToString('o')
        TenantId = $context.TenantId
        TenantDomain = if ($defaultDomain) { $defaultDomain['name'] } else { $null }
        Hybrid = [bool]$organization['onPremisesSyncEnabled']
        Organization = $organization
        Policies = $policies
        NamedLocations = $namedLocations
        Groups = $groups
        BreakGlassCandidates = $breakGlass
        RoleTemplates = $roleTemplates
        RoleTableCheck = @($roleTableCheck)
        Directory = [ordered]@{ Applications = $applications }
        AmbiguousApplications = $ambiguous.ToArray()
        MissingApplications = $notFound.ToArray()
        SavedPath = $null
    }

    if ($Save) {
        $directory = Join-Path (Get-NSPConditionalAccessLocalPath -Kind Inventory -ConfigRoot $ConfigRoot) $context.TenantId
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
        $inventory.SavedPath = Join-Path $directory ((Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmss') + '.json')
        ConvertTo-Json -InputObject $inventory -Depth 32 | Set-Content -LiteralPath $inventory.SavedPath -Encoding UTF8
    }
    $inventory
}
