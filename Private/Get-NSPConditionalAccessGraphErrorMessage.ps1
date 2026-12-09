function Get-NSPConditionalAccessGraphErrorMessage {
    <#
    .SYNOPSIS
        Returns the readable message from a Graph failure, without the raw HTTP request and response dump.
    .DESCRIPTION
        Invoke-MgGraphRequest reports a failure as the request line, the response status line, every
        response header and then the JSON body. The operator needs the body's error.message only.
        Text without a Graph JSON error is returned unchanged (trimmed).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][AllowNull()][AllowEmptyString()]$ErrorRecord)

    if ($null -eq $ErrorRecord) { return '' }
    $text = "$ErrorRecord"
    if ($ErrorRecord -is [System.Management.Automation.ErrorRecord] -and $ErrorRecord.ErrorDetails -and $ErrorRecord.ErrorDetails.Message) {
        $text = $ErrorRecord.ErrorDetails.Message
    }
    $start = $text.IndexOf('{"error"')
    if ($start -lt 0) { $start = $text.IndexOf('{ "error"') }
    if ($start -ge 0) {
        try {
            $parsed = ConvertFrom-Json -InputObject $text.Substring($start)
            if ($parsed.error -and $parsed.error.message) { return ([string]$parsed.error.message).Trim() }
        } catch {
            Write-Verbose "Graph error body did not parse as JSON: $_"
        }
        if ($text.Substring($start) -match '"message"\s*:\s*"((?:[^"\\]|\\.)*)"') { return ($Matches[1] -replace '\\"', '"').Trim() }
    }
    $text.Trim()
}
