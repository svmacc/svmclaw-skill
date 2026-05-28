#!/usr/bin/env bash
# list-options.sh — print the SVMClaw VM provisioning options menu.
#
# Just a thin wrapper around `POST /api/vm/agent/create` with an empty body,
# which the API responds to with a machine-readable options object (tiers,
# OS choices, agent runtimes, supported providers, curated models).
#
# Override the base URL with SVMCLAW_API_BASE if you're testing against a
# non-production instance.

set -euo pipefail

API_BASE="${SVMCLAW_API_BASE:-https://api-claw.svmacc.tech}"
ENDPOINT="${API_BASE%/}/api/vm/agent/create"

# A 400 with `options` is the success case here — the API uses it to surface
# the menu. We don't treat 400 as an error.
response=$(curl -sS -X POST "$ENDPOINT" \
  -H 'Content-Type: application/json' \
  -d '{}')

# Pretty-print if jq is installed, otherwise dump raw.
if command -v jq >/dev/null 2>&1; then
  printf '%s\n' "$response" | jq '.options // .'
else
  printf '%s\n' "$response"
fi
