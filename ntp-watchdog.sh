#!/bin/sh
# =============================================================================
# ntp-watchdog — Robust NTP sync for kernel 3.4 (Allwinner H3)
# Version: 1.0
# Copyright (C) 2026 Pedro Rigolin
# License: GPL-2.0-or-later (see LICENSE)
#
# Installation:
#   cp ntp-watchdog.sh /usr/local/bin/ntp-watchdog
#   chmod 755 /usr/local/bin/ntp-watchdog
# =============================================================================

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------
NTP_SERVERS="
200.160.7.186
200.189.40.8
201.49.148.135
"
# pool.ntp.br IPs (a.st1, b.st1, c.st1) — update if needed
# See: https://ntp.br/

NTPDATE_BIN="/usr/sbin/ntpdate"
FAKEHWCLOCK_BIN="/usr/sbin/fake-hwclock"
LOG_TAG="ntp-watchdog"
INTERVAL=20        # seconds between connectivity checks
RETRY_MAX=3        # ntpdate attempts per offline->online transition
RETRY_DELAY=5      # seconds between retries
RESYNC_INTERVAL=21600   # seconds between periodic re-syncs while online (6h)
FAIL_RETRY_INTERVAL=300 # seconds before retrying after a failed sync (online)

# ---------------------------------------------------------------------------
# Helper functions
# ---------------------------------------------------------------------------
log() {
    echo "[$LOG_TAG] $1" >&2
}

# Monotonic seconds since boot (unaffected by ntpdate clock jumps)
uptime_s() {
    cut -d. -f1 /proc/uptime
}

# Returns 0 if any NTP server responds to ping; echoes the responsive IP
check_connectivity() {
    for ip in $NTP_SERVERS; do
        if ping -c 1 -W 2 "$ip" > /dev/null 2>&1; then
            # Return the IP that responded for direct use in sync_time
            echo "$ip"
            return 0
        fi
    done
    return 1
}

# Runs ntpdate with retries; returns 0 on success
sync_time() {
    _live_ip="$1"
    _attempt=0

    # Prioritise the already-responsive IP; fall back to full list (deduplicated)
    _targets="$_live_ip"
    for _s in $NTP_SERVERS; do
        case " $_targets " in
            *" $_s "*) ;;
            *) _targets="$_targets $_s" ;;
        esac
    done

    while [ "$_attempt" -lt "$RETRY_MAX" ]; do
        _attempt=$((_attempt + 1))
        log "Sync attempt $_attempt/$RETRY_MAX"

        for _ip in $_targets; do
            if $NTPDATE_BIN -u "$_ip" > /dev/null 2>&1; then
                _tz=$(cat /etc/timezone 2>/dev/null || echo "UTC")
                log "Time synced via $_ip | TZ: $_tz | $(date)"
                # Persist to fake-hwclock so the correct time survives reboot
                if [ -x "$FAKEHWCLOCK_BIN" ]; then
                    if $FAKEHWCLOCK_BIN save; then
                        log "fake-hwclock saved"
                    else
                        log "WARNING: fake-hwclock save failed"
                    fi
                fi
                return 0
            fi
        done

        log "Attempt $_attempt failed; waiting ${RETRY_DELAY}s"
        sleep "$RETRY_DELAY"
    done

    log "ERROR: all $RETRY_MAX attempts failed"
    return 1
}

# ---------------------------------------------------------------------------
# Main loop
# ---------------------------------------------------------------------------
log "Service started (PID $$) | interval=${INTERVAL}s | retries=$RETRY_MAX"

# Treat initial state as offline to force sync on first successful ping
PREV_STATE="offline"
LAST_OK=""        # uptime of last successful sync (empty = never)
LAST_ATTEMPT=0    # uptime of last sync attempt

while true; do
    LIVE_IP=$(check_connectivity)
    if [ -n "$LIVE_IP" ]; then
        CUR_STATE="online"
    else
        CUR_STATE="offline"
    fi

    # Log state changes only (avoids log spam during steady state)
    if [ "$PREV_STATE" != "$CUR_STATE" ]; then
        log "Network state: $CUR_STATE"
    fi

    if [ "$CUR_STATE" = "online" ]; then
        NOW=$(uptime_s)
        REASON=""
        if [ "$PREV_STATE" = "offline" ]; then
            REASON="transition offline -> online"
        elif [ -z "$LAST_OK" ]; then
            # Never synced yet: retry after a failed attempt
            [ $((NOW - LAST_ATTEMPT)) -ge "$FAIL_RETRY_INTERVAL" ] && \
                REASON="retry after failed sync"
        elif [ $((NOW - LAST_OK)) -ge "$RESYNC_INTERVAL" ]; then
            REASON="periodic re-sync"
        fi

        if [ -n "$REASON" ]; then
            log "Sync trigger: $REASON (responded: $LIVE_IP)"
            LAST_ATTEMPT=$NOW
            if sync_time "$LIVE_IP"; then
                LAST_OK=$(uptime_s)
            else
                # Failed: force retry after FAIL_RETRY_INTERVAL
                LAST_OK=""
            fi
        fi
    fi

    PREV_STATE="$CUR_STATE"
    sleep "$INTERVAL"
done
