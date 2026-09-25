# First write in a tenant

The checklist for the first run that writes to a tenant: the dev tenant first, then each client
tenant. Keep it small: clear the lockout risks and create one report-only policy. Leave everything
else unapproved until this has been verified.

| Item | Why it's in the first run | Risk |
|---|---|---|
| The block policies the preflight flags as `LockoutRisk` (in the dev tenant: `NSP-BASE-GEO-01` and `NSP-BASE-BLOCK-01`, both adopted) | Clears the lockout risk; exercises adopt, rename, and PATCH | Low, when the only difference is added exclusions (breakglass, service accounts): that can only allow more sign-ins. Check `Differences` before approving. The state stays as it is. |
| `NSP-ADMIN-MFA-01` (create) | Exercises the create path | None. Created in report-only, it enforces nothing. |

Leave adoptions that *remove* something (in the dev tenant: `NSP-BASE-MFA-01`, which would drop a
portal-added 30-day sign-in frequency and an included group) for a separate, deliberate decision.

## Steps

```powershell
Import-Module .\NSP.M365.ConditionalAccess.psd1 -Force      # -Force: a session open since before an update keeps old code
Connect-NSPConditionalAccessGraph -Tenant '<tenant domain>'

# 1. Fresh snapshot: the plan must reflect the tenant as it is now.
$inv = Get-NSPConditionalAccessInventory -Save
$profilePath = '.\Config\Local\TenantProfiles\<tenant id>.json'
Test-NSPConditionalAccessTenant -Inventory $inv -TenantProfile $profilePath | Where-Object Severity -ne 'Info'

# 2. Read-only check that the REST and cmdlet paths see the same policies. Expect no rows.
Test-NSPConditionalAccessBackendParity | Where-Object { -not $_.Match }

# 3. Plan, review, approve only the first-run items.
$plan = New-NSPConditionalAccessDeploymentPlan -Inventory $inv -TenantProfile $profilePath -Save
Get-NSPConditionalAccessPlanSummary -Plan $plan.Path | Format-Table -Wrap
Set-NSPConditionalAccessPlanDecision -Plan $plan.Path -ItemId 'NSP-BASE-GEO-01', 'NSP-BASE-BLOCK-01', 'NSP-ADMIN-MFA-01' -Decision Approve

# 4. Journal, preview, execute. Each item asks for confirmation.
$run = New-NSPConditionalAccessDeploymentRun -Plan $plan.Path
Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path
Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path -Execute | Format-Table -Wrap

# 5. Verify: re-inventory, re-plan (the approved items should be NoChange), preflight (no LockoutRisk).
$inv2 = Get-NSPConditionalAccessInventory -Save
$plan2 = New-NSPConditionalAccessDeploymentPlan -Inventory $inv2 -TenantProfile $profilePath
Get-NSPConditionalAccessPlanSummary -Plan $plan2 | Where-Object ItemId -in 'NSP-BASE-GEO-01', 'NSP-BASE-BLOCK-01', 'NSP-ADMIN-MFA-01'
Test-NSPConditionalAccessTenant -Inventory $inv2 -TenantProfile $profilePath | Where-Object Severity -ne 'Info'
```

Also check the portal: adopted policies carry their `NSP-...` names, keep their state, and exclude
the breakglass account. `NSP-ADMIN-MFA-01` shows **Report-only**.

## What to look at afterwards

- **A failed stage:** the run stops and names the item and stage; the message is in
  `Get-NSPConditionalAccessRunSummary -Run $run.Path`. Fix the cause and re-run step 4 to resume.
- **`NeedsReview`:** Graph stored something other than planned; the `Notes` column lists the fields.
  If it says the policy "still reads exactly as before the update", the change was slow to
  propagate: re-run step 5 before anything else.
- The parity rows from step 2, if any.

## Undo

```powershell
$undo = New-NSPConditionalAccessUndoPlan -Run $run.Path -Save
Get-NSPConditionalAccessPlanSummary -Plan $undo.Path | Format-Table ItemId, Action, Notes -Wrap
Set-NSPConditionalAccessPlanDecision -Plan $undo.Path -ItemId 'undo:*' -Decision Approve
Invoke-NSPConditionalAccessDeploymentRun -Run (New-NSPConditionalAccessDeploymentRun -Plan $undo.Path).Path -Execute
```

This restores the adopted policies' earlier content and names, and deletes the created policy. It
refuses any policy changed after the run. Runs journaled before 2026-09-25 lack the earlier content;
for those, the step-1 snapshot has each policy as it was.

## Dev tenant result (2026-09-25)

- The first attempt failed safely at the create: error 1007, from list fields serialized as bare
  strings. It was fixed and resumed, and the run completed.
- Both adoptions came back `NeedsReview` because of propagation lag; a re-inventory showed all three
  `NoChange` and no `LockoutRisk`. The read-back now retries.
- `NSP-BASE-MFA-01` was then adopted in a separate run (from a session with the old code loaded).
  A re-inventory to confirm the session control was removed is still to do.

What remains to prove in a live tenant is listed in [PLAN.md](../PLAN.md) "Live validation", with
the commands in [Operations.md](Operations.md).
