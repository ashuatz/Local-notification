#requires -Version 7
<#
.SYNOPSIS
  Install LocalNotification (cln) integration for Claude Code and Codex CLI.
.DESCRIPTION
  - Builds the MCP server (if needed).
  - Registers the `cln-notify` MCP server (Claude .mcp.json / `claude mcp add`; Codex config.toml).
  - Merges the Stop + Notification + UserPromptSubmit hooks into Claude settings.json.
  - Installs the `session-notify` skill + Codex AGENTS instruction note.
  - Optionally adds Windows firewall rules (UDP 53318 / TCP 53319) via -Firewall.
  Idempotent. Use -DryRun to preview. Backs up files it edits to *.cln.bak.
.EXAMPLE
  pwsh installer/install.ps1 -DryRun
  pwsh installer/install.ps1 -Scope global -Firewall
  pwsh installer/install.ps1 -Scope project -ProjectDir D:\Dev\MyProj
  pwsh installer/install.ps1 -SummaryLang ko
  pwsh installer/install.ps1 -SummaryLang ''   # turn LLM summaries back off
#>
[CmdletBinding()]
param(
  [string]$InstallDir = (Split-Path -Parent $PSScriptRoot),
  [ValidateSet('global', 'project')][string]$Scope = 'global',
  [string]$ProjectDir = (Get-Location).Path,
  [string]$CodexConfig = (Join-Path $HOME '.codex\config.toml'),
  # Optional: language code (ko/en/ja/...) for LLM-condensed completion summaries.
  # Sets env.CLN_SUMMARY_LANG in Claude settings.json. Passing it empty
  # (-SummaryLang '') REMOVES the key; omitting the parameter leaves it as is.
  [string]$SummaryLang = '',
  [switch]$Firewall,
  [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
function Info($m) { Write-Host "[cln-install] $m" -ForegroundColor Cyan }
function Warn($m) { Write-Host "[cln-install] $m" -ForegroundColor Yellow }

function Write-File($path, $content) {
  if ($DryRun) { Info "DRYRUN would write $path"; return }
  $dir = Split-Path -Parent $path
  if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
  Set-Content -Path $path -Value $content -Encoding utf8
  Info "wrote $path"
}
function Backup($path) { if ((Test-Path $path) -and -not $DryRun) { Copy-Item $path "$path.cln.bak" -Force } }
# Loads a JSON config we are about to MERGE into. A parse failure must abort the
# whole installer: returning @{} here would silently replace the user's broken
# (but recoverable) settings.json / .mcp.json with a CLN-only file.
function Read-Json($path) {
  if (-not (Test-Path $path)) { return @{} }

  $raw = Get-Content $path -Raw
  if ([string]::IsNullOrWhiteSpace($raw)) { return @{} }

  try { return ($raw | ConvertFrom-Json -AsHashtable) }
  catch { throw "cannot parse $path; fix or remove it first (nothing was changed)" }
}

$InstallDir = (Resolve-Path $InstallDir).Path
Info "InstallDir=$InstallDir  Scope=$Scope  ProjectDir=$ProjectDir  DryRun=$DryRun"

# Preflight: parse every JSON config we are going to merge into BEFORE the first
# write, so a malformed file aborts the run instead of half-installing.
$settingsPath = if ($Scope -eq 'project') { Join-Path $ProjectDir '.claude\settings.json' } else { Join-Path $HOME '.claude\settings.json' }
$mcpPath = Join-Path $ProjectDir '.mcp.json'
Read-Json $settingsPath | Out-Null
if ($Scope -eq 'project') { Read-Json $mcpPath | Out-Null }

# 1) Build the MCP server if not already built.
$mcpIndex = Join-Path $InstallDir 'mcp-server\dist\index.js'
if (-not (Test-Path $mcpIndex)) {
  Info 'building mcp-server (npm install + build)...'
  if (-not $DryRun) {
    npm --prefix (Join-Path $InstallDir 'mcp-server') install | Out-Null
    npm --prefix (Join-Path $InstallDir 'mcp-server') run build | Out-Null
  }
}

# 2) Claude — MCP server registration.
$claudeMcp = [ordered]@{ type = 'stdio'; command = 'node'; args = @($mcpIndex); env = [ordered]@{ CLN_AGENT = 'claude' } }
if ($Scope -eq 'project') {
  $j = Read-Json $mcpPath  # path + parse validated in preflight
  if (-not $j.ContainsKey('mcpServers')) { $j['mcpServers'] = @{} }
  $j['mcpServers'].Remove('cln-notify') | Out-Null  # legacy name
  $j['mcpServers']['localnotify'] = $claudeMcp
  Backup $mcpPath
  Write-File $mcpPath ($j | ConvertTo-Json -Depth 12)
}
else {
  if (-not $DryRun) {
    try {
      try { claude mcp remove --scope user cln-notify 2>$null } catch {}  # legacy name
      claude mcp add --scope user --transport stdio localnotify --env CLN_AGENT=claude -- node $mcpIndex 2>$null
      Info 'registered localnotify via `claude mcp add --scope user`'
    }
    catch { Warn 'claude CLI not found — add the MCP server manually (see integrations/claude/mcp.snippet.json)' }
  }
}

# 3) Claude — Stop + Notification + UserPromptSubmit hooks merged into settings.json.
$s = Read-Json $settingsPath  # path + parse validated in preflight
if (-not $s.ContainsKey('hooks')) { $s['hooks'] = @{} }
function Ensure-Hook($settings, $event, $scriptPath) {
  $cmd = "& `"$scriptPath`""
  if (-not $settings['hooks'].ContainsKey($event)) { $settings['hooks'][$event] = @() }
  foreach ($entry in $settings['hooks'][$event]) {
    foreach ($h in @($entry['hooks'])) {
      if ($h['command'] -eq $cmd) { Info "hook $event already registered"; return }
    }
  }
  $settings['hooks'][$event] = @($settings['hooks'][$event]) + @(
    [ordered]@{ matcher = ''; hooks = @([ordered]@{ type = 'command'; shell = 'powershell'; async = $true; command = $cmd }) }
  )
  Info "hook $event -> $scriptPath"
}
Ensure-Hook $s 'Stop' (Join-Path $InstallDir 'integrations\claude\hooks\stop-notify.ps1')
Ensure-Hook $s 'Notification' (Join-Path $InstallDir 'integrations\claude\hooks\notification-notify.ps1')
Ensure-Hook $s 'UserPromptSubmit' (Join-Path $InstallDir 'integrations\claude\hooks\turn-start-notify.ps1')

# Optional: LLM-condensed completion summaries. Claude Code's top-level `env`
# map is applied to hook processes, so the Stop hook picks this up.
# Three cases, and -SummaryLang '' must be distinguishable from not passing it:
#   not passed      -> leave whatever is already in settings.json alone
#   -SummaryLang ko -> set env.CLN_SUMMARY_LANG
#   -SummaryLang '' -> remove env.CLN_SUMMARY_LANG (turn the feature off)
if ($PSBoundParameters.ContainsKey('SummaryLang')) {
  if ($SummaryLang) {
    if (-not $s.ContainsKey('env') -or -not $s['env']) { $s['env'] = @{} }
    $s['env']['CLN_SUMMARY_LANG'] = $SummaryLang
    Info "env.CLN_SUMMARY_LANG=$SummaryLang (completion summaries condensed by claude -p --model haiku)"
    Warn 'Note: this is the one non-local feature - it sends up to ~6000 chars of Claude''s final message to Anthropic via your own Claude account. Turn it back off with -SummaryLang '''''
  }
  elseif ($s.ContainsKey('env') -and $s['env'] -and $s['env'].ContainsKey('CLN_SUMMARY_LANG')) {
    $s['env'].Remove('CLN_SUMMARY_LANG')
    if ($s['env'].Count -eq 0) { $s.Remove('env') }
    Info 'removed env.CLN_SUMMARY_LANG (LLM summaries off)'
  }
  else {
    Info 'env.CLN_SUMMARY_LANG not set (LLM summaries off)'
  }
}

Backup $settingsPath
Write-File $settingsPath ($s | ConvertTo-Json -Depth 12)

# 4) Claude — install the session-notify skill.
$skillSrc = Join-Path $InstallDir 'integrations\claude\skills\session-notify'
$skillDst = if ($Scope -eq 'project') { Join-Path $ProjectDir '.claude\skills\session-notify' } else { Join-Path $HOME '.claude\skills\session-notify' }
if (-not $DryRun) {
  New-Item -ItemType Directory -Force $skillDst | Out-Null
  Copy-Item (Join-Path $skillSrc '*') $skillDst -Recurse -Force
}
Info "skill -> $skillDst"

# 5) Codex — config.toml. The mcp_servers table is always added (idempotent via
#    markers). The top-level `notify` key is added ONLY if Codex has none — Codex
#    supports a single notify program, and a duplicate `notify` key is invalid TOML.
$notifyJs = ((Join-Path $InstallDir 'integrations\codex\notify.js') -replace '\\', '/')
$mcpFwd = ($mcpIndex -replace '\\', '/')
$projFwd = ($ProjectDir -replace '\\', '/')
$notifyLine = "notify = [`"node`", `"$notifyJs`"]"
$tableBlock = @"
[mcp_servers.localnotify]
command = "node"
args = ["$mcpFwd"]
startup_timeout_sec = 15
tool_timeout_sec = 360

[mcp_servers.localnotify.env]
CLN_AGENT = "codex"
PROJECT_DIR = "$projFwd"
"@

$sN = '# >>> cln notify >>>'; $eN = '# <<< cln notify <<<'
$sT = '# >>> cln mcp >>>'; $eT = '# <<< cln mcp <<<'
$text = if (Test-Path $CodexConfig) { Get-Content $CodexConfig -Raw } else { '' }
# strip our previously-managed regions (idempotent re-install)
$text = [regex]::Replace($text, "(?s)\r?\n?$([regex]::Escape($sN)).*?$([regex]::Escape($eN))\r?\n?", "`n")
$text = [regex]::Replace($text, "(?s)\r?\n?$([regex]::Escape($sT)).*?$([regex]::Escape($eT))\r?\n?", "`n")

$lines = ($text -split "\r?\n")
$firstTable = -1
for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^\s*\[') { $firstTable = $i; break } }

# Does a top-level (pre-first-table) `notify =` already exist?
$preTableLines = if ($firstTable -ge 0) { if ($firstTable -gt 0) { $lines[0..($firstTable - 1)] } else { @() } } else { $lines }
$hasNotify = @($preTableLines | Where-Object { $_ -match '^\s*notify\s*=' }).Count -gt 0
if ($hasNotify) {
  Warn 'Codex already has a top-level `notify` program — leaving it untouched. The cln completion hook for Codex will not be installed (Codex supports only one notify program). The `notify`/`ask` MCP tools still work, and you can chain cln manually if desired.'
}

$notifyRegion = "$sN`n$notifyLine`n$eN"
$tableRegion = "$sT`n$tableBlock`n$eT"

if ($firstTable -gt 0) {
  $before = (($lines[0..($firstTable - 1)]) -join "`n").TrimEnd()
  $after = (($lines[$firstTable..($lines.Count - 1)]) -join "`n").Trim()
  $head = if ($hasNotify) { $before } else { "$before`n$notifyRegion" }
  $new = "$head`n`n$after`n`n$tableRegion`n"
}
elseif ($firstTable -eq 0) {
  $after = ($text.Trim())
  $head = if ($hasNotify) { '' } else { "$notifyRegion`n`n" }
  $new = "$head$after`n`n$tableRegion`n"
}
else {
  $head = if ($hasNotify) { $text.TrimEnd() } else { ($text.TrimEnd() + "`n$notifyRegion") }
  $new = "$head`n`n$tableRegion`n".TrimStart()
}
Backup $CodexConfig
Write-File $CodexConfig $new

# 6) Optional firewall rules.
if ($Firewall) {
  & (Join-Path $PSScriptRoot 'firewall.ps1') -DryRun:$DryRun
}

Info 'done. Restart Claude Code / Codex sessions to pick up the new config.'
if ($Scope -eq 'global') { Info 'Tip: for per-project Codex labels, set PROJECT_DIR in ~/.codex/config.toml or re-run with -Scope project.' }
# $SummaryLang is '' both when omitted and when explicitly cleared, so ask the
# settings we just built whether the feature actually ended up on.
$summaryLangActive = $s.ContainsKey('env') -and $s['env'] -and $s['env'].ContainsKey('CLN_SUMMARY_LANG')
if (-not $summaryLangActive) {
  Info 'Tip: re-run with -SummaryLang ko to get Korean LLM summaries in completion notifications (one short `claude -p --model haiku` call per turn end).'
  Info '     Opt-in and OFF by default: it sends up to ~6000 chars of Claude''s final message to Anthropic via your own Claude account. Everything else stays on the LAN.'
}
