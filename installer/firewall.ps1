#requires -Version 7
<#
.SYNOPSIS
  Add inbound Windows Defender Firewall rules for the cln Hub (UDP 53318 discovery, TCP 53319 HTTP/WS).
  Optionally flip the active network profile to Private so LAN inbound is allowed. Needs elevation.
#>
[CmdletBinding()]
param([switch]$DryRun, [switch]$SetPrivate)
$ErrorActionPreference = 'Stop'
function Info($m) { Write-Host "[cln-firewall] $m" -ForegroundColor Cyan }

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
  [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
  Write-Host '[cln-firewall] Run this from an elevated (Administrator) PowerShell.' -ForegroundColor Yellow
  if (-not $DryRun) { exit 1 }
}

$rules = @(
  @{ Name = 'cln Hub UDP 53318'; Proto = 'UDP'; Port = 53318 },
  @{ Name = 'cln Hub TCP 53319'; Proto = 'TCP'; Port = 53319 }
)
foreach ($r in $rules) {
  if ($DryRun) { Info "DRYRUN add inbound $($r.Proto) $($r.Port) ($($r.Name))"; continue }
  if (Get-NetFirewallRule -DisplayName $r.Name -ErrorAction SilentlyContinue) {
    Info "rule exists: $($r.Name)"
  }
  else {
    New-NetFirewallRule -DisplayName $r.Name -Direction Inbound -Action Allow `
      -Protocol $r.Proto -LocalPort $r.Port -Profile Private | Out-Null
    Info "added: $($r.Name)"
  }
}

if ($SetPrivate) {
  $pub = Get-NetConnectionProfile | Where-Object { $_.NetworkCategory -eq 'Public' }
  foreach ($p in $pub) {
    if ($DryRun) { Info "DRYRUN set Private on iface $($p.InterfaceIndex)"; continue }
    Set-NetConnectionProfile -InterfaceIndex $p.InterfaceIndex -NetworkCategory Private
    Info "set Private on iface $($p.InterfaceIndex)"
  }
}
Info 'done.'
