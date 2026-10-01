# NSP.M365.ConditionalAccess

Conditional Access policy-as-code for Microsoft Entra tenants. Policy definitions are data files.
A per-tenant profile binds their symbolic references (breakglass accounts, groups, named
locations) to real object IDs. Every tenant change goes through the same staged flow as
NSP.M365.IntuneApps: discover, plan, approve, run one item at a time, and record.

It covers the baseline policies, adopting and renaming existing policies, promotion from
report-only to On, TravelMFA (per-country and per-trip exceptions, and importing a tenant's existing
per-country policies), TAP-only security-info registration, MFACatchAll coverage (interactive or
scheduled, cloud and AD), and undo.

**Status.** Discovery, planning, and policy create/adopt ran against the dev tenant. Promotion,
travel, coverage, undo, cleanup, and the dashboard pass offline tests but have not run in a tenant
yet. [PLAN.md](PLAN.md) "Live validation" tracks each one. Don't use it in a client tenant until
those pass in the dev tenant. The legacy wizard under [`Legacy/`](Legacy/README.md) stays until Phase 8.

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
  (`NSP-PoSHToolkits\NSP-Graph`) and, for the dashboard and interactive profile builder,
  `NSP.Console` (`NSP-PoSHToolkits\NSP-Console`).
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

The dashboard has menus for Discover, Tenant profile, Deploy policies, Enforce, Travel, and
Coverage, plus Connection for signing in and app registration (a registration repair signs
you back in as the tool's app). For each task step by step, with the
commands, see **[docs/Operations.md](docs/Operations.md)**. Before the first write in any tenant,
see [docs/FirstLiveRun.md](docs/FirstLiveRun.md).

## Commands

| Area | Command | What it does |
|---|---|---|
| Setup | `Register-NSPConditionalAccessAppRegistration` | The tool's delegated app in a tenant (plan-only without `-Execute`). |
| | `Connect-NSPConditionalAccessGraph` | Sign in as that app. |
| | `Start-NSPConditionalAccess` | The dashboard. |
| Discover | `Get-NSPConditionalAccessInventory` | Read-only snapshot (`-Save`). |
| | `New-NSPConditionalAccessTenantProfile` | Build the tenant profile from a snapshot (`-Interactive`). |
| | `Set-NSPConditionalAccessTenantOption` | Choose between alternative definitions (`-Registration TrustedLocations\|TapOutsideTrusted\|TapEverywhere`). |
| | `Test-NSPConditionalAccessTenant` | Offline preflight: lockout risk, breakglass, service accounts, orphans. |
| | `Test-NSPConditionalAccessBackendParity` | Read-only: REST and the Graph cmdlets see the same policies. |
| | `ConvertTo-NSPConditionalAccessSanitizedInventory` | Turn a snapshot into a test fixture with every identifier replaced. |
| Definitions | `Get-NSPConditionalAccessDefinition`, `Test-NSPConditionalAccessDefinition` | Load and lint `Policies\*.psd1`. |
| | `Resolve-NSPConditionalAccessPolicy` | Definition + profile → Graph body, offline. |
| Plan and run | `New-NSPConditionalAccessDeploymentPlan` | Create, adopt, update, prerequisites, bindings, travel, cleanup. |
| | `Get-NSPConditionalAccessPlanSummary`, `Set-NSPConditionalAccessPlanDecision` | Review; approve or skip items. |
| | `New-NSPConditionalAccessDeploymentRun`, `Invoke-NSPConditionalAccessDeploymentRun`, `Get-NSPConditionalAccessRunSummary` | Journal, preview, execute (resumable). |
| | `New-NSPConditionalAccessUndoPlan` | Reverse a run as a reviewed plan. |
| Enforce | `Get-NSPConditionalAccessReportOnlyImpact` | What report-only policies would have done, from sign-in logs. |
| | `New-NSPConditionalAccessPromotionPlan` | Gated report-only → On, back to report-only, or `-TargetState Disabled`. |
| Travel | `Add-`, `Get-`, `Remove-NSPConditionalAccessTravel` | Country and trip entries in the profile. |
| | `Import-NSPConditionalAccessTravel` | Turn a tenant's existing per-country travel policies into entries the plan adopts. |
| | `Test-NSPConditionalAccessTravelOverlap` | Travelers in more than one travel group. |
| Coverage | `Get-NSPConditionalAccessCoverage`, `New-NSPConditionalAccessCoveragePlan` | Uncovered users; one reviewed add per user, behind rails. |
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

## Local state

These contain client identifiers, are ignored by Git, and must never be committed:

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
