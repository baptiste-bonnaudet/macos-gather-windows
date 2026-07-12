#!/usr/bin/env bash
# install.sh - build, sign, and install the GatherWindows applet.
#
# GatherWindows repatriates windows stranded off-screen after an external
# display is disconnected (the DisplayPort/USB-C hot-unplug glitch on Apple
# Silicon). The window logic lives in src/gather-windows.applescript; this
# script compiles it into a signed .app so macOS grants it Accessibility once
# and remembers.
#
# WHY A SIGNED .APP AND NOT JUST `osascript`
# ------------------------------------------
# Two macOS realities force this shape:
#   1. TCC (privacy) attributes the Accessibility permission to a *process
#      identity*. A bare `osascript` invocation has no stable identity, and when
#      launched from the Shortcuts/automation background runner it hits
#      "-25211 osascript is not allowed assistive access" no matter what you
#      tick. A compiled .app has a stable identity you can grant once.
#   2. An *ad-hoc* signed app is accepted into the Accessibility list but recent
#      macOS silently ignores the toggle (the app still hits -25211). Signing
#      with a real, trusted (even self-signed) code-signing certificate makes
#      TCC honor and persist the grant, and gives the app a stable "designated
#      requirement" so the grant survives rebuilds.
#
# So this script creates a local self-signed code-signing certificate, trusts
# it for code signing, compiles the applet, and signs it with that cert.
#
# MODES
# -----
#   (default) user mode  - zero sudo. Certificate goes in your login keychain
#                          (trusted for your user only); the app installs to
#                          ~/Applications. Best for a normal single-user Mac.
#   --system             - multi-user / bulletproof. Certificate goes in the
#                          System keychain (admin-trusted); the app installs to
#                          /Applications so every local account shares it.
#                          Requires sudo. Use this if the Accessibility grant
#                          refuses to stick in user mode.
#
# After installing, grant Accessibility to "GatherWindows" once
# (System Settings > Privacy & Security > Accessibility), then run it from the
# bundled Apple Shortcut, a hotkey, or `open -a GatherWindows`.
#
# Usage:
#   ./install.sh              # user mode (no sudo)
#   ./install.sh --system     # system-wide (sudo)
#   ./install.sh --help

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$SCRIPT_DIR/src/gather-windows.applescript"

# A spaceless CN so it can be passed straight to `codesign --sign`.
CERT_CN="gatherwindows-selfsigned"
# Not a secret: macOS LibreSSL rejects a passwordless .p12 on `security import`
# ("MAC verification failed"), so we use a throwaway passphrase. The private key
# never leaves this machine.
P12_PASS="gatherwindows-local"

MODE="user"
for arg in "$@"; do
	case "$arg" in
	--system) MODE="system" ;;
	-h | --help)
		# Print the header comment block (line 2 up to the first non-comment line).
		awk 'NR==1{next} /^#/{sub(/^# ?/,"");print;next} {exit}' "${BASH_SOURCE[0]}"
		exit 0
		;;
	*)
		echo "Unknown option: $arg (try --help)" >&2
		exit 2
		;;
	esac
done

if [[ "$(uname)" != "Darwin" ]]; then
	echo "This tool is macOS-only." >&2
	exit 1
fi
[[ -f "$SRC" ]] || {
	echo "Missing source: $SRC" >&2
	exit 1
}

if [[ "$MODE" == "system" ]]; then
	APP="/Applications/GatherWindows.app"
	KEYCHAIN="/Library/Keychains/System.keychain"
	SUDO="sudo"
	echo "Installing GatherWindows system-wide (needs sudo)..."
else
	APP="$HOME/Applications/GatherWindows.app"
	KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
	SUDO=""
	echo "Installing GatherWindows for $(whoami) (no sudo)..."
	mkdir -p "$HOME/Applications"
fi

# --- 1. Ensure the self-signed code-signing certificate exists ---------------
if $SUDO /usr/bin/security find-identity -v -p codesigning "$KEYCHAIN" 2>/dev/null | grep -q "$CERT_CN"; then
	echo "  cert: '$CERT_CN' already present"
else
	echo "  cert: creating self-signed code-signing identity '$CERT_CN'"
	TMP="$(mktemp -d)"
	trap 'rm -rf "$TMP"' EXIT
	# Extension config written out longhand so it works on both macOS LibreSSL
	# and OpenSSL (LibreSSL has no `req -addext`).
	printf '%s\n' \
		'[req]' 'distinguished_name = dn' 'x509_extensions = v3' 'prompt = no' \
		'[dn]' "CN = ${CERT_CN}" \
		'[v3]' 'keyUsage = critical, digitalSignature' \
		'extendedKeyUsage = critical, codeSigning' \
		'basicConstraints = critical, CA:false' \
		>"$TMP/openssl.cnf"
	/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes \
		-keyout "$TMP/key.pem" -out "$TMP/cert.pem" -days 7300 \
		-config "$TMP/openssl.cnf" -extensions v3 >/dev/null 2>&1
	/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
		-out "$TMP/id.p12" -passout pass:"$P12_PASS" >/dev/null 2>&1
	# Import the identity and let codesign use it unattended.
	$SUDO /usr/bin/security import "$TMP/id.p12" -k "$KEYCHAIN" -P "$P12_PASS" -A -T /usr/bin/codesign >/dev/null
	# Trust the cert for code signing. `-d` (admin/system domain) needs sudo and
	# is used in system mode; user mode trusts it for the current user only.
	if [[ "$MODE" == "system" ]]; then
		$SUDO /usr/bin/security add-trusted-cert -d -r trustRoot -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"
	else
		# Modifying your login-keychain trust settings pops a one-time GUI
		# authorization dialog (your login password). That is not sudo; it is
		# macOS asking to trust this local cert for code signing.
		echo "  cert: macOS will ask you to authorize trusting the certificate..."
		/usr/bin/security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"
	fi
fi

# --- 2. Compile the applet ---------------------------------------------------
echo "  build: osacompile -> $APP"
$SUDO rm -rf "$APP"
$SUDO /usr/bin/osacompile -o "$APP" "$SRC"

# Give the applet a stable identity/name BEFORE signing (codesign seals it).
PLIST="$APP/Contents/Info.plist"
PB=/usr/libexec/PlistBuddy
$SUDO "$PB" -c "Set :CFBundleIdentifier com.github.gatherwindows" "$PLIST" 2>/dev/null ||
	$SUDO "$PB" -c "Add :CFBundleIdentifier string com.github.gatherwindows" "$PLIST"
$SUDO "$PB" -c "Set :CFBundleName GatherWindows" "$PLIST" 2>/dev/null ||
	$SUDO "$PB" -c "Add :CFBundleName string GatherWindows" "$PLIST"

# --- 3. Sign with the trusted self-signed identity (NOT ad-hoc) --------------
echo "  sign: codesign with '$CERT_CN'"
$SUDO /usr/bin/codesign --force --deep --sign "$CERT_CN" --keychain "$KEYCHAIN" "$APP"
$SUDO /usr/bin/codesign --verify --strict "$APP"
if $SUDO /usr/bin/codesign -dv "$APP" 2>&1 | grep -q 'Signature=adhoc'; then
	echo "ERROR: applet is still ad-hoc signed; Accessibility will not stick." >&2
	exit 1
fi

# Register with LaunchServices so `open -a GatherWindows` and the Shortcut find it.
/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister -f "$APP" 2>/dev/null || true

cat <<EOF

Done. GatherWindows is installed at:
  $APP

Next steps (one-time):
  1. Grant Accessibility to "GatherWindows":
       System Settings > Privacy & Security > Accessibility > +  ->  $APP
       If the + dialog doesn't show the app, press Shift-Cmd-G in the picker,
       paste the path above, and hit Return to select it directly.
  2. Test it:
       open -a GatherWindows
       tail -n1 ~/Library/Logs/gather-windows.log   # expect axEnabled=true
  3. (Optional) Install the Apple Shortcut to trigger it by hotkey or on
     display-disconnect:
       open "$SCRIPT_DIR/shortcut/Gather Windows.shortcut"

If the Accessibility grant refuses to stick in user mode, re-run with --system.
EOF
