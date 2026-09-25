# NSP.M365.ConditionalAccess

Conditional Access policy-as-code for Microsoft Entra tenants. Policy definitions are data files.
A per-tenant profile binds their symbolic references (groups, breakglass accounts, named
locations) to real object IDs. Every tenant change goes through the same staged flow as
NSP.M365.IntuneApps: discover, validate, plan, approve, execute one item at a time, record.

**Status:** discovery, planning, and execution have run against a dev tenant. Promotion to On,
TravelMFA, CatchAll coverage (interactive and scheduled), and the dashboard are built and tested
offline, but have not run in a tenant yet. The legacy wizard under [`Legacy/`](Legacy/README.md)
stays for reference until Phase 8. The roadmap and decision log are in [PLAN.md](PLAN.md). To
write a policy, see [docs/PolicyDefinitions.md](docs/PolicyDefinitions.md).

## Dashboard

```powershell
.\Start-NSPConditionalAccess.ps1            # or: Import-Module .\NSP.M365.ConditionalAccess.psd1; Start-NSPConditionalAccess
```

Menus: Discover, Tenant profile, Deploy policies, Enforce, Travel, and Coverage, plus [0] for
the connection and app registration. Every change is a plan reviewed item by item, then a run that
confirms again per item. The dashboard calls the same commands as below.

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

### Enforce (report-only to On)

New policies are always created in report-only. Promotion is its own gated plan: only owned
policies that match their definition, blocked by preflight errors, and warned about a short soak
or sign-ins they would have blocked.

```powershell
$impact = Get-NSPConditionalAccessReportOnlyImpact -Days 14 -Save        # needs Entra ID P1
$plan = New-NSPConditionalAccessPromotionPlan -Inventory $inventory -TenantProfile $profilePath -Impact $impact -Save
Get-NSPConditionalAccessPlanSummary -Plan $plan.Path | Format-Table -Wrap
Set-NSPConditionalAccessPlanDecision -Plan $plan.Path -ItemId 'NSP-ADMIN-MFA-01' -Decision Approve
# then New-/Invoke-NSPConditionalAccessDeploymentRun as above. -TargetState ReportOnly rolls back.
```

### Travel

```powershell
Add-NSPConditionalAccessTravel -TenantProfile $profilePath -Country 'CA'                                   # standing allowance
Add-NSPConditionalAccessTravel -TenantProfile $profilePath -TripName 'Sales Tokyo' -Country 'FR', 'JP' -EndDate '2026-10-30'
```

Then plan and run: the travel group, any missing country location, the travel policy (report-only),
and the shared session policy. After the travel policy is promoted to On, the next plan excludes the
group from NSP-BASE-GEO-01. Trips retire after their end date (or `Remove-NSPConditionalAccessTravel`)
in the reverse order: GEO-01 first, then the travel policy.

### Coverage (MFACatchAll)

Finds enabled users in none of EnableMFA, RestrictExternal, or MFACatchAll: cloud-only users
through Graph, AD users (minus the exempt group) through the ActiveDirectory module, or both for a
hybrid tenant. **Adding to MFACatchAll restricts access**, so every add is reviewed, and a plan
with an unreadable group or too many adds is held.

```powershell
$coverage = Get-NSPConditionalAccessCoverage -TenantProfile $profilePath -Save
$plan = New-NSPConditionalAccessCoveragePlan -Coverage $coverage -Save
Get-NSPConditionalAccessPlanSummary -Plan $plan.Path | Format-Table -Wrap
```

Scheduled coverage is opt-in per tenant. It uses a second app with only User.Read.All and
GroupMember.ReadWrite.All and a certificate on the job host, with a stricter add cap:

```powershell
Register-NSPConditionalAccessCoverageApp -Execute                        # elevated, on the job host
Install-NSPConditionalAccessCoverageTask -TenantProfile $profilePath -Execute
Set-NSPConditionalAccessCoverageSetting -TenantProfile $profilePath -ScheduledEnabled $false   # kill switch
```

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
