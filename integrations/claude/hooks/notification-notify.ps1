# Claude Code "Notification" hook → cln notification (waiting-for-user only).
# Claude pipes the hook event JSON (notification_type, message, cwd, ...) on stdin.
$ErrorActionPreference = 'SilentlyContinue'

# Recursion guard: nested `claude -p` runs (used by the Stop hook summarizer)
# must not raise notifications.
if ($env:CLN_HOOK_NESTED) { exit 0 }

# Decode stdin as UTF-8 and pipe out as UTF-8 explicitly — the console code page
# would otherwise mangle non-ASCII project paths / messages.
try {
  $reader = New-Object System.IO.StreamReader([Console]::OpenStandardInput(), (New-Object System.Text.UTF8Encoding($false)))
  $raw = $reader.ReadToEnd()
}
catch { exit 0 }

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

$OutputEncoding = New-Object System.Text.UTF8Encoding($false)
$lib = Join-Path $PSScriptRoot '..\..\shared\post-notify.js'
$payload | node $lib
exit 0
