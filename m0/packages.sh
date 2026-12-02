#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# M0 (Phase 5 verification, read-only evidence): package metadata, sizes, dependency closure,
# Provides shadowing and includepkgs isolation against the REAL Fedora 44 repositories and the
# REAL lionheartp/Hyprland COPR, inside a disposable fedora:44 container only.
# Nothing here is ever run on a developer machine (ci_guard refuses).
set -u
# shellcheck source=tests/dnf5/common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../tests/dnf5/common.sh"
ci_guard

COPR_SPEC="lionheartp/Hyprland"
COPR_ID="copr:copr.fedorainfracloud.org:lionheartp:Hyprland"
PROTECTED="kitty zsh neovim fastfetch waybar rofi dolphin"
OUT=/tmp/m0-out
mkdir -p "${OUT}"
hr() { printf '\n==== M0> %s\n' "$*"; }
mib() { awk -v b="$1" 'BEGIN{printf "%.1f MiB", b/1048576}'; }

hr "tooling"
cat /etc/os-release | grep -E '^(NAME|VERSION)='
dnf5 --version | head -2
dnf5 -y install 'dnf5-command(copr)' >/dev/null 2>&1 && echo "copr plugin installed (container only)" || echo "copr plugin install FAILED"
echo "-- repoquery query tags"
dnf5 repoquery --querytags 2>&1 | tr '\n' ' ' | cut -c1-900; echo

# ---------------------------------------------------------------- A. Fedora candidates
hr "A. Fedora 44 candidate packages (Fedora repos only; no COPR enabled yet)"
CANDIDATES=(
  swayidle swaylock swaybg grim slurp wl-clipboard wf-recorder brightnessctl playerctl
  xdg-desktop-portal xdg-desktop-portal-gtk wireplumber pipewire-utils
  polkit polkit-gnome lxqt-policykit mate-polkit hyprpolkitagent
  mako rofi waybar kitty zsh neovim fastfetch
  lua lua-devel luajit NetworkManager-tui network-manager-applet
  xorg-x11-server-Xwayland qt6-qtwayland
  hyprland hyprlock hypridle hyprpaper uwsm swaylock-effects
)
printf '%s\t%s\t%s\t%s\t%s\n' name version repo download_bytes install_bytes
for p in "${CANDIDATES[@]}"; do
  line="$(dnf5 repoquery --available --latest-limit=1 --queryformat $'%{name}\t%{evr}\t%{repoid}\t%{download_size}\t%{install_size}\n' "${p}" 2>/dev/null | grep -P "^\Q${p}\E\t" | head -1)"
  if [[ -n "${line}" ]]; then printf '%s\n' "${line}"; else printf '%s\tMISSING-in-Fedora-44\t-\t-\t-\n' "${p}"; fi
done | tee "${OUT}/fedora-candidates.tsv"

# ---------------------------------------------------------------- B. Fedora-only transaction sizes
FEDORA_SET=(swayidle swaylock swaybg grim slurp wl-clipboard brightnessctl xdg-desktop-portal-gtk)
hr "B. Fedora-only transaction preview, default weak deps (--assumeno): ${FEDORA_SET[*]}"
dnf5 --assumeno install "${FEDORA_SET[@]}" 2>&1 | tee "${OUT}/fedora-set-preview.txt" | tail -60
OPT_SET=(wf-recorder playerctl mako)
hr "B2. Optional Fedora set preview: ${OPT_SET[*]}"
dnf5 --assumeno install "${OPT_SET[@]}" 2>&1 | tail -30

# ---------------------------------------------------------------- C. Enable the real COPR (container only)
hr "C. enable the real COPR in this disposable container and describe it"
dnf5 -y copr enable "${COPR_SPEC}" 2>&1 | tail -5
ls /etc/yum.repos.d/ | grep -i copr
dnf5 repolist --all 2>&1 | grep -iE 'copr|repo id' | head
echo "-- COPR project metadata (API)"
curl -s -m 30 "https://copr.fedorainfracloud.org/api_3/project?ownername=lionheartp&projectname=Hyprland" \
  | python3 -c "import sys,json; d=json.load(sys.stdin); print({k:d.get(k) for k in ('full_name','chroots','unlisted_on_hp','auto_prune','devel_mode')}); print('description:', (d.get('description') or '')[:300].replace('\n',' '))" 2>&1 | head -5

hr "C2. every package the COPR offers for Fedora 44 x86_64 (name, version)"
dnf5 repoquery --repo="${COPR_ID}" --latest-limit=1 --queryformat $'%{name}\t%{evr}\t%{arch}\n' 2>/dev/null | sort -u | tee "${OUT}/copr-packages.tsv" | head -120
echo "total COPR packages: $(wc -l <"${OUT}/copr-packages.tsv")"

hr "C3. Provides/Obsoletes/Conflicts shadowing: does any COPR package use a protected name?"
for n in ${PROTECTED}; do
  echo "-- protected name: ${n}"
  echo "   COPR package named ${n}:    $(dnf5 repoquery --repo="${COPR_ID}" --queryformat '%{name}-%{evr}\n' "${n}" 2>/dev/null | head -3 | tr '\n' ' ')"
  echo "   COPR packages that Provide ${n}: $(dnf5 repoquery --repo="${COPR_ID}" --whatprovides "${n}" --queryformat '%{name}-%{evr} ' 2>/dev/null | head -c 400)"
  echo "   COPR packages that Obsolete ${n}: $(dnf5 repoquery --repo="${COPR_ID}" --whatobsoletes "${n}" --queryformat '%{name}-%{evr} ' 2>/dev/null | head -c 400)"
  echo "   COPR packages that Conflict ${n}: $(dnf5 repoquery --repo="${COPR_ID}" --whatconflicts "${n}" --queryformat '%{name}-%{evr} ' 2>/dev/null | head -c 400)"
done
echo "-- any COPR package named *-git or kitty/waybar-like:"
grep -E -- '-git|^kitty|^waybar|^rofi|^zsh|^neovim|^fastfetch' "${OUT}/copr-packages.tsv" || echo "(none)"
echo "-- all Provides of the three allowlisted packages that match a protected name (should be empty):"
for p in hyprland xdg-desktop-portal-hyprland uwsm; do
  dnf5 repoquery --repo="${COPR_ID}" --provides "${p}" 2>/dev/null | grep -wE "$(echo ${PROTECTED} | tr ' ' '|')" | sed "s/^/   ${p}: /"
done
echo "(end shadowing check)"

# ---------------------------------------------------------------- D. versions and closure without override
hr "D. versions offered for the allowlisted packages (all builds visible)"
for p in hyprland xdg-desktop-portal-hyprland uwsm; do
  echo "-- ${p}"
  dnf5 repoquery --repo="${COPR_ID}" --queryformat $'%{name}\t%{evr}\t%{repoid}\n' "${p}" 2>/dev/null | sort -u | head
  echo "   in Fedora repos: $(dnf5 repoquery --repo=fedora --repo=updates --queryformat '%{name}-%{evr} ' "${p}" 2>/dev/null | head -c 200)"
done

hr "D2. dependency closure WITHOUT any override (--assumeno): hyprland + xdg-desktop-portal-hyprland"
dnf5 --assumeno install hyprland xdg-desktop-portal-hyprland 2>&1 | tee "${OUT}/closure-no-override.txt" | tail -120

# ---------------------------------------------------------------- E. includepkgs isolation with the real COPR
hr "E. includepkgs isolation against the real COPR"
ZSRC="$(pwd)"
gen_override() { ( source "${ZSRC}/lib/repo.sh" && repo_generate_override "${COPR_ID}" "$@" ); }
OVR=/etc/dnf/repos.override.d/50-zackos-isolation-lionheartp-Hyprland.repo
mkdir -p /etc/dnf/repos.override.d
echo "-- E1. the CURRENT manifest allowlist (hyprland, xdg-desktop-portal-hyprland, uwsm) as override"
gen_override hyprland xdg-desktop-portal-hyprland uwsm | tee "${OVR}"
dnf5 --assumeno install hyprland xdg-desktop-portal-hyprland 2>&1 | tee "${OUT}/closure-with-manifest-allowlist.txt" | tail -40
echo "RESULT-E1 rc=${PIPESTATUS[0]}"
echo "-- E1b. which COPR packages are still visible under that override?"
dnf5 repoquery --repo="${COPR_ID}" --latest-limit=1 --queryformat '%{name}\n' 2>/dev/null | sort -u | tr '\n' ' '; echo
echo "-- E1c. packages the dependency solver needs from the COPR that the manifest does NOT list:"
rm -f "${OVR}"
dnf5 --assumeno install hyprland xdg-desktop-portal-hyprland 2>&1 | grep -E "${COPR_ID}|copr" | awk '{print $1}' | sort -u > "${OUT}/needed-from-copr.txt"
cat "${OUT}/needed-from-copr.txt" | tr '\n' ' '; echo

if [[ -s "${OUT}/needed-from-copr.txt" ]]; then
  echo "-- E2. override with the COMPLETE closure allowlist (manifest + every COPR package the solver needs)"
  mapfile -t CLOSURE < <(cat "${OUT}/needed-from-copr.txt")
  gen_override hyprland xdg-desktop-portal-hyprland uwsm "${CLOSURE[@]}" | tee "${OVR}" | head -5
  dnf5 --assumeno install hyprland xdg-desktop-portal-hyprland 2>&1 | tail -25
  echo "RESULT-E2 rc=${PIPESTATUS[0]}"
  echo "-- E3. isolation: with that override, can a protected name or an unlisted COPR package still be installed from the COPR?"
  for n in kitty waybar zsh neovim; do
    echo "   ${n}: $(dnf5 --assumeno install --repo="${COPR_ID}" "${n}" 2>&1 | tail -3 | tr '\n' ' ')"
  done
  first_unlisted="$(grep -vxFf <(printf '%s\n' hyprland xdg-desktop-portal-hyprland uwsm "${CLOSURE[@]}") <(cut -f1 "${OUT}/copr-packages.tsv") | head -1)"
  echo "   unlisted COPR package '${first_unlisted}': $(dnf5 --assumeno install --repo="${COPR_ID}" "${first_unlisted}" 2>&1 | tail -3 | tr '\n' ' ')"
  rm -f "${OVR}"
fi

# ---------------------------------------------------------------- F. real install, exact sizes
hr "F. real install in this disposable container: exact installed size and package origins"
before_pkgs="$(rpm -qa | wc -l)"
before_bytes="$(rpm -qa --qf '%{size}\n' | awk '{s+=$1} END{print s+0}')"
before_root="$(df -B1 --output=used / | tail -1 | tr -d ' ')"
dnf5 -y install hyprland xdg-desktop-portal-hyprland 2>&1 | tail -15
after_pkgs="$(rpm -qa | wc -l)"
after_bytes="$(rpm -qa --qf '%{size}\n' | awk '{s+=$1} END{print s+0}')"
after_root="$(df -B1 --output=used / | tail -1 | tr -d ' ')"
echo "RESULT-F packages added: $((after_pkgs-before_pkgs))"
echo "RESULT-F installed bytes (rpm sizes): $((after_bytes-before_bytes)) = $(mib $((after_bytes-before_bytes)))"
echo "RESULT-F filesystem used delta (df): $((after_root-before_root)) = $(mib $((after_root-before_root)))"
echo "-- installed packages added, by origin (from_repo), with installed sizes"
dnf5 repoquery --installed --queryformat $'%{name}\t%{evr}\t%{from_repo}\t%{install_size}\n' 2>/dev/null | sort > "${OUT}/installed-after.tsv"
grep -i copr "${OUT}/installed-after.tsv" | tee "${OUT}/installed-from-copr.tsv"
echo "RESULT-F COPR-sourced packages: $(wc -l <"${OUT}/installed-from-copr.tsv"), installed bytes: $(awk -F'\t' '{s+=$4} END{print s+0}' "${OUT}/installed-from-copr.tsv")"
echo "-- audit: protected packages from a COPR (must be none)"
for n in ${PROTECTED}; do grep -P "^${n}\t" "${OUT}/installed-after.tsv" | grep -i copr; done; echo "(end)"
echo "-- files the packages place outside \$HOME: session files"
rpm -ql hyprland xdg-desktop-portal-hyprland | grep -E 'wayland-sessions|xsessions|systemd|dbus-1|portals' | head -20
echo "-- Requires of hyprland that are COPR packages (first level)"
rpm -q --requires hyprland | sort -u | head -60

hr "G. summary files"
cp -r "${OUT}" "${GITHUB_WORKSPACE:-/tmp}/m0-out-packages" 2>/dev/null || true
record "M0-packages completed" PASS "(evidence is in the log; see RESULT-* lines)"
finish "M0 packages"
