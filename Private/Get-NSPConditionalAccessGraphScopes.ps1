function Get-NSPConditionalAccessGraphScopes {
    <#
    .SYNOPSIS
        The one list of delegated Graph scopes every routine connection in this module requests.
    .DESCRIPTION
        Every call site that connects to Graph uses this list, including the app-registration
        bootstrap's granted-permissions list. A narrower ad-hoc list at any call site makes
        whichever action runs first establish a narrow token, and the next action re-prompts
        (the NSP-IntuneApps lesson; see its Get-NSPGraphRoutineScopes).

        The signed-in operator also needs the Conditional Access Administrator or Security
        Administrator role; scopes alone do not authorize policy writes.
    .EXAMPLE
        Connect-MgGraph -Scopes (Get-NSPConditionalAccessGraphScopes)
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param()
    @(
        'Policy.Read.All'                      # read policies and named locations
        'Policy.ReadWrite.ConditionalAccess'   # create/update policies and named locations
        'Application.Read.All'                 # resolve service principals named in policies
        'Group.ReadWrite.All'                  # resolve groups; planned, approved group creation
        'User.Read.All'                        # resolve breakglass and named users
        'RoleManagement.Read.Directory'        # resolve directory role templates
        'Organization.Read.All'                # tenant identity and onPremisesSyncEnabled
        'AuditLog.Read.All'                    # report-only sign-in results before promotion (needs Entra ID P1)
    )
}
