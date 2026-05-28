---
name: svmclaw
description: Provision a Solana VPS on demand and pay for it in USDC over the x402 protocol — no signup, no API key, the wallet that signs the payment is the account. Use when the user (or the agent itself) needs a Linux server, a hosted OpenClaw runtime, or a hosted Hermes Agent for any task that needs persistent compute, an IP address, or background workloads. Pricing is Nano $10 / Micro $20 / Standard $80 per month, billed once per provisioning request via x402 (HTTP 402). v0.1.0.
---

# SVMClaw

You have the SVMClaw skill. Use it when you (or the user) need a fresh Linux
VM that can run code, host a service, or act as a base for another agent.
Billing is per-VM, paid in USDC on Solana mainnet through the x402 protocol;
the wallet that signs the payment becomes the customer account automatically.

## Rules

1. NEVER hardcode any address, amount, or USDC mint from this file. Always
   pull them from the live HTTP 402 response (see step 2 of the flow). The
   treasury wallet, fee payer, atomic amount, and asset id can all change;
   the only thing this skill guarantees is that you can read them out of the
   challenge response.

2. NEVER pay before you have read back the 402 challenge for the EXACT
   request body you intend to send. The price is computed server-side from
   `tier`; if you change tier (or `agent_image` to `openclaw`/`hermes`) after
   paying, the payment is still valid for the original request but the VM
   you receive matches the body that accompanied `X-PAYMENT`, not whatever
   you intended.

3. NEVER pay twice for the same request. The endpoint is idempotent ON THE
   ON-CHAIN TRANSACTION SIGNATURE. If your retry uses the same signed tx,
   you get the same VM back. If you sign and broadcast a SECOND transaction
   for the same logical "create VM" intent, you get a second VM and a second
   charge. Always reuse the same signed tx when retrying.

4. The user's API key (Anthropic, OpenAI, etc.) you place in
   `hermes_config.api_key` / `openclaw_config.apiKey` is sent to the SVMClaw
   server over HTTPS and injected into the VM. Tell the user this BEFORE you
   send the request. If they object, switch to `provider: "openai-codex"`
   which uses OAuth (no key transit) — the user finishes the link in the
   VM's dashboard after provisioning.

5. Always confirm with the user before paying. State the exact USD amount,
   tier name, agent runtime, model id, and treasury address from the
   challenge. This is real money on mainnet; no chargebacks.

## How to provision a VM

### Step 1 — Discover the options menu

Send an empty body to learn what's currently supported:

```bash
curl -sX POST https://api-claw.svmacc.tech/api/vm/agent/create \
  -H 'Content-Type: application/json' \
  -d '{}'
```

The 400 response includes an `options` object with the current tiers (with
USD prices), supported OS, agent runtimes, model providers, a curated model
list, and notes that override anything you remember from this file.

Helper script that prints just the menu:
```bash
bash SKILL_DIR/scripts/list-options.sh
```

### Step 2 — Build the request and read the 402 challenge

```bash
curl -sX POST https://api-claw.svmacc.tech/api/vm/agent/create \
  -H 'Content-Type: application/json' \
  -d '{
    "tier": "nano",
    "name": "my-vm",
    "os": "ubuntu22",
    "agent_image": "hermes",
    "hermes_config": {
      "provider": "anthropic",
      "model": "anthropic/claude-sonnet-4-6",
      "api_key": "sk-ant-..."
    }
  }'
```

A 402 response has this shape (every field comes from the server — do not
substitute remembered values):

```json
{
  "x402Version": 1,
  "error": "X-PAYMENT header is required",
  "accepts": [{
    "scheme": "exact",
    "network": "solana",
    "maxAmountRequired": "10000000",
    "resource": "https://api-claw.svmacc.tech/api/vm/agent/create",
    "payTo": "<treasury>",
    "asset": "<USDC mint>",
    "maxTimeoutSeconds": 120,
    "extra": { "feePayer": "<facilitator signer>" }
  }]
}
```

`maxAmountRequired` is in atomic units of USDC (6 decimals). $10 → "10000000".

### Step 3 — Build, sign, and partially-sign a Solana USDC transfer

Build a versioned Solana transaction that transfers `maxAmountRequired`
atomic units of `asset` to `payTo`. Set the transaction's fee payer to
`extra.feePayer` (the facilitator will co-sign as the fee payer at settle
time). Sign with your own wallet, then base64-encode the serialized tx.

Wrap it into a PaymentPayload:

```json
{
  "x402Version": 1,
  "scheme": "exact",
  "network": "solana",
  "payload": { "transaction": "<base64 partially-signed tx>" }
}
```

Then base64-encode that whole object and put it in `X-PAYMENT`.

If you have a Solana SDK available (e.g. `@solana/web3.js` in Node, or
`solana-py` in Python), this is ~20 lines of code. The facilitator at
`https://facilitator.svmacc.tech` accepts only Solana mainnet transactions
in the `exact` scheme.

### Step 4 — Re-POST with X-PAYMENT

Send the EXACT SAME body, with the new header:

```bash
curl -sX POST https://api-claw.svmacc.tech/api/vm/agent/create \
  -H 'Content-Type: application/json' \
  -H "X-PAYMENT: $XPAYMENT_B64" \
  -d "$ORIGINAL_BODY"
```

Success looks like:

```json
{
  "message": "Payment accepted. VM created. Provisioning started.",
  "vm": { "id": "svm-...", "status": "creating", "ip": null, ... },
  "tx_signature": "<base58 on-chain sig>",
  "customer_id": "cust_...",
  "paid_usd": 10
}
```

The VM's `ip` appears within ~1-2 minutes as provisioning finishes. To check
status later you can either (a) re-call this endpoint with the same
X-PAYMENT header — you'll get the same VM back, no double charge — or
(b) ask the user to grant SIWS access to use the standard
`GET /api/vm/list/:customerId` endpoint.

## Failure modes

| HTTP | Meaning | What to do |
|---|---|---|
| 400 | Bad request body. Response includes `options` menu. | Fix the body per the `error` field and re-send. |
| 402 | Either no `X-PAYMENT` was sent, or the facilitator rejected the one you sent. The `error` field explains which. | If verify failed, re-build the tx (perhaps the previous one is too old — `maxTimeoutSeconds` may have elapsed) and retry. |
| 409 | Tier sold out at the provider. | Try a different tier, or back off and retry later. |
| 500 | Payment captured but VM creation failed downstream. Response includes `tx_signature` and `paid_credit_usd`. | The user's credit is preserved on their wallet's customer record. Do NOT pay again with a new tx; alert the user with the `tx_signature` so they can follow up. |
| 503 | The endpoint is misconfigured (missing treasury / mint / fee payer env vars on the server). | Not your fault. Retry later. |

## Cost discipline

- Always default to `nano` ($10) unless the user specifies otherwise. It is
  enough for a chatbot, a small API, a one-shot script. `standard` ($80) is
  a large bill for many agents — do not pick it without asking.
- One VM provisioning = ONE on-chain transaction = ONE month of compute.
  There is no per-hour billing.
- Re-provisioning to "fix" a problem is a new $10+. Try `stop`/`start` (when
  available) or SSH-based fixes first.

## Configuration the user can override

| Env var | Default | Effect |
|---|---|---|
| `SVMCLAW_API_BASE` | `https://api-claw.svmacc.tech` | Endpoint base for `/api/vm/agent/create`. |
| `SVMCLAW_FACILITATOR_URL` | `https://facilitator.svmacc.tech` | x402 facilitator (only for clients that sign and verify locally). |

## Scripts in this skill

- `scripts/list-options.sh` — print the current options menu.
- `scripts/create-vm.sh` — interactive: builds a request body, hits the 402
  challenge, prints the PaymentRequirements for you (or your agent) to sign,
  then accepts a `X-PAYMENT` value and submits the final request. Designed
  to be safe to run twice with the same signed tx (idempotent).

Both scripts read `SVMCLAW_API_BASE` if set and otherwise default to
production. They never embed an API key; they pass through whatever the user
puts in `--api-key`.
