# Changelog

## Unreleased

Fixes from the first hybrid onboarding (2026-12-09). Each has an offline reproducer.

- Promotion: right after Security Defaults is turned off, Graph can still refuse to enable a policy ("Security Defaults is enabled in the tenant") although it reads back off. Turning a policy on now waits and retries on that error only, with progress, for about seven minutes. If it still fails, the stop message says that the tenant has neither Security Defaults nor enforced policies (when that is so) and points to resume or undo.
- Run failures show Graph's error message only, without the raw HTTP request and response headers, on screen and in the run journal.
- Coverage and bulk add in a hybrid tenant on a computer without the ActiveDirectory module: the default is now the Entra view (synced users are added through a script for a domain controller) with a note that unsynced AD accounts were not checked, instead of a whole plan held by an AD side that could not run. An explicit `-Side` is unchanged.
- A held coverage plan shows why it is held and lists its users as held, instead of "Adding to :" with a blank group and "Nothing here needs a decision".
- Dashboard bulk add, reworked ("Add users to MFA groups", owner feedback): one list of users in no MFA group by sign-in name, each marked cloud-only, synced or AD only, with the reason for an AD account without a UPN. Pick users, then their group (EnableMFA, RestrictExternal, MFACatchAll, MFAExempt); repeat for another group or stop. Everything picked is shown once by group and runs after one confirmation. The grouping by e-mail domain is gone. The MFAExempt group (and its cloud twin) is offered before the list instead of in the middle of the task. Coverage results now list every slot's target groups, and AD users say whether they are also in Entra.
- `New-NSPConditionalAccessCoveragePlan -TargetSlot` (send the adds to another slot's groups), `-Only` (plan only these users) and `-Assignment` (a group per batch, in one plan). `RestrictExternal` is now a coverage target.
- Lists in the dashboard are picked one number at a time (a number again unpicks it, A marks all, N clears, Enter ends) instead of comma-separated numbers: Deploy, and the bulk add.
- Dashboard runs ask once ("Run these against the tenant now?") and no longer ask again for each item. Command-line runs still confirm each item.
- New tenant (N): an app that is already registered now signs in as the tool's app, so the tech no longer has to press C and sign in again. A sign-in that fails right after registration is tried once more after 30 seconds; if it still fails, the screen says what to do next and the setup stops before the inventory.

## 0.1.2 (2026-11-05)

- Optional permanent home country sets for existing groups, with report-only deployment, promotion, baseline handoff and reviewed retirement. The default home country remains unchanged for other users.
- Named standing travel allowances combine several destinations in one group and block policy. Existing country entries and dated trips retain their behavior.
- Home policies yield to enforced travel policies, then resume when travel retires. With home groups configured, new travel starts report-only to avoid unexpectedly narrowing a resident's home access.
- Execution rechecks home protection before a baseline exemption and refuses to disable or delete a home policy while another policy still exempts its groups.

- Validation: 353 offline tests passed on Windows PowerShell 5.1 and PowerShell 7. Live validation of home groups, combined allowances, handoff and retirement remains pending; supervise first use.

## 0.1.1 (2026-11-03)

- Under Windows PowerShell 5.1, the planner never bound an existing synced group to a slot, and
  proposed creating groups instead. A one-item list was unrolled to a single object, whose `.Count`
  is `$null` in 5.1. PowerShell 7 was not affected.
- Tests: the Pester suite now runs under Windows PowerShell 5.1 as well as PowerShell 7, and the gate's file filters work there (`-LiteralPath` makes 5.1 ignore `-Include`).

## 0.1.0 (2026-11-03)

First Gallery release. PLAN.md "Live validation" lists what is recorded as run against a tenant.

- Local state without `-ConfigRoot`: an installed module keeps it in
  `%LOCALAPPDATA%\NSP\ConditionalAccess` (or `$env:NSP_CONDITIONALACCESS_ROOT`), never in its
  versioned module folder. A Git checkout keeps using its ignored `Config\Local` and
  `.nsp-conditionalaccess` folders. The scheduled coverage task is always given the installing
  session's root.
- Release routine: `tools\Publish-ToGallery.ps1` runs `Publish-NSPModule` from NSP.RepoTools.
  `Legacy/` and the editor workspace are left out of the package.

- Module skeleton `NSP.M365.ConditionalAccess`: manifest, loader, the single Graph scope list,
  repository checks, and Pester module tests.
- Policy definitions as data: the 11 legacy policies converted to `Policies/NSP-*.psd1` using the
  naming standard and symbolic references; `Get-NSPConditionalAccessDefinition`,
  `Test-NSPConditionalAccessDefinition`, and offline `Resolve-NSPConditionalAccessPolicy`.
  Parity with the legacy wizard's request bodies is verified by golden-file tests.
- Tenant access: `Register-NSPConditionalAccessAppRegistration` (own delegated app per tenant,
  plan-only by default), `Connect-NSPConditionalAccessGraph`, and read-only
  `Get-NSPConditionalAccessInventory` with a role-table check against the tenant's role templates.
- `{ServiceAccounts}` exclusion kind for accounts that must stay excluded without being breakglass.
- Inventory: policy-referenced users (resolved, including deleted ones) and directory-sync accounts.
- `New-NSPConditionalAccessTenantProfile`, `Test-NSPConditionalAccessTenant` (lockout and
  breakglass preflight), and `ConvertTo-NSPConditionalAccessSanitizedInventory`.
- The sanitizer handles a tenant profile in the same pass. The first real fixture pair (a sanitized
  dev-tenant run) is committed with regression tests.
- Planning: `New-NSPConditionalAccessDeploymentPlan` (offline; prerequisites, adoption by
  ownership / exact content / legacy name / similarity, conflicts, blocked and pending items),
  `Set-NSPConditionalAccessPlanDecision`, `Get-NSPConditionalAccessPlanSummary`. Definitions gain
  `LegacyNames`. The sanitizer and client-data gate no longer treat Graph `@odata` annotation keys as
  e-mail addresses.
- Execution: `New-`/`Invoke-NSPConditionalAccessDeploymentRun`, `Get-NSPConditionalAccessRunSummary`
  (staged, journaled, resumable; verify-before-write, idempotent creates, read-back ownership),
  and `Test-NSPConditionalAccessBackendParity`. First live-run checklist in `docs/FirstLiveRun.md`.
- Fix: executor write bodies sent one-item lists as bare strings and empty lists as null, which
  Graph rejects (error 1007). Found by the first live run; now covered by a wire-shape test.
- Fix: the read-back after a write retries for up to about a minute, because Graph can return the
  pre-update policy for a few seconds. Before, the run reported `NeedsReview` and recorded the
  stale hash.
- Promotion: `New-NSPConditionalAccessPromotionPlan` (gated report-only to On, or rollback) and
  `Get-NSPConditionalAccessReportOnlyImpact`. Adds the `AuditLog.Read.All` scope; re-run
  `Register-NSPConditionalAccessAppRegistration -Execute` once per tenant.
- Coverage (replaces NSP-ConditionalAccessChecks): `Get-NSPConditionalAccessCoverage`,
  `New-NSPConditionalAccessCoveragePlan`, `Set-NSPConditionalAccessCoverageSetting`; scheduled
  mode with `Register-NSPConditionalAccessCoverageApp`, `Install-NSPConditionalAccessCoverageTask`,
  and `Invoke-NSPConditionalAccessCoverageJob`.
- TravelMFA: `Add-/Get-/Remove-NSPConditionalAccessTravel`, generated travel and session policies,
  and ordered retirement. NSP-BASE-GEO-01 v2 excludes travel groups whose policy is On.
- Planner: owned policies are never matched to another definition.
- Dashboard: `Start-NSPConditionalAccess` and `Start-NSPConditionalAccess.ps1`.
- Undo: `New-NSPConditionalAccessUndoPlan` reverses a run from its journal as a reviewed plan,
  refusing anything changed since. Journals now record each object's earlier content.
- Maintenance in deployment plans: `BindSyncedGroup` once the on-premises group has synced, and
  optional `DeleteNamedLocation` for unreferenced duplicate country locations.
- `Test-NSPConditionalAccessTravelOverlap`; the scheduled coverage job reports overlaps too.
- Scheduled coverage reports by e-mail, sent as one mailbox through Exchange RBAC for Applications
  (`Get-NSPConditionalAccessCoverageMailSetup`; `Set-NSPConditionalAccessCoverageSetting -MailFrom/-MailTo/-MailWhen`).
- Docs: `docs/Operations.md` (runbook); README, PLAN (with "Live validation"), FirstLiveRun, and
  PolicyDefinitions brought up to date.
- Tenants set up before the tool (from a second client tenant, 2026-10-01): the inventory records
  breakglass group and role memberships, and `LockoutRisk` now flags only policies that reach
  breakglass; group slots match client naming (`CONF_MFA`) and the group a matching live policy
  uses; legacy names compare by name key; adopting a block policy names every exclusion it removes.
- `Import-NSPConditionalAccessTravel`: existing per-country travel policies and the shared session
  policy become travel entries the plan adopts.
- TAP-only registration: `NSP-BASE-REG-02` and `NSP-BASE-REG-03`, chosen per tenant with
  `Set-NSPConditionalAccessTenantOption -Registration`; definitions gain `Option` and
  `Grant.AuthenticationStrength` (`{Strength:TapOnly}`); the TAP-only authentication strength is a
  planned prerequisite (create or bind, undoable); the inventory reads custom strengths and the
  Temporary Access Pass settings, which the preflight and promotion check.
- Promotion `-TargetState Disabled`, for a `Deselected` policy once its replacement is On.
- A forced profile rebuild keeps travel entries, coverage settings, options, strength bindings, and
  travel country locations.
- Dashboard: a registration repair signs back in as the tool's app; the header no longer counts a
  session through another app as connected.
- Security Defaults: the inventory reads it and the preflight warns. The promotion plan turns it
  off as its first item, which every promotion depends on, so it happens moments before
  enforcement and never during the report-only weeks. Undo turns it back on. No new scope.
- Trusted locations: `New-NSPConditionalAccessTrustedLocationPlan` creates a trusted IP location or
  adds and removes the office's public ranges. The run re-checks before writing, and undo is
  supported.
- Bulk add: `Get-NSPConditionalAccessCoverage -TargetSlot EnableMFA` and the dashboard task
  "Bulk-add users to an MFA group" put everyone in no MFA group into EnableMFA (or MFACatchAll, or
  the exempt group),
  once at onboarding or after an acquisition or a new site, optionally limited to some email
  domains. Cloud-only users an on-premises EnableMFA cannot take are listed as `CoverageSkipped`
  instead of holding the plan. The scheduled job stays on MFACatchAll. On-premises scripts are named
  after their group (`Add-<group>-Members.ps1`).
- MFAExempt group slot: the exempt group in the cloud too (bound by the profile; one cloud group in
  a cloud-only company, or the AD group plus its `_azure` twin). Coverage treats its members as
  covered on both sides. `New-NSPConditionalAccessDeploymentPlan -GroupSlot MFAExempt` creates it
  (or the missing cloud twin) when a bulk add to it needs it; no policy uses it.
- Dashboard reworked for technicians who seldom touch Conditional Access:
  - **Main screen.** Cleared and redrawn every time, with status tiles, every policy's status in
    plain words, and a Needs attention list.
  - **Tasks.** "What do you want to do?" lists tasks, each with an explanation; it plans and
    reviews only its own items and continues in a second pass once prerequisites exist.
  - **Keys.** N sets up a new tenant (register, sign in, inventory, profile). C offers Register
    first where the app is missing. H explains how the pieces fit, with a map of every policy. A
    opens All tools, with help on every item.
  - **Inventories.** A fresh read-only one is taken on opening and after every run.
  - **Prompts.** The plan review explains each policy and can approve all listed items. Country
    prompts link the ISO code list and confirm country names.
  - **Progress.** A refresh clears the screen to an "Updating the inventory" banner. Slow work
    shows a PowerShell progress bar with the current step: inventory, run stages and read-back
    waits, sign-in logs, coverage, travel overlap, planning. Sign-ins say they wait on the browser.
  - **Fix.** Dashboard runs now pass `ConfigRoot` through.
- Admins are covered by their role, not a group:
  - **Coverage and bulk add.** Cloud-only holders of the `NSP-ADMIN-MFA-01` roles (direct, or
    through a role-assignable group) are left out of coverage and the bulk add (`Cloud.Admins`),
    and the dashboard says so. Synced admins are covered like any synced user. Unreadable role
    assignments hold the plan.
  - **Coverage app.** It now needs `RoleManagement.Read.Directory`. A new dashboard item, All
    tools > Coverage > "Repair or renew the coverage app", adds it and renews the certificate.
    Needs attention flags an app that is missing a permission or whose certificate is near expiry.
  - **Inventory and preflight.** The inventory records admin role holders. The preflight warns
    when one has no enforced MFA-everywhere policy (`AdminMfaNotEnforced`), and notes synced
    admins (`SyncedAdmin`).
- Travel, from the first Croatia entry (2026-10-09):
  - **Names.** Groups and policies are named after the country: `Group-Travel-Croatia`,
    `NSP-TRAVEL-HR-01 Travel: allow Croatia`. The code stays the key and the policy Id; earlier
    entries keep their group names.
  - **Starts On.** While NSP-BASE-GEO-01 is On, travel policies and NSP-TRAVEL-SESSION-01 are
    created On, and GEO-01 excludes the travel group in the same run, after them. Plans are now
    ordered so each item follows what it depends on.
  - **Fix: the AD travel group never joined its policies.** The Travel task left out the
    `bindtravelgroup:` item that binds the synced group. It now includes it, a new "Update
    travel policies" choice runs it after a sync, and the guided deployment re-plans after a bind
    so the policies pick the group up.
- The generated on-premises group script (`New-<group>.ps1`) works from right-click > Run with
  PowerShell, using the public modules (installed from the Gallery when missing): NSP.Bootstrap's
  `Invoke-NSPElevated` relaunches it elevated, and NSP.ActiveDirectory's
  `Select-NSPADOrganizationalUnit` and `New-NSPADGroup` pick the OU (when none is given) and create
  the group. It confirms, supports `-WhatIf`, offers a delta sync on the Entra Connect server, and
  waits before its window closes.
- Who a policy applies to: `Add-`, `Get-`, `Remove-NSPConditionalAccessPolicyTarget` add users and
  groups to one policy's includes or excludes, or edit the service accounts, in the tenant profile.
  The resolver merges them into the policy, so plans, review, runs, and undo treat them like any
  change. Dashboard task "Change who a policy applies to". Kept through a profile rebuild and
  sanitized in fixtures.
- Templates from the common baselines (capolicies.com, AlexFilipin, aollivierre, UniFy, j0eyv):
  - **Every tenant.** `NSP-BASE-LEGACY-01` (block legacy authentication), `NSP-BASE-FLOW-01`
    (block device code flow and authentication transfer), `NSP-BASE-DEVREG-01` (MFA to register or
    join a device), `NSP-BASE-PORTAL-01` (admin portals for admin roles only; GDAP partners not
    affected), `NSP-ADMIN-SESSION-01` (admins sign in every 12 hours, no persistent browser),
    `NSP-GUEST-MFA-01` (MFA for guests and external users), `NSP-INTUNE-MFA-03` (fresh MFA to
    enroll any device).
  - **Options.** `AdminMfa=PhishingResistant` (`NSP-ADMIN-MFA-02`, built-in phishing-resistant
    strength, replacing MFA-01), `ServiceAccountLocations=TrustedOnly` (`NSP-SVC-LOC-01`), and
    `RiskPolicies=On` (`NSP-RISK-SIGNIN-01`, `NSP-RISK-USER-01`; Entra ID P2, checked by the new
    `RiskPoliciesUnlicensed` preflight from the inventory's licenses). Dashboard: All tools >
    Tenant profile > Tenant options.
  - **NSP-BASE-REG-01 v2 blocks** registration outside trusted locations instead of requiring
    MFA: an adversary-in-the-middle session has already passed MFA. Recorded as a parity
    divergence.
  - **NSP-BASE-REG-04**: at trusted locations, registration needs the user's current MFA; someone
    with no methods yet may still register there. Selected with REG-01 (`TrustedLocations`) and
    REG-02 (`TapOutsideTrusted`), so TapOutsideTrusted means MFA at the office and only a Temporary
    Access Pass elsewhere. A definition's `Option` may now name several values.
  - **TapOutsideTrusted is the default registration mode.** A profile that never chose one now
    plans REG-02 and REG-04 (REG-01 shows as Replaced until turned off), and its preflight checks
    the Temporary Access Pass method. REG-02 and REG-03 v2 ask for a fresh sign-in every time, so
    a session that once used a pass cannot be replayed to register.
- Travel: travelers sign in again every **3 days** (was 12 hours), sent as days. The default is
  no longer written into the profile, so it follows the module; an explicit `-SessionHours` or an
  imported length still wins.
  - **Definition format.** `UserRiskLevels`, `AuthenticationFlows`, guest and external user
    types, `Session.PersistentBrowser`, sign-in frequency "every time", and Microsoft's built-in
    authentication strengths; the canonical comparison understands all of them. Nine more admin
    roles in the role table.
  - **Plan safeguards.** A block policy that exempts trusted locations is held while the tenant has
    none; a policy for the service accounts is held while the profile has none; an On policy that
    an update makes a block is called out.
  - **Fix: the run's write body dropped condition fields it did not list.** Guest types, user risk
    levels, and authentication flows would have been left out of what reached Graph, making those
    policies broader than planned (FLOW-01 would have blocked every sign-in). Found by the new
    create-and-replan round trip.
- Requires NSP.Console 0.1.1 (menus with lettered keys and help, header, rules, colored segments,
  screen clearing, folded from the IPSec Master Orchestrator). The loader passes over an older
  installed copy for the sibling checkout.
- Legacy wizard scripts and policy library moved to `Legacy/`; tenant export and client
  account names removed from tracked files.
