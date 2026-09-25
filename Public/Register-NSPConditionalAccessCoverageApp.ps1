function Register-NSPConditionalAccessCoverageApp {
    <#
    .SYNOPSIS
        Creates, repairs, or renews the unattended coverage app and its certificate on this host. Plan-only by default.
    .DESCRIPTION
        Registers 'NSP-M365-ConditionalAccess-Coverage' with only the application permissions in
        Get-NSPConditionalAccessGraphScopes -Purpose Coverage (read users, change group
        membership; no policy access), and a non-exportable certificate in -CertificateStore.
        The record goes under Config\Local\AppRegistrations\Coverage\<TenantId>.json.

        Run it on the host that will run the scheduled job, as an administrator, with the store of
        the account the task runs as: Cert:\LocalMachine\My for SYSTEM (the default). Re-running
        within 30 days of the certificate's expiry renews it; the job's report warns in time.
        Deleting the app in the tenant revokes the job's access.
    .EXAMPLE
        Register-NSPConditionalAccessCoverageApp
    .EXAMPLE
        Register-NSPConditionalAccessCoverageApp -TenantId $tenantId -Execute
    #>
    [CmdletBinding()]
    param(
        [string]$TenantId,
        [string]$CertificateStore = 'Cert:\LocalMachine\My',
        [switch]$Execute,
        [switch]$UseDeviceCode,
        [string]$ConfigRoot
    )

    Import-NSPM365Graph
    $registerArgs = @{
        AppName = 'NSP-M365-ConditionalAccess-Coverage'
        ApplicationPermissions = @(Get-NSPConditionalAccessGraphScopes -Purpose Coverage)
        RecordDirectory = Get-NSPConditionalAccessLocalPath -Kind CoverageApps -ConfigRoot $ConfigRoot
        CertificateStore = $CertificateStore
    }
    foreach ($name in 'TenantId', 'Execute', 'UseDeviceCode') {
        if ($PSBoundParameters.ContainsKey($name)) { $registerArgs[$name] = $PSBoundParameters[$name] }
    }
    Register-NSPGraphAppOnlyRegistration @registerArgs
}
