# Opens the guided Conditional Access dashboard. Run from anywhere:
#   .\Start-NSPConditionalAccess.ps1 [-Tenant 'contoso.onmicrosoft.com']
param([string]$Tenant)

Import-Module (Join-Path $PSScriptRoot 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
Start-NSPConditionalAccess @PSBoundParameters
