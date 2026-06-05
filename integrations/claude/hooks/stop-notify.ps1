# Claude Code "Stop" hook → cln notification.
# Claude pipes the hook event JSON (session_id, cwd, stop_reason, ...) on stdin.
$ErrorActionPreference = 'SilentlyContinue'

$raw = [Console]::In.ReadToEnd()
try { $h = $raw | ConvertFrom-Json } catch { exit 0 }

$reason = if ($h.stop_reason) { [string]$h.stop_reason } else { 'end_turn' }
$type = if ($reason -eq 'end_turn') { 'complete' } else { 'error' }

$payload = @{
  projectDir = [string]$h.cwd
  agent      = 'claude'
  type       = $type
  summary    = "Claude finished ($reason)."
  sessionId  = $null
  meta       = @{ stopReason = $reason; claudeSessionId = [string]$h.session_id }
} | ConvertTo-Json -Compress

$lib = Join-Path $PSScriptRoot '..\..\shared\post-notify.js'
$payload | node $lib
exit 0
