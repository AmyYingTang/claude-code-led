#!/bin/bash
# cc-led uninstaller
set -e

INSTALL_DIR="$HOME/.cc-led"
PLIST_PATH="$HOME/Library/LaunchAgents/com.user.cc-led.plist"
CLAUDE_SETTINGS="$HOME/.claude/settings.json"

echo ""
echo "  Uninstalling cc-led..."

# Stop daemon
launchctl unload "$PLIST_PATH" 2>/dev/null || true
rm -f "$PLIST_PATH"
echo "  ✓ LaunchAgent removed"

# Remove hooks from Claude Code settings
if [ -f "$CLAUDE_SETTINGS" ] && command -v python3 &>/dev/null; then
    python3 << 'PYEOF'
import json, os

path = os.path.expanduser("~/.claude/settings.json")
with open(path, "r") as f:
    settings = json.load(f)

hooks = settings.get("hooks", {})
for event in list(hooks.keys()):
    hooks[event] = [
        item for item in hooks[event]
        if not any("cc-led-ctl" in cmd.get("command", "")
                    for cmd in item.get("hooks", []))
    ]
    if not hooks[event]:
        del hooks[event]

if hooks:
    settings["hooks"] = hooks
else:
    settings.pop("hooks", None)

with open(path, "w") as f:
    json.dump(settings, f, indent=2, ensure_ascii=False)
PYEOF
    echo "  ✓ Claude Code hooks cleaned"
fi

# Remove files
rm -rf "$INSTALL_DIR"
echo "  ✓ Files removed"

echo ""
echo "  Done. cc-led has been completely removed."
echo ""
