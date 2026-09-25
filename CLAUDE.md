# CLAUDE.md

Guidance for Claude Code working in this repo.

## What this is

`NSP.M365.ConditionalAccess`: Conditional Access policy-as-code, migrating from the legacy
wizard in `Legacy/`. The roadmap and every settled decision are in `PLAN.md`; read it before
changing design. Sibling references: `C:\GitRepo\NSP-IntuneApps` (shape and safety model),
`C:\GitRepo\NSP-Bootstrap` (test conventions), `NSP-PoSHToolkits\NSP-Console` (prompts).

## Hard rules

- **Never abbreviate Conditional Access as "CA"** in function names, files, or state folders.
  NSP-CAManager (on-prem Certification Authority) owns the `*-CA*` noun space. The module tests enforce this.
- **Windows PowerShell 5.1 is the floor.** No `??`, `?.`, ternary, or `-Parallel`.
- **No client data in tracked files.** Tenant profiles, inventories, plans, and exports belong under
  ignored `Config/Local/` or `.nsp-conditionalaccess/`. `tools/Test-Repo.ps1` gates this.
- **Nothing writes to a tenant outside an approved plan.** Planning and resolution are offline and
  pure. An unresolved reference throws; it is never dropped.
- New policies are created in report-only. Enforcement is a separate `PromoteState` plan.
- Adding a user to MFACatchAll restricts their access. The only unattended write path is the
  scheduled coverage job, which is opt-in, rail-guarded, and limited to coverage items by the
  session check. Don't add another.
- Graph scopes come only from `Get-NSPConditionalAccessGraphScopes`.
- One function per file: `Public\Verb-NSPNoun.ps1`, `Private\*.ps1`. The manifest's
  `FunctionsToExport` must match `Public\`. Exported functions need `.SYNOPSIS` and `.EXAMPLE`.
- `Legacy/` is frozen reference material for parity. Don't modify it beyond removing client data.

## Testing

Pester 5+ (`Describe`/`It`/`Should -Be`). Run `.\tools\Test-Repo.ps1`.
