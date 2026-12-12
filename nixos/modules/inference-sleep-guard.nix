{ config, lib, pkgs, ... }:

# Keeps the machine from sleeping (suspend/hibernate) while local LLM
# inference is actually running.
#
# Inference activity is approximated by GPU utilization: LM Studio (and any
# other local inference engine) drives the NVIDIA GPU, so if any GPU is above
# the threshold we hold a systemd sleep inhibitor. After the last busy poll we
# keep the lock for a short grace period so short gaps between requests do not
# let the machine suspend mid-generation.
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
          GPU_BUSY_THRESHOLD=5     # percent; above this counts as inference activity
          HOLD_AFTER_ACTIVITY=120  # keep the lock this long after the last busy poll

          # Highest utilization (%) across all GPUs. Empty on failure or when
          # the query takes more than 10s. The query runs detached and the
          # loop only polls for it, so a wedged driver (nvidia-smi stuck in
          # an uninterruptible kernel ioctl, immune even to SIGKILL) can
          # never stall the main loop. A timed-out query may leave an
          # orphaned nvidia-smi behind; that is harmless.
          BUSY_RESULT=/run/llm-sleep-guard.busy
          gpu_busy() {
            local pid i
            : > "$BUSY_RESULT"
            ( ${nvidiaSmi} --query-gpu=utilization.gpu --format=csv,noheader,nounits \
                > "$BUSY_RESULT" 2>/dev/null ) &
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
            tr -d '[:blank:]' < "$BUSY_RESULT" | grep -E '^[0-9]+$' | sort -n | tail -n 1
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
                  echo "llm-sleep-guard: GPU at $util%, holding sleep inhibitor"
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
