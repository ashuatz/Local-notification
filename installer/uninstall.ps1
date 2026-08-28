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
  [string]$CodexConfig = (Join-Path $HOME '.codex\config.toml'),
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
  $changed = $false

  # A matcher entry holds an ARRAY of commands, ours possibly next to the user's,
  # so filter at the command level and drop the entry only once it is empty.
  $clnHookRx = 'stop-notify\.ps1|notification-notify\.ps1|turn-start-notify\.ps1'

  if ($s.ContainsKey('hooks')) {
    foreach ($ev in @('Stop', 'Notification', 'UserPromptSubmit')) {
      if (-not $s['hooks'].ContainsKey($ev)) { continue }

      $removed = 0
      $kept = @()

      foreach ($entry in @($s['hooks'][$ev])) {
        if (-not $entry -or -not $entry['hooks']) { $kept += $entry; continue }

        $inner = @(@($entry['hooks']) | Where-Object { [string]$_['command'] -notmatch $clnHookRx })
        $removed += (@($entry['hooks']).Count - $inner.Count)

        # Keep the user's other hooks in this matcher group; only a group that
        # became empty is dropped.
        if ($inner.Count -eq 0) { continue }

        $entry['hooks'] = $inner
        $kept += $entry
      }

      # Nothing of ours here: leave the event untouched so an unrelated
      # settings.json is never re-serialized.
      if ($removed -eq 0) { continue }

      if ($kept.Count -eq 0) { $s['hooks'].Remove($ev) } else { $s['hooks'][$ev] = $kept }
      $changed = $true
      Info "removed $removed $ev hook command(s)"
    }
  }

  # Drop the opt-in summary language (and the env map if it becomes empty).
  if ($s.ContainsKey('env') -and $s['env'] -and $s['env'].ContainsKey('CLN_SUMMARY_LANG')) {
    $s['env'].Remove('CLN_SUMMARY_LANG')
    if ($s['env'].Count -eq 0) { $s.Remove('env') }
    $changed = $true
    Info 'removed env.CLN_SUMMARY_LANG'
  }

  if ($changed -and -not $DryRun) {
    Set-Content $settingsPath ($s | ConvertTo-Json -Depth 12) -Encoding utf8
    Info "cleaned $settingsPath"
  }
}

# Skill
$skillDst = if ($Scope -eq 'project') { Join-Path $ProjectDir '.claude\skills\session-notify' } else { Join-Path $HOME '.claude\skills\session-notify' }
if ((Test-Path $skillDst) -and -not $DryRun) { Remove-Item $skillDst -Recurse -Force; Info "removed $skillDst" }

# Codex managed regions
$codexCfg = $CodexConfig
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
