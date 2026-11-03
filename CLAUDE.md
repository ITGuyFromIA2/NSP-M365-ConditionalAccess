# CLAUDE.md

Guidance for Claude Code working in this repo.

## What this is

`NSP.M365.ConditionalAccess`: Conditional Access policy-as-code, replacing the legacy wizard in
`Legacy/`. `PLAN.md` holds the design, every settled decision, the rules per area, and the
live-validation status; read it before changing design. `docs/Operations.md` is the operator
runbook. Sibling references: `C:\GitRepo\NSP-IntuneApps` (shape and safety model),
`C:\GitRepo\NSP-Bootstrap` (test conventions), `NSP-PoSHToolkits\NSP-Console` (prompts),
`NSP-PoSHToolkits\NSP-M365-Graph` (Graph connection and transport).

## Hard rules

- **Never abbreviate Conditional Access as "CA"** in function names, files, or state folders.
  NSP-CAManager (on-prem Certification Authority) owns the `*-CA*` noun space. The module tests enforce this.
- **Windows PowerShell 5.1 is the floor.** No `??`, `?.`, ternary, or `-Parallel`.
- **No client data in tracked files.** Tenant profiles, inventories, plans, and exports belong under
  ignored `Config/Local/` or `.nsp-conditionalaccess/`. `tools/Test-Repo.ps1` gates this; test data
  uses reserved domains (`.example`, `.test`, `.invalid`). With `NSP-RepoTools` beside this repo, the
  gate is `Find-NSPClientReference` against your local client token list (`tools/Add-ClientTokens.ps1`
  fills it from the inventories); a fixture modeled on a client gets invented names and values.
- **Nothing writes to a tenant outside an approved plan.** Planning and resolution are offline and
  pure. An unresolved reference throws; it is never dropped. Every write stage re-reads the tenant
  first and refuses a change the plan did not see.
- New policies are created in report-only. Enforcement is a separate `PromoteState` plan. The one
  exception: travel policies are created On while NSP-BASE-GEO-01 is On (they block their members
  less than it does), with the GEO-01 exclusion ordered after them (PLAN "TravelMFA").
- Adding a user to MFACatchAll restricts their access. The only unattended write path is the
  scheduled coverage job, which is opt-in, rail-guarded, and limited to coverage items by the
  session check. Don't add another.
- Graph permissions come only from `Get-NSPConditionalAccessGraphScopes` (`-Purpose Operator` or
  `Coverage`). Never grant tenant-wide `Mail.Send`; report e-mail uses Exchange RBAC for Applications.
- The dashboard has no write path of its own: it calls the public commands.
- New write actions need a stage list (`Get-NSPConditionalAccessRunStage`), a re-check before the
  write, and an undo entry in `New-NSPConditionalAccessUndoPlan` (or an explicit `NotUndoable` reason).
- One function per file: `Public\Verb-NSPNoun.ps1`, `Private\*.ps1`. The manifest's
  `FunctionsToExport` must match `Public\`. Exported functions need `.SYNOPSIS` and `.EXAMPLE`.
- `Legacy/` is frozen reference material for parity. Don't modify it beyond removing client data.

## PowerShell pitfalls this code has hit

- `$x = if (...) { @(...) }` unrolls: a one-item list becomes a scalar and `@()` becomes `$null`.
  Assign lists directly. Bodies sent to Graph are checked for this in `Tests/Run.Tests.ps1`.
- In Windows PowerShell 5.1, `.Count` on a single `[pscustomobject]` is `$null`, where 7 gives 1. With the unroll above, this silently took the wrong branch in the planner. Wrap with `@()` before counting or indexing, and run the suite on both hosts.
- Inside `switch`, `$_` is the switch value; capture the pipeline item first.
- Variable names are case-insensitive (`$home` is `$HOME`, `$definition` is `$Definition`). A local
  that shares a typed parameter's name keeps the type: `$tenantProfile = <object>` beside
  `[string]$TenantProfile` stores a string.
- Each line inside `@( ... )` is unrolled: a row written `@('a', 'b')` on its own line becomes two
  items. Write table rows as `,@('a', 'b')`.
- Scriptblocks stored and run later (dashboard actions) see module functions, not nested helpers.
- In a `SupportsShouldProcess` function, `ForEach-Object <MemberName>` honors `-WhatIf` and returns
  nothing. Use `ForEach-Object { $_.Name }` there.
- `R` is an alias for `Invoke-History`: don't name a helper `R` (or any other built-in alias).

## Testing

Pester 5+ (`Describe`/`It`/`Should -Be`). Run `.\tools\Test-Repo.ps1`. Tests run against an
in-memory tenant (`Tests/Support/Get-FakeConditionalAccessTenant.ps1`) seeded from the sanitized
dev-tenant fixture; `Tests/Support/Get-AppliedDevTenant.ps1` gives the tenant after its first run.
The fake accepts what Graph might not, so live findings go into tests (see PLAN "First live execution").

## Publishing

On the shared NSP release routine since 0.1.0 (2026-11-03). The **package is public** on the
PowerShell Gallery; the repository stays private. Anything in the package (everything tracked
except developer files, `Legacy/` and the workspace file; see `.nsp-repotools.psd1`) is public.

- `tools\Publish-ToGallery.ps1` is the thin wrapper the other toolkit repos carry: it imports
  NSP.RepoTools and runs `Publish-NSPModule`. All the logic stays in NSP.RepoTools.
- Dry run first: `.\tools\Publish-ToGallery.ps1 -WhatIf` runs every check (manifest, changelog,
  clean tree, Gallery version, client references across history, `tools\Test-Repo.ps1`, staged
  5.1 import) and publishes nothing.
- Release from `main`. Bump `ModuleVersion`, and give the CHANGELOG a `## <version> (<date>)`
  heading; the routine refuses an unreleased heading. Push the `v<version>` tag it creates.