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
