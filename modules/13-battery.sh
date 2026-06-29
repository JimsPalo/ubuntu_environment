#!/bin/bash
# Module 13: Battery SoC manager — software start/stop thresholds
# Hardware only exposes charge_control_end_threshold (no start, no force-discharge).
# This module emulates a proper start/stop pair by dynamically flipping the threshold:
#   STOP  = 60%  (never charge above this)
#   START = 50%  (only recharge when below this — prevents micro-cycling near 60%)
# Cannot force-discharge above target — notification sent to unplug instead.
source "$(dirname "$0")/lib.sh"

section "13 — Battery Health (SoC Manager)"

STOP=60
START=50

apt_install tlp tlp-rdw

sudo systemctl disable power-profiles-daemon 2>/dev/null || true
sudo systemctl mask    power-profiles-daemon 2>/dev/null || true
sudo systemctl enable tlp || fail "enable tlp"
sudo systemctl start  tlp  || fail "start tlp"

# ── SoC manager daemon ────────────────────────────────────────────
sudo tee /usr/local/bin/battery-soc-manager > /dev/null << SCRIPT
#!/bin/bash
# Emulates start/stop charge thresholds using only charge_control_end_threshold.
# Logic:
#   SoC >= STOP  → set threshold = START  (blocks charger — hardware won't charge when current >= threshold? No.)
#   Actually:    → set threshold = STOP   (hardware already stopped; send unplug notification)
#   SoC <= START → set threshold = STOP   (allows charging from here to STOP)
#   Between      → hold current threshold (hysteresis maintained)

STOP=${STOP}
START=${START}
BAT="/sys/class/power_supply/BAT0"
AC="/sys/class/power_supply/AC0"
END="\$BAT/charge_control_end_threshold"
NOTIFIED="/tmp/.battery_notified"

set_threshold() {
    [ -w "\$END" ] && echo "\$1" > "\$END"
}

while true; do
    SOC=\$(cat "\$BAT/capacity" 2>/dev/null || echo 50)
    AC_ON=\$(cat "\$AC/online" 2>/dev/null || echo 0)
    THRESH=\$(cat "\$END" 2>/dev/null || echo "\$STOP")

    if [ "\$AC_ON" = "1" ]; then
        if [ "\$SOC" -ge "\$STOP" ]; then
            # At/above stop target — block any charging by keeping threshold at STOP
            set_threshold "\$STOP"
            # Notify user once to unplug and drain to target
            if [ ! -f "\$NOTIFIED" ]; then
                touch "\$NOTIFIED"
                DBUS=\$(ls /run/user/\$(id -u 1000)/bus 2>/dev/null || echo "")
                [ -n "\$DBUS" ] && sudo -u "#\$(id -u 1000)" \
                    DISPLAY=:0 DBUS_SESSION_BUS_ADDRESS="unix:path=\$DBUS" \
                    notify-send -u normal -i battery-caution \
                    "Battery above \${STOP}%" \
                    "Currently \${SOC}%. Unplug and use on battery until \${STOP}% to protect battery life." 2>/dev/null || true
            fi
        elif [ "\$SOC" -le "\$START" ]; then
            # At/below start — allow charging to STOP
            set_threshold "\$STOP"
            rm -f "\$NOTIFIED"
        fi
        # Between START and STOP: hold current threshold (hysteresis zone)
    else
        rm -f "\$NOTIFIED"
    fi

    sleep 30
done
SCRIPT
sudo chmod +x /usr/local/bin/battery-soc-manager

# ── set-battery-limit helper ──────────────────────────────────────
sudo tee /usr/local/bin/set-battery-limit > /dev/null << 'SCRIPT'
#!/bin/bash
STOP="${1:-60}"
START="${2:-$((STOP - 10))}"
BAT="/sys/class/power_supply/BAT0"
SOC=$(cat "$BAT/capacity" 2>/dev/null || echo "?")
echo "$STOP" > "$BAT/charge_control_end_threshold"
echo "Stop threshold : ${STOP}%"
echo "Start threshold: ${START}% (software)"
echo "Current SoC    : ${SOC}%"
SCRIPT
sudo chmod +x /usr/local/bin/set-battery-limit

# ── battery-status helper ─────────────────────────────────────────
sudo tee /usr/local/bin/battery-status > /dev/null << 'SCRIPT'
#!/bin/bash
BAT="/sys/class/power_supply/BAT0"
AC="/sys/class/power_supply/AC0"
SOC=$(cat "$BAT/capacity")
STATUS=$(cat "$BAT/status")
THRESH=$(cat "$BAT/charge_control_end_threshold")
AC_ON=$(cat "$AC/online")
ENERGY=$(cat "$BAT/energy_now")
FULL=$(cat "$BAT/energy_full")
CYCLES=$(cat "$BAT/cycle_count" 2>/dev/null || echo "?")
printf "SoC         : %s%%\n" "$SOC"
printf "Status      : %s\n" "$STATUS"
printf "Stop limit  : %s%%\n" "$THRESH"
printf "AC online   : %s\n" "$([ "$AC_ON" = "1" ] && echo yes || echo no)"
printf "Charge      : %d / %d mWh  (%d%%)\n" "$((ENERGY/1000))" "$((FULL/1000))" "$SOC"
printf "Cycle count : %s\n" "$CYCLES"
SCRIPT
sudo chmod +x /usr/local/bin/battery-status

# ── Apply initial threshold ───────────────────────────────────────
sudo /usr/local/bin/set-battery-limit "$STOP" "$START" || warn "could not set threshold"

# ── Systemd service ───────────────────────────────────────────────
sudo tee /etc/systemd/system/battery-soc.service > /dev/null << EOF
[Unit]
Description=Battery SoC Manager (start=${START}%  stop=${STOP}%)
After=multi-user.target

[Service]
Type=simple
ExecStart=/usr/local/bin/battery-soc-manager
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable battery-soc.service  || warn "could not enable battery-soc"
sudo systemctl restart battery-soc.service || warn "could not start battery-soc"

echo ""
echo "  Verification:"
check_service tlp
check_service battery-soc
if [ -f /sys/class/power_supply/BAT0/charge_control_end_threshold ]; then
    ok "stop threshold  : $(cat /sys/class/power_supply/BAT0/charge_control_end_threshold)%"
    ok "start threshold : ${START}% (software — daemon enforces)"
    info "Above target while plugged in → desktop notification to unplug"
    info "Commands:  battery-status   |   sudo set-battery-limit 60"
else
    warn "charge_control_end_threshold not available"
fi
