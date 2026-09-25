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

**Relationship to NSP-ConditionalAccessChecks:** that repo is the monitor side of B7 (group
coverage and membership checks via a scheduled task). It uses the same group slots plus `Exempt`.
It is folded in at Phase 7 and shares the tenant profile.

## Settled decisions (2026-09-24)

| Topic | Decision |
|---|---|
| Module name | `NSP.M365.ConditionalAccess` (siblings: `NSP.M365.IntuneApps`, `NSP.M365.IntuneManager`, `NSP.M365.Graph`) |
| Folder / repo | `NSP-ConditionalAccess`: folder and GitHub repo (`ITGuyFromIA2/NSP-ConditionalAccess`, private) renamed 2026-09-24, history preserved |
| "CA" abbreviation | **Never.** `NSP-CAManager` owns the `*-CA*` noun space, including Graph functions such as `Connect-CAGraph`. Spell out `ConditionalAccess`. Enforced by `Tests/Module.Tests.ps1`. |
| Repo visibility | Private. Client data already in history (`CAExport.xml`) is not rewritten. Client data is never committed from now on (`.gitignore`, client-data gate in `tools/Test-Repo.ps1`). |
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
- New policies are always created in report-only (`enabledForReportingButNotEnforced`).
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

Symbolic references: `{BreakGlass}`, `{Group:<Slot>}`, `{Role:<Name>}`, `{Location:<Name>}`,
`{App:<DisplayName>}`, plus country codes for geo conditions. Graph keywords (`All`,
`AllTrusted`, `GuestsOrExternalUsers`) pass through. Templates (TravelMFA) add parameters such
as `{Country}` and `{TripName}` and are expanded once per profile entry.

### Tenant profile

One JSON per tenant replaces three legacy mechanisms: the V2 search-string/ControlVars step,
`CAExport.xml`, and the Master Orchestrator's `ClientAnswers\*.json` picker. It holds the tenant
ID and domain, the group slots (each a list of object IDs: the synced group plus an optional
`_azure` companion), the breakglass object IDs, the named-location bindings, and the travel entries.
Display names are stored only as labels for the operator, never as identity (same rule as IntuneApps'
`TargetingReference.schema.json`). Discovery may *suggest* matches from search strings, but
ambiguity stops.

### Pipeline

1. `Get-NSPConditionalAccessInventory` — read-only snapshot of policies, named locations,
   referenced groups/users/service principals, and org sync state.
2. `Resolve-NSPConditionalAccessPolicy` — definition + profile → Graph request body. Offline and
   pure. **Any unresolved reference throws.**
3. `Test-NSPConditionalAccessPolicy` — lint: breakglass excluded when required; Block + All
   users requires an exclusion; user actions and applications are mutually exclusive; no user
   in more than one travel group.
4. `New-NSPConditionalAccessDeploymentPlan` — one action per policy and per prerequisite.
5. Approve/skip decisions → run journal → `Invoke-NSPConditionalAccessRunStage -Execute`,
   one item at a time, each transition written to disk.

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
| Operator requests enforcement | `PromoteState`: its own approved plan |
| Prerequisites | `CreateNamedLocation`, `CreateGroup` (cloud), `CreateOnPremGroup` (the tech runs a generated `New-ADGroup` script, then the tool waits for sync, rediscovers, and binds the ID) |

The normalized hash covers the resolved body and ignores `id`, `displayName`, `state`, timestamps, and
`templateId`, so a disabled copy of a policy still matches. It is never adopted automatically.

**Hybrid group flow:** in a synced tenant, a missing slot gets the `_azure` companion created in
the cloud first (so policies can ship), plus a `CreateOnPremGroup` step. After sync, the synced
group's ID joins the slot and the affected policies get an `UpdateInPlace`. Do not expect a
cloud-created security group to merge with a later on-prem group of the same name: Entra
Connect's soft match does not cover non-mail security groups (verify in a test tenant). The
result would be a duplicate-name pair.

### TravelMFA

Conditional Access cannot express "block unless in group X *and* in country Y" in a single policy, so:

| Code | Policy |
|---|---|
| `NSP-BASE-GEO-01` | Block outside the home country. Excludes **all** travel groups. |
| `NSP-TRAVEL-<ISO>-01` | Per-country: `Group-Travel-<ISO>` is blocked everywhere except home + that country. |
| `NSP-TRAVEL-TRIP-NN <TripName>` | Per-trip: the trip group is blocked everywhere except home + every stop. |
| `NSP-TRAVEL-SESSION-01` | Shared: all travel groups, all apps, MFA, sign-in frequency = MFA session length. |

- **Order matters on both ends.** Create: the travel policy exists before its group joins BASE-GEO's
  exclusions. Retire: the group leaves BASE-GEO's exclusions before the travel policy is deleted.
  Either wrong order leaves a window with no country restriction. The planner enforces this.
- **One travel group per user at a time.** Travel policies are separate *blocks* and stack: a user in
  `Travel-FR` and in a DE+JP trip is blocked in all three countries. Preflight and the monitor flag
  overlapping membership. Combine the countries into one trip instead.
- Trips carry an end date. Conditional Access has no expiry, so the plan proposes retirement after the end date;
  nothing is retired automatically. This also matters because a tenant can have at most 195 policies.

**As built (Phase 7, 2026-09-25):**

- Travel entries live in the tenant profile (`Travel.Entries`), managed with
  `Add-/Get-/Remove-NSPConditionalAccessTravel`. The planner generates the policies from them.
  Countries use the key `<ISO>`; trips use `TRIP-NN`, from a counter that is never reused. Groups
  are `Group-Travel-<ISO>` and `Group-Travel-Trip-NN`: on-premises plus an `_azure` companion in a
  hybrid tenant, like the slot groups.
- **Create order:** GEO-01 excludes `{TravelGroups:Enforced}`, meaning only groups whose travel
  policy is owned and **On**. A report-only travel policy restricts nothing, so the order is:
  create (report-only), promote, re-plan, then the GEO-01 update. The session policy includes
  `{TravelGroups:Active}`.
- **Retire order:** an expired or `RetireRequested` entry gets no definition. GEO-01 drops its
  exclusion in the same plan, and the travel policy's `retire:` item stays `RetirePending` until
  no live policy excludes the group. `VerifyRetire` re-checks this against the live tenant before
  deleting. `Retire` deletes the policy, then removes the ownership record and the profile entry.
  Groups are left for the operator. NSP-TRAVEL-SESSION-01 retires once no entry is active.
- Owned policies are never matching candidates for another definition, so a new trip cannot adopt
  an expiring trip's policy.
- Not built yet: the overlapping-membership check (one travel group per user). It needs group
  membership reads and belongs with coverage.

### Graph layer (NSP.M365.Graph)

Two separate layers:

- **Token source:** `Connect-MgGraph` (one context per process) for v0.1; an MSAL per-tenant token cache later,
  if the manager chooses concurrent multi-tenant.
- **Transport:** `Invoke-MgGraphRequest` (default), Microsoft.Graph cmdlets (opt-in), fake
  (fixtures), and later `Invoke-RestMethod` with a Bearer token.

About eight operations sit behind the backend: list/get/create/update policy, list/create
named location, and directory lookups. Paging and cmdlet-object → canonical conversion live
inside each backend. A parity test pulls the same tenant through both live backends and
requires identical normalized hashes. The cmdlet backend loads `Microsoft.Graph.Identity.SignIns`
only when selected, to keep the legacy version-pinning problem contained.

Anything that signs in through `Connect-MgGraph` (including `Invoke-MgGraphRequest`) serves one tenant at a
time. Concurrent tenants require MSAL + `Invoke-RestMethod`; cmdlets can join only by swapping the token
in with `Connect-MgGraph -AccessToken`, one call at a time. MSAL.PS is no longer maintained as far as we know. Using the
MSAL library directly risks conflicts with the copy bundled in `Microsoft.Graph.Authentication`,
so it needs a small test before committing to it.

Scopes: one list, `Get-NSPConditionalAccessGraphScopes` (Private). No call site requests its own list.

### Console

Built on NSP.Console (`Read-NSPChoice`, `Read-NSPConfirm`, `Write-NSPConsoleLine`,
`Get-NSPConsoleColumnLayout`) in place of the legacy `PromptWhichOnes_TwoDataColumns`. From the
IPSec Master Orchestrator: saved-client (tenant profile) picker, resume point, transcript, dense
saved-answers screen.

## Phases

| # | Phase | Status |
|---|---|---|
| 0 | Hygiene: `pre-module` tag, legacy moved to `Legacy/`, `CAExport.xml` and client UPNs removed, `.gitignore` | **Done** |
| 0.5 | `NSP.M365.Graph` minimal: `Connect-NSPGraph` (extracted with its tests), `Invoke-NSPGraphRequest`/`Invoke-NSPGraphCollection`, transports `MgGraphRequest` + `Fake`. Repo `NSP-PoSHToolkits\NSP-Graph`. App-registration bootstrap still to extract. | **Done** |
| 1 | Module skeleton: manifest, loader, `tools/Test-Repo.ps1`, analyzer settings, Pester module tests, docs | **Done** |
| 2 | Definitions as data: 11 policies → `Policies/*.psd1` with standard codes; role table; `Get-`/`Test-NSPConditionalAccessDefinition`; offline `Resolve-NSPConditionalAccessPolicy`. Legacy bodies captured (`tools/Export-LegacyParityBodies.ps1`) and **all 11 match** after the documented normalization (`Tests/Parity.Tests.ps1`). | **Done** |
| 3 | App-registration bootstrap (`NSP.M365.Graph`, option A); tenant profile (records TenantId + ClientId) + discovery: inventory, interactive profile builder, breakglass preflight, hybrid detection, role-table check against the tenant's role templates; recording + sanitizer (raw recordings stay in `Config/Local/`; only sanitized fixtures are committed) | **In progress.** Done and offline-tested: `Register-NSPGraphAppRegistration` (NSP.M365.Graph) + `Register-NSPConditionalAccessAppRegistration`, `Connect-NSPConditionalAccessGraph`, read-only `Get-NSPConditionalAccessInventory` (including the role-table check). First dev-tenant run succeeded (see findings below). Built and offline-tested since: `{ServiceAccounts}` exclusion kind (all definitions exclude it; parity unaffected); inventory resolves policy-referenced users and detects directory-sync accounts (both sync roles); `New-NSPConditionalAccessTenantProfile` (interactive or parameter-driven; never auto-picks breakglass); `Test-NSPConditionalAccessTenant` preflight; `ConvertTo-NSPConditionalAccessSanitizedInventory` (verified leak-free on the real dev snapshot). Second dev-tenant run done; its snapshot and profile are committed, sanitized together, as `Tests/Fixtures/DevTenant` with regression tests (`Tests/DevTenant.Tests.ps1`). **Phase 3 complete** apart from the optional naming survey. |
| 4 | Normalize, compare, plan: canonical conversion, hashing, field diff, action resolver (offline), backend parity test | **Done except the backend parity test** (needs a live run with the cmdlet transport, which does not exist yet; moved to Phase 5). `New-NSPConditionalAccessDeploymentPlan`, `Set-NSPConditionalAccessPlanDecision`, `Get-NSPConditionalAccessPlanSummary`; canonical form, hash, and field diff (private). The planner gives identical output under PowerShell 5.1 and 7. See "Planning rules" below. |
| 5 | Executor: run journal, create/PATCH/named-location/group stages, report-only default; verified against a test tenant | **Built and offline-tested; first live run pending** (`docs/FirstLiveRun.md`). `New-`/`Invoke-NSPConditionalAccessDeploymentRun`, `Get-NSPConditionalAccessRunSummary`, `Test-NSPConditionalAccessBackendParity` (read-only REST-versus-cmdlet check; cmdlet *writes* are not built). See "Execution rules" below. |
| 6 | Dashboard `Start-NSPConditionalAccess`; legacy V2 menu intents become real entries | **Built and offline-tested** (2026-09-25). Two-level menu over the public commands, with a header from local state only and no write path of its own. Plan review is item by item through `Set-NSPConditionalAccessPlanDecision`. |
| 7 | Promotion + monitoring: `PromoteState`, TravelMFA templates and trip retirement, fold in NSP-ConditionalAccessChecks | **Built and offline-tested** (2026-09-25); none of it has run in a tenant yet. See "Promotion rules", "Coverage rules", and TravelMFA "As built". Not built: e-mailed coverage reports, the travel-overlap check, cleanup of orphan named locations, and binding the synced on-prem group automatically. |
| 8 | Retire `Legacy/` (history keeps it), PoSHRepo `Azure&365/ConditionalAccess/` → `_Attic`, update ClaudeStuff 04/05 | |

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
- **State is never changed by a plan.** Creates use DefaultState (report-only). Updates and adoptions
  keep the live state. Enforcement is a separate PromoteState plan.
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
- **ConfirmApplied** reads back what Graph stored. Ownership records that hash, so the next plan is
  NoChange. Any difference from the plan marks the item NeedsReview with the fields.
- Binding the **synced** on-premises group into its slot after sync is not automated yet. Rebuild or
  edit the tenant profile, then re-plan.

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
    `GroupMember.ReadWrite.All` only; it has no policy access. Its certificate is created on the job
    host (non-exportable) and renewed by re-running within 30 days of expiry.
  - `Install-NSPConditionalAccessCoverageTask` (plan-only by default) sets `Coverage.Scheduled`
    and registers a Windows PowerShell task, SYSTEM by default.
  - `Invoke-NSPConditionalAccessCoverageJob` auto-approves only within a stricter cap
    (`Scheduled.MaxAdds`, default 10, never above `MaxAdds`). It never uses `-AllowLargeChange`.
    Its session must be the coverage app, app-only, and the executor then refuses anything but
    coverage items.
  - Every run writes `coverage\<tenant>\job-*.json`; Held and Failed runs exit non-zero.
  - Kill switch: `Set-NSPConditionalAccessCoverageSetting -ScheduledEnabled $false`.
  - Not built: e-mailed reports. The old job used `Mail.Send` application permission, which can send
    as any mailbox, so it needs an Exchange application access policy first; the user decides.

## Converted-policy follow-ups

These are deliberately unchanged in Phase 2 so parity stays exact. Each needs a decision and its own change:

- `NSP-INTUNE-ENROLL-02`: `IncludeUsers All` + `block` blocks Intune and Intune Enrollment for
  everyone except breakglass. It was disabled in the legacy set. It probably should target only
  users outside the approved groups, which is what ENROLL-01 already does. Consider retiring it.
- `NSP-INTUNE-MFA-01`: `IncludeUsers All` makes its two `IncludeGroups` redundant.
- Mobile platform policies list excluded platforms beside a specific include list, which is redundant.
- Legacy sign-in frequency types were `Days`/`Hours`. The definitions use Graph's `days`/`hours`.
  Confirm Graph's casing expectations during the Phase 5 test-tenant check.
- Legacy bodies omitted `clientAppTypes` on most policies. Confirm Graph accepts that on create in
  Phase 5, or default it to `all`.

## Open items

- Multi-tenant concurrency (with NSP.M365.IntuneManager), and when to move from per-tenant
  registrations (A) to one multi-tenant registration (B). Phase 3–4 output (recordings, drift
  reports, the adoption plan for existing policies) is the demo material for that case.
- Verify in a test tenant: nested-group evaluation (only matters if option B is ever
  used), group soft-match behavior, and whether any policy property can carry a marker.
- Renaming NSP-IntuneApps to `NSP.M365.IntuneApps` is a separate change in that repo (psd1/psm1
  names, Start script, Test-Repo, tests that load the manifest by path, client forks via upstream merge;
  the GUID and function names stay the same).
