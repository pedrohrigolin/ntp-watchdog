#!/bin/sh
# ntp-watchdog installer
# Run as root: sh install.sh

set -e

SCRIPT_SRC="$(dirname "$0")/ntp-watchdog.sh"
UNIT_SRC="$(dirname "$0")/ntp-watchdog.service"
SCRIPT_DEST="/usr/local/bin/ntp-watchdog"
UNIT_DEST="/etc/systemd/system/ntp-watchdog.service"

# ---------------------------------------------------------------------------
# Root check
# ---------------------------------------------------------------------------
if [ "$(id -u)" -ne 0 ]; then
    echo "Error: must be run as root." >&2
    exit 1
fi

# ---------------------------------------------------------------------------
# Source files check
# ---------------------------------------------------------------------------
echo "==> Checking source files..."
MISSING=""
[ -f "$SCRIPT_SRC" ] || MISSING="$MISSING\n  $SCRIPT_SRC"
[ -f "$UNIT_SRC" ]   || MISSING="$MISSING\n  $UNIT_SRC"
if [ -n "$MISSING" ]; then
    printf "Error: missing files:%b\n" "$MISSING" >&2
    echo "Make sure install.sh is in the same directory as the other files." >&2
    exit 1
fi
echo "    OK"

# ---------------------------------------------------------------------------
# Dependencies
# ---------------------------------------------------------------------------
echo "==> Checking dependencies..."

# apt is required for installation
if ! command -v apt-get > /dev/null 2>&1; then
    echo "Error: apt-get not found. This installer requires a Debian/Ubuntu-based system." >&2
    exit 1
fi

# systemd is required
if ! command -v systemctl > /dev/null 2>&1; then
    echo "Error: systemctl not found. systemd is required." >&2
    exit 1
fi

PKGS_NEEDED=""

if ! command -v ntpdate > /dev/null 2>&1; then
    echo "    ntpdate: not found — will install"
    PKGS_NEEDED="$PKGS_NEEDED ntpdate"
else
    echo "    ntpdate: OK ($(command -v ntpdate))"
fi

if ! command -v fake-hwclock > /dev/null 2>&1; then
    echo "    fake-hwclock: not found — will install"
    PKGS_NEEDED="$PKGS_NEEDED fake-hwclock"
else
    echo "    fake-hwclock: OK ($(command -v fake-hwclock))"
fi

if ! command -v ping > /dev/null 2>&1; then
    echo "    ping (iputils-ping): not found — will install"
    PKGS_NEEDED="$PKGS_NEEDED iputils-ping"
else
    echo "    ping: OK ($(command -v ping))"
fi

if [ -n "$PKGS_NEEDED" ]; then
    echo "==> Installing missing packages:$PKGS_NEEDED"
    # Update may produce warnings/errors from dead repos (common on old kernels)
    # — ignore update failures and attempt install regardless
    apt-get update -qq 2>/dev/null || true
    # shellcheck disable=SC2086
    if ! apt-get install -y $PKGS_NEEDED; then
        echo ""
        echo "Error: failed to install:$PKGS_NEEDED" >&2
        echo "Try manually: apt-get install$PKGS_NEEDED" >&2
        echo "Then re-run this installer." >&2
        exit 1
    fi
    echo "    Done"
fi

# Final sanity check — abort if a critical binary is still missing after install
for bin in ntpdate ping; do
    if ! command -v "$bin" > /dev/null 2>&1; then
        echo "Error: $bin still not found after installation attempt. Aborting." >&2
        exit 1
    fi
done

# The watchdog script uses fixed paths (Debian/Armbian layout) — verify them
for bin in /usr/sbin/ntpdate /usr/sbin/fake-hwclock; do
    if [ ! -x "$bin" ]; then
        echo "Warning: $bin not found or not executable." >&2
        echo "         ntp-watchdog.sh expects this path (see NTPDATE_BIN / FAKEHWCLOCK_BIN)." >&2
    fi
done

# ---------------------------------------------------------------------------
# Install files
# ---------------------------------------------------------------------------
echo "==> Copying script..."
cp "$SCRIPT_SRC" "$SCRIPT_DEST"
chmod 755 "$SCRIPT_DEST"

echo "==> Installing unit file..."
cp "$UNIT_SRC" "$UNIT_DEST"
chmod 644 "$UNIT_DEST"

# ---------------------------------------------------------------------------
# Disable conflicting service
# ---------------------------------------------------------------------------
echo "==> Disabling systemd-timesyncd (conflicts with ntpdate on kernel 3.4)..."
systemctl stop systemd-timesyncd 2>/dev/null || true
systemctl disable systemd-timesyncd 2>/dev/null || true

# ---------------------------------------------------------------------------
# Enable and start
# ---------------------------------------------------------------------------
echo "==> Reloading systemd and enabling service..."
systemctl daemon-reload
systemctl enable ntp-watchdog
# restart (not start) so a re-install/update picks up the new script
systemctl restart ntp-watchdog

# ---------------------------------------------------------------------------
# Final status
# ---------------------------------------------------------------------------
echo ""
echo "==> Verifying service..."
sleep 2
if systemctl is-active --quiet ntp-watchdog; then
    echo "    ntp-watchdog is running."
else
    echo "    Warning: service does not appear to be running. Check with:" >&2
    echo "    journalctl -u ntp-watchdog -f" >&2
fi

echo ""
echo "Installation complete."
echo ""
echo "Useful commands:"
echo "  systemctl status ntp-watchdog"
echo "  journalctl -u ntp-watchdog -f"
echo "  systemctl stop ntp-watchdog"
echo "  systemctl disable ntp-watchdog"
