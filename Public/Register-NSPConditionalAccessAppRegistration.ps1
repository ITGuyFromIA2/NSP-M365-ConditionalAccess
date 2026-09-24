function Register-NSPConditionalAccessAppRegistration {
    <#
    .SYNOPSIS
        Creates or repairs this tool's own app registration in the connected tenant. Plan-only by default.
    .DESCRIPTION
        Registers the delegated-only public client 'NSP-M365-ConditionalAccess' with admin
        consent for exactly Get-NSPConditionalAccessGraphScopes, and records it under
        Config\Local\AppRegistrations\<TenantId>.json. Deleting the app in the tenant revokes
        everything it was granted.

        One registration per client tenant for now (PLAN.md, option A). Moving later to a single
        multi-tenant app changes only the recorded ClientId.

        Sign-in uses the Graph SDK's default app with application-management scopes. This is the
        only step that does. Pass -TenantId to fail fast if the sign-in lands in the wrong tenant.
        With -Execute, a confirmation prompt names the tenant and every action before anything is
        written.
    .EXAMPLE
        Register-NSPConditionalAccessAppRegistration
    .EXAMPLE
        Register-NSPConditionalAccessAppRegistration -TenantId $tenantId -Execute
    #>
    [CmdletBinding()]
    param(
        [string]$TenantId,
        [string]$AdoptClientId,
        [switch]$Execute,
        [switch]$UseDeviceCode,
        [string]$ConfigRoot
    )

    Import-NSPM365Graph
    $registerArgs = @{
        AppName = 'NSP-M365-ConditionalAccess'
        DelegatedScopes = @(Get-NSPConditionalAccessGraphScopes)
        RecordDirectory = Get-NSPConditionalAccessLocalPath -Kind AppRegistrations -ConfigRoot $ConfigRoot
    }
    foreach ($name in 'TenantId', 'AdoptClientId', 'Execute', 'UseDeviceCode') {
        if ($PSBoundParameters.ContainsKey($name)) { $registerArgs[$name] = $PSBoundParameters[$name] }
    }
    # With -Execute, Register-NSPGraphAppRegistration asks for confirmation once it knows the
    # tenant, its domain, and the exact actions.
    Register-NSPGraphAppRegistration @registerArgs
}
