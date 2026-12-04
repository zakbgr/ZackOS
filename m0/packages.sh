#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# M0 (Phase 5 verification, evidence only), run 2: package metadata, sizes against a Fedora
# Workstation baseline, strict and weak dependency closure, Provides shadowing and includepkgs
# isolation against the REAL Fedora 44 repositories and the REAL lionheartp/Hyprland COPR,
# inside a disposable fedora:44 container only. ci_guard refuses anything else.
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
rpm_bytes() { rpm -qa --qf '%{size}\n' | awk '{s+=$1} END{print s+0}'; }
root_used() { df -B1 --output=used / | tail -1 | tr -d ' '; }

# plan_table <file>: parse a dnf5 --assumeno transaction into "section|name|evr|repo|size"
plan_table() {
  awk '
    /^(Installing|Upgrading|Replacing|Removing|Downgrading|Reinstalling)[^:]*:$/ { sec=$0; sub(/:$/,"",sec); next }
    /^Transaction Summary:/ { sec=""; next }
    sec != "" && NF >= 6 && $2 ~ /^(x86_64|noarch|i686|aarch64)$/ {
      size=$5; for (i=6;i<=NF;i++) size=size" "$i
      print sec "|" $1 "|" $3 "|" $4 "|" size
    }' "$1"
}

hr "tooling"
grep -E '^(NAME|VERSION)=' /etc/os-release
dnf5 --version | head -2
dnf5 -y install 'dnf5-command(copr)' >/dev/null 2>&1 && echo "copr plugin installed (container only)"
echo "-- full repoquery tag list"; dnf5 repoquery --querytags 2>&1 | tr -s ' \n' ' '; echo
df -h / | tail -1

# ------------------------------------------------------------ 1. Workstation baseline
hr "1. Fedora Workstation baseline (what the T480s already has), so sizes are the DELTA"
b0_pk="$(rpm -qa | wc -l)"; b0_by="$(rpm_bytes)"
if dnf5 -y group install workstation-product-environment >/tmp/baseline.log 2>&1; then BASE="workstation-product-environment"; else
  tail -5 /tmp/baseline.log
  echo "environment install failed; falling back to core GNOME packages"
  dnf5 -y install gnome-shell gdm gnome-session-wayland-session nautilus gnome-control-center gnome-software PackageKit pipewire wireplumber xdg-desktop-portal-gnome >/tmp/baseline2.log 2>&1 && BASE="core-gnome-fallback" || { tail -5 /tmp/baseline2.log; BASE="none"; }
fi
b1_pk="$(rpm -qa | wc -l)"; b1_by="$(rpm_bytes)"
echo "RESULT-baseline kind=${BASE} packages=${b1_pk} (added ${b1_pk}-${b0_pk}) installed=$(mib "${b1_by}")"
df -h / | tail -1
echo "-- is each ZackOS-relevant Fedora package already in the baseline?"
for p in xdg-desktop-portal xdg-desktop-portal-gtk wireplumber pipewire polkit mesa-dri-drivers xorg-x11-server-Xwayland gdm gnome-shell qt6-qtwayland libinput; do printf '   %-28s %s\n' "${p}" "$(rpm -q --qf '%{version}-%{release}' "${p}" 2>/dev/null || echo 'not installed')"; done

# ------------------------------------------------------------ 2. Fedora candidates
hr "2. Fedora 44 candidate packages: version, size, repo (Fedora repos only; COPR not enabled yet)"
CANDIDATES=(
  swayidle swaylock swaybg grim slurp wl-clipboard wf-recorder brightnessctl playerctl
  xdg-desktop-portal xdg-desktop-portal-gtk wireplumber pipewire-utils
  polkit polkit-gnome lxqt-policykit mate-polkit hyprpolkitagent
  mako rofi waybar kitty zsh neovim fastfetch
  lua lua-devel luajit NetworkManager-tui network-manager-applet
  xorg-x11-server-Xwayland qt6-qtwayland
  hyprland hyprlock hypridle hyprpaper uwsm swaylock-effects hyprlauncher
)
echo "name|version|repo|download_bytes|install_bytes|installed_now"
for p in "${CANDIDATES[@]}"; do
  line=""
  for r in updates fedora; do
    line="$(dnf5 repoquery --available --repo="${r}" --latest-limit=1 --queryformat '%{name}|%{evr}|'"${r}"'|%{downloadsize}|%{installsize}\n' "${p}" 2>/dev/null | grep -E "^${p//+/\\+}\|" | head -1)"
    [[ -n "${line}" ]] && break
  done
  [[ -n "${line}" ]] || line="${p}|NOT-IN-FEDORA-44|-|-|-"
  echo "${line}|$(rpm -q "${p}" >/dev/null 2>&1 && echo yes || echo no)"
done | tee "${OUT}/fedora-candidates.txt"

# ------------------------------------------------------------ 3. Fedora-only transaction
FEDORA_SET=(swayidle swaylock swaybg grim slurp wl-clipboard brightnessctl xdg-desktop-portal-gtk)
hr "3. Fedora-only essentials on top of the baseline: ${FEDORA_SET[*]}"
dnf5 --assumeno install "${FEDORA_SET[@]}" >"${OUT}/fedora-set-plan.txt" 2>&1
grep -E 'Transaction Summary|Installing:|Upgrading|Total size|After this|Nothing to do' "${OUT}/fedora-set-plan.txt"
echo "-- what would be installed (section|name|evr|repo|size)"; plan_table "${OUT}/fedora-set-plan.txt" | cut -c1-140
OPT_SET=(wf-recorder playerctl mako)
hr "3b. Optional Fedora set on top of the baseline: ${OPT_SET[*]}"
dnf5 --assumeno install "${OPT_SET[@]}" >"${OUT}/fedora-opt-plan.txt" 2>&1
grep -E 'Transaction Summary|Installing:|Total size|After this|Nothing to do' "${OUT}/fedora-opt-plan.txt"
plan_table "${OUT}/fedora-opt-plan.txt" | cut -c1-140
hr "3c. real install of the Fedora essentials (container only): exact deltas"
p0="$(rpm -qa | wc -l)"; y0="$(rpm_bytes)"; u0="$(root_used)"
dnf5 -y install "${FEDORA_SET[@]}" >/tmp/fedora-install.log 2>&1; echo "rc=$?"
echo "RESULT-fedora-essentials packages added: $(( $(rpm -qa | wc -l) - p0 )); installed delta: $(mib $(( $(rpm_bytes) - y0 ))); df delta: $(mib $(( $(root_used) - u0 )))"

# ------------------------------------------------------------ 4. COPR facts
hr "4. enable the real COPR (container only) and describe it"
dnf5 -y copr enable "${COPR_SPEC}" 2>&1 | tail -2
dnf5 repolist --all 2>&1 | grep -iE 'copr'
curl -s -m 30 "https://copr.fedorainfracloud.org/api_3/project?ownername=lionheartp&projectname=Hyprland" \
  | python3 -c "import sys,json; d=json.load(sys.stdin); print('COPR project:', d.get('full_name'), '| last_modified:', d.get('last_modified'), '| auto_prune:', d.get('auto_prune'))" 2>&1 | head -3
dnf5 repoquery --repo="${COPR_ID}" --latest-limit=1 --queryformat '%{name}|%{evr}|%{arch}\n' 2>/dev/null | sort -u > "${OUT}/copr-packages.txt"
echo "COPR packages offered (latest of each name, all arches): $(wc -l <"${OUT}/copr-packages.txt")"
echo "-- excluding debuginfo/debugsource/devel:"
grep -vE '^[^|]*-(debuginfo|debugsource|devel|static)\|' "${OUT}/copr-packages.txt" | cut -d'|' -f1,2 | tr '\n' ' '; echo

hr "4b. Provides/Obsoletes/Conflicts shadowing of protected names (NO override in place)"
for n in ${PROTECTED}; do
  printf '%-9s named-in-COPR: %-24s provided-by: %s\n' "${n}" \
    "$(dnf5 repoquery --repo="${COPR_ID}" --latest-limit=1 --queryformat '%{name}-%{evr} ' "${n}" 2>/dev/null | head -c 120)" \
    "$(dnf5 repoquery --repo="${COPR_ID}" --latest-limit=1 --whatprovides "${n}" --queryformat '%{name} ' 2>/dev/null | head -c 160)"
  c="$(dnf5 repoquery --repo="${COPR_ID}" --latest-limit=1 --whatconflicts "${n}" --queryformat '%{name} ' 2>/dev/null | head -c 160)"
  o="$(dnf5 repoquery --repo="${COPR_ID}" --latest-limit=1 --whatobsoletes "${n}" --queryformat '%{name} ' 2>/dev/null | head -c 160)"
  [[ -n "${c}${o}" ]] && printf '          conflicts-with-it: %s obsoletes-it: %s\n' "${c}" "${o}"
done
echo "-- without an override, what does 'dnf5 install waybar' resolve to?"
dnf5 --assumeno install waybar 2>&1 | grep -E '^ waybar|Installing:' | head -3

# ------------------------------------------------------------ 5. closure
hr "5. dependency closure of hyprland + xdg-desktop-portal-hyprland, NO override"
echo "-- 5a. with default weak dependencies (what a plain 'dnf5 install -y' would do)"
dnf5 --assumeno install hyprland xdg-desktop-portal-hyprland >"${OUT}/closure-default.txt" 2>&1
grep -E 'Transaction Summary|Installing:|Total size|After this' "${OUT}/closure-default.txt"
plan_table "${OUT}/closure-default.txt" > "${OUT}/closure-default.tbl"
echo "   COPR-sourced packages (section|name|evr|repo|size):"; grep -F "|${COPR_ID}|" "${OUT}/closure-default.tbl" | cut -d'|' -f1-3,5
echo "-- 5b. STRICT closure only (weak dependencies off)"
dnf5 --assumeno --setopt=install_weak_deps=False install hyprland xdg-desktop-portal-hyprland >"${OUT}/closure-strict.txt" 2>&1
grep -E 'Transaction Summary|Installing:|Total size|After this' "${OUT}/closure-strict.txt"
plan_table "${OUT}/closure-strict.txt" > "${OUT}/closure-strict.tbl"
echo "   COPR-sourced packages in the strict closure:"; grep -F "|${COPR_ID}|" "${OUT}/closure-strict.tbl" | cut -d'|' -f1-3,5 | tee "${OUT}/strict-copr.txt"
echo "   count: $(wc -l <"${OUT}/strict-copr.txt")"
echo "-- 5c. COPR packages that are ONLY weak dependencies (must not be needed):"
comm -13 <(cut -d'|' -f2 "${OUT}/strict-copr.txt" | sort -u) <(grep -F "|${COPR_ID}|" "${OUT}/closure-default.tbl" | cut -d'|' -f2 | sort -u) | tr '\n' ' '; echo
echo "-- 5d. protected package names the DEFAULT closure would take from the COPR (isolation violation without an override):"
for n in ${PROTECTED}; do grep -F "|${COPR_ID}|" "${OUT}/closure-default.tbl" | cut -d'|' -f2 | grep -x "${n}"; done; echo "(end)"

# ------------------------------------------------------------ 6. isolation with real COPR
hr "6. includepkgs isolation with the real COPR"
ZSRC="$(pwd)"
OVR=/etc/dnf/repos.override.d/50-zackos-isolation-lionheartp-Hyprland.repo
mkdir -p /etc/dnf/repos.override.d
gen_override() { ( source "${ZSRC}/lib/repo.sh" && repo_generate_override "${COPR_ID}" "$@" ) ; }
echo "-- 6a. today's manifest allowlist (hyprland, xdg-desktop-portal-hyprland, uwsm)"
gen_override hyprland xdg-desktop-portal-hyprland uwsm > "${OVR}"; cat "${OVR}"
dnf5 --assumeno install hyprland xdg-desktop-portal-hyprland >"${OUT}/e6a.txt" 2>&1; echo "RESULT-6a rc=$?"
grep -E 'Problem|requires|nothing provides' "${OUT}/e6a.txt" | cut -c1-230 | head -12
mapfile -t CLOSURE < <(cut -d'|' -f2 "${OUT}/strict-copr.txt" | sort -u)
echo "-- 6b. complete STRICT closure allowlist: ${#CLOSURE[@]} packages"
gen_override "${CLOSURE[@]}" > "${OVR}"
cat "${OVR}" | cut -c1-400
echo "-- 6c. install preview with that override and default weak deps"
dnf5 --assumeno install hyprland xdg-desktop-portal-hyprland >"${OUT}/e6c.txt" 2>&1; echo "RESULT-6c rc=$?"
grep -E 'Problem|Transaction Summary|Installing:|Total size|After this' "${OUT}/e6c.txt"
plan_table "${OUT}/e6c.txt" > "${OUT}/e6c.tbl"
echo "   COPR-sourced packages now: $(grep -cF "|${COPR_ID}|" "${OUT}/e6c.tbl")"
echo "   kitty now comes from: $(grep -E '\|kitty\|' "${OUT}/e6c.tbl" | cut -d'|' -f4)"
echo "   COPR-sourced packages NOT in the allowlist (must be none):"
comm -13 <(printf '%s\n' "${CLOSURE[@]}" | sort -u) <(grep -F "|${COPR_ID}|" "${OUT}/e6c.tbl" | cut -d'|' -f2 | sort -u); echo "(end)"
echo "-- 6d. forbidden installs with the override"
for n in kitty waybar zsh hyprlock aquamarine-debuginfo hyprland-git; do
  printf '   %-22s %s\n' "${n}" "$(dnf5 --assumeno install --repo="${COPR_ID}" "${n}" 2>&1 | grep -E 'No match|nothing provides|Problem|Transaction Summary|Installing:' | head -2 | tr '\n' ' ')"
done
echo "-- 6e. shadowing with the override: what provides waybar / kitty now?"
for n in waybar kitty; do echo "   ${n}: $(dnf5 repoquery --latest-limit=1 --whatprovides "${n}" --queryformat '%{name}-%{evr}(%{from_repo}) ' 2>/dev/null | head -c 300)"; done
echo "   waybar via 'install': $(dnf5 --assumeno install waybar 2>&1 | grep -E '^ waybar' | head -2 | tr -s ' ' | tr '\n' ' ')"

# ------------------------------------------------------------ 7. real install with the override
hr "7. real install with the override (container only): exact sizes and origins"
p0="$(rpm -qa | wc -l)"; y0="$(rpm_bytes)"; u0="$(root_used)"
dnf5 -y install hyprland xdg-desktop-portal-hyprland >/tmp/hypr-install.log 2>&1; echo "rc=$?"
tail -3 /tmp/hypr-install.log
echo "RESULT-hyprland-install packages added: $(( $(rpm -qa | wc -l) - p0 )); installed delta (rpm): $(mib $(( $(rpm_bytes) - y0 ))); df delta: $(mib $(( $(root_used) - u0 )))"
dnf5 repoquery --installed --queryformat '%{name}|%{evr}|%{from_repo}|%{installsize}\n' 2>/dev/null | sort > "${OUT}/installed-after.txt"
grep -F "|${COPR_ID}|" "${OUT}/installed-after.txt" > "${OUT}/installed-from-copr.txt"
echo "RESULT-hyprland-install COPR-sourced installed packages: $(wc -l <"${OUT}/installed-from-copr.txt"), installed bytes: $(awk -F'|' '{s+=$4} END{print s+0}' "${OUT}/installed-from-copr.txt") ($(mib "$(awk -F'|' '{s+=$4} END{print s+0}' "${OUT}/installed-from-copr.txt")"))"
cut -d'|' -f1,2,4 "${OUT}/installed-from-copr.txt"
echo "-- repo audit with TODAY'S ZackOS code and manifest allowlist (libraries beyond the 3 listed should be flagged):"
( source "${ZSRC}/lib/repo.sh"; source "${ZSRC}/lib/pkg.sh"; export ZACKOS_ROOT=""
  cut -d'|' -f1,3 "${OUT}/installed-after.txt" | tr '|' '\t' | repo_audit "${COPR_SPEC}" 2>&1 | cut -c1-160 | head -25 )
echo "-- session files placed by the packages (package-owned, outside \$HOME)"
rpm -ql hyprland xdg-desktop-portal-hyprland | grep -E 'wayland-sessions|xsessions'
echo "-- upgrade preview with the override in place"
dnf5 --assumeno upgrade 2>&1 | grep -E 'Transaction Summary|Upgrading|Nothing to do|copr' | head -5

record "M0-packages completed" PASS "(evidence is in the log; see RESULT-* lines)"
finish "M0 packages"
