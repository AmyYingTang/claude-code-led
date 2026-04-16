#!/bin/bash
# cc-led installer
# 编译 Swift app，安装到 ~/.cc-led/，配置 Claude Code hooks
set -e

BOLD="\033[1m"
GREEN="\033[32m"
YELLOW="\033[33m"
CYAN="\033[36m"
RESET="\033[0m"

INSTALL_DIR="$HOME/.cc-led"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo ""
echo -e "${CYAN}${BOLD}  ● cc-led installer${RESET}"
echo ""

# --- Step 1: Build ---
echo -e "  ${BOLD}[1/3]${RESET} Building Swift app..."

if ! command -v swift &>/dev/null; then
    echo "  ❌ Swift not found. Install Xcode or Xcode Command Line Tools."
    exit 1
fi

cd "$SCRIPT_DIR"

# 找到 Package.swift 所在目录（兼容用户重命名或多层嵌套）
PKG_DIR="$SCRIPT_DIR"
if [ ! -f "$PKG_DIR/Package.swift" ]; then
    # 可能在子目录
    PKG_DIR=$(find "$SCRIPT_DIR" -maxdepth 2 -name "Package.swift" -exec dirname {} \; | head -1)
fi
if [ -z "$PKG_DIR" ] || [ ! -f "$PKG_DIR/Package.swift" ]; then
    echo "  ❌ Cannot find Package.swift"
    echo "     Searched in: $SCRIPT_DIR"
    echo "     Make sure install.sh is in the same directory as Package.swift"
    exit 1
fi

cd "$PKG_DIR"
swift build -c release 2>&1 | tail -20

BIN_PATH=$(swift build -c release --show-bin-path 2>/dev/null)
BINARY="$BIN_PATH/cc-led"
if [ ! -f "$BINARY" ]; then
    echo "  ❌ Build failed. Check Xcode Command Line Tools: xcode-select --install"
    exit 1
fi
echo -e "  ${GREEN}✓${RESET} Built successfully"

# --- Step 2: Install files ---
echo -e "  ${BOLD}[2/3]${RESET} Installing to $INSTALL_DIR..."

mkdir -p "$INSTALL_DIR"
cp "$BINARY" "$INSTALL_DIR/cc-led"
cp "$SCRIPT_DIR/cc-led-ctl" "$INSTALL_DIR/cc-led-ctl"
chmod +x "$INSTALL_DIR/cc-led" "$INSTALL_DIR/cc-led-ctl"

# Create LaunchAgent for auto-start
PLIST_DIR="$HOME/Library/LaunchAgents"
PLIST_PATH="$PLIST_DIR/com.user.cc-led.plist"
mkdir -p "$PLIST_DIR"

cat > "$PLIST_PATH" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.user.cc-led</string>
    <key>ProgramArguments</key>
    <array>
        <string>${INSTALL_DIR}/cc-led</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>StandardErrorPath</key>
    <string>${INSTALL_DIR}/cc-led.log</string>
    <key>StandardOutPath</key>
    <string>${INSTALL_DIR}/cc-led.log</string>
</dict>
</plist>
PLIST

# Stop old instance if running, start new one
launchctl unload "$PLIST_PATH" 2>/dev/null || true
launchctl load "$PLIST_PATH"

echo -e "  ${GREEN}✓${RESET} Installed & launched (auto-starts on login)"

# --- Step 3: Configure Claude Code hooks ---
echo -e "  ${BOLD}[3/3]${RESET} Configuring Claude Code hooks..."

CLAUDE_SETTINGS="$HOME/.claude/settings.json"
mkdir -p "$(dirname "$CLAUDE_SETTINGS")"

# 如果 settings.json 不存在，创建空的
if [ ! -f "$CLAUDE_SETTINGS" ]; then
    echo '{}' > "$CLAUDE_SETTINGS"
fi

# 用 python3 (macOS 自带) 来安全地合并 hooks JSON
python3 << 'PYEOF'
import json, os, sys

settings_path = os.path.expanduser("~/.claude/settings.json")
ctl = os.path.expanduser("~/.cc-led/cc-led-ctl")

with open(settings_path, "r") as f:
    settings = json.load(f)

hooks = settings.get("hooks", {})

# LED hooks — 追加到已有 hooks 数组，不覆盖 voice pack 等已有配置
def add_hook(event_name, command):
    existing = hooks.get(event_name, [])
    # 检查是否已安装 cc-led hook
    for item in existing:
        cmds = item.get("hooks", [])
        for cmd in cmds:
            if "cc-led-ctl" in cmd.get("command", ""):
                return  # 已存在，跳过
    existing.append({
        "matcher": "",
        "hooks": [{"type": "command", "command": command}]
    })
    hooks[event_name] = existing

add_hook("Stop",         f"bash {ctl} complete")
add_hook("Notification", f"bash {ctl} notification")

# PostToolUse: 检查工具执行结果，失败时发 error
# 注意: hook 的 stdin 会收到 JSON，我们需要检查 exit code
add_hook("PostToolUse", f"""bash -c 'INPUT=$(cat); TOOL_ERROR=$(echo "$INPUT" | grep -o "\"error\"" | head -1); if [ -n "$TOOL_ERROR" ]; then bash {ctl} error; fi'""")

settings["hooks"] = hooks

with open(settings_path, "w") as f:
    json.dump(settings, f, indent=2, ensure_ascii=False)

print("  ✓ Hooks configured")
PYEOF

echo ""
echo -e "  ${GREEN}${BOLD}Done!${RESET} Look for the colored dot in your menu bar."
echo ""
echo -e "  ${BOLD}Test it:${RESET}"
echo "    ~/.cc-led/cc-led-ctl complete       # green dot"
echo "    ~/.cc-led/cc-led-ctl notification   # amber blink"
echo "    ~/.cc-led/cc-led-ctl error          # red"
echo "    ~/.cc-led/cc-led-ctl idle           # back to blue"
echo ""
echo -e "  ${BOLD}Uninstall:${RESET}"
echo "    bash $(pwd)/uninstall.sh"
echo ""
