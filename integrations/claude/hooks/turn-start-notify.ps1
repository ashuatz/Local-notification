# Claude Code "UserPromptSubmit" hook → cln turn-start activity.
# Tells the Hub that this project/agent just started working so the client can
# show only sessions that are actually running.
# Claude pipes the hook event JSON (session_id, cwd, prompt, ...) on stdin.
$ErrorActionPreference = 'SilentlyContinue'

# Recursion guard: nested `claude -p` runs (used by the Stop hook summarizer)
# must not report activity.
if ($env:CLN_HOOK_NESTED) { exit 0 }

# Decode stdin as UTF-8 and pipe out as UTF-8 explicitly — the console code page
# would otherwise mangle non-ASCII project paths.
try {
  $reader = New-Object System.IO.StreamReader([Console]::OpenStandardInput(), (New-Object System.Text.UTF8Encoding($false)))
  $raw = $reader.ReadToEnd()
}
catch { exit 0 }

try { $h = $raw | ConvertFrom-Json } catch { exit 0 }
if (-not $h.cwd) { exit 0 }

$payload = @{
  projectDir = [string]$h.cwd
  agent      = 'claude'
  event      = 'turn_start'
  sessionId  = $null
  meta       = @{ claudeSessionId = [string]$h.session_id }
} | ConvertTo-Json -Compress

$OutputEncoding = New-Object System.Text.UTF8Encoding($false)
$lib = Join-Path $PSScriptRoot '..\..\shared\post-activity.js'
$payload | node $lib
exit 0
