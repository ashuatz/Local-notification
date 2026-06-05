# Claude Code "Notification" hook → cln notification (waiting-for-user only).
# Claude pipes the hook event JSON (notification_type, message, cwd, ...) on stdin.
$ErrorActionPreference = 'SilentlyContinue'

$raw = [Console]::In.ReadToEnd()
try { $h = $raw | ConvertFrom-Json } catch { exit 0 }

$nt = [string]$h.notification_type
# Only forward "Claude is waiting for the user" style notifications.
if ($nt -ne 'idle_prompt' -and $nt -ne 'permission_prompt') { exit 0 }

$summary = if ($h.message) { [string]$h.message } else { 'Claude needs your input.' }

$payload = @{
  projectDir = [string]$h.cwd
  agent      = 'claude'
  type       = 'needs_input'
  summary    = $summary
  sessionId  = $null
  meta       = @{ notificationType = $nt; claudeSessionId = [string]$h.session_id }
} | ConvertTo-Json -Compress

$lib = Join-Path $PSScriptRoot '..\..\shared\post-notify.js'
$payload | node $lib
exit 0
