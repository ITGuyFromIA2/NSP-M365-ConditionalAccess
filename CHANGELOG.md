# Changelog

## 0.1.0 (unreleased)

- Module skeleton `NSP.M365.ConditionalAccess`: manifest, loader, the single Graph scope list,
  repository checks, and Pester module tests.
- Policy definitions as data: the 11 legacy policies converted to `Policies/NSP-*.psd1` using the
  naming standard and symbolic references; `Get-NSPConditionalAccessDefinition`,
  `Test-NSPConditionalAccessDefinition`, and offline `Resolve-NSPConditionalAccessPolicy`.
  Parity with the legacy wizard's request bodies is verified by golden-file tests.
- Tenant access: `Register-NSPConditionalAccessAppRegistration` (own delegated app per tenant,
  plan-only by default), `Connect-NSPConditionalAccessGraph`, and read-only
  `Get-NSPConditionalAccessInventory` with a role-table check against the tenant's role templates.
- Legacy wizard scripts and policy library moved to `Legacy/`; tenant export and client
  account names removed from tracked files.
