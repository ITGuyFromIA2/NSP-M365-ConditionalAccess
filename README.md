# NSP.M365.ConditionalAccess

Conditional Access policy-as-code for Microsoft Entra tenants. Policy definitions are data files.
A per-tenant profile binds their symbolic references (breakglass accounts, groups, named
locations) to real object IDs. Every tenant change goes through the same staged flow as
NSP.M365.IntuneApps: discover, plan, approve, run one item at a time, and record.

It covers the baseline policies, adopting and renaming existing policies, promotion from
report-only to On, TravelMFA (per-country and per-trip exceptions, and importing a tenant's existing
per-country policies), TAP-only security-info registration, MFACatchAll coverage (interactive or
scheduled, cloud and AD), and undo.

**Status.** Ran against the dev tenant (2026-10-01):
- discovery, planning, policy create and adopt;
- promotion with report-only impact, and undo;
- `_azure` group creation and duplicate-location cleanup;
- the TAP-only strength.

Pass offline tests. Most were also used in a client tenant during development (owner-reported at
the 0.1.0 release, 2026-11-03), but the runs are not yet recorded:
- travel and coverage;
- on-premises group binding;
- Security Defaults and trusted locations;
- the task-based dashboard.

[PLAN.md](PLAN.md) "Live validation" tracks each one. Review every plan before approving it,
and keep new policies report-only until their impact has been read. The legacy wizard under
[`Legacy/`](Legacy/README.md) stays in the repository until Phase 8; it is not in the Gallery package.

## Safety model

- **Nothing writes to a tenant outside an approved plan.** Plans are built offline. You approve
  each item, and each item confirms again when it runs.
- **Re-checked before every write.** The tool re-reads the tenant and refuses if anything changed
  since the plan. After writing, it reads back what Graph stored.
- **Report-only first.** New policies are created in report-only. Enforcement is a separate, gated
  promotion plan.
- **Unresolvable references stop the plan.** A missing breakglass account or group is never
  silently dropped, unlike in the legacy wizard.
- **Everything can be undone** from the run journal, except where a plan says why not.
- **One unattended write path:** scheduled coverage. It's opt-in, runs on its own narrow app, stays
  within a size cap, and can only run coverage items.

## Requirements

- Windows PowerShell 5.1 or PowerShell 7.
- `Microsoft.Graph.Authentication` (installed through NSP.Bootstrap on first connect when
  available). The scheduled task needs it installed for all users.
- Sibling modules, installed or checked out next to this repository: `NSP.M365.Graph`
  (`NSP-PoSHToolkits\NSP-M365-Graph`) and, for the dashboard and interactive profile builder,
  `NSP.Console` 0.1.1 or later (`NSP-PoSHToolkits\NSP-Console`; an older installed copy is
  passed over for the checkout).
- Roles:
  - Global Administrator for the one-time app registrations;
  - Conditional Access Administrator or Security Administrator for policy work;
  - Reports Reader or Security Reader to read sign-in results (these also need Entra ID P1).
- Optional: the ActiveDirectory module (RSAT or a DC) for the AD side of coverage; an Exchange
  administrator for scheduled report e-mail.

## Start

```powershell
.\Start-NSPConditionalAccess.ps1
```

The main screen is a dashboard: the session, the inventory's age, Security Defaults, each
policy's status, and what needs attention. Under it, **What do you want to do?** lists tasks:
- deploy policies from the templates;
- turn policies on;
- add travel;
- update trusted locations;
- protect MFA setup;
- find users without MFA coverage;
- add users to MFA groups: pick them by name, then their group (onboarding, acquisitions, new sites);
- check tenant health;
- undo or resume a run.

Each task explains itself, then goes from the questions through the plan, the review and the
run. A policy that has to wait for a group is planned once the group exists.

Keys:
- **N**: set up a new tenant.
- **S**: switch tenant.
- **C**: connection.
- **I**: take an inventory now.
- **H**: how the pieces fit together, with a map of every policy in plain words.
- **A**: all tools, every single step by category.

The dashboard takes a fresh read-only inventory when it opens signed in, and after every run.
For each task with the commands, see **[docs/Operations.md](docs/Operations.md)**. Before the
first write in any tenant, see [docs/FirstLiveRun.md](docs/FirstLiveRun.md).

## Commands

| Area | Command | What it does |
|---|---|---|
| Setup | `Register-NSPConditionalAccessAppRegistration` | The tool's delegated app in a tenant (plan-only without `-Execute`). |
| | `Connect-NSPConditionalAccessGraph` | Sign in as that app. |
| | `Start-NSPConditionalAccess` | The dashboard. |
| Discover | `Get-NSPConditionalAccessInventory` | Read-only snapshot (`-Save`). |
| | `New-NSPConditionalAccessTenantProfile` | Build the tenant profile from a snapshot (`-Interactive`). |
| | `Set-NSPConditionalAccessTenantOption` | Choose between alternative definitions: `-Registration`, `-AdminMfa`, `-ServiceAccountLocations`, `-RiskPolicies`. |
| | `Add-`, `Get-`, `Remove-NSPConditionalAccessPolicyTarget` | Users and groups added to one policy's includes or excludes, and service accounts. |
| | `Test-NSPConditionalAccessTenant` | Offline preflight: lockout risk, breakglass, service accounts, orphans. |
| | `Test-NSPConditionalAccessBackendParity` | Read-only: REST and the Graph cmdlets see the same policies. |
| | `ConvertTo-NSPConditionalAccessSanitizedInventory` | Turn a snapshot into a test fixture with every identifier replaced. |
| Definitions | `Get-NSPConditionalAccessDefinition`, `Test-NSPConditionalAccessDefinition` | Load and lint `Policies\*.psd1`. |
| | `Resolve-NSPConditionalAccessPolicy` | Definition + profile → Graph body, offline. |
| Plan and run | `New-NSPConditionalAccessDeploymentPlan` | Create, adopt, update, prerequisites, bindings, travel, cleanup. |
| | `Get-NSPConditionalAccessPlanSummary`, `Set-NSPConditionalAccessPlanDecision` | Review; approve or skip items. |
| | `New-NSPConditionalAccessDeploymentRun`, `Invoke-NSPConditionalAccessDeploymentRun`, `Get-NSPConditionalAccessRunSummary` | Journal, preview, execute (resumable). |
| | `New-NSPConditionalAccessUndoPlan` | Reverse a run as a reviewed plan. |
| | `New-NSPConditionalAccessTrustedLocationPlan` | The office's public IP ranges: create a trusted location, or add and remove ranges. |
| Enforce | `Get-NSPConditionalAccessReportOnlyImpact` | What report-only policies would have done, from sign-in logs. |
| | `New-NSPConditionalAccessPromotionPlan` | Gated report-only → On (turning Security Defaults off first when it is on), back to report-only, or `-TargetState Disabled`. |
| Travel | `Add-`, `Get-`, `Remove-NSPConditionalAccessTravel` | Country and trip entries in the profile. |
| | `Import-NSPConditionalAccessTravel` | Turn a tenant's existing per-country travel policies into entries the plan adopts. |
| | `Test-NSPConditionalAccessTravelOverlap` | Travelers in more than one travel group. |
| Coverage | `Get-NSPConditionalAccessCoverage`, `New-NSPConditionalAccessCoveragePlan` | Uncovered users; one reviewed add per user, behind rails. `-TargetSlot EnableMFA` for a bulk add; `-Assignment` for a group per batch. |
| | `Set-NSPConditionalAccessCoverageSetting` | Exempt group, guests, rails, scheduled switch, report e-mail. |
| | `Register-NSPConditionalAccessCoverageApp`, `Install-NSPConditionalAccessCoverageTask`, `Invoke-NSPConditionalAccessCoverageJob` | Scheduled coverage: narrow app-only app, task, job. |
| | `Get-NSPConditionalAccessCoverageMailSetup` | Exchange commands for mailbox-scoped report e-mail. |

Every command has help: `Get-Help <command> -Full`.

## Documentation

| Document | For |
|---|---|
| [docs/Operations.md](docs/Operations.md) | The runbook: onboarding, deploying, groups, enforcing, travel, coverage, undo, troubleshooting. |
| [docs/FirstLiveRun.md](docs/FirstLiveRun.md) | Checklist for the first write in a tenant, and what the dev tenant's first run found. |
| [docs/PolicyDefinitions.md](docs/PolicyDefinitions.md) | Writing or changing a policy definition. |
| [PLAN.md](PLAN.md) | Design, every settled decision, rules per area, live-validation status, open items. |
| [CHANGELOG.md](CHANGELOG.md) | What changed. |

## Multiple home countries

The default home country still applies to ordinary users. Optional permanent home groups can have
their own set, such as US + Japan for Japan-based users. Use the dashboard's **Set home countries
for a group** task. A separate combined travel allowance or trip can permit US + Japan + Canada
without conflicting country policies. New home policies start report-only; existing profiles keep
their behavior. See [the home-country runbook](docs/Operations.md#permanent-home-countries-for-a-group)
for the promotion, baseline handoff and retirement order.

## Local state

These contain client identifiers and must never be committed. They sit under one root: the
`-ConfigRoot` a command is given; else `$env:NSP_CONDITIONALACCESS_ROOT`; else the repository
folder when running from a Git checkout (where these paths are ignored by Git); else, for an
installed module, `%LOCALAPPDATA%\NSP\ConditionalAccess`. The scheduled coverage task is given
the root of the session that installed it.

| Path | Holds |
|---|---|
| `Config\Local\AppRegistrations\` | The tool's app per tenant (`Coverage\` for the scheduled coverage app). |
| `Config\Local\TenantProfiles\` | Tenant profiles (bindings, travel entries, coverage settings). |
| `.nsp-conditionalaccess\inventory\` | Snapshots. |
| `.nsp-conditionalaccess\plans\` | Deployment, promotion (`promote-*`), coverage (`coverage-*`), and undo (`undo-*`) plans. |
| `.nsp-conditionalaccess\runs\` | Run journals, and generated on-premises scripts (`<run>-onprem\`). |
| `.nsp-conditionalaccess\ownership\` | Which live policy each definition owns. |
| `.nsp-conditionalaccess\impact\`, `coverage\` | Sign-in results; coverage results and scheduled job reports. |

## Validation

```powershell
.\tools\Test-Repo.ps1
```

This runs a client-data gate, a parser check, a Windows PowerShell 5.1 import check, PSScriptAnalyzer,
and Pester 5+ (offline, against an in-memory tenant seeded from the sanitized dev-tenant snapshot).
`-InstallDeps` installs missing test dependencies through NSP.Bootstrap.
