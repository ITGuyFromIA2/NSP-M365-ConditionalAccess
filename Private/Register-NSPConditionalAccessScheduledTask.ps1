function Register-NSPConditionalAccessScheduledTask {
    <#
    .SYNOPSIS
        Registers (or replaces) the coverage scheduled task. The only function that touches Task Scheduler.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$TaskName,
        [Parameter(Mandatory)][string]$Arguments,
        [Parameter(Mandatory)][string]$RunAs,
        [Parameter(Mandatory)][datetime]$At,
        [Parameter(Mandatory)][int]$EveryHours
    )
    if (-not $PSCmdlet.ShouldProcess($TaskName, 'Register scheduled task')) { return }
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $Arguments
    $trigger = New-ScheduledTaskTrigger -Once -At $At -RepetitionInterval (New-TimeSpan -Hours $EveryHours)
    $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Hours 1) -MultipleInstances IgnoreNew -StartWhenAvailable
    $principal = if ($RunAs -eq 'SYSTEM') { New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest }
    else { New-ScheduledTaskPrincipal -UserId $RunAs -LogonType Password -RunLevel Highest }
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Force | Out-Null
}
