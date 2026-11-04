# NSP.M365.ConditionalAccess — migration plan and decision log

This is the roadmap for turning the Conditional Access wizard scripts (now under `Legacy/`) into
a module and operator workbench with the same shape and safety model as `NSP-IntuneApps`
(`NSP.M365.IntuneApps`). It is toolkit **B7** in `PoSHRepo\ClaudeStuff\04_Toolkit_Candidates.md`.

## Mission and boundary

This workbench owns Conditional Access **policy-as-code**:

- declarative policy definitions and baselines;
- the named locations and baseline groups those policies depend on;
- per-tenant profiles that bind symbolic references to real object IDs;
- discovery, drift comparison, legacy-policy adoption, planning, approval, staged execution,
  and state promotion (report-only → enabled);
- TravelMFA: per-country and per-trip travel exceptions with a shared session policy.

It does **not** own: Intune configuration/compliance (NSP.M365.IntuneManager), app packaging
(NSP.M365.IntuneApps), or on-prem Certification Authority work (NSP-CAManager).

**Relationship to NSP.M365.IntuneManager:** peer workbench. The manager may orchestrate this
module non-interactively, the same way it orchestrates Apps, so every domain function must be
callable without prompts. Group lifecycle belongs to the manager's targeting domain; baseline
group creation here is a **documented interim placement** (like IntuneApps' cookie-cutter
filters) and moves when the manager's MVP absorbs group management.

**Relationship to NSP-ConditionalAccessChecks:** that repo was the monitor side of B7 (group
coverage checks via a scheduled task). It was folded in during Phase 7 as the coverage commands and
the scheduled coverage job, which share the tenant profile (see "Coverage rules"). The old repo
retires with Phase 8.

## Settled decisions (2026-09-24)

| Topic | Decision |
|---|---|
| Module name | `NSP.M365.ConditionalAccess` (siblings: `NSP.M365.IntuneApps`, `NSP.M365.IntuneManager`, `NSP.M365.Graph`) |
| Folder / repo | `NSP-M365-ConditionalAccess`: folder and GitHub repo (`ITGuyFromIA2/NSP-M365-ConditionalAccess`, private), named after the module so the shared sibling loader finds it (renamed from `NSP-ConditionalAccess` 2026-10-09; GitHub redirects the old name). |
| "CA" abbreviation | **Never.** `NSP-CAManager` owns the `*-CA*` noun space, including Graph functions such as `Connect-CAGraph`. Spell out `ConditionalAccess`. Enforced by `Tests/Module.Tests.ps1`. |
| Repo visibility | Private. Client data is never committed (`.gitignore`, client-data gate in `tools/Test-Repo.ps1`). The 2026-11-03 NSP.RepoTools sweep of the tree and all history found no client references, and no `CAExport.xml` in any ref. The module itself is published to the PowerShell Gallery (from 0.1.0, 2026-11-03), so the package is public while the repository stays private. |
| Policy naming standard | Display names start with `NSP-{Part2}-{Part3}-NN`, e.g. `NSP-BASE-MFA-01 Require MFA from non-trusted locations`. This is the naming standard, **not** a discovery key. |
| Identity | The Graph object `id` returned on create is the identity, stored in a local ownership record. Existing/legacy policies are matched by **normalized content**, not by name. |
| Graph connection | A shared `NSP.M365.Graph` module holds the connection, paging, app-registration bootstrap, and backend layer. It is not put in NSP.Bootstrap and not copied a third time. |
| Graph backends | Swappable. Canonical internal shape is REST JSON (camelCase hashtables). Default transport is REST; the Microsoft.Graph cmdlets the legacy scripts used are opt-in; a fixture-backed fake backend serves tests. |
| Baseline groups | Created through a planned, approved action when missing. |
| Hybrid groups | Groups live on-prem and sync, so on-prem membership carries over. A cloud-only `<group>_azure` companion covers cloud-only users. **Option A:** policies target both groups directly (a profile slot holds 1–2 IDs). |
| Group naming | Keep the existing `Group-*` style for now. |
| TravelMFA | Support both **per-country** and **per-trip** (layover) groups. Trip groups are on-prem, synced. |
| Tenancy | One tenant at a time for v0.1; follow the NSP.M365.IntuneManager decision on concurrent multi-tenant. |
| App registration | **Own registration, one per client tenant for now (option A, decided 2026-09-24):** a public-client, delegated-only app named `NSP-M365-ConditionalAccess`, created in each client tenant by a plan-only-by-default bootstrap (the IntuneApps `Register-NSPIntuneWin32AppRegistration` model, generalized into `NSP.M365.Graph`). Consent lands on our app, not the shared Graph SDK app, and deleting the app revokes it. **Target is option B**, a single multi-tenant registration in NSP's tenant, adopted once demonstrable functionality earns buy-in. The design keeps that switch to a client-ID change: each tenant profile records its ClientId, and nothing else depends on how the app was created. |

### Defaults chosen during implementation (override freely)

- Policy definitions are `.psd1` data files read with `Import-PowerShellDataFile`: safe to load,
  5.1-compatible, and they keep the hashtable style of the legacy files. There is no JSON schema:
  `Get-NSPConditionalAccessDefinitionSchema` (Private) is the single definition of the format,
  used by both the validator and the resolver. The authoring reference is `docs/PolicyDefinitions.md`.
- Converted policies keep legacy quirks for parity and document them in `Notes`. They are fixed as
  separate, reviewed changes (see "Converted-policy follow-ups").
- Tenant profiles are JSON at `Config/Local/TenantProfiles/<tenantId>.json` (ignored).
- Local state (inventories, plans, run journals, ownership records) lives under
  `.nsp-conditionalaccess/` (ignored).
- Directory roles are referenced by name (`{Role:GlobalAdministrator}`) through a built-in table
  of role template IDs, replacing the bare GUID list in the legacy ADMIN policy.
- New policies are always created in report-only (`enabledForReportingButNotEnforced`), except travel policies while GEO-01 is On (see TravelMFA).
- Named locations are named `NSP-LOC-<ISO>` for countries. Existing locations are matched by
  content (country list or IP ranges), not by name.

## Legacy inventory (what we are migrating)

| File | Notes |
|---|---|
| `Legacy/Prepare-CARules-V2.ps1` | Menu-driven, 10 items; items 1 and 3–6 are stubs. Export/import via Clixml. |
| `Legacy/Prepare-CARules-MGGraph2.ps1` | Linear. Its `Prepare-CARules` is the most current body builder, and it is the **parity reference** for Phase 2. |
| `Legacy/Connect-MSGraphForCA_ver.ps1` | Graph SDK version pinning and connect. Superseded by NSP.M365.Graph plus the REST backend. |
| `Legacy/Policies/*.ps1` | 11 policy definitions, dot-sourced, reading caller-scope variables. |

Safety defects the new design must close (from the legacy review):

1. A breakglass account that can't be found is dropped from the exclusion with only a warning, and the policy is still created.
   The legacy "Only Allow Access from USA" policy (block, all users) could be created with no
   breakglass exclusion.
2. A duplicate group name silently takes the first match. A missing group is silently dropped.
3. The "prepare" step already creates country named locations (writes during planning).
4. Create-only: every rerun creates duplicates.
5. Three policies are deployed straight to `Enabled`, with no report-only stage.

## Design

### Policy definitions

```powershell
@{
    Id          = 'NSP-BASE-MFA-01'
    Name        = 'Require MFA from non-trusted locations'
    Version     = 1
    Description = 'Members of EnableMFA must complete MFA outside trusted locations.'
    DefaultState = 'reportOnly'
    RequireBreakGlassExclusion = $true
    Users = @{
        IncludeGroups = @('{Group:EnableMFA}')
        ExcludeUsers  = @('{BreakGlass}')
    }
    Applications = @{ Include = @('All') }
    Locations    = @{ Include = @('All'); Exclude = @('AllTrusted') }
    ClientAppTypes = @('all')
    Grant = @{ Operator = 'OR'; BuiltInControls = @('mfa') }
}
```

Symbolic references: `{BreakGlass}`, `{ServiceAccounts}`, `{Group:<Slot>}`, `{Role:<Name>}`,
`{Location:<Name>}`, `{App:<DisplayName>}`, `{Country:<ISO>|Home}`, `{Strength:<Name>}` (in
`Grant.AuthenticationStrength`), and for travel `{TravelGroup:<Key>}` and
`{TravelGroups:Active|Enforced}`. A definition with `Option = '<Name>=<Value>'` is one of several
alternatives, planned only where the tenant profile's `Options` choose it. Graph keywords (`All`, `AllTrusted`,
`GuestsOrExternalUsers`) pass through. Travel policies are not files: the planner generates them
from the profile's travel entries (see TravelMFA). The authoring reference is `docs/PolicyDefinitions.md`.

### Tenant profile

One JSON per tenant replaces three legacy mechanisms: the V2 search-string/ControlVars step,
`CAExport.xml`, and the Master Orchestrator's `ClientAnswers\*.json` picker. It holds the tenant
ID and domain, the group slots (each a list of object IDs: the synced group plus an optional
`_azure` companion), the breakglass object IDs, the named-location bindings, the travel entries,
and `PolicyTargets`: users and groups the operator added to one policy's includes or excludes
(`Add-/Get-/Remove-NSPConditionalAccessPolicyTarget`, 2026-10-09). The resolver appends them after
the definition's own targets; includes are refused on a policy for every user, and breakglass is
refused. Service accounts are edited through the same commands (`-ServiceAccount`).
Display names are stored only as labels for the operator, never as identity (same rule as IntuneApps'
`TargetingReference.schema.json`). Discovery may *suggest* matches from search strings, but
ambiguity stops.

### Pipeline

1. `Get-NSPConditionalAccessInventory`: a read-only snapshot of policies, named locations, security
   groups, referenced users, sync accounts, and org sync state.
2. `Test-NSPConditionalAccessDefinition` (format lint) and `Test-NSPConditionalAccessTenant`
   (offline preflight: lockout risk, breakglass, service accounts, stale exclusions, orphans).
3. `Resolve-NSPConditionalAccessPolicy`: definition + profile → Graph request body. Offline and
   pure. **Any unresolved reference throws.**
4. A plan, all offline: `New-NSPConditionalAccessDeploymentPlan` (policies, prerequisites, travel,
   bindings, cleanup), `-PromotionPlan` (state), `-CoveragePlan` (CatchAll adds), `-UndoPlan` (a run
   reversed). One reviewable item each.
5. Decisions (`Set-NSPConditionalAccessPlanDecision`) → run journal
   (`New-NSPConditionalAccessDeploymentRun`) → `Invoke-NSPConditionalAccessDeploymentRun -Execute`,
   one item and stage at a time, each transition written to disk.

### Plan actions

| Condition | Action |
|---|---|
| Ownership record's object ID found live, normalized bodies equal | `NoChange` |
| Record found, the definition changed | `UpdateInPlace` (PATCH, same object ID) |
| Record found, the live body changed outside the tool (including a rename) | `Drifted`: review, then choose to reapply or accept |
| No record, normalized hash equals exactly one live policy | `AdoptOrReview`, high confidence; approval adds a rename to the standard name |
| No record, a near match by field-by-field comparison | `AdoptOrReview` with a per-field diff; the operator chooses adopt+update / leave / ignore |
| No record, several equal candidates | `Conflict`: stop |
| No record, no candidate | `Create` in report-only; the returned `id` is recorded immediately |
| Operator requests enforcement | `PromoteState` in a promotion plan (`PromotionBlocked` when a gate fails) |
| Prerequisites | `CreateNamedLocation`, `CreateGroup` (cloud), `CreateOnPremGroup` (the tech runs a generated `New-ADGroup` script), `CreateAuthenticationStrength` / `BindAuthenticationStrength` |
| An owned policy the tenant's options no longer select | `Deselected` (turn off with a `Disabled` promotion once its replacement is On) |
| A travel policy found by `Import-NSPConditionalAccessTravel` | `AdoptOrReview`, confidence `Imported` |
| A synced group with the slot's (or travel entry's) expected name has appeared | `BindSyncedGroup` |
| An unreferenced duplicate of a bound country location | `DeleteNamedLocation` (optional cleanup) |
| A travel entry expired or was retired | `Retire` once nothing excludes its group, else `RetirePending` |
| Uncovered users (coverage plan) | `AddCloudMember`, `AddOnPremMember`, or `CoverageHeld` |
| Undo of a run (undo plan) | `UndoCreatePolicy`, `UndoAdopt`, `UndoUpdate`, `PromoteState`, `UndoCreateGroup`, `UndoCreateNamedLocation`, `UndoCreateAuthenticationStrength`, `UndoBind`, `UndoDeleteNamedLocation`, `UndoAddMember`, `UndoAddOnPremMember`, or `NotUndoable` |

The normalized hash covers the resolved body and ignores `id`, `displayName`, `state`, timestamps, and
`templateId`, so a disabled copy of a policy still matches. It is never adopted automatically.

**Hybrid group flow:** in a synced tenant, a missing slot gets the `_azure` companion created in
the cloud first (so policies can ship), plus a `CreateOnPremGroup` step. Once the on-premises group
has synced, the next plan proposes `BindSyncedGroup`, and after that the affected policies get an
`UpdateInPlace`. If the synced group already exists when a slot is empty, the plan binds it instead
of creating anything. Do not expect a cloud-created security group to merge with a later on-prem
group of the same name: Entra Connect's soft match does not cover non-mail security groups (verify
in a test tenant). The result would be a duplicate-name pair.

### TravelMFA

Conditional Access cannot express "block unless in group X *and* in country Y" in a single policy, so:

| Code | Policy |
|---|---|
| `NSP-BASE-GEO-01` | Block outside the home country. Excludes **all** travel groups. |
| `NSP-TRAVEL-<ISO>-01` | Per-country: `Group-Travel-<Country>` is blocked everywhere except home + that country. |
| `NSP-TRAVEL-TRIP-NN <TripName>` | Per-trip: the trip group is blocked everywhere except home + every stop. |
| `NSP-TRAVEL-SESSION-01` | Shared: all travel groups, all apps, MFA, sign-in frequency = MFA session length. |

- **Order matters on both ends.** Create: the travel policy exists before its group joins BASE-GEO's
  exclusions. Retire: the group leaves BASE-GEO's exclusions before the travel policy is deleted.
  Either wrong order leaves a window with no country restriction. The planner enforces this.
- **One travel group per user at a time.** Travel policies are separate *blocks* and stack: a user in
  `Travel-FR` and in a DE+JP trip is blocked in all three countries. `Test-NSPConditionalAccessTravelOverlap`
  (dashboard: Travel) and the scheduled coverage job flag overlapping membership. Combine the
  countries into one trip instead.
- Trips carry an end date. Conditional Access has no expiry, so the plan proposes retirement after the end date;
  nothing is retired automatically. This also matters because a tenant can have at most 195 policies.

**As built (Phase 7, 2026-09-25):**

- Travel entries live in the tenant profile (`Travel.Entries`), managed with
  `Add-/Get-/Remove-NSPConditionalAccessTravel`. The planner generates the policies from them.
  Countries use the key `<ISO>`; trips use `TRIP-NN`, from a counter that is never reused. Groups
  are `Group-Travel-<Country>` (the English name, letters only: `Group-Travel-Croatia`,
  `Group-Travel-UnitedKingdom`; decided 2026-10-09) and `Group-Travel-Trip-NN`: on-premises plus an
  `_azure` companion in a hybrid tenant, like the slot groups. Policy names say the country too
  (`NSP-TRAVEL-HR-01 Travel: allow Croatia`); the Id keeps the code. Entries recorded earlier keep
  their group names.
- **Create order:** GEO-01 excludes `{TravelGroups:Enforced}`, meaning only groups whose travel
  policy is owned and **On**. The session policy includes `{TravelGroups:Active}`.
- **Travel policies start On while GEO-01 is On (decided 2026-10-09).** For its members a travel
  policy blocks less than GEO-01 already does, so creating it On blocks no one new, and the
  traveler should not wait out a report-only soak. The planner creates the travel policies and
  NSP-TRAVEL-SESSION-01 On, then plans the GEO-01 exclusion in the same plan, after them
  (`DependsOn`; a run refuses the exclusion without them, and the plan is ordered so the run
  writes them first). While GEO-01 is report-only or not owned, travel policies are created in
  report-only, and the order is: create, promote, re-plan, then the GEO-01 update. This is the one
  exception to "new policies start in report-only".
- **Retire order:** an expired or `RetireRequested` entry gets no definition. GEO-01 drops its
  exclusion in the same plan, and the travel policy's `retire:` item stays `RetirePending` until
  no live policy excludes the group. `VerifyRetire` re-checks this against the live tenant before
  deleting. `Retire` deletes the policy, then removes the ownership record and the profile entry.
  Groups are left for the operator. NSP-TRAVEL-SESSION-01 retires once no entry is active.
- Owned policies are never matching candidates for another definition, so a new trip cannot adopt
  an expiring trip's policy.
- Overlap: `Test-NSPConditionalAccessTravelOverlap` reads each active entry's transitive members and
  reports users in two or more entries. An unreadable group throws rather than report clean.
- **Import (2026-10-01):** `Import-NSPConditionalAccessTravel` turns the legacy per-country model
  (one block policy per country for one group, allowing home plus that country) into country entries
  with `ImportedPolicyId`, binding the group and the country location; a shared MFA + sign-in
  frequency policy over those groups becomes `Travel.ImportedSessionPolicyId` (days become hours,
  capped at 720). The planner pre-claims imported policies for their travel definition and adopts
  them. An **enabled** imported policy counts as Enforced, so an adopted GEO-01 keeps its group
  excluded (the invariant is a travel policy that is On, owned or not). Anything that does not fit
  is reported, not guessed.

### Graph layer (NSP.M365.Graph)

Two separate layers:

- **Token source:** `Connect-MgGraph` (one context per process): delegated as the tool's app
  (`Connect-NSPGraph`), or app-only with a host certificate for the scheduled coverage job
  (`Connect-NSPGraphAppOnly`). An MSAL per-tenant token cache later, if the manager chooses
  concurrent multi-tenant.
- **Transport:** `Invoke-MgGraphRequest` (default), fake (tests), and later `Invoke-RestMethod`
  with a Bearer token.

**As built:** every write goes through the REST transport. The Microsoft.Graph cmdlets are used only
by `Test-NSPConditionalAccessBackendParity`, a read-only check that both see the same policies (it
loads `Microsoft.Graph.Identity.SignIns` only when run). A cmdlet *write* backend is not built;
see Open items.

Anything that signs in through `Connect-MgGraph` (including `Invoke-MgGraphRequest`) serves one tenant at a
time. Concurrent tenants require MSAL + `Invoke-RestMethod`; cmdlets can join only by swapping the token
in with `Connect-MgGraph -AccessToken`, one call at a time. MSAL.PS is no longer maintained as far as we know. Using the
MSAL library directly risks conflicts with the copy bundled in `Microsoft.Graph.Authentication`,
so it needs a small test before committing to it.

Permissions come only from `Get-NSPConditionalAccessGraphScopes` (Private): `-Purpose Operator`
(the delegated scopes, the default) or `-Purpose Coverage` (the coverage app's application
permissions). No call site requests its own list.

### Console

Built on NSP.Console in place of the legacy `PromptWhichOnes_TwoDataColumns`. As built
(2026-10-01, "more dashboardy" and hand-holding):

- **The main screen** is cleared and redrawn every time. It shows:
  - the banner;
  - status tiles: session, inventory age, profile, Security Defaults, MFA setup mode, coverage,
    plan, runs;
  - every policy's status in plain words (`Get-NSPConditionalAccessDashboardInsight`: an unsaved
    deployment plan and the preflight, cached until the inventory, profile, or ownership changes);
  - the Needs attention list.
- **Tasks** (`Get-NSPConditionalAccessDashboardTask`) answer "What do you want to do?":
  - deploy;
  - turn on;
  - travel;
  - trusted locations;
  - MFA setup;
  - coverage;
  - health;
  - undo/resume.

  Each opens with an explanation, asks its questions, and plans only its own items (the review's
  `-Focus`). `Invoke-NSPConditionalAccessGuidedDeployment` re-inventories and plans again when an
  item waited for a prerequisite made in the same task.
- **Keys:**
  - N: a new tenant (register, sign in as the tool's app, inventory, profile).
  - S: switch tenant.
  - C: connection, with Register first for a tenant without the app.
  - I: inventory now.
  - H: how it fits together, plus the policy map from `Get-NSPConditionalAccessDefinitionSummary`.
  - A: All tools, the category menus with a help line per item.
- **Proactive inventory.** Read-only, taken when the dashboard opens signed in, after signing in,
  and whenever a run journal was executed (`RunsMarker`).
- **The plan review** explains each policy (who, apps, where, requires) and offers approve-all for
  the listed items.
- **Country prompts** link the ISO 3166-1 alpha-2 list
  (`Get-NSPConditionalAccessCountryReference`) and confirm each code's country name.
- **NSP.Console 0.1.1** gained the pieces folded from the Master Orchestrator's console code: the
  banner header, yellow menu keys with lettered entries, help lines, sections, rules, colored
  segments, and clearing. The loader takes the sibling checkout when the installed copy is older
  (`Import-NSPToolkitModule -MinimumVersion`).

A transcript is not built.

## Phases

| # | Phase | Status |
|---|---|---|
| 0 | Hygiene: `pre-module` tag, legacy moved to `Legacy/`, `CAExport.xml` and client UPNs removed, `.gitignore` | **Done** |
| 0.5 | `NSP.M365.Graph` minimal: `Connect-NSPGraph` (extracted with its tests), `Invoke-NSPGraphRequest`/`Invoke-NSPGraphCollection`, transports `MgGraphRequest` + `Fake`. Repo `NSP-PoSHToolkits\NSP-Graph`. App-registration bootstrap still to extract. | **Done** |
| 1 | Module skeleton: manifest, loader, `tools/Test-Repo.ps1`, analyzer settings, Pester module tests, docs | **Done** |
| 2 | Definitions as data: 11 policies → `Policies/*.psd1` with standard codes; role table; `Get-`/`Test-NSPConditionalAccessDefinition`; offline `Resolve-NSPConditionalAccessPolicy`. Legacy bodies captured (`tools/Export-LegacyParityBodies.ps1`) and **all 11 match** after the documented normalization (`Tests/Parity.Tests.ps1`). | **Done** |
| 3 | App-registration bootstrap (`NSP.M365.Graph`, option A); tenant profile (records TenantId + ClientId) + discovery: inventory, interactive profile builder, breakglass preflight, hybrid detection, role-table check against the tenant's role templates; recording + sanitizer (raw recordings stay in `Config/Local/`; only sanitized fixtures are committed) | **Done** apart from the optional naming survey. Registration, sign-in as the tool's app, inventory, profile builder, preflight, and sanitizer all ran against the dev tenant; its sanitized snapshot and profile are the `Tests/Fixtures/DevTenant` fixtures. |
| 4 | Normalize, compare, plan: canonical conversion, hashing, field diff, action resolver (offline), backend parity test | **Done.** Identical plans under PowerShell 5.1 and 7. The backend parity check is read-only (see Graph layer). See "Planning rules". |
| 5 | Executor: run journal, create/PATCH/named-location/group stages, report-only default; verified against a test tenant | **Done and live-validated** in the dev tenant on 2026-09-25 (see "First live execution"). See "Execution rules". |
| 6 | Dashboard `Start-NSPConditionalAccess`; legacy V2 menu intents become real entries | **Built and offline-tested** (2026-09-25); reworked 2026-10-01 into a dashboard with guided tasks (see Console). No write path of its own. |
| 7 | Promotion + monitoring: `PromoteState`, TravelMFA templates and trip retirement, fold in NSP-ConditionalAccessChecks | **Built and offline-tested** (2026-09-25), including undo, synced-group binding, orphan location cleanup, the travel-overlap check, and e-mailed scheduled reports. Owner-reported as mostly run in a client tenant (2026-11-03) but not recorded: see "Live validation" below. Released as 0.1.0. |
| 8 | Retire `Legacy/` (history keeps it), NSP-ConditionalAccessChecks, PoSHRepo `Azure&365/ConditionalAccess/` → `_Attic`, update ClaudeStuff 04/05 | Waits on recorded live validation of Phase 7. The owner reports most of it ran in a client tenant (2026-11-03); record it in the greenfield tenant, then retire. |

## Live validation

What has run against a real tenant, and what is still offline-tested only. Work top to bottom in the
dev tenant; `docs/Operations.md` has the commands.

**2026-11-03, at the 0.1.0 release:** the owner reports that most rows still marked Pending were
verified live in a client tenant during development. Which rows was not recorded, so Pending
below means "not recorded", not "never run". Confirm each one in the next (greenfield) tenant
and record the date here.

| Area | Status |
|---|---|
| Registration, connect, inventory, profile, preflight | Live (2026-09-24) |
| Create and adopt (PATCH), read-back with retry | Live (2026-09-25) |
| Adoption that removes a session control (`sessionControls: null`), NSP-BASE-MFA-01 | Live (2026-10-01: re-inventory plans NoChange) |
| `AuditLog.Read.All` top-up (re-run registration once per tenant) | Live (2026-10-01); the dashboard now signs back in as the tool's app afterwards |
| Report-only impact and a promotion to On (NSP-ADMIN-MFA-01) | Live (2026-10-01) |
| Undo of a run | Live (2026-10-01: undo of the NSP-ADMIN-MFA-01 promotion) |
| Group creation (`_azure`), on-prem script, sync, `BindSyncedGroup` | `_azure` creation live (2026-10-01: MFACatchAll, ExternalRegistration); on-prem script, sync and `BindSyncedGroup` pending |
| Orphan named location cleanup (four US duplicates in the dev tenant) | Live (2026-10-01: all four deleted) |
| Travel: country entry end to end, then retirement | Pending |
| Lowercase `days`/`hours` sign-in frequency (NSP-TRAVEL-SESSION-01 writes `hours`) | Pending |
| Coverage interactive (cloud and AD sides) | Pending |
| Scheduled coverage: coverage app, certificate, task, one held and one normal run | Pending |
| E-mailed report via Exchange RBAC for Applications | Pending |
| Windows PowerShell 5.1 at run time (the scheduled task uses it) | Pending live. The offline suite runs under both 5.1 and 7 (2026-11-03); that run found and fixed a 5.1-only planner defect (`BindSyncedGroup`) |
| Inventory memberships (`transitiveMemberOf` for breakglass and referenced users) | Live (2026-10-01, dev tenant) |
| Inventory of custom authentication strengths and the Temporary Access Pass settings | Live (2026-10-01, dev tenant): readable with the existing scopes |
| Travel import and adoption of the imported policies (second client tenant) | Offline against its 2026-10-01 inventory; not run |
| TAP-only strength create/bind, NSP-BASE-REG-02/03 create and promote, Disabled promotion | Strength create and bind live (2026-10-01); REG-03 create, promotion (TAP is disabled in the dev tenant), and Disabled promotion pending |
| Security Defaults read, `DisableSecurityDefaults` before a promotion, undo | Pending. The dev tenant has it off; needs a tenant (or a test tenant) with it on |
| Trusted location create, range update, and undo | Pending |
| Task-based dashboard: proactive inventory, N for a new tenant, guided two-pass deploy | Pending |
| Admin role holders (`roleAssignments` with `$expand=principal`, role-assignable groups) in the inventory and coverage; coverage app with `RoleManagement.Read.Directory` | Pending |
| Travel created On with the GEO-01 exclusion in one run (country names in group and policy names) | Pending |
| Generated on-prem group script on a DC: Gallery install of NSP.Bootstrap and NSP.ActiveDirectory, `Invoke-NSPElevated`, `Select-NSPADOrganizationalUnit`, `New-NSPADGroup`, delta sync offer | Pending (offline: runs with the real modules against stand-in AD cmdlets; parses and cancels cleanly in 5.1) |
| Policy targets: exclude a user from GEO-01, include a group in ADMIN-MFA-01, add a service account | Pending |
| Baseline templates (2026-10-09): Graph accepts `authenticationFlows`, guest-type objects, `userRiskLevels`, persistent browser, "every time" (including on the registration action, REG-02 and REG-03 v2), built-in strengths; REG-01 v2 block; license read (`subscribedSkus`) | Pending (offline: round trip through the run and re-plan) |
| `NSP-BASE-REG-04`: a user with no methods (new, or after "Require re-register MFA") can register at a trusted location under its MFA grant | Pending (the user's experience with this setup says yes) |

## Draft policy codes (from the legacy set)

| Legacy file | Code |
|---|---|
| BASE_RequireMFA_NonTrustedLocations | `NSP-BASE-MFA-01` |
| BASE_InternalONLYAccessPolicy | `NSP-BASE-BLOCK-01` |
| BASE_OnlyAllowAccessFromUSA | `NSP-BASE-GEO-01` |
| BASE_RegisterSecurityInfo_OnlyTrusted | `NSP-BASE-REG-01` |
| ADMIN-MFAPolicy | `NSP-ADMIN-MFA-01` |
| Intune_MFAforJoin | `NSP-INTUNE-MFA-01` |
| Intune_ABMPolicy | `NSP-INTUNE-MFA-02` |
| Intune_Android&iOSBaseReq | `NSP-INTUNE-COMPLY-01` |
| Intune_CompliantOrMFA | `NSP-INTUNE-COMPLY-02` |
| Intune_DefaultBLOCKEnrollment | `NSP-INTUNE-ENROLL-01` |
| Intune_OnlyApprovedEnrollment | `NSP-INTUNE-ENROLL-02` |

Planned families: `TRAVEL` (above), `GUEST`, `SVC` (service accounts / workload identities),
`RISK`; Part3 candidates `SESSION`, `LEGACY` (block legacy authentication). A read-only survey of a
few client tenants (after Phase 3) should refine the list.

**From the common baselines (decided 2026-10-09).** Reviewed against capolicies.com (its 73-policy
download), AlexFilipin/ConditionalAccess, aollivierre/ConditionalAccess,
UniFy-Endpoint/Conditional-Access-Baseline, and j0eyv/ConditionalAccessBaseline. Folded in what
nearly all of them have:

| Code | Policy | How it ships |
|---|---|---|
| `NSP-BASE-LEGACY-01` | Block legacy authentication | Every tenant |
| `NSP-BASE-FLOW-01` | Block device code flow and authentication transfer | Every tenant |
| `NSP-BASE-DEVREG-01` | MFA to register or join a device | Every tenant |
| `NSP-BASE-PORTAL-01` | Admin portals for admin roles only (GDAP service providers excluded) | Every tenant |
| `NSP-ADMIN-SESSION-01` | Admins: sign in every 12 hours, no persistent browser | Every tenant |
| `NSP-GUEST-MFA-01` | MFA for guests and external users (not GDAP service providers) | Every tenant |
| `NSP-INTUNE-MFA-03` | Fresh MFA to enroll any device in Intune | Every tenant (MFA-01 keeps its legacy shape) |
| `NSP-ADMIN-MFA-02` | Phishing-resistant MFA for admins (built-in strength) | Option `AdminMfa=PhishingResistant`, replacing MFA-01 |
| `NSP-SVC-LOC-01` | Service accounts only from trusted locations | Option `ServiceAccountLocations=TrustedOnly` |
| `NSP-RISK-SIGNIN-01`, `NSP-RISK-USER-01` | Risky sign-in: MFA every time; high-risk user: MFA and password change | Option `RiskPolicies=On` (Entra ID P2; preflight `RiskPoliciesUnlicensed`) |

Left out for now: per-platform compliant-device requirements, unmanaged-device session controls
(device filters), token protection, agent and workload identities, Global Secure Access, and
insider risk. They need mature Intune compliance or premium licenses.

Also decided: `NSP-BASE-REG-01` v2 **blocks** registration outside trusted locations instead of
requiring MFA (an adversary-in-the-middle session has already passed MFA). The departure from the
legacy wizard is recorded in `Tests\Fixtures\LegacyParity\Divergences.psd1`. With it,
`NSP-BASE-REG-04` (selected by `Registration=TrustedLocations,TapOutsideTrusted`) closes the office
half: at trusted locations registration needs the user's current MFA, while someone with no
methods yet (new, or after "Require re-register MFA") may still register there, as the user has
seen with this setup. So TapOutsideTrusted is MFA at the office and only a Temporary Access Pass
elsewhere, and it is now the **default** registration mode (the user, 2026-10-09). REG-02 and REG-03
v2 sign in every time. Travelers' session is now 3 days (was 12 hours), and the default is no
longer written into profiles. Plan safeguards: a
block policy that exempts trusted locations is held while the tenant has none, a policy for the
service accounts is held while the profile has none, and an On policy that an update turns into a
block is called out in the plan. Definition format gained `UserRiskLevels`,
`AuthenticationFlows`, `Users.Include/ExcludeGuestsOrExternalUsers`, `Session.PersistentBrowser`,
`SignInFrequency = @{ EveryTime = $true }`, and Microsoft's built-in authentication strengths.

## Findings from the first dev-tenant run (2026-09-24)

Registration, sign-in as the tool's own app (WAM), and the read-only inventory all worked on the
first live run. All 16 role-table names matched the tenant's role templates. The dev tenant is
hybrid, so the on-prem group / `_azure` / sync flow can be tested there. Design inputs:

- **Breakglass accounts aren't found by name.** No user matched the `breakglass` prefix. The
  old-wizard policies exclude the same set of users. The profile builder proposes breakglass from
  **users excluded across existing policies**, with names resolved, for the operator to confirm. Name
  search is a secondary hint. The inventory needs to resolve every user ID referenced by any policy.
- **An enabled block policy with no user exclusions** existed (an old-wizard policy under a renamed
  display name). The drift/preflight report must flag any enabled block policy that excludes no
  breakglass account. It's the lockout risk this rewrite exists to prevent.
- **Duplicate country locations:** five identical US country locations, one referenced. This is the
  legacy duplicate-creation defect in the wild. The profile builder binds `{Country:<ISO>}` to the
  referenced one. With several referenced, or none, it asks. The unreferenced ones become cleanup
  candidates (a separate approved action, later).
- **Microsoft-managed policies** carry a `templateId`. Any policy with a `templateId` is excluded from
  adoption and drift matching.
- **Renamed legacy policies exist**, which is real data for content-based adoption matching (Phase 4).
- **Missing group slots** (MFACatchAll, ExternalRegistration) in a hybrid tenant: the real case for
  `CreateGroup` (`_azure`) + `CreateOnPremGroup`.
- **An app named in a definition can be missing** (Apple Business Manager). The planner must mark those
  policies `BlockedPrerequisite` with the reason, not fail the whole plan.

### Second dev-tenant run (2026-09-24)

- The breakglass name suggestion worked on a newly created breakglass account.
- **Sync-role detection matters.** The account holding the directory-sync role was *not* the one
  named like a sync account. The operator also marked the look-alike as a service account, and the
  preflight caught that the real sync account was not excluded from an All-users block policy.
- A newly added breakglass account shows as `LockoutRisk` on every enabled legacy block policy until
  those policies are adopted and updated. That is exactly the work Phase 4 plans.
- With this profile, 4 of the 11 definitions resolve. The other 7 wait on the two missing group slots or
  on Apple Business Manager. That's the input for Phase 4's `BlockedPrerequisite` and prerequisite actions.

### First live execution (2026-09-25)

- **The first write failed safely.** The create for `NSP-ADMIN-MFA-01` got a 400 with error 1007 ("does
  not match the schema"). The executor built list fields with `$x = if (...) { @(...) }`, so PowerShell
  unrolled them: `@('All')` went out as `"All"` and `@()` as `null`. The run stopped at that stage, so
  nothing was written. The in-memory fake accepted both shapes, which is why the tests missed it. Now
  the fake keeps each body as serialized JSON, and a test requires every list field to be a JSON array.
- **Graph reads lag behind writes.** After the fix, all three items applied, but both PATCHes came
  back `NeedsReview`. The read-back right after each PATCH returned the old policy: old name, old
  exclusions. A re-inventory minutes later showed all three `NoChange` and no `LockoutRisk`. Now
  `ConfirmApplied` re-reads with growing waits (2, 4, 8, 15, 30 s) before concluding. If the policy
  still reads exactly as before, it says so instead of reporting a content difference. The stale
  hashes recorded in the dev tenant's ownership file were corrected by hand from the verified
  inventory.
- NSP-BASE-MFA-01 was adopted in a second run, but that session still had the pre-fix module loaded
  (no read-back retry), so it reported NeedsReview from the same propagation lag. The re-inventory
  that confirms `sessionControls: null` removed the sign-in frequency is still to be done.
- An extra sign-in prompt appeared at the first inventory after `Connect-NSPConditionalAccessGraph`.
  The inventory path never calls `Connect-MgGraph`, so the prompt came from the SDK's own token
  acquisition. If it keeps happening, note it here.

## Planning rules (Phase 4, settled from the dev-tenant data)

- **Canonical form.** Live policies and resolved bodies both reduce to flat, sorted `path = value`
  fields. Name, state, IDs, timestamps, `@odata` annotations, nulls, and empties are not content.
  Graph defaults are explicit: an omitted `clientAppTypes` is `all`, and sign-in frequency ignores its
  default interval (`timeBased`) and authentication type. Anything the definition format cannot
  express is kept as `unsupported.*`, so it always shows as a difference and adoption never silently
  removes it.
- **Matching order.** First the ownership record (object ID). Then an exact canonical hash. Then a
  **`LegacyNames` display-name match**, a new definition key listing what the old wizard called the
  policy. Last, similarity: a score of at least 0.75, and at least 0.1 ahead of the runner-up; a
  narrower lead is a Conflict. On the dev tenant, similarity alone tied 0.667/0.667 for
  NSP-BASE-MFA-01, which is why legacy names are checked first. Each live policy is claimed at most
  once. Template-based policies are never candidates.
- **State is never changed by a plan.** Creates use DefaultState (report-only), except travel
  policies while GEO-01 is On (see TravelMFA). Updates and adoptions keep the live state.
  Enforcement is a separate PromoteState plan.
- **Dependencies come first.** Plan items are ordered so each follows what it depends on, since a
  run goes in plan order (GEO-01 can depend on a travel policy generated after it).
- **Adoption renames** to the naming standard and updates to the definition, after approval.
- **Prerequisites.** Hybrid: `CreateOnPremGroup` plus a `CreateGroup` for `<name>_azure`, which the
  policies depend on. Cloud-only: one `CreateGroup`. `CreateNamedLocation` covers a missing country.
  A definition waiting on them is `PendingPrerequisite`, and its legacy policy is reserved. Re-plan
  after prerequisites run.
- **Decisions.** Only tenant-changing actions start as `Pending`, and only `Approved` items will run.
  Plans are saved under `.nsp-conditionalaccess/plans` and rewritten atomically on each decision.

On the dev tenant, the plan adopts the renamed legacy block policy by content, and adopts the other
legacy policies by name. The only change for both lockout-risk block policies is adding the
breakglass and service-account exclusions. For NSP-BASE-MFA-01 it shows that adopting would remove a
portal-added 30-day sign-in frequency and an extra included group, which is why it is left for review.

## Execution rules (Phase 5)

- A run journal (`.nsp-conditionalaccess/runs`) holds a plan's **approved** items in plan order, each
  with fixed stages. Policies: `VerifyTarget`, `CreatePolicy` or `PatchPolicy`, `ConfirmApplied`,
  `RecordOwnership`. Groups and locations: `VerifyTarget`, create, `BindProfile`. On-premises groups:
  `WriteOnPremScript`, which leaves the item `OperatorActionRequired`. Every transition is saved
  immediately.
- Execution requires the tool's own app in the run's tenant and confirms each item. The first
  failure stops the run, and a rerun resumes at the failed stage. Items never run out of order.
- **VerifyTarget** re-reads the live policy and refuses if its canonical hash differs from what the
  plan saw. Nothing is written over an unreviewed change.
- **Idempotent creates:** create stages look up the target by name themselves and adopt what an
  interrupted attempt already created.
- **Explicit writes:** PATCH states every managed field, including nulls for unused sections and
  sessionControls, and never sends `state`. Creates always send `clientAppTypes`.
- **ConfirmApplied** reads back what Graph stored, re-reading with growing waits for propagation.
  Ownership records that hash, so the next plan is NoChange. Any difference from the plan marks the
  item NeedsReview with the fields.
- **Results:** `Succeeded`, `Skipped` (a re-check just before writing found nothing to do, such as a
  user since disabled), `NeedsReview`, `OperatorActionRequired` (an on-premises script to run), or
  `Failed`. Run status: `Completed`, `CompletedWithReview`, `OperatorActionRequired`, `Paused`, `Failed`.
- **Journal for undo:** each policy or location item records `PreviousBody` (the object just before
  the write). Member adds record `Added` only when this run actually added the user.
- Stage lists per action are in `Get-NSPConditionalAccessRunStage` (Private).

## Maintenance rules

- **Synced-group binding.** In a hybrid tenant, when exactly one synced group has a slot's or
  travel entry's expected name (`DefaultName`), the plan proposes `BindSyncedGroup`: next to the
  `_azure` companion, or instead of creating groups for an empty slot. The run checks the group still
  exists and is synced (`VerifySyncedGroup`), then binds it in the profile. Several synced groups of
  that name propose nothing.
- **Orphan named locations.** Each unreferenced duplicate of a bound country location (preflight
  `OrphanNamedLocation`) becomes an optional `DeleteNamedLocation` item. `VerifyUnreferenced`
  re-reads every policy before deleting.

## Undo rules

- `New-NSPConditionalAccessUndoPlan -Run <journal>` is offline and produces an undo plan
  (`PlanKind = Undo`), with the run's completed items in reverse order, each reviewed and approved.
- **Never over a later change:** policy undos go through `VerifyTarget` against the hash the run
  recorded (`AppliedHash`), so a policy changed after the run is refused. Group and location deletes
  go through `VerifyUnusedGroup` and `VerifyUnreferenced`.
- Restoring a policy PATCHes its recorded earlier content (name, conditions including a device
  filter, grant and session controls; never state), then `ConfirmApplied`. An undone adoption
  forgets ownership; an undone update records the restored hash.
- **Not undoable,** and listed with the reason: a retired (deleted) policy (its content is in the
  journal), on-premises group scripts, items without recorded earlier content (journals from before
  2026-09-25), and items that did not complete.

## Promotion rules (Phase 7)

- `New-NSPConditionalAccessPromotionPlan` is offline and produces a plan in the deployment plan's
  shape (`PlanKind = Promotion`), so decisions, summaries, and runs reuse the same commands.
- **Candidates:** only owned policies, and only when the deployment plan would say `NoChange`. What
  soaked in report-only is exactly what gets enforced.
- **Blocking gate:** the preflight is re-run as if the policy were already On. An error for that
  policy (for example `LockoutRisk`) or a disabled breakglass account blocks it.
- **Warnings, shown to the approver:** other preflight warnings for it; fewer than
  `-MinimumSoakDays` (default 7) since it was created, modified, or last applied; and report-only
  sign-in results (`Get-NSPConditionalAccessReportOnlyImpact`), including sign-ins it would have
  blocked. Missing or unavailable impact data is a warning, not a block.
- **Impact data:** v1.0 interactive sign-ins, capped by `-MaxSignIns` (newest first, `Truncated` if
  hit). Needs Entra ID P1 and `AuditLog.Read.All`. The scope was added on 2026-09-25, so each tenant
  needs `Register-NSPConditionalAccessAppRegistration -Execute` once to top up consent.
- **Execution:** `VerifyState` (content and state unchanged since the plan), `PatchState` (the body
  is `{ "state": ... }` only), and `ConfirmState` (re-reads until the new state shows). Ownership is
  unchanged, because the hash does not include state.
- `-TargetState ReportOnly` plans a rollback from On, with no gates.

## Coverage rules (Phase 7, replaces NSP-ConditionalAccessChecks)

Decided on 2026-09-25. **Adding a user to MFACatchAll restricts their access**, like
RestrictExternal, so every add is a reviewed or rail-guarded write.

- **Coverage groups:** EnableMFA, RestrictExternal, and MFACatchAll (every group in each slot, with
  transitive membership). A user in none of them is uncovered.
- **Cloud side (Graph):** enabled cloud-only users go to the MFACatchAll slot's cloud-only group
  (`_azure`). Guests are skipped unless the profile's Coverage settings say `IncludeGuests`.
- **ActiveDirectory side:** enabled AD users, minus members of the exempt group (default
  `Group-MFAExempt`: on-premises accounts that are not synced), go to the on-premises MFACatchAll.
  Groups are found by the synced group's SID from Graph, or by the profile's name when there is
  no Graph session (for example on a DC). Hybrid tenants run both sides by default. When the AD
  side does not run, synced users the cloud side finds uncovered are planned as on-premises adds.
- **Never evaluated:** profile breakglass and service accounts, and directory-sync accounts
  (`MSOL_*`, `AAD_*`, `Sync_*`).
- **Admins (2026-10-02).** Admins are covered by their role, not a group: `NSP-ADMIN-MFA-01` requires
  MFA at every sign-in. The user didn't want them in EnableMFA (TAP and similar restrictions), and
  MFAExempt means the opposite.
  - Cloud-only holders of that policy's roles are left out of coverage (`Cloud.Admins`). That
    includes holders through a role-assignable group, but only active, tenant-wide assignments,
    which is what Conditional Access sees.
  - **Synced admins get normal coverage, MFACatchAll included.** The user dislikes syncing admins; a
    synced admin is usually a client's secondary account, and the stricter treatment is acceptable.
    No AD-side matching is done.
  - Unreadable role assignments are an error on the cloud side, so the plan holds. The coverage app
    gains `RoleManagement.Read.Directory`; older registrations fail safe until re-registered.
  - **Preflight.** `AdminMfaNotEnforced` (Warning) fires when no enforced policy requiring MFA for all
    apps at any location reaches an admin; this is judged from the inventory's `AdminRoles` and
    memberships. `SyncedAdmin` (Info) lists synced admins; `AdminRolesUnverified` covers a failed or
    missing read.
- **Rails:** a group or user list that cannot be read is an error on that side, never treated as
  empty. The whole plan is held (`CoverageHeld`) when a side was not evaluated, or when adds exceed
  `MaxAdds` (25) or `MaxAddsPercent` (20%) of evaluated users. `-AllowLargeChange` lifts only the
  size rail, and only interactively.
- **Execution:** `AddCloudMember` re-checks the user just before writing (enabled, and still in no
  coverage group, via `checkMemberGroups`). Otherwise the item is `Skipped`. `AddOnPremMember` adds
  directly when the host has the ActiveDirectory module (the approval covers it). Otherwise it adds
  one line per user to a single generated script for the run.
- **Scheduled (unattended):** opt-in per tenant.
  - `Register-NSPConditionalAccessCoverageApp` creates a second, narrow app,
    `NSP-M365-ConditionalAccess-Coverage`, with application permissions `User.Read.All` and
    `GroupMember.ReadWrite.All`, plus `RoleManagement.Read.Directory` (2026-10-02, to recognize
    admins) only; it has no policy access. Its certificate is created on the job
    host (non-exportable) and renewed by re-running within 30 days of expiry.
  - `Install-NSPConditionalAccessCoverageTask` (plan-only by default) sets `Coverage.Scheduled`
    and registers a Windows PowerShell task, SYSTEM by default.
  - `Invoke-NSPConditionalAccessCoverageJob` auto-approves only within a stricter cap
    (`Scheduled.MaxAdds`, default 10, never above `MaxAdds`). It never uses `-AllowLargeChange`.
    Its session must be the coverage app, app-only, and the executor then refuses anything but
    coverage items.
  - Every run writes `coverage\<tenant>\job-*.json`; Held and Failed runs exit non-zero.
  - Kill switch: `Set-NSPConditionalAccessCoverageSetting -ScheduledEnabled $false`.
  - The job also runs the travel-overlap check and reports overlaps as warnings.
  - **E-mail (2026-09-25).** The coverage app is never granted tenant-wide `Mail.Send` (it could send
    as any mailbox). Exchange Online RBAC for Applications grants `Application Mail.Send` scoped to
    the one sender mailbox; `Get-NSPConditionalAccessCoverageMailSetup` prints the commands for an
    Exchange admin. `Coverage.Scheduled.Mail` holds `From`, `To`, and `When` (`Problems`, the default:
    held, failed, operator action, review, or warnings; `Changes`: also any user added; `Always`). A
    failed send is a warning in the report, never a failed run.
  - The certificate is renewed by re-running `Register-NSPConditionalAccessCoverageApp -Execute` on the
    job host; the report warns 30 days ahead. It never renews itself (that would need the app to
    manage its own credentials).

## Converted-policy follow-ups

These are deliberately unchanged in Phase 2 so parity stays exact. Each needs a decision and its own change:

- `NSP-INTUNE-ENROLL-02`: `IncludeUsers All` + `block` blocks Intune and Intune Enrollment for
  everyone except breakglass. It was disabled in the legacy set. It probably should target only
  users outside the approved groups, which is what ENROLL-01 already does. Consider retiring it.
- `NSP-INTUNE-MFA-01`: `IncludeUsers All` makes its two `IncludeGroups` redundant.
- Mobile platform policies list excluded platforms beside a specific include list, which is redundant.
- Legacy sign-in frequency types were `Days`/`Hours`. The definitions use Graph's `days`/`hours`.
  Still to confirm live (see "Live validation").
- Resolved: legacy bodies omitted `clientAppTypes`; the executor always sends it (default `all`).
- `NSP-BASE-MFA-01` adoption drops a portal-added 30-day sign-in frequency and an extra included
  group. The operator approved it in the dev tenant on 2026-09-25; decide per client tenant.

## Client tenants seen (2026-10-01)

A second tenant (hybrid, 42 policies, set up by NSP before this tool) was inventoried read-only. It
drove these changes, and its raw inventory stays in the ignored folder:

- The old lockout check flagged every group-scoped block policy. It now uses breakglass memberships.
- Slot groups were named `CONF_*`. The profile proposal now also takes the group the matching live
  policy uses.
- Older NSP names (`NSP - Admin - MFA Policy (Exempt Admin)`, `Pre - NSP - Intune - MFA for Join`,
  `Allow Access - ONLY USA`) matched nothing, so the plan proposed duplicates. Name keys and two
  added legacy names fix this.
- Per-country travel policies: `Import-NSPConditionalAccessTravel`. Findings it reports there: one
  country policy excludes no location (its group is blocked everywhere), one group is not excluded
  from the home-country block, and one travel-named group has no policy.

## Registration rules (TAP, 2026-10-01)

- The user chose an **authentication strength**, not an Authentication Context (a context cannot be
  combined with the registration user action).
- Per tenant: `Options.Registration` = `TrustedLocations` (REG-01, default), `TapOutsideTrusted`
  (REG-02), or `TapEverywhere` (REG-03, offices without a static IP). Only the chosen one is planned.
- The strength allows `temporaryAccessPassOneTime` and `temporaryAccessPassMultiUse`. A custom
  strength with exactly those combinations is bound instead of creating another; undo never deletes
  a strength that existed before the run, and refuses while a policy uses it.
- The tool only checks the Temporary Access Pass method (enabled, multi-use allowed, all users); it
  does not change it. Managing it would add `Policy.ReadWrite.AuthenticationMethod` (deferred).
  Promotion of a TAP policy is blocked while the method is off.
- Switching away from REG-01 leaves it owned and On; the plan shows it `Deselected`, to turn off
  with a `Disabled` promotion once the TAP policy is On.

## Security Defaults and trusted locations (2026-10-01)

- **Security Defaults.** The inventory reads it, and the preflight warns when it's on. Graph
  refuses to turn a policy On while it is on.
  - Decided: turning it off is planned **in the promotion plan**, as its first item, and every
    promotion depends on it. During the report-only weeks it stays on, because it is the tenant's
    only MFA then.
  - It uses the existing scopes: read with `Policy.Read.All`, PATCH with
    `Policy.ReadWrite.ConditionalAccess`.
  - Undo turns it back on, last, and refuses while any policy is On.
  - If Graph turns out to refuse report-only creates while it is on, move the item to the
    deployment plan.
- **Trusted locations.** IP named locations marked trusted (`AllTrusted`). Planned per location by
  `New-NSPConditionalAccessTrustedLocationPlan`:
  - it creates a location, or adds and removes ranges;
  - it warns on private, broad, or last-trusted changes;
  - the run checks the location's name, trusted flag, and ranges against what the plan saw;
  - undo restores the ranges, or deletes a created location.

  They are not part of the tenant profile: the policies use the keyword, not IDs.

## Open items

- Multi-tenant concurrency (with NSP.M365.IntuneManager), and when to move from per-tenant
  registrations (A) to one multi-tenant registration (B). Phase 3–4 output (recordings, drift
  reports, the adoption plan for existing policies) is the demo material for that case.
- Verify in a test tenant: nested-group evaluation (only matters if option B is ever
  used), group soft-match behavior, and whether any policy property can carry a marker.
- Renaming NSP-IntuneApps to `NSP.M365.IntuneApps` is a separate change in that repo (psd1/psm1
  names, Start script, Test-Repo, tests that load the manifest by path, client forks via upstream merge;
  the GUID and function names stay the same). Its HANDOFF.md carries a note about NSP.M365.Graph and
  the consent-grant lookup bug in `Register-NSPIntuneWin32AppRegistration`.
- **Cmdlet write backend.** Asked for on 2026-09-24 (swappable backends). Writes are REST-only today;
  the cmdlets only take part in the read-only parity check. Building cmdlet writes means a second
  implementation of every write stage for little gain; decide whether the parity check is enough.
- **Naming survey:** a read-only look at a few client tenants to settle the Part2/Part3 vocabulary
  before the first client deployment.
- **Local state growth:** scheduled coverage writes a coverage result, a plan, a run, and a job
  report per run. Add retention (the old job kept 30 days) after the first weeks of real use.
- **Undo of a retired travel policy** (recreate from `PreviousBody` with a new ID) is not built.
- ~~NSP-Graph's `app-only-registration` branch~~: merged and published. NSP.M365.Graph 0.1.0
  already exports `Register-NSPGraphAppOnlyRegistration` and `Connect-NSPGraphAppOnly`; 0.1.3 is
  current (2026-11-03).
- **Temporary Access Pass method management** (enable it, allow multi-use) from the tool: deferred by the user (2026-10-01); needs `Policy.ReadWrite.AuthenticationMethod`.
- Read-only **survey mode** (Graph PowerShell's app, read scopes, no registration) for looking at client tenants without registering the tool there: offered, not built.
- **NSP.Console 0.1.1** is published (0.1.5 is current on the Gallery, 2026-11-03), so the
  dashboard no longer needs a sibling checkout on a branch. The IPSec Master Orchestrator could adopt `Read-NSPMenu` and `Write-NSPConsoleHeader` in place of
  its own `Write-Header` and inline yellow keys.
- **An owned `Deselected` policy is listed; an unowned legacy one is not.** For example, the old
  "Register Security Information - ONLY trusted locations" stays on after switching to TAP. The
  plan could name such policies so they can be turned off by hand.

## 2026-11-04: optional permanent home country groups

Owner-requested extension: keep the tenant default home country, allow group-specific permanent
home sets, and one travel allowance spanning several countries. Implemented in unreleased 0.1.2.

- `HomeCountryGroups.<two-digit key>` stores Name, Countries, Ids, Labels and RetireRequested in the ignored profile.
- Generated `NSP-HOME-GEO-NN` blocks outside that entry's countries. New home policies start report-only; a separate promotion precedes the baseline exemption. The group set and applied content must still match before exemption.
- Home policies exclude enforced travel groups. Travel retirement removes that exclusion first, returning the person to their home rule. One home entry and one travel entry per person; policies intersect rather than union.
- `-AllowanceName` creates one standing `SET-NN` travel entry for several countries. Existing country and trip entries remain valid and unchanged. No automatic migration of existing tenant entries or memberships.
- With home groups present, new travel starts report-only; separate promotion and home/baseline updates provide the handoff. Profiles without home groups retain the immediate-create travel exception.
- Home retirement uses the existing reviewed retirement stages, restoring baseline coverage before deleting the home policy. Groups are retained. Execution guards baseline exemptions, disabling and deletion, including undo paths.
- Live validation of home groups, combined allowances, handoff and retirement is Pending. Offline evidence is recorded in the workstream handoff after both host gates complete.
