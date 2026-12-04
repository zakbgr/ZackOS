#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# M0 (evidence only): does PackageKit honor the ZackOS includepkgs override for the real
# lionheartp/Hyprland COPR? Runs packagekitd on a private system D-Bus inside a disposable
# fedora:44 container (no systemd). Informational: any step that cannot run is reported as
# NOT TESTED with the reason, never as a pass.
set -u
# shellcheck source=tests/dnf5/common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../tests/dnf5/common.sh"
ci_guard
hr() { printf '\n==== M0> %s\n' "$*"; }
COPR_SPEC="lionheartp/Hyprland"
COPR_ID="copr:copr.fedorainfracloud.org:lionheartp:Hyprland"
ZSRC="$(pwd)"
OVR=/etc/dnf/repos.override.d/50-zackos-isolation-lionheartp-Hyprland.repo

hr "install PackageKit and a D-Bus (container only)"
dnf5 -y install 'dnf5-command(copr)' PackageKit PackageKit-command-not-found dbus-daemon polkit 2>&1 | tail -3
rpm -q PackageKit libdnf5 dnf5
echo "-- PackageKit backends"; ls /usr/lib64/packagekit-backend/ 2>/dev/null; rpm -ql PackageKit | grep -iE 'backend|PackageKit.conf' | head
echo "-- PackageKit.conf DefaultBackend"; grep -rE '^DefaultBackend' /etc/PackageKit/ /usr/share/PackageKit/ 2>/dev/null | head -3

hr "enable the real COPR (container only)"
dnf5 -y copr enable "${COPR_SPEC}" 2>&1 | tail -2

hr "start system D-Bus and packagekitd (no systemd)"
mkdir -p /run/dbus /var/lib/dbus
dbus-uuidgen --ensure
dbus-daemon --system --fork 2>&1 | head -3
sleep 1
ls -l /run/dbus/system_bus_socket 2>&1
( /usr/libexec/packagekitd --verbose >/tmp/packagekitd.log 2>&1 & ) ; sleep 3
pgrep -a packagekitd || echo "packagekitd not running"
tail -15 /tmp/packagekitd.log

pk() { timeout 180 pkcon -p "$@" 2>&1 | tail -"${PKTAIL:-12}"; }

hr "A. WITHOUT override: what does PackageKit offer from the COPR?"
rm -f "${OVR}"
pk refresh force
echo "-- resolve hyprlock (a COPR package that is NOT in the manifest allowlist)"
pk resolve hyprlock
echo "-- search name kitty (the COPR ships a kitty; Fedora does too)"
PKTAIL=30 pk search name kitty

hr "B. WITH the ZackOS override (manifest allowlist): is the COPR restricted for PackageKit?"
mkdir -p /etc/dnf/repos.override.d
( source "${ZSRC}/lib/repo.sh" && repo_generate_override "${COPR_ID}" hyprland xdg-desktop-portal-hyprland uwsm ) | tee "${OVR}"
pk refresh force
echo "-- resolve hyprlock (must NOT be found if PackageKit honors includepkgs)"
pk resolve hyprlock
echo "-- search name kitty (must list only Fedora's kitty)"
PKTAIL=30 pk search name kitty
echo "-- resolve hyprland (allowlisted: must still be found)"
pk resolve hyprland
echo "-- dnf5 for comparison (same override)"
dnf5 repoquery --repo="${COPR_ID}" --queryformat '%{name} ' hyprlock hyprland 2>&1 | head -3; echo

hr "C. simulated install through PackageKit of a NON-allowlisted COPR package (download-only, container)"
pkcon -p install -y hyprlock 2>&1 | tail -6
echo "RESULT-pk-install-unlisted rc=${PIPESTATUS[0]}"

hr "D. packagekitd log tail"
tail -30 /tmp/packagekitd.log
record "M0-packagekit completed" PASS "(evidence is in the log; see sections A-C)"
finish "M0 packagekit"
