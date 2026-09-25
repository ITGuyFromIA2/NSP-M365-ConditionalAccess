# NSP.M365.ConditionalAccess

Conditional Access policy-as-code for Microsoft Entra tenants. Policy definitions are data files.
A per-tenant profile binds their symbolic references (groups, breakglass accounts, named
locations) to real object IDs. Every tenant change goes through the same staged flow as
NSP.M365.IntuneApps: discover, validate, plan, approve, execute one item at a time, record.

**Status:** policy definitions, validation, and offline resolution are in place. Nothing talks to
a tenant yet, so the working tool is still the legacy wizard under [`Legacy/`](Legacy/README.md).
The roadmap and decision log are in [PLAN.md](PLAN.md). To write a policy, see
[docs/PolicyDefinitions.md](docs/PolicyDefinitions.md).

## Requirements

- Windows PowerShell 5.1 or PowerShell 7
- `Microsoft.Graph.Authentication` once tenant operations are implemented
- A signed-in operator with the Conditional Access Administrator or Security Administrator role

## First run in a tenant

Needs `NSP.M365.Graph`, either installed or checked out as `NSP-PoSHToolkits\NSP-Graph`. It is loaded
automatically. Run in a dev tenant before any client tenant.

```powershell
Import-Module .\NSP.M365.ConditionalAccess.psd1

# 1. Create this tool's own app in the tenant. The first run only shows a plan.
Register-NSPConditionalAccessAppRegistration                 # sign in as a tenant admin; review the plan
Register-NSPConditionalAccessAppRegistration -Execute        # confirm prompt names the tenant + actions

# 2. Sign in as that app, then take a read-only snapshot.
Connect-NSPConditionalAccessGraph -Tenant 'contoso.onmicrosoft.com'   # tenant ID or default domain, quoted
$inventory = Get-NSPConditionalAccessInventory -Save
$inventory.RoleTableCheck | Where-Object Status -ne 'Match'

# 3. Build the tenant profile (offline, from the snapshot) and run the preflight.
$tenantProfile = New-NSPConditionalAccessTenantProfile -Inventory $inventory -Interactive
Test-NSPConditionalAccessTenant -Inventory $inventory -TenantProfile $tenantProfile.Path | Format-Table -Wrap

# 4. Plan (offline), review, and decide. Nothing runs until an item is Approved.
$plan = New-NSPConditionalAccessDeploymentPlan -Inventory $inventory -TenantProfile $tenantProfile.Path -Save
Get-NSPConditionalAccessPlanSummary -Plan $plan.Path | Format-Table -Wrap
($plan.Items | Where-Object ItemId -eq 'NSP-BASE-MFA-01').Differences     # field-level detail
Set-NSPConditionalAccessPlanDecision -Plan $plan.Path -ItemId 'NSP-BASE-GEO-01' -Decision Approve
```

Steps 3 and 4 work from saved files, so they can be repeated without signing in again.

```powershell
# 5. Run the approved items: a journal first, then a preview, then execution (confirms each item).
$run = New-NSPConditionalAccessDeploymentRun -Plan $plan.Path
Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path
Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path -Execute
```

Before the first run in any tenant, follow [docs/FirstLiveRun.md](docs/FirstLiveRun.md).

The profile builder never picks breakglass for you. It lists the accounts that existing policies
exclude, the directory-sync accounts, and any breakglass-named users, and asks you to sort each
one. Group slots and country locations are proposed from the snapshot. A slot with no match is
recorded as missing, for the planner to create.

`ConvertTo-NSPConditionalAccessSanitizedInventory` turns a snapshot into a test fixture with every
tenant identifier replaced. It refuses to return anything if an original identifier would survive.

Registration uses the Graph SDK's default app with application-management scopes. Every later
sign-in uses this tool's own app. Deleting `NSP-M365-ConditionalAccess` in the tenant revokes all
of its access.

## Validation

```powershell
.\tools\Test-Repo.ps1
```

This runs a client-data gate, a parser check, a Windows PowerShell 5.1 import check, PSScriptAnalyzer, and
Pester 5+. `-InstallDeps` installs missing test dependencies through NSP.Bootstrap.

## Local state

Tenant profiles (`Config/Local/`) and inventories, plans, and run journals
(`.nsp-conditionalaccess/`) contain client identifiers. They are ignored by Git and must never be
committed.
