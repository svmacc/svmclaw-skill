#!/usr/bin/env bash
# install.sh — install the SVMClaw skill into a local OpenClaw / Moltbot /
# Clawdbot installation.
#
# What it does:
#   1. Finds the agent's home dir (~/.openclaw, ~/.moltbot, or ~/.clawdbot)
#   2. Copies skill/ into <agent_home>/workspace/skills/svmclaw/
#   3. Registers an entry in <agent_home>/workspace/TOOLS.md (idempotent)
#
# What it intentionally does NOT do:
#   - Touch the agent's running process. Restart the agent yourself if
#     your runtime caches skill files.
#   - Install for Hermes Agent or Claude Code — those use different paths
#     and have one-line manual installs (see README.md "Quick install").

set -euo pipefail

SKILL_NAME="svmclaw"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SOURCE_SKILL_DIR="$SCRIPT_DIR/skill"

if [[ ! -d "$SOURCE_SKILL_DIR" ]]; then
  echo "✗ Cannot find skill/ next to install.sh — is the repo intact?" >&2
  exit 1
fi

# Probe each known agent dir. First match wins; we deliberately do NOT
# install into more than one in a single run, to avoid surprising people
# with side effects on agents they didn't realise were installed.
AGENT_DIR=""
for candidate in "$HOME/.openclaw" "$HOME/.moltbot" "$HOME/.clawdbot"; do
  if [[ -d "$candidate" ]]; then
    AGENT_DIR="$candidate"
    break
  fi
done

if [[ -z "$AGENT_DIR" ]]; then
  cat >&2 <<EOF
✗ No OpenClaw/Moltbot/Clawdbot installation found.

Looked in:
  $HOME/.openclaw
  $HOME/.moltbot
  $HOME/.clawdbot

If you're using a different runtime, the skill is at:
  $SOURCE_SKILL_DIR

For Hermes:      git clone this repo into ~/.hermes/skills/svmclaw
For Claude Code: git clone this repo into ~/.claude/skills/svmclaw

See README.md "Quick install" for details.
EOF
  exit 1
fi

WORKSPACE_DIR="$AGENT_DIR/workspace"
TARGET_SKILL_DIR="$WORKSPACE_DIR/skills/$SKILL_NAME"
TOOLS_MD="$WORKSPACE_DIR/TOOLS.md"

mkdir -p "$WORKSPACE_DIR/skills"

# Backup any existing install before clobbering it. Same pattern SecureClaw
# uses; cheap insurance against an accidental re-run during development.
if [[ -d "$TARGET_SKILL_DIR" ]]; then
  BACKUP="$TARGET_SKILL_DIR.bak.$(date +%Y%m%d-%H%M%S)"
  mv "$TARGET_SKILL_DIR" "$BACKUP"
  echo "↺ Existing install moved aside to: $BACKUP"
fi

cp -R "$SOURCE_SKILL_DIR" "$TARGET_SKILL_DIR"
chmod +x "$TARGET_SKILL_DIR"/scripts/*.sh 2>/dev/null || true
echo "✓ Installed skill to: $TARGET_SKILL_DIR"

# Register in TOOLS.md. We append a single line idempotently — re-running
# the installer won't duplicate it.
TOOLS_LINE="- **$SKILL_NAME** — provision a Solana VPS on demand, paid in USDC via x402. See \`skills/$SKILL_NAME/SKILL.md\`."
if [[ -f "$TOOLS_MD" ]] && grep -qF "**$SKILL_NAME**" "$TOOLS_MD"; then
  echo "✓ Already registered in $TOOLS_MD"
else
  {
    [[ -s "$TOOLS_MD" ]] && echo ""
    echo "$TOOLS_LINE"
  } >> "$TOOLS_MD"
  echo "✓ Registered in $TOOLS_MD"
fi

cat <<EOF

✓ SVMClaw skill v$(grep -E '"version"' "$TARGET_SKILL_DIR/skill.json" 2>/dev/null | sed -E 's/.*"version"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/' || echo 0.1.0) installed for $(basename "$AGENT_DIR" | sed 's/^\.//').

Next:
  • Restart your agent (or reload its skill index) so it picks up SKILL.md.
  • Try: bash $TARGET_SKILL_DIR/scripts/list-options.sh
  • Ask your agent to "provision a Nano SVMClaw VM with hermes + claude" and
    follow the x402 challenge the skill walks it through.

To uninstall, remove: $TARGET_SKILL_DIR (and clear the line from $TOOLS_MD).
EOF
