#!/bin/sh
# Install, remove or show the launchd agent that starts tachd at login.
#
#   launchd/install.sh            build tachd, install (or reinstall) it and start the agent
#   launchd/install.sh uninstall  stop and remove the agent and tachd
#   launchd/install.sh status     show whether the agent runs
set -eu

LABEL=com.peterichardson.tach-sender
TACH_DIR=$(cd "$(dirname "$0")/.." && pwd)
TEMPLATE="$TACH_DIR/launchd/$LABEL.plist.in"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
BIN_DIR="$HOME/Library/Application Support/Tach"
LOG="$HOME/Library/Logs/tachd.log"
DOMAIN="gui/$(id -u)"

stop_agent() {
    launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
    # bootout returns before the job is fully gone; bootstrap fails until it is.
    tries=50
    while launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; do
        tries=$((tries - 1))
        if [ "$tries" -eq 0 ]; then
            echo "The agent did not stop in 10 seconds." >&2
            exit 1
        fi
        sleep 0.2
    done
}

case "${1:-install}" in
install)
    make -C "$TACH_DIR/mac" daemon
    mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs" "$BIN_DIR"
    # Check the new plist before it replaces the installed one.
    NEW_PLIST=$(mktemp)
    trap 'rm -f "$NEW_PLIST"' EXIT
    sed -e "s|__HOME__|$HOME|g" "$TEMPLATE" > "$NEW_PLIST"
    plutil -lint "$NEW_PLIST" >/dev/null
    stop_agent
    install -m 755 "$TACH_DIR/mac/build/tachd" "$BIN_DIR/tachd"
    install -m 644 "$NEW_PLIST" "$PLIST"
    launchctl bootstrap "$DOMAIN" "$PLIST"
    echo "Installed $BIN_DIR/tachd"
    echo "Log: $LOG"
    ;;
uninstall)
    stop_agent
    rm -f "$PLIST" "$BIN_DIR/tachd"
    echo "Removed $LABEL"
    ;;
status)
    tab=$(printf '\t')
    if launchctl print "$DOMAIN/$LABEL" 2>/dev/null | grep -E "^${tab}(state|pid|last exit code) ="; then
        :
    else
        echo "$LABEL is not loaded"
    fi
    ;;
*)
    echo "usage: $0 [install|uninstall|status]" >&2
    exit 2
    ;;
esac
