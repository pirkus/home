{ config, lib, pkgs, ... }:

# Keeps the machine from sleeping (suspend/hibernate) while local LLM
# inference is actually running.
#
# Inference activity is approximated by per-process GPU compute utilization.
# Desktop graphics processes such as Xorg are excluded from the check.
#
# The lock is a regular "block" inhibitor, so `systemctl suspend` (e.g. from
# the i3 power menu) is refused while inference is active. When idle, the lock
# is not held and nothing prevents sleep.
#
# If the nvidia-smi query fails or times out, the guard keeps the last known
# state: an active lock is renewed (a wedged GPU must not allow sleep), while
# an idle guard stays idle. Only a positive reading below the threshold
# releases the lock. Force a release with `systemctl stop llm-sleep-guard`.
#
# Check the status with:
#   journalctl -u llm-sleep-guard
#   systemd-inhibit

{
  systemd.services.llm-sleep-guard = {
    description = "Prevent sleep/hibernate while GPU inference is active";
    wantedBy = [ "multi-user.target" ];

    serviceConfig = {
      Type = "simple";
      Restart = "always";
      RestartSec = 10;
      ExecStart =
        let
          nvidiaSmi = lib.getExe' config.hardware.nvidia.package "nvidia-smi";
          inhibit = "${pkgs.systemd}/bin/systemd-inhibit";
        in
        lib.getExe (pkgs.writeShellScriptBin "llm-sleep-guard" ''
          set -u

          POLL_INTERVAL=15         # seconds between GPU checks
          GPU_BUSY_THRESHOLD=5     # percent of SM utilization by a compute process
          HOLD_AFTER_ACTIVITY=120  # keep the lock this long after the last busy poll

          # Highest SM utilization (%) among compute processes on either GPU.
          # Empty on failure or when the query takes more than 10s. The loop
          # polls the detached query, so a wedged driver (nvidia-smi stuck in
          # an uninterruptible kernel ioctl, immune even to SIGKILL) can
          # never stall the main loop. A timed-out query may leave an
          # orphaned nvidia-smi behind; that is harmless.
          BUSY_RESULT=/run/llm-sleep-guard.busy
          gpu_busy() {
            local pid i
            LC_ALL=C ${nvidiaSmi} pmon -s u -c 1 > "$BUSY_RESULT" 2>/dev/null &
            pid=$!
            i=0
            while [ "$i" -lt 10 ] && kill -0 "$pid" 2>/dev/null; do
              sleep 1
              i=$((i + 1))
            done
            if kill -0 "$pid" 2>/dev/null; then
              kill -9 "$pid" 2>/dev/null
              return 1
            fi
            wait "$pid" || return 1
            ${lib.getExe' pkgs.gawk "gawk"} '
              $1 ~ /^[0-9]+$/ { saw_gpu = 1 }
              ($3 == "C" || $3 == "C+G") && $4 ~ /^[0-9]+$/ && $4 > peak { peak = $4 }
              END { if (saw_gpu) print peak + 0; else exit 1 }
            ' "$BUSY_RESULT"
          }

          hold_lock() {
            # Slightly longer than one poll interval so consecutive polls
            # overlap and the lock never drops while activity continues.
            ${inhibit} \
              --what=idle \
              --what=sleep \
              --who=llm-sleep-guard \
              --why="LLM inference active" \
              sleep 90 &
          }

          last_activity=0
          degraded_logged=0
          while :; do
            now=$(date +%s)
            util=$(gpu_busy)

            if [ -n "$util" ]; then
              degraded_logged=0
              if [ "$util" -ge "$GPU_BUSY_THRESHOLD" ]; then
                if [ "$last_activity" -eq 0 ] || [ $((now - last_activity)) -ge "$HOLD_AFTER_ACTIVITY" ]; then
                  echo "llm-sleep-guard: GPU compute at $util%, holding sleep inhibitor"
                fi
                last_activity=$now
                hold_lock
              elif [ "$last_activity" -ne 0 ] && [ $((now - last_activity)) -gt "$HOLD_AFTER_ACTIVITY" ]; then
                echo "llm-sleep-guard: inference finished, releasing sleep inhibitor"
                last_activity=0
              fi
            elif [ "$last_activity" -ne 0 ]; then
              # Query failed while active: keep the lock rather than drop
              # protection mid-inference.
              if [ "$degraded_logged" -eq 0 ]; then
                echo "llm-sleep-guard: nvidia-smi query failed, keeping sleep inhibitor"
                degraded_logged=1
              fi
              hold_lock
            fi

            sleep "$POLL_INTERVAL"
          done
          '');
    };
  };
}
