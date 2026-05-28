#!/usr/bin/env bash
# create-vm.sh — drive the SVMClaw x402 VM-provisioning flow from the shell.
#
# This script DOES NOT sign Solana transactions. Signing requires a wallet,
# which we deliberately keep out of the skill — the agent (or the user's
# tooling) holds the keys. What this script does:
#
#   --menu               → print the live options menu and exit
#   --challenge <body>   → POST <body>, expect 402, print the
#                          PaymentRequirements that need to be paid
#   --submit <body> <xp> → POST <body> with X-PAYMENT: <xp>, print VM info
#
# <body> is the path to a JSON file or a literal JSON string starting with {
# <xp>   is the base64-encoded X-PAYMENT header value (PaymentPayload).
#
# Override the base URL with SVMCLAW_API_BASE if testing against staging.
#
# Idempotency: if the agent re-runs --submit with the same <xp>, the API
# returns the SAME VM (because the on-chain tx signature it derives from is
# the dedup key). It is safe to retry.

set -euo pipefail

API_BASE="${SVMCLAW_API_BASE:-https://api-claw.svmacc.tech}"
ENDPOINT="${API_BASE%/}/api/vm/agent/create"

usage() {
  cat >&2 <<EOF
Usage:
  $(basename "$0") --menu
  $(basename "$0") --challenge <body.json|inline-json>
  $(basename "$0") --submit    <body.json|inline-json> <x-payment-base64>

Environment:
  SVMCLAW_API_BASE    Override the API base URL (default: https://api-claw.svmacc.tech)

Examples:
  $(basename "$0") --menu
  $(basename "$0") --challenge request.json
  $(basename "$0") --submit request.json "\$(cat xpayment.b64)"
EOF
  exit 2
}

# Read either a literal JSON string (starts with {) or a file path.
read_body() {
  local arg="$1"
  if [[ "$arg" == "{"* ]]; then
    printf '%s' "$arg"
  elif [[ -f "$arg" ]]; then
    cat "$arg"
  else
    echo "Body not found: $arg (not a literal JSON object and not a readable file)" >&2
    exit 2
  fi
}

pretty() {
  if command -v jq >/dev/null 2>&1; then
    jq .
  else
    cat
  fi
}

cmd="${1:-}"
shift || true

case "$cmd" in
  --menu)
    # Reuse list-options.sh if next to us, otherwise fall back to direct call.
    here="$(cd "$(dirname "$0")" && pwd)"
    if [[ -x "$here/list-options.sh" ]]; then
      exec bash "$here/list-options.sh"
    fi
    curl -sS -X POST "$ENDPOINT" -H 'Content-Type: application/json' -d '{}' | pretty
    ;;

  --challenge)
    [[ $# -eq 1 ]] || usage
    body=$(read_body "$1")

    # We expect HTTP 402 with the PaymentRequirements. We use -w to capture
    # the status code separately so we don't conflate it with the body.
    tmp=$(mktemp)
    trap 'rm -f "$tmp"' EXIT
    status=$(curl -sS -o "$tmp" -w '%{http_code}' \
      -X POST "$ENDPOINT" \
      -H 'Content-Type: application/json' \
      -d "$body")

    case "$status" in
      402)
        echo "# HTTP 402 — payment required. Sign and pay the following:" >&2
        cat "$tmp" | pretty
        exit 0
        ;;
      400)
        echo "# HTTP 400 — bad request body. See error + options menu below:" >&2
        cat "$tmp" | pretty
        exit 1
        ;;
      409)
        echo "# HTTP 409 — tier sold out at the provider:" >&2
        cat "$tmp" | pretty
        exit 1
        ;;
      *)
        echo "# HTTP $status — unexpected during --challenge:" >&2
        cat "$tmp" | pretty
        exit 1
        ;;
    esac
    ;;

  --submit)
    [[ $# -eq 2 ]] || usage
    body=$(read_body "$1")
    xpayment="$2"
    if [[ -z "$xpayment" ]]; then
      echo "X-PAYMENT value is empty" >&2
      exit 2
    fi

    tmp=$(mktemp)
    trap 'rm -f "$tmp"' EXIT
    status=$(curl -sS -o "$tmp" -w '%{http_code}' \
      -X POST "$ENDPOINT" \
      -H 'Content-Type: application/json' \
      -H "X-PAYMENT: $xpayment" \
      -d "$body")

    case "$status" in
      200|201)
        echo "# HTTP $status — VM provisioning started:" >&2
        cat "$tmp" | pretty
        exit 0
        ;;
      402)
        # Common cause: facilitator rejected the payment (tx expired,
        # wrong amount, wrong recipient, wrong asset). The response body
        # tells you which.
        echo "# HTTP 402 — payment verification failed. Do NOT re-sign blindly; read the error first:" >&2
        cat "$tmp" | pretty
        exit 1
        ;;
      500)
        # Payment may have been captured but the VM failed to provision.
        # The response includes tx_signature + paid_credit_usd if so.
        echo "# HTTP 500 — server-side failure. If the body has tx_signature, the payment was captured. Do NOT pay again." >&2
        cat "$tmp" | pretty
        exit 1
        ;;
      *)
        echo "# HTTP $status — unexpected during --submit:" >&2
        cat "$tmp" | pretty
        exit 1
        ;;
    esac
    ;;

  -h|--help|help|"")
    usage
    ;;

  *)
    echo "Unknown command: $cmd" >&2
    usage
    ;;
esac
