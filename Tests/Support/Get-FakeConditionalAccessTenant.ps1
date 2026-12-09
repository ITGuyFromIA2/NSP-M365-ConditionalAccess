# In-memory tenant for the Fake transport: Conditional Access policies, named locations, groups,
# custom authentication strengths, and the Security Defaults setting, seeded from an inventory. PATCH replaces each top-level property it names, and a
# null value removes it. A test can inject a failure: $state.FailNext = @{ Method = 'GET'; Match = 'policies/'; Times = 1 }.
function ConvertFrom-TestJson {
    # ConvertFrom-Json -AsHashtable for both hosts: Windows PowerShell 5.1 has no -AsHashtable, so its objects are converted here.
    param([Parameter(Mandatory)][string]$Json)
    if ($PSVersionTable.PSVersion.Major -ge 6) { return ConvertFrom-Json -InputObject $Json -AsHashtable }
    $convert = {
        param($Value)
        $self = $MyInvocation.MyCommand.ScriptBlock
        if ($Value -is [System.Management.Automation.PSCustomObject]) {
            $table = @{}
            foreach ($property in $Value.PSObject.Properties) { $table[$property.Name] = & $self $property.Value }
            return $table
        }
        if ($Value -is [array]) {
            $items = @(foreach ($item in $Value) { , (& $self $item) })
            return , $items
        }
        $Value
    }
    & $convert (ConvertFrom-Json -InputObject $Json)
}

function Get-FakeConditionalAccessTenant {
    param([Parameter(Mandatory)]$Inventory)

    # A variable, not a function: GetNewClosure() captures variables only.
    $fromJson = ${function:ConvertFrom-TestJson}
    $toStore = { param($Value) if ($null -eq $Value) { return $null }; & $fromJson (ConvertTo-Json -InputObject $Value -Depth 32) }.GetNewClosure()
    $state = @{
        Counter = 0
        Policies = [ordered]@{}
        Groups = [ordered]@{}
        Locations = [ordered]@{}
        Strengths = [ordered]@{}
        SecurityDefaults = @{ isEnabled = $false }
        Writes = [System.Collections.Generic.List[string]]::new()
        # Each write body as the real transport serializes it, so tests can check the wire shape.
        Bodies = [System.Collections.Generic.List[string]]::new()
        FailNext = $null
        AfterWrite = $null
        # Propagation lag: after a PATCH, this many reads of that object still return the old version.
        StaleReads = 0
        PreImages = @{}
        # Security Defaults lag (seen live): after it is turned off, this many policy enables are
        # still refused, as Invoke-MgGraphRequest reports them (request, headers, JSON body).
        SecurityDefaultsLag = 0
    }
    foreach ($p in @($Inventory.Policies)) { $h = & $toStore $p; $state.Policies[$h.id] = $h }
    foreach ($g in @($Inventory.Groups)) { $h = & $toStore $g; $state.Groups[$h.id] = $h }
    foreach ($l in @($Inventory.NamedLocations)) { $h = & $toStore $l; $state.Locations[$h.id] = $h }
    foreach ($s in @($Inventory.AuthenticationStrengths | Where-Object { $_ })) { $h = & $toStore $s; $state.Strengths[$h.id] = $h }
    if ($Inventory.PSObject.Properties['SecurityDefaults'] -and $Inventory.SecurityDefaults.Available) { $state.SecurityDefaults.isEnabled = [bool]$Inventory.SecurityDefaults.IsEnabled }

    $responder = {
        param($Method, $Uri, $Body)
        $decoded = [uri]::UnescapeDataString($Uri) -replace '^v1\.0/', ''
        $path = $decoded -replace '\?.*$', ''
        if ($state.FailNext -and $state.FailNext.Method -eq $Method -and $path -match $state.FailNext.Match -and $state.FailNext.Times -gt 0) {
            $state.FailNext.Times--
            throw "Injected failure: $Method $path"
        }
        if ($path -eq 'policies/identitySecurityDefaultsEnforcementPolicy') {
            if ($Method -eq 'GET') { return @{ id = '00000000-0000-0000-0000-000000000005'; isEnabled = $state.SecurityDefaults.isEnabled } }
            if ($Method -eq 'PATCH') {
                $state.Writes.Add('PATCH securityDefaults')
                $state.Bodies.Add((ConvertTo-Json -InputObject $Body -Depth 32 -Compress))
                if ([bool]$Body.isEnabled -and @($state.Policies.Values | Where-Object { $_.state -eq 'enabled' }).Count) { throw 'BadRequest: Conditional Access policies are enabled. Disable them before enabling Security Defaults.' }
                $state.SecurityDefaults.isEnabled = [bool]$Body.isEnabled
                return $null
            }
        }
        $state.Counter++
        $newId = '10000000-0000-4000-8000-{0:D12}' -f $state.Counter
        $store = $null
        $collection = $null
        switch -Regex ($path) {
            '^identity/conditionalAccess/policies(/(?<id>.+))?$' { $store = $state.Policies; $collection = 'policies' }
            '^identity/conditionalAccess/namedLocations(/(?<id>.+))?$' { $store = $state.Locations; $collection = 'namedLocations' }
            '^groups(/(?<id>.+))?$' { $store = $state.Groups; $collection = 'groups' }
            '^policies/authenticationStrengthPolicies(/(?<id>.+))?$' { $store = $state.Strengths; $collection = 'authenticationStrengthPolicies' }
        }
        if ($null -eq $store) { throw "Fake tenant cannot handle $Method $path" }
        $id = $Matches['id']
        if ($Method -ne 'GET') {
            $state.Writes.Add("$Method $collection$(if ($id) { "/$id" })")
            $state.Bodies.Add((ConvertTo-Json -InputObject $Body -Depth 32 -Compress))
        }

        switch ($Method) {
            'GET' {
                if ($id) {
                    if (-not $store.Contains($id)) { throw "Request_ResourceNotFound: $collection/$id" }
                    if ($state.StaleReads -gt 0 -and $state.PreImages.Contains($id)) {
                        $state.StaleReads--
                        return (& $toStore $state.PreImages[$id])
                    }
                    return (& $toStore $store[$id])
                }
                $items = @($store.Values)
                if ($decoded -match "displayName eq '(.+?)'") { $name = $Matches[1] -replace "''", "'"; $items = @($items | Where-Object { $_.displayName -ceq $name }) }
                return @{ value = @($items | ForEach-Object { & $toStore $_ }) }
            }
            'POST' {
                $item = & $toStore $Body
                $item['id'] = $newId
                if ($collection -eq 'policies') { $item['createdDateTime'] = (Get-Date).ToString('o') }
                if ($collection -eq 'authenticationStrengthPolicies') { $item['policyType'] = 'custom' }
                $store[$newId] = $item
                if ($state.AfterWrite) { & $state.AfterWrite $collection $store[$newId] }
                return (& $toStore $item)
            }
            'PATCH' {
                if (-not $store.Contains($id)) { throw "Request_ResourceNotFound: $collection/$id" }
                $patch = & $toStore $Body
                if ($collection -eq 'policies' -and $patch['state'] -eq 'enabled' -and $state.SecurityDefaultsLag -gt 0) {
                    $state.SecurityDefaultsLag--
                    throw ("PATCH https://graph.microsoft.com/v1.0/identity/conditionalAccess/policies/$id`nHTTP/1.1 400 Bad Request`nTransfer-Encoding: chunked`nVary: Accept-Encoding`nStrict-Transport-Security: max-age=31536000`nrequest-id: 00000000-0000-0000-0000-00000000aaaa`nx-ms-ags-diagnostic: {`"ServerInfo`":{`"DataCenter`":`"Example`"}}`nDate: Wed, 09 Dec 2026 18:00:00 GMT`nContent-Type: application/json`n`n" +
                        '{"error":{"code":"BadRequest","message":"Security Defaults is enabled in the tenant. You must disable Security defaults before enabling a Conditional Access policy.","innerError":{"date":"2026-12-09T18:00:00","request-id":"00000000-0000-0000-0000-00000000aaaa"}}}')
                }
                if ($collection -eq 'policies' -and $patch['state'] -eq 'enabled' -and $state.SecurityDefaults.isEnabled) { throw 'BadRequest: Security Defaults is enabled in the tenant. Disable it before enabling a Conditional Access policy.' }
                if ($state.StaleReads -gt 0) { $state.PreImages[$id] = & $toStore $store[$id] }
                foreach ($key in @($patch.Keys)) {
                    if ($null -eq $patch[$key]) { $store[$id].Remove($key) } else { $store[$id][$key] = $patch[$key] }
                }
                if ($state.AfterWrite) { & $state.AfterWrite $collection $store[$id] }
                return $null
            }
            'DELETE' {
                if (-not $store.Contains($id)) { throw "Request_ResourceNotFound: $collection/$id" }
                $store.Remove($id)
                return $null
            }
        }
        throw "Fake tenant cannot handle $Method $path"
    }.GetNewClosure()

    @{ State = $state; Responder = $responder }
}
