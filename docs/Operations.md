# Operating NSP.M365.ConditionalAccess

The runbook for technicians: every task, in the order you meet it. The commands below are what the
dashboard runs, for scripting or when you want the detail.

The dashboard (`.\Start-NSPConditionalAccess.ps1`) is the usual way in:
- **The main screen.** The tenant, the session, the inventory's age, Security Defaults, each
  policy's status, and what needs attention.
- **"What do you want to do?"** Lists the tasks below. Each explains itself, asks its questions,
  plans only its own items, and walks through the review and the run.
- **Waiting items.** When a policy has to wait for a group or location the same task creates,
  the dashboard re-inventories and offers it in a second pass.
- **H, "How it fits together".** Lays out the pieces (templates, tenant profile, plan, run) and
  where each kind of change is made, then maps every policy in plain words: who, which apps,
  where, what it requires, and its status in this tenant.
- **N, new tenant.** Registers the app, signs in, takes an inventory, and builds the profile, in
  that order.
- **A, all tools.** Every single step by category.
- **Progress.** Anything slow shows a PowerShell progress bar saying what it is doing and whether it
  reads or writes: the inventory (each step), a run (each item and stage, and the read-back
  waits), sign-in logs, coverage, travel overlap, and planning. Sign-ins say they wait on the browser.
- **Fresh inventories.** The dashboard takes one (read-only) when it opens signed in, after you
  sign in, and after any run.

| Dashboard task | Section |
|---|---|
| N New tenant | [Onboard a tenant](#onboard-a-tenant) |
| Deploy policies from the templates | [Deploy policies](#deploy-policies) |
| Turn policies on | [Enforce](#enforce-report-only-to-on) |
| Add travel | [Travel](#travel) |
| Change who a policy applies to | [Who a policy applies to](#who-a-policy-applies-to) |
| Update trusted locations | [Trusted locations](#trusted-locations) |
| Protect MFA setup | [Security-info registration](#security-info-registration-tap) |
| Find users without MFA coverage | [Coverage](#coverage-mfacatchall) |
| Add users to MFA groups | [Bulk add to EnableMFA](#bulk-add-to-enablemfa-onboarding-acquisitions-new-sites) |
| Check tenant health | `Test-NSPConditionalAccessTenant`, with what to do for each finding |
| Undo or resume a run | [Undo a run](#undo-a-run) |

Every change follows the same pattern:

1. **Read.** Take an inventory, or read coverage or sign-in results. Nothing changes.
2. **Plan.** Build a plan offline. Nothing changes.
3. **Decide.** Approve or skip each item.
4. **Run.** Only approved items run, one at a time, and each asks for confirmation. Just before
   writing, the tool re-reads the tenant and refuses if anything changed since the plan.
5. **Verify.** Re-inventory and re-plan. What you applied shows as `NoChange`.

Anything a run did can be reversed with an undo plan (see "Undo a run").

```powershell
Import-Module .\NSP.M365.ConditionalAccess.psd1
$profilePath = '.\Config\Local\TenantProfiles\<tenant id>.json'
```

## Contents

- [Onboard a tenant](#onboard-a-tenant)
- [Deploy policies](#deploy-policies)
- [Hybrid groups: create, sync, bind](#hybrid-groups-create-sync-bind)
- [Enforce (report-only to On)](#enforce-report-only-to-on)
- [Who a policy applies to](#who-a-policy-applies-to)
- [Trusted locations](#trusted-locations)
- [Security-info registration (TAP)](#security-info-registration-tap)
- [Travel](#travel)
- [Coverage (MFACatchAll)](#coverage-mfacatchall)
- [Scheduled coverage](#scheduled-coverage)
- [Undo a run](#undo-a-run)
- [Cleanup](#cleanup)
- [Troubleshooting](#troubleshooting)

## Onboard a tenant

Do the dev tenant first. You need Global Administrator (or Application Administrator plus Privileged
Role Administrator) for the one-time registration, and Conditional Access Administrator or Security
Administrator afterwards.

```powershell
# 1. The tool's own app (NSP-M365-ConditionalAccess). The first call only shows a plan.
Register-NSPConditionalAccessAppRegistration
Register-NSPConditionalAccessAppRegistration -Execute

# 2. Sign in as that app and take a read-only snapshot.
Connect-NSPConditionalAccessGraph -Tenant 'contoso.onmicrosoft.com'     # or -UseDeviceCode
$inventory = Get-NSPConditionalAccessInventory -Save
$inventory.RoleTableCheck | Where-Object Status -ne 'Match'           # expect nothing

# 3. The tenant profile: breakglass, service accounts, group slots, country locations.
New-NSPConditionalAccessTenantProfile -Inventory $inventory -Interactive
Test-NSPConditionalAccessTenant -Inventory $inventory -TenantProfile $profilePath | Format-Table -Wrap
```

The profile builder never picks breakglass for you. It lists every account excluded by existing
policies, the directory-sync accounts, and any breakglass-named users, and asks about each one.
`LockoutRisk` in the preflight means an enabled block policy reaches breakglass and doesn't
exclude it: fixing that is the first deployment. A policy scoped to groups counts only if breakglass
is a member (the inventory records breakglass memberships).

**A tenant set up before this tool** (older NSP naming, its own group names, per-country travel
policies): the profile builder proposes each slot's group from the policy that uses it, and the plan
matches older names such as `NSP - Admin - MFA Policy (Exempt Admin)`. Import the travel policies
before the first plan (see [Travel](#travel)), so `NSP-BASE-GEO-01` keeps excluding their groups.
When adopting a block policy, the plan names every exclusion it would remove: read that first.

Re-run registration with `-Execute` whenever the module's permission list grows. It only adds
consent, never removes it. The operator scopes grew on 2026-09-25 (`AuditLog.Read.All`).

## Deploy policies

```powershell
$inventory = Get-NSPConditionalAccessInventory -Save
$plan = New-NSPConditionalAccessDeploymentPlan -Inventory $inventory -TenantProfile $profilePath -Save
Get-NSPConditionalAccessPlanSummary -Plan $plan.Path | Format-Table -Wrap
(Get-Content $plan.Path | ConvertFrom-Json).Items | Where-Object ItemId -eq 'NSP-BASE-MFA-01' | ForEach-Object Differences

Set-NSPConditionalAccessPlanDecision -Plan $plan.Path -ItemId 'NSP-BASE-GEO-01', 'group*' -Decision Approve
Set-NSPConditionalAccessPlanDecision -Plan $plan.Path -ItemId 'NSP-BASE-MFA-01' -Decision Skip -Note 'Keep the 30-day frequency for now'

$run = New-NSPConditionalAccessDeploymentRun -Plan $plan.Path
Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path              # preview
Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path -Execute     # confirms each item; A = all
```

What the actions mean:

| Action | Meaning |
|---|---|
| `Create` | No matching policy exists. Created in **report-only** (travel policies: On while GEO-01 is On; see [Travel](#travel)). |
| `AdoptOrReview` | An existing policy matches (exactly, by legacy name, or by similarity). Approving renames it to the standard, applies the definition, and keeps its state. Read `Differences`: anything it would remove is listed. |
| `UpdateInPlace` / `Drifted` | An owned policy differs: the definition changed, or someone edited it. Approving reapplies the definition. |
| `NoChange` | Nothing to do. |
| `PendingPrerequisite` / `BlockedPrerequisite` | Waits on items in this plan, or on something the tool can't create (an app such as Apple Business Manager). |
| `Conflict` | Several live policies fit. Resolve by hand, then re-plan. |
| `Deselected` | An owned policy the tenant's options no longer select (for example REG-01 after switching to TAP). Turn it off with a Disabled promotion once its replacement is On. |

A failed run stops at the failing stage. Fix the cause and run `Invoke-...DeploymentRun -Run
$run.Path -Execute` again: it resumes there and never duplicates a create.

### The templates, and what to watch before turning each on

Every client gets the first group; options add the rest. Each starts in report-only, so its sign-in
results show who it would affect before anyone is blocked.

| Policy | What it does | Watch for |
|---|---|---|
| `NSP-BASE-GEO-01`, `-MFA-01`, `-BLOCK-01` | Home country only; MFA away from the office; office-only staff. | `BLOCK-01` is held while the tenant has no trusted location (it would block everywhere). |
| `NSP-BASE-REG-01` (v2) | Registering MFA methods is **blocked** outside trusted locations (ExternalRegistration exempt). Was MFA: an adversary-in-the-middle session has already passed MFA. | An On v1 policy becomes a block as soon as the update runs; the plan says so. Held without a trusted location. |
| `NSP-BASE-REG-04` | At trusted locations, registering MFA methods needs the user's current MFA; someone with no methods yet (new, or after "Require re-register MFA") may still register. Goes with REG-01 and REG-02. | Confirm in the dev tenant that a user with no methods can register at the office. |
| `NSP-BASE-LEGACY-01` | Blocks legacy authentication (ActiveSync, POP, IMAP, SMTP AUTH). | Scanners or apps sending mail with basic auth: service accounts, or exclude them on the policy. |
| `NSP-BASE-FLOW-01` | Blocks device code sign-in and authentication transfer. | Teams Rooms, shared devices, some command-line tools: exclude them on the policy. |
| `NSP-BASE-DEVREG-01` | MFA to register or join a device. | Set Entra ID > Devices > Device settings > "Require MFA to register or join devices" to **No**, or the policy is not enforced properly. The tool does not read that setting. |
| `NSP-BASE-PORTAL-01` | Admin portals for admins only (25 roles exempt; GDAP partners not affected). | Anyone using the Azure portal with only an Azure role, or an unlisted admin role. |
| `NSP-ADMIN-MFA-01` / `-02` | MFA for admin roles; `-02` (AdminMfa = PhishingResistant) needs a security key, Windows Hello, or a passkey. | Switch only when every admin has such a method. |
| `NSP-ADMIN-SESSION-01` | Admins sign in again every 12 hours; no persistent browser. | — |
| `NSP-GUEST-MFA-01` | MFA for guests and external users (not GDAP partners). | Guests whose home-tenant MFA is not trusted are prompted here. |
| `NSP-INTUNE-MFA-03` | A fresh MFA sign-in to enroll any device in Intune. | — |
| `NSP-SVC-LOC-01` (ServiceAccountLocations = TrustedOnly) | Service accounts only from trusted locations. | Held until the profile has service accounts and the tenant a trusted location. |
| `NSP-RISK-SIGNIN-01`, `-USER-01` (RiskPolicies = On) | MFA on a risky sign-in; MFA and a password change for a high-risk user. | Needs Entra ID P2 (the preflight errors without it) and self-service password reset. |

Options: dashboard All tools > Tenant profile > Tenant options, or
`Set-NSPConditionalAccessTenantOption -TenantProfile $profilePath -AdminMfa PhishingResistant -ServiceAccountLocations TrustedOnly -RiskPolicies On`.

## Hybrid groups: create, sync, bind

In a hybrid tenant, a missing slot (say MFACatchAll) plans three things:

1. `group-onprem:MFACatchAll`: writes `New-Group-MFACatchAll.ps1` for a DC. Copy it there and
   right-click > Run with PowerShell. It uses the public NSP modules, installing NSP.Bootstrap,
   NSP.Toolkit, and NSP.ActiveDirectory from the PowerShell Gallery (current user) when missing.
   Without Gallery access, install those on the DC another way first.
   - it relaunches itself elevated (UAC) when needed (`Invoke-NSPElevated`);
   - it lets you browse to the OU one level at a time (`Select-NSPADOrganizationalUnit`: a number
     opens a child OU, B backs up, S uses this one), then confirms; `-OrganizationalUnit '<DN>'`
     skips the browser. `New-NSPADGroup` creates the group;
   - `-WhatIf` shows what it would do, and an existing group is left alone;
   - on the Entra Connect server it offers a delta sync; elsewhere run
     `Start-ADSyncSyncCycle -PolicyType Delta` there, or wait for the next sync.
2. `group:MFACatchAll`: creates `Group-MFACatchAll_azure` in the cloud, so policies can ship
   before sync. Cloud-only users go in here.
3. The policies that use the slot, after re-planning.

After sync, take a new inventory and plan again. The plan proposes `bindgroup:MFACatchAll`
(`BindSyncedGroup`); approve it, run, and re-plan. The policies then show `UpdateInPlace` to
target both groups. If the synced group already exists before anything is created, the plan binds
it instead of creating groups.

## Enforce (report-only to On)

```powershell
$impact = Get-NSPConditionalAccessReportOnlyImpact -Days 14 -Save      # needs Entra ID P1
$promotion = New-NSPConditionalAccessPromotionPlan -Inventory $inventory -TenantProfile $profilePath -Impact $impact -Save
Get-NSPConditionalAccessPlanSummary -Plan $promotion.Path | Format-Table ItemId, Action, Changes, Notes -Wrap
Set-NSPConditionalAccessPlanDecision -Plan $promotion.Path -ItemId 'NSP-ADMIN-MFA-01' -Decision Approve
$run = New-NSPConditionalAccessDeploymentRun -Plan $promotion.Path
Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path -Execute
```

Only owned policies that match their definition can be promoted. A preflight error computed as if
the policy were On (for example, no breakglass exclusion on a block policy) blocks it
(`PromotionBlocked`, with the reason in Notes). These appear as warnings to weigh, but don't block:
- fewer than 7 days in report-only (`-MinimumSoakDays`);
- sign-ins the policy would have blocked;
- missing sign-in data.

To go back: `New-NSPConditionalAccessPromotionPlan ... -TargetState ReportOnly`, or undo the
promotion run. `-TargetState Disabled` turns a policy off (no gates), for a `Deselected` one.

**Security Defaults.** While Security Defaults is on, Graph refuses to turn any Conditional Access
policy On. The inventory records whether it's on, and the preflight warns
(`SecurityDefaultsEnabled`). Report-only policies can still be deployed. The promotion plan then
starts with a `securitydefaults` item (`DisableSecurityDefaults`), and every promotion depends on
it, so it runs moments before the first policy goes On.

Turning it off only then matters. Security Defaults is the tenant's only MFA enforcement during
the report-only weeks.

Its review warns that Security Defaults also blocks legacy authentication and makes everyone
register for MFA. Approve the baseline MFA policies in the same run.

Undo turns it back on, as the last item. The run refuses while any policy is still On.

## Who a policy applies to

Each policy targets who its template says. On top of that, the tenant profile can add users and
groups to one policy, and service accounts to all of them. The dashboard task is "Change who a
policy applies to"; it finds users by the start of their name (a Graph read) and groups from the
inventory.

```powershell
# Leave a user out of the country block (an exclusion lets them through a block policy).
Add-NSPConditionalAccessPolicyTarget -TenantProfile $profilePath -PolicyId 'NSP-BASE-GEO-01' -Field ExcludeUsers -Id $userId -Label 'jsmith@contoso.example'
# Bring a group into the admin MFA policy (an include restricts them).
Add-NSPConditionalAccessPolicyTarget -TenantProfile $profilePath -PolicyId 'NSP-ADMIN-MFA-01' -Field IncludeGroups -Id $groupId -Label 'Contractor admins'
# A service account: left out of every policy that excludes {ServiceAccounts}.
Add-NSPConditionalAccessPolicyTarget -TenantProfile $profilePath -ServiceAccount -Id $userId -Label 'scanner@contoso.example'
Get-NSPConditionalAccessPolicyTarget -TenantProfile $profilePath | Format-Table
Remove-NSPConditionalAccessPolicyTarget -TenantProfile $profilePath -PolicyId 'NSP-BASE-GEO-01' -Field ExcludeUsers -Id $userId
```

- **Offline.** These change only the tenant profile. The next plan shows the policy as
  `UpdateInPlace`, reviewed and run like any other, and undo reverses the run. Undo leaves the
  profile alone, so remove the addition too or the next plan offers it again.
- **Limits.** Includes are refused on a policy that already applies to everyone (GEO-01, for
  example). Breakglass is refused: every policy already excludes it. The template's own targets
  (breakglass, the group slots) are not changed here.
- **Removing an exclusion** from a block policy blocks them again; the plan names them.
- **Kept** through a profile rebuild, and shown in the plan review and the policy map.

## Trusted locations

Trusted locations are IP named locations marked trusted, holding the office's public addresses.
The policies call them `AllTrusted`:
- NSP-BASE-MFA-01 asks for MFA only away from them;
- NSP-BASE-BLOCK-01 lets office-only staff sign in only from them;
- REG-01 and REG-02 let people set up MFA there.

```powershell
# A new office, or a new address for an existing one:
$plan = New-NSPConditionalAccessTrustedLocationPlan -Inventory $inventory -Name 'Main office' -AddRange '203.0.113.10' -Save
# Replace an address (the ISP changed it):
$plan = New-NSPConditionalAccessTrustedLocationPlan -Inventory $inventory -Name 'Main office' -AddRange '198.51.100.7' -RemoveRange '203.0.113.10/32' -Save
Set-NSPConditionalAccessPlanDecision -Plan $plan.Path -ItemId $plan.Items[0].ItemId -Decision Approve
```

- **Name.** If no IP location has the name, it is created, trusted. Otherwise its ranges change.
- **Ranges.** A bare address becomes `/32` (or `/128`). The plan refuses to leave a location
  empty.
- **Warnings.** It warns about private addresses (10.x, 172.16-31.x, 192.168.x never reach
  Entra), very broad ranges, and untrusting the last trusted location.
- **Run and undo.** The run re-reads the location and refuses if it changed since the plan. Undo
  restores the earlier ranges, or deletes a location the run created.

To find the office's public address, search the web for "what is my IP" from a PC in the office.

The dashboard's "Update trusted locations" task looks up this computer's public address itself.
It asks api.ipify.org, then ifconfig.me, then icanhazip.com, as the FCT troubleshooter does. It
offers **A, add this computer's public IP**, then asks for a location name; an existing name adds
the address to that location.

Run at NetSys, that address is NetSys's. Trusting it in a client tenant makes sign-ins from the
NetSys office count as that client's office: no MFA from there under NSP-BASE-MFA-01, and office-only
staff allowed. Over a VPN it is the VPN's exit address. The option is not offered when the address
is already in a location.

## Security-info registration (TAP)

How registering MFA methods is protected is a per-tenant choice:

| `-Registration` | Policy | Effect |
|---|---|---|
| `TrustedLocations` | `NSP-BASE-REG-01` + `REG-04` | At the office, the user's current MFA (someone with no methods yet, new or after "Require re-register MFA", may register there). Registration blocked outside trusted locations, unless in ExternalRegistration (the supervised exception, for example a remote user replacing a phone). An MFA grant was not enough: an adversary-in-the-middle session has already passed MFA. |
| `TapOutsideTrusted` (default) | `NSP-BASE-REG-02` + `REG-04` | At the office, the user's current MFA, as above. Outside, only a Temporary Access Pass: a stolen session that passed MFA another way does not meet the TAP strength, and a remote user replacing a phone gets a TAP from the helpdesk. |
| `TapEverywhere` | `NSP-BASE-REG-03` | A Temporary Access Pass to register anywhere (no static office IP). Users adding a new phone need one too. |

```powershell
Set-NSPConditionalAccessTenantOption -TenantProfile $profilePath -Registration TapOutsideTrusted
$inventory = Get-NSPConditionalAccessInventory -Save       # reads the TAP method settings
Test-NSPConditionalAccessTenant -Inventory $inventory -TenantProfile $profilePath | Format-Table -Wrap
```

1. **Preflight.** `TapMethodDisabled` (an error) means the Temporary Access Pass method is off:
   enable it under Entra > Authentication methods. `TapOneTimeOnly` means multi-use passes can't
   be issued, and `TapNotForAllUsers` means the method targets only some groups. The tool only
   checks these settings; it never changes them.
2. **Plan.** `strength:TapOnly` creates the TAP-only authentication strength (`NSP Temporary Access
   Pass only`), or `bindstrength:TapOnly` binds an existing custom strength with the same two
   combinations. The registration policy waits for it. Run it, then plan again: the policy is created
   in report-only.
3. **Promote** it like any other. Promotion is blocked while the TAP method is off.
4. If REG-01 was already owned, it shows `Deselected`. Once the TAP policy is On:
   `New-NSPConditionalAccessPromotionPlan ... -TargetState Disabled -DefinitionId NSP-BASE-REG-01`.

## Travel

```powershell
Add-NSPConditionalAccessTravel -TenantProfile $profilePath -Country 'HR'                        # standing
Add-NSPConditionalAccessTravel -TenantProfile $profilePath -TripName 'Sales Tokyo' -Country 'FR', 'JP' -EndDate '2026-10-30'
Get-NSPConditionalAccessTravel -TenantProfile $profilePath | Format-Table
```

Country codes are ISO 3166-1 alpha-2 (two letters):
[the list on Wikipedia](https://en.wikipedia.org/wiki/ISO_3166-1_alpha-2#Officially_assigned_code_elements).
Watch the ones that aren't obvious. GB is the United Kingdom (not UK), CH is Switzerland, and
DE is Germany. The dashboard shows each code's country name to confirm before recording it.

Groups and policies are named after the country: `-Country 'HR'` gives the group
`Group-Travel-Croatia` and the policy `NSP-TRAVEL-HR-01 Travel: allow Croatia`. The code stays the
entry's key and the policy Id. Entries recorded before this naming keep their group names.

Then, in order. Each step is a normal plan and run:

1. **Plan.** It proposes the travel group (on-prem plus `_azure` in a hybrid tenant) and any
   missing country named location. Approve and run. In a hybrid tenant, run the generated script
   on a DC (see [Hybrid groups](#hybrid-groups-create-sync-bind)).
2. **Plan again** (the dashboard does this as its next step). It proposes the travel policy
   (`NSP-TRAVEL-HR-01` or `NSP-TRAVEL-TRIP-01`) and `NSP-TRAVEL-SESSION-01` (MFA, and sign in
   again every 3 days). While `NSP-BASE-GEO-01` is On, both are created **On**, and GEO-01
   excludes the travel group in the same run, after them (it depends on them). Approve all three
   and run. The traveler can sign in from the allowed countries as soon as the run finishes.
3. Put the traveler in the group: the `_azure` group straight away, or the AD group once it has
   synced.
4. **Hybrid, after the sync:** the dashboard's Travel > "Update travel policies" binds the synced
   AD group (`bindtravelgroup:HR`), then updates the travel policies to include it.

Why a travel policy may start On: for its members it blocks everywhere except the home country
and the allowed countries, which is less than GEO-01 already blocks. Turning it on blocks no one
new. GEO-01 still never excludes a travel group whose travel policy isn't On, so a traveler is never
without a country restriction. While GEO-01 is report-only (or not deployed), travel policies are
created in report-only like any other, and the exclusion follows their promotion.

A travel policy created report-only before this change stays so: promote it (Enforce), then plan
again to exclude its group from GEO-01.

Retiring runs in the reverse order. A trip retires after its end date; a country entry retires with
`Remove-NSPConditionalAccessTravel -TenantProfile $profilePath -Key 'CA'`:

1. Plan: GEO-01 drops the exclusion (`UpdateInPlace`), and `retire:NSP-TRAVEL-...` waits
   (`RetirePending`). Approve and run GEO-01.
2. Plan again: `retire:...` is now `Retire`. Approve and run. It deletes the travel policy and
   removes the entry. Delete the group yourself when it is no longer needed.

**Existing per-country policies** (one block policy per country for one group, allowing the home
country and that country, plus a shared MFA-and-session policy): import them instead of adding entries.

```powershell
Import-NSPConditionalAccessTravel -Inventory $inventory -TenantProfile $profilePath -WhatIf | Format-Table Result, Policy, Key, Group, Notes -Wrap
Import-NSPConditionalAccessTravel -Inventory $inventory -TenantProfile $profilePath
```

Each imported policy becomes an entry bound to its group, and the plan adopts it (`AdoptOrReview`,
confidence `Imported`) as `NSP-TRAVEL-<ISO>-01`. An enabled imported policy already restricts its
group, so an adopted `NSP-BASE-GEO-01` keeps that group excluded. The import reports, and leaves
alone, policies that don't fit (no location excluded, several countries, a group already used),
groups named like travel groups that no policy uses, and groups the home-country block fails to
exclude.

Keep each traveler in **one** travel group. Travel policies stack, so someone in two is blocked
everywhere. Check with `Test-NSPConditionalAccessTravelOverlap -TenantProfile $profilePath`.

## Coverage (MFACatchAll)

Coverage finds enabled users who are in none of EnableMFA, RestrictExternal and MFACatchAll.
**Adding someone to MFACatchAll restricts their access,** so read the list before approving.

```powershell
$coverage = Get-NSPConditionalAccessCoverage -TenantProfile $profilePath -Save      # both sides in a hybrid tenant
$plan = New-NSPConditionalAccessCoveragePlan -Coverage $coverage -Save
Get-NSPConditionalAccessPlanSummary -Plan $plan.Path | Format-Table ItemId, Action, Decision, Notes -Wrap
Set-NSPConditionalAccessPlanDecision -Plan $plan.Path -ItemId 'cloud:*', 'onprem:*' -Decision Approve
$run = New-NSPConditionalAccessDeploymentRun -Plan $plan.Path
Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path -Execute
```

- **Cloud side:** cloud-only users, added to `Group-MFACatchAll_azure` through Graph.
- **AD side:** enabled AD users minus `Group-MFAExempt` (unsynced on-prem accounts), added to the
  on-prem MFACatchAll. This happens directly when this machine has the ActiveDirectory module (RSAT
  or a DC); otherwise the tool writes `Add-<group>-Members.ps1` for a DC.
- **Never touched:** breakglass, service accounts, sync accounts (`MSOL_*`, `AAD_*`, `Sync_*`), and
  guests (unless `IncludeGuests`).
- **Admins are covered by their role, not a group.** `NSP-ADMIN-MFA-01` targets the admin roles
  and requires MFA at every sign-in, anywhere. So cloud-only holders of those roles are listed as
  `Cloud.Admins` and never added to a group. That covers direct assignments and role-assignable
  groups, but only active, tenant-wide ones: a PIM-eligible admin is covered once they activate.
  - **Synced admins** are treated like any synced user and can land in MFACatchAll. Admin accounts
    should be cloud-only; the health check notes synced ones (`SyncedAdmin`).
  - **Health check.** It warns (`AdminMfaNotEnforced`) when an admin isn't reached by an *enforced*
    policy requiring MFA for all apps at any location, typically because `NSP-ADMIN-MFA-01` is
    missing or still report-only.
  - **Unreadable roles.** If role assignments can't be read, the cloud side isn't evaluated and the
    plan is held, so a failed read never puts an admin in MFACatchAll.
- **Held plans:** everything is `CoverageHeld` when a group couldn't be read, or when adds exceed
  25 users or 20% of users. That usually means a broken group read, not 40 new hires. For a
  genuine first run, check the list and re-plan with `-AllowLargeChange`.

Settings: `Set-NSPConditionalAccessCoverageSetting -TenantProfile $profilePath` with
`-ExemptGroup` (`''` for none), `-IncludeGuests`, `-MaxAdds`, or `-MaxAddsPercent`.

**The exempt group, in the cloud too.** `MFAExempt` is a group slot like the others. The profile
binds it, to the AD exempt group and its `_azure` cloud twin, or to one cloud group in a cloud-only
company. Coverage counts its members as covered on both sides; on-premises, the `ExemptGroup`
setting still applies. No policy uses the slot, so a missing exempt group isn't a preflight finding.
The dashboard's "Add users to MFA groups" task offers to create it (or its cloud twin) before it
lists anyone; from the command line, the planner's `-GroupSlot MFAExempt` creates the group, or
adds the cloud twin next to an AD group that has none.

### Bulk add to EnableMFA (onboarding, acquisitions, new sites)

Run once when a tenant is first set up, and again whenever people arrive (an acquisition, a new
site, a few new hires). Users in no MFA group go to **EnableMFA**, **RestrictExternal**,
**MFACatchAll** or **MFAExempt**. MFAExempt is for accounts that cannot do MFA, such as kiosks and
scanners. The bulk add is interactive only: the scheduled job always targets MFACatchAll.

- **Dashboard.** "Add users to MFA groups" lists every user in no MFA group by sign-in name, each
  marked **cloud-only**, **synced**, or **AD only** (an AD account that is not an enabled Entra
  user). An AD account without a UPN shows as `name (no sign-in name)`, with the reason. Pick users
  one number at a time (a number again unpicks it; A marks all, N clears, Enter ends), then choose
  their group. Then pick more users for another group, or stop. Any mix works: everyone to one
  group, or a batch per group, down to one user at a time. Everything picked is shown once by
  group and runs after one confirmation.
- **Command line.** One group for everyone, or `-Assignment` for a group per batch:

```powershell
$coverage = Get-NSPConditionalAccessCoverage -TenantProfile $profilePath -TargetSlot EnableMFA -Save
$plan = New-NSPConditionalAccessCoveragePlan -Coverage $coverage -AllowLargeChange -Save   # a bulk add is expected to be large
Set-NSPConditionalAccessPlanDecision -Plan $plan.Path -ItemId 'cloud:*@acquired.example', 'onprem:*' -Decision Approve

# Several groups in one plan: slot -> the users' item IDs.
$plan = New-NSPConditionalAccessCoveragePlan -Coverage $coverage -AllowLargeChange -Save -Assignment @{
    EnableMFA = 'cloud:ana@acquired.example', 'onprem:jsmith'
    RestrictExternal = 'onprem:frontdesk'
}
```

- **Rails.** `-AllowLargeChange` lifts only the size rail. A group or user list that couldn't be
  read still holds everything; the dashboard stops before listing anyone and says what to fix.
- **Cloud-only users.** In a hybrid tenant, a slot may be only an AD group with no cloud-only
  companion. Cloud-only users can't go into it: the group choice warns, and they're listed as not
  added, with the reason, while everyone else proceeds.
- **No ActiveDirectory module.** On a computer without RSAT, a hybrid tenant is checked as Entra
  sees it: synced users are added through a script to run on a domain controller, and AD accounts
  that are not synced are not listed. Run it on a domain controller to see those too.

## Scheduled coverage

This is opt-in per tenant. It runs on one host, for example a DC, so AD adds happen directly.
It uses its own app, `NSP-M365-ConditionalAccess-Coverage`, which can only read users and role
assignments and change group membership. Run these in an **elevated** session on that host:

```powershell
Register-NSPConditionalAccessCoverageApp                  # plan
Register-NSPConditionalAccessCoverageApp -Execute         # app, admin consent, certificate in LocalMachine\My
Install-NSPConditionalAccessCoverageTask -TenantProfile $profilePath             # plan: shows NotReady problems
Install-NSPConditionalAccessCoverageTask -TenantProfile $profilePath -Execute    # every 4 h as SYSTEM
Invoke-NSPConditionalAccessCoverageJob -TenantProfile $profilePath               # a manual run, same as the task
```

- `Microsoft.Graph.Authentication` must be installed for all users, because the task runs as SYSTEM
  under Windows PowerShell 5.1.
- A scheduled run adds at most 10 users (`-ScheduledMaxAdds`, never above `MaxAdds`) and never
  lifts the rails.
- Each run writes `.nsp-conditionalaccess\coverage\<tenant>\job-*.json`. Held and Failed runs exit
  non-zero, so Task Scheduler shows them.
- **Stop it:** `Set-NSPConditionalAccessCoverageSetting -TenantProfile $profilePath -ScheduledEnabled $false`.
  **Remove it:** `Unregister-ScheduledTask 'NSP Conditional Access coverage - <tenant>'`.
- **Repair and renewal.** On the job host, open the dashboard elevated, then go to All tools →
  Coverage → **Repair or renew the coverage app**. It shows what's needed, applies it once you
  confirm, and then signs you back in as the tool's app. `Register-NSPConditionalAccessCoverageApp
  -Execute` does the same from the command line. The dashboard's Needs attention list says when
  the app needs it:
  - **Certificate expiry:** within 30 days of expiry (the job's report warns too). The old
    certificate keeps working until it expires.
  - **Missing permission:** apps registered before 2026-10-02 lack `RoleManagement.Read.Directory`,
    which the job needs to leave admins alone. Their runs fail without writing ("lacks required
    scope") until repaired.

**E-mailed reports.** The app is never given tenant-wide `Mail.Send`. An Exchange admin grants it
send-as for one mailbox only:

```powershell
(Get-NSPConditionalAccessCoverageMailSetup -TenantProfile $profilePath -From 'alerts@contoso.example').Commands
# run those in Exchange Online PowerShell, then:
Set-NSPConditionalAccessCoverageSetting -TenantProfile $profilePath -MailFrom 'alerts@contoso.example' -MailTo 'it@contoso.example' -MailWhen Problems
```

`MailWhen` controls when a report is sent:
- `Problems` (default): held, failed, operator action needed, or warnings (such as certificate
  expiry or a travel overlap).
- `Changes`: those, plus any run that added users.
- `Always`: every run.

## Undo a run

```powershell
$undo = New-NSPConditionalAccessUndoPlan -Run $run.Path -Save
Get-NSPConditionalAccessPlanSummary -Plan $undo.Path | Format-Table ItemId, Action, Notes -Wrap
Set-NSPConditionalAccessPlanDecision -Plan $undo.Path -ItemId 'undo:*' -Decision Approve
$undoRun = New-NSPConditionalAccessDeploymentRun -Plan $undo.Path
Invoke-NSPConditionalAccessDeploymentRun -Run $undoRun.Path -Execute
```

Undo reverses a run's completed items, newest first:

| The run... | Undo... |
|---|---|
| created a policy | deletes it |
| adopted or updated a policy | restores its earlier content and name |
| promoted a policy | returns it to its earlier state |
| created a group or named location | deletes it, only if no policy uses it |
| bound a synced group | unbinds it |
| deleted a named location | recreates it |
| added a user to MFACatchAll | removes them |
| changed a trusted location's ranges | restores the earlier ranges |
| created a trusted location | deletes it |
| turned Security Defaults off | turns it back on, last, once no policy is On |

Anything changed since the run is refused rather than overwritten. Some things can't be undone,
and the plan lists them with the reason:
- deleted travel policies (their content is saved in the run journal);
- on-prem group scripts;
- runs from before 2026-09-25.

Run journals are under `.nsp-conditionalaccess\runs\<tenant>\`.

## Cleanup

Deployment plans offer `DeleteNamedLocation` for each unreferenced duplicate of a bound country
location (left behind by the legacy wizard). Approving any of them is optional. The run checks
again that no policy uses the location before deleting it.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `NeedsReview`, and "still reads exactly as before the update" | The change hadn't propagated when it was read back; the tool already waits about a minute. Re-inventory and re-plan: `NoChange` means it applied. |
| `Run stopped: ... changed since the plan` | Someone edited the policy after you planned. Nothing was written. Re-inventory, re-plan, and review the new differences. |
| `The Graph session lacks ...` or `is signed in as app ...` | Run `Connect-NSPConditionalAccessGraph -Tenant ...`. If a scope is missing, re-run `Register-NSPConditionalAccessAppRegistration -Execute` first. |
| An extra sign-in prompt right after connecting | The Graph SDK's first token request. Harmless. Note it in PLAN.md if it repeats. |
| Sign-in prompts that keep coming back in a client tenant | The Windows sign-in broker (WAM) can't renew a token silently for a client admin account that isn't your Windows account. Press C, then "Fix repeated sign-in prompts". That runs `Set-MgGraphOption -DisableLoginByWAM $true` (for your Windows account, every Graph tool), signs out, and signs in again through the browser. |
| `401 insufficient_claims`, "Continuous access evaluation ... LocationConditionEvaluationSatisfied" | The tenant's location policies want a fresh sign-in for the address Graph sees. Press C, then "Fix repeated sign-in prompts", then resume the stopped run from "Undo or resume a run". If it keeps happening, check for a VPN or a different outbound address. |
| Error 1007 "does not match the schema" | A malformed request body. Fixed on 2026-09-25; re-import the module (`Import-Module ... -Force`) in any session opened before that. |
| `CoverageHeld` | Read the plan's `Held` reasons: an unreadable group, a missing `_azure` companion, or too many adds. |
| Impact `Available: False` | No Entra ID P1, or the account lacks a reports-reading role. Promotion still works; it warns. |
| A scheduled run `Failed`, "not the coverage app" | The certificate thumbprint in the record doesn't match the store, or the task runs as an account without access to the certificate. Re-run `Register-NSPConditionalAccessCoverageApp -Execute` as that account's store owner. |

## Permanent home countries for a group

The default `HomeCountry` continues to govern everyone else. Use **Set home countries for a group**
on the dashboard to pick existing security groups and their complete home country set. A synced
group and its cloud companion can share one entry. Group creation and membership remain with
the operator; setting this entry changes only the ignored tenant profile.

```powershell
Set-NSPConditionalAccessHomeCountryGroup -TenantProfile $profilePath -Key '01' -Name 'Japan-based users' -Country US,JP -GroupId $homeGroupIds
Get-NSPConditionalAccessHomeCountryGroup -TenantProfile $profilePath
```

1. Deploy the generated `NSP-HOME-GEO-01` policy, initially report-only, and any missing country locations.
2. Review impact and promote that home policy with the usual promotion plan.
3. Re-inventory and deploy the baseline update. Only now does it exclude those groups from the default home restriction.

The home policy itself adds no travel MFA/session requirement; other applicable policies still apply.
Keep each person in one home entry. Use separate directory groups for home and travel. Separate home block policies intersect their country sets.
Countries on an existing entry can be updated through the same command, preserving its bound groups.
Binding different groups requires retiring the entry first, so old baseline exemptions cannot be stranded.
Rebuilding a profile preserves these entries. Nothing automatically converts an existing Japan travel entry.

For travelers who need the US, Japan and Canada, use **one** allowance or dated trip:

```powershell
Add-NSPConditionalAccessTravel -TenantProfile $profilePath -AllowanceName 'Pacific travel' -Country US,JP,CA
# Or a dated trip:
Add-NSPConditionalAccessTravel -TenantProfile $profilePath -TripName 'Pacific trip' -Country US,JP,CA -EndDate (Get-Date).AddDays(14)
```

List every home and destination country they need. The default home country is included automatically,
as before; other groups' home countries are not automatically granted to all travelers. A named
allowance generates `NSP-TRAVEL-SET-NN` and has no end date. Dated trips still expire into reviewed
retirement. With permanent home entries configured, new travel policies start report-only even if
the baseline is On. Promote travel, then deploy the home and baseline updates so enforced travel
takes over. Keep the person in their permanent home group and only one travel entry. Remove them
from old country travel groups when moving to a combined allowance: adding another policy never
cancels the old block. Review membership changes separately; these commands do not move users.

On travel retirement, deploy the home and baseline updates first; the next plan can delete travel.
To retire a permanent home group:

```powershell
Remove-NSPConditionalAccessHomeCountryGroup -TenantProfile $profilePath -Key '01'
```

Apply the baseline update first and re-plan to retire its home policy. Groups and memberships remain.
The run refuses to disable or delete a home policy while any other policy still excludes its groups.
It also rechecks an owned home's state, target groups and last applied content before writing a
baseline exemption. Undo of a created home policy is subject to that same protection check; restore
the baseline first. Retired policies retain the existing `NotUndoable` limitation recorded in undo plans.

Existing profiles without `HomeCountryGroups` retain the original single-home and immediate travel
workflow. This source change does not upgrade installed copies, migrate tenant data or change policies.
