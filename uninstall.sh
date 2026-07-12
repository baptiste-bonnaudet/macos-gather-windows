#!/usr/bin/env bash
# uninstall.sh - remove the GatherWindows applet and its self-signed cert.
#
# Removes the app from both possible locations and deletes the local
# code-signing certificate. It does NOT remove the Apple Shortcut (delete that
# from the Shortcuts app) or the log at ~/Library/Logs/gather-windows.log.
#
# Usage:
#   ./uninstall.sh            # remove user-mode install (no sudo)
#   ./uninstall.sh --system   # also remove the system-wide install (sudo)

set -euo pipefail

CERT_CN="gatherwindows-selfsigned"
MODE="user"
[[ "${1:-}" == "--system" ]] && MODE="system"

echo "Removing GatherWindows.app ..."
rm -rf "$HOME/Applications/GatherWindows.app"
if [[ "$MODE" == "system" ]]; then
	sudo rm -rf /Applications/GatherWindows.app
fi

echo "Removing self-signed certificate '$CERT_CN' ..."
# Delete from the login keychain (user mode) and, in system mode, the System one.
security delete-certificate -c "$CERT_CN" "$HOME/Library/Keychains/login.keychain-db" 2>/dev/null || true
if [[ "$MODE" == "system" ]]; then
	sudo security delete-certificate -c "$CERT_CN" /Library/Keychains/System.keychain 2>/dev/null || true
fi

echo "Done. You may also want to:"
echo "  - remove the 'Gather Windows' shortcut from the Shortcuts app"
echo "  - remove the Accessibility entry under System Settings > Privacy & Security"
echo "  - rm ~/Library/Logs/gather-windows.log"
