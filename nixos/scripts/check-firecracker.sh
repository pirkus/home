#!/usr/bin/env bash
# Smoke-test the installed, idle VMM and stop it again. No guest is booted.
set -euo pipefail

fail() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID -eq 0 ]] || fail "Run this check with sudo after nixos-rebuild switch."

service=slop-churner-vm.service
runtime_dir=/run/slop-churner-vm
jail_root=$runtime_dir/firecracker/slop-churner/root
socket=$jail_root/firecracker.socket

if systemctl is-active --quiet "$service"; then
  fail "Stop $service before running this check; it needs an unused VMM."
fi

trap 'systemctl stop "$service"' EXIT
systemctl start "$service"

ready=false
for ((attempt=0; attempt<50; attempt++)); do
  if [[ -S $socket ]] && response=$(curl --silent --fail --max-time 1 \
      --unix-socket "$socket" http://localhost/); then
    ready=true
    break
  fi
  sleep 0.2
done
if [[ $ready != true ]]; then
  journalctl -u "$service" -n 25 --no-pager >&2
  fail "The jailed Firecracker API did not become ready."
fi
jq -e '.state == "Not started"' <<< "$response" >/dev/null \
  || fail "Expected an unconfigured VMM."

pid=$(systemctl show --property=MainPID --value "$service")
[[ $pid -gt 0 ]] || fail "The VMM exited."
expected_uid=$(id -u slop-churner-vm)
expected_gid=$(id -g slop-churner-vm)
[[ $expected_uid -ne 0 ]] || fail "The VM account must be unprivileged."
awk -v uid="$expected_uid" -v gid="$expected_gid" '
  /^Uid:/ { if ($2 != uid || $3 != uid || $4 != uid || $5 != uid) exit 1; u=1 }
  /^Gid:/ { if ($2 != gid || $3 != gid || $4 != gid || $5 != gid) exit 1; g=1 }
  /^CapEff:/ { if ($2 !~ /^0+$/) exit 1; c=1 }
  /^NoNewPrivs:/ { if ($2 != 1) exit 1; n=1 }
  END { if (!u || !g || !c || !n) exit 1 }
' "/proc/$pid/status" || fail "The VMM did not drop its privileges."

[[ $(readlink "/proc/$pid/root") == "$jail_root" ]] \
  || fail "The VMM is outside its expected jail."
for namespace in net pid mnt; do
  [[ $(readlink "/proc/$pid/ns/$namespace") != $(readlink "/proc/1/ns/$namespace") ]] \
    || fail "The VMM shares the host $namespace namespace."
done
[[ $(stat -c '%u:%g:%a' "$runtime_dir") == 0:0:700 ]] \
  || fail "The jail's parent must be root-owned and private."

cgroup=$(systemctl show --property=ControlGroup --value "$service")
[[ $(cat "/proc/$pid/cgroup") == "0::$cgroup" ]] \
  || fail "The VMM left its service cgroup."
[[ $(cat "/sys/fs/cgroup$cgroup/memory.max") == 4294967296 ]] \
  || fail "The 4 GiB memory limit is missing."
[[ $(cat "/sys/fs/cgroup$cgroup/memory.swap.max") == 0 ]] \
  || fail "The swap limit is missing."
read -r quota period < "/sys/fs/cgroup$cgroup/cpu.max"
[[ $quota != max && $quota -gt 0 && $quota -le $((2 * period)) ]] \
  || fail "The two-CPU quota is missing."
[[ $(cat "/sys/fs/cgroup$cgroup/pids.max") == 64 ]] \
  || fail "The task limit is missing."

systemctl stop "$service"
trap - EXIT
[[ ! -e $runtime_dir ]] || fail "The service did not clean up its runtime jail."
printf 'Firecracker API, privileges, jail, namespaces, limits and cleanup verified. No guest booted.\n'
