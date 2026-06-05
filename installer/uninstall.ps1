#requires -Version 7
<#
.SYNOPSIS
  Remove the LocalNotification (cln) integration: Claude MCP entry, hooks, skill,
  Codex managed config regions, and firewall rules. Use -DryRun to preview.
#>
[CmdletBinding()]
param(
  [string]$InstallDir = (Split-Path -Parent $PSScriptRoot),
  [ValidateSet('global', 'project')][string]$Scope = 'global',
  [string]$ProjectDir = (Get-Location).Path,
  [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
function Info($m) { Write-Host "[cln-uninstall] $m" -ForegroundColor Cyan }

# Claude MCP (global)
if ($Scope -eq 'global' -and -not $DryRun) {
  try { claude mcp remove --scope user localnotify 2>$null } catch {}
  try { claude mcp remove --scope user cln-notify 2>$null } catch {}  # legacy
}

# Claude hooks
$settingsPath = if ($Scope -eq 'project') { Join-Path $ProjectDir '.claude\settings.json' } else { Join-Path $HOME '.claude\settings.json' }
if (Test-Path $settingsPath) {
  $s = Get-Content $settingsPath -Raw | ConvertFrom-Json -AsHashtable
  if ($s.ContainsKey('hooks')) {
    foreach ($ev in @('Stop', 'Notification')) {
      if ($s['hooks'].ContainsKey($ev)) {
        $kept = @($s['hooks'][$ev] | Where-Object {
            $cmds = @($_['hooks'] | ForEach-Object { [string]$_['command'] })
            -not ($cmds -match 'stop-notify\.ps1|notification-notify\.ps1')
          })
        if ($kept.Count -eq 0) { $s['hooks'].Remove($ev) } else { $s['hooks'][$ev] = $kept }
      }
    }
    if (-not $DryRun) { Set-Content $settingsPath ($s | ConvertTo-Json -Depth 12) -Encoding utf8; Info "cleaned hooks in $settingsPath" }
  }
}

# Skill
$skillDst = if ($Scope -eq 'project') { Join-Path $ProjectDir '.claude\skills\session-notify' } else { Join-Path $HOME '.claude\skills\session-notify' }
if ((Test-Path $skillDst) -and -not $DryRun) { Remove-Item $skillDst -Recurse -Force; Info "removed $skillDst" }

# Codex managed regions
$codexCfg = Join-Path $HOME '.codex\config.toml'
if (Test-Path $codexCfg) {
  $t = Get-Content $codexCfg -Raw
  $t = [regex]::Replace($t, "(?s)\r?\n?# >>> cln notify >>>.*?# <<< cln notify <<<\r?\n?", "`n")
  $t = [regex]::Replace($t, "(?s)\r?\n?# >>> cln mcp >>>.*?# <<< cln mcp <<<\r?\n?", "`n")
  if (-not $DryRun) { Set-Content $codexCfg $t.Trim() -Encoding utf8; Info 'cleaned codex config' }
}

# Firewall
foreach ($n in @('cln Hub UDP 53318', 'cln Hub TCP 53319')) {
  if (-not $DryRun) { Get-NetFirewallRule -DisplayName $n -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue }
}
Info 'done.'
