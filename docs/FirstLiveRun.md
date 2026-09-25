# First live run (dev tenant)

The first run that writes to a tenant. Keep it small: fix the two lockout-risk policies and create
one report-only policy. Everything else stays unapproved.

| Item | Why it's in the first run | Risk |
|---|---|---|
| `NSP-BASE-GEO-01` (adopt "Only Allow Access from USA") | Clears a LockoutRisk; exercises adopt + rename + PATCH | Low. The only change adds exclusions (breakglass, service accounts), so it can only allow more sign-ins, never fewer. The state stays enabled. |
| `NSP-BASE-BLOCK-01` (adopt the renamed internal-only policy) | Clears the other LockoutRisk; the policy was matched by content | Low, for the same reason |
| `NSP-ADMIN-MFA-01` (create) | Exercises the create path | None. It is created in report-only and enforces nothing. |

Leave `NSP-BASE-MFA-01` unapproved for now. Adopting it would remove a portal-added 30-day sign-in
frequency and one included group, and that deserves its own decision.

## Steps

```powershell
Import-Module .\NSP.M365.ConditionalAccess.psd1 -Force
Connect-NSPConditionalAccessGraph -Tenant '<dev tenant domain>'

# 1. Fresh snapshot: the plan must reflect the tenant as it is now.
$inv = Get-NSPConditionalAccessInventory -Save
$profilePath = (Get-ChildItem .\Config\Local\TenantProfiles\*.json).FullName

# 2. Read-only check that the REST and cmdlet paths see the same policies. Expect no rows.
Test-NSPConditionalAccessBackendParity | Where-Object { -not $_.Match }

# 3. Plan, review, approve the three items.
$plan = New-NSPConditionalAccessDeploymentPlan -Inventory $inv -TenantProfile $profilePath -Save
Get-NSPConditionalAccessPlanSummary -Plan $plan.Path | Format-Table -Wrap
Set-NSPConditionalAccessPlanDecision -Plan $plan.Path -ItemId 'NSP-BASE-GEO-01', 'NSP-BASE-BLOCK-01', 'NSP-ADMIN-MFA-01' -Decision Approve

# 4. Journal, preview, execute. Each item asks for confirmation.
$run = New-NSPConditionalAccessDeploymentRun -Plan $plan.Path
Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path
Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path -Execute | Format-Table -Wrap

# 5. Verify: re-inventory, re-plan (the three should be NoChange), preflight (no LockoutRisk).
$inv2 = Get-NSPConditionalAccessInventory -Save
$plan2 = New-NSPConditionalAccessDeploymentPlan -Inventory $inv2 -TenantProfile $profilePath
Get-NSPConditionalAccessPlanSummary -Plan $plan2 | Where-Object ItemId -in 'NSP-BASE-GEO-01', 'NSP-BASE-BLOCK-01', 'NSP-ADMIN-MFA-01'
Test-NSPConditionalAccessTenant -Inventory $inv2 -TenantProfile $profilePath | Where-Object Severity -ne 'Info'
```

Also check the portal: the two adopted policies carry their `NSP-...` names, are still **On**, and
exclude the breakglass account. `NSP-ADMIN-MFA-01` shows **Report-only**.

## What to report back

- Any failed stage: the run stops and names the item and stage. Its message is in
  `Get-NSPConditionalAccessRunSummary -Run $run.Path`. Rerunning resumes there.
- Any `NeedsReview` item: Graph stored something other than planned. The `Notes` column lists the
  fields. This is where Graph's behavior surfaces (value casing, defaults, fields it drops). If the
  note says the policy "still reads exactly as before the update", re-run step 5. The change was
  probably just slow to propagate.
- The parity rows from step 2, if any.

## Undo

The step-1 snapshot holds each policy exactly as it was before the run. The two adopted policies
only gained exclusions and new names; revert them in the portal if needed. Delete
`NSP-ADMIN-MFA-01` in the portal. An undo command is not built yet.

## Still open after this run

- Lowercase `days`/`hours`: no policy in this run writes a sign-in frequency (NSP-INTUNE-MFA-02 and
  NSP-INTUNE-COMPLY-02 do, but they wait on prerequisites).
- Removing a session control with `sessionControls: null` in a PATCH: exercised when
  NSP-BASE-MFA-01's adoption is approved.
- Creating a policy without `clientAppTypes` is moot: the executor always sends it explicitly.
