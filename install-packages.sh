#!/bin/bash
# ═══════════════════════════════════════════════════════════════
# UBUNTU 22.04 — PACKAGE INSTALLER (requires sudo)
# Run once in a real terminal: sudo bash install-packages.sh
# ═══════════════════════════════════════════════════════════════

if [ "$EUID" -ne 0 ]; then
    echo "Run with: sudo bash install-packages.sh"
    exit 1
fi

echo ""
echo "╔══════════════════════════════════════════════╗"
echo "║   PACKAGE INSTALLER (sudo required)          ║"
echo "╚══════════════════════════════════════════════╝"
echo ""

ok()   { echo "  [OK]   $*"; }
fail() { echo "  [FAIL] $*"; }
info() { echo "  [INFO] $*"; }

apt_safe() {
    apt install -y "$@" || fail "apt install: $*"
}

# ── System update ────────────────────────────────────────────────
echo "── System update ──"
apt update -qq || fail "apt update"
# Upgrade only security patches to avoid unexpected breakage
apt upgrade -y --only-upgrade 2>/dev/null || apt upgrade -y || fail "apt upgrade"

# ── Essential tools ──────────────────────────────────────────────
echo "── Essential tools ──"
apt_safe curl wget git htop neofetch \
    gnome-tweaks gnome-shell-extensions gnome-themes-extra \
    dconf-editor fuse3 xdotool wmctrl xclip xdg-utils \
    flameshot

# ── Python 3.12 ──────────────────────────────────────────────────
echo "── Python 3.12 ──"
if ! command -v python3.12 &>/dev/null; then
    add-apt-repository -y ppa:deadsnakes/ppa || fail "deadsnakes PPA"
    apt update -qq
fi
apt_safe python3.12 python3.12-dev python3.12-venv python3.12-tk
update-alternatives --install /usr/bin/python  python  /usr/bin/python3.12 2 2>/dev/null || true
update-alternatives --install /usr/bin/python3 python3 /usr/bin/python3.12 2 2>/dev/null || true

# ── VS Code ───────────────────────────────────────────────────────
echo "── VS Code ──"
if ! command -v code &>/dev/null; then
    wget -qO /tmp/ms.gpg https://packages.microsoft.com/keys/microsoft.asc
    gpg --dearmor < /tmp/ms.gpg > /etc/apt/trusted.gpg.d/packages.microsoft.gpg
    rm -f /tmp/ms.gpg
    echo "deb [arch=amd64,arm64,armhf signed-by=/etc/apt/trusted.gpg.d/packages.microsoft.gpg] https://packages.microsoft.com/repos/code stable main" \
        > /etc/apt/sources.list.d/vscode.list
    apt update -qq && apt_safe code
fi

# ── ONLYOFFICE (Word / Excel / PowerPoint) ───────────────────────
echo "── ONLYOFFICE ──"
if ! command -v desktopeditors &>/dev/null; then
    mkdir -p /usr/share/keyrings
    gpg --no-default-keyring \
        --keyring /usr/share/keyrings/onlyoffice.gpg \
        --keyserver hkp://keyserver.ubuntu.com:80 \
        --recv-keys CB2DE8E5 2>/dev/null || fail "ONLYOFFICE GPG key (keyserver may be down)"
    echo 'deb [signed-by=/usr/share/keyrings/onlyoffice.gpg] https://download.onlyoffice.com/repo/debian squeeze main' \
        > /etc/apt/sources.list.d/onlyoffice.list
    apt update -qq && apt_safe onlyoffice-desktopeditors || fail "ONLYOFFICE install"
fi

# ── Clipboard — CopyQ ────────────────────────────────────────────
echo "── CopyQ (clipboard) ──"
apt_safe copyq

# ── Touchegg (gestures) ──────────────────────────────────────────
echo "── Touchegg (gestures) ──"
if ! command -v touchegg &>/dev/null; then
    add-apt-repository -y ppa:touchegg/stable 2>/dev/null || fail "touchegg PPA"
    apt update -qq
fi
apt_safe touchegg

# ── Battery — TLP ────────────────────────────────────────────────
echo "── TLP (battery) ──"
apt_safe tlp tlp-rdw
systemctl disable power-profiles-daemon 2>/dev/null || true
systemctl mask    power-profiles-daemon 2>/dev/null || true
systemctl enable  tlp 2>/dev/null || fail "enable tlp"
systemctl start   tlp 2>/dev/null || fail "start tlp"

# ── System tuning ────────────────────────────────────────────────
echo "── System tuning ──"
sysctl -w vm.swappiness=10 vm.vfs_cache_pressure=50
printf "vm.swappiness=10\nvm.vfs_cache_pressure=50\n" > /etc/sysctl.d/99-performance.conf
systemctl enable fstrim.timer 2>/dev/null || true

# ── Cleanup ──────────────────────────────────────────────────────
apt autoremove -y && apt clean
fstrim -v / 2>/dev/null | head -2 || true

echo ""
echo "╔══════════════════════════════════════════════╗"
echo "║  Package installation complete!              ║"
echo "╚══════════════════════════════════════════════╝"
echo ""
echo "Next step — run as your user (not sudo):"
echo "  bash /home/jimspal0/python/ubuntu_environment/install-all.sh"
echo ""
echo "Then configure Google Drive (optional):"
echo "  rclone config   (name it 'gdrive', choose Google Drive)"
echo "  systemctl --user enable --now rclone-gdrive.service"
echo ""
echo "Reboot when done: sudo reboot"
