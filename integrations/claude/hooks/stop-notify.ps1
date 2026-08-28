# Claude Code "Stop" hook → cln notification (thin wrapper).
# Claude pipes the hook event JSON (session_id, cwd, transcript_path,
# last_assistant_message, ...) on stdin; stop-notify.js does the real work
# (summary extraction, optional LLM summary, POST /notify).
#
# stdin is handed to node untouched: round-tripping it through PowerShell would
# re-encode non-ASCII text (Korean summaries) with the console code page.
$ErrorActionPreference = 'SilentlyContinue'

# Recursion guard: the optional LLM summary runs `claude -p`, whose own Stop hook
# must not fire again.
if ($env:CLN_HOOK_NESTED) { exit 0 }

$worker = Join-Path $PSScriptRoot 'stop-notify.js'
node $worker
exit 0
