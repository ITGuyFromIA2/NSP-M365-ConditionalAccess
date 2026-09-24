# Legacy Conditional Access wizard

The pre-module scripts, kept runnable as the parity reference for PLAN.md Phase 2 and removed in
Phase 8. Don't extend them. The state before the move is tagged `pre-module`.

- `Prepare-CARules-MGGraph2.ps1`: linear wizard; the parity reference. Set `$BreakGlass`
  for the tenant before running.
- `Prepare-CARules-V2.ps1`: menu-driven wizard; several menu items are stubs.
- `Connect-MSGraphForCA_ver.ps1`: Graph SDK version pinning and connect.
- `Policies/*.ps1`: the 11 dot-sourced policy definitions.

Known safety defects (listed in PLAN.md): a breakglass account or group that can't be found is
silently dropped from the exclusion; a duplicate group name takes the first match; named
locations are created during "prepare"; there is no duplicate check on rerun.
