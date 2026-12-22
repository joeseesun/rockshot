#!/usr/bin/env bash
set -euo pipefail

DURATION=15
PID=""
CPU_LIMIT="0.5"
WAKEUPS_LIMIT="1.0"
MEM_LIMIT_MB="120"

usage() {
  cat <<'EOF'
Usage: scripts/check-idle-power.sh [options]

Measures idle CPU %, idle wakeups/s, and memory footprint for /Applications/Rockshot.app.

Options:
  --duration <seconds>     Sampling duration in seconds (default: 15)
  --pid <pid>              Target process ID (default: auto-detect Rockshot)
  --cpu-limit <percent>    Max acceptable avg CPU % (default: 0.5)
  --wakeups-limit <per_s>  Max acceptable avg idle wakeups/s (default: 1.0)
  --mem-limit-mb <mb>      Max acceptable memory footprint in MB (default: 120)
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --duration) DURATION="$2"; shift 2 ;;
    --pid) PID="$2"; shift 2 ;;
    --cpu-limit) CPU_LIMIT="$2"; shift 2 ;;
    --wakeups-limit) WAKEUPS_LIMIT="$2"; shift 2 ;;
    --mem-limit-mb) MEM_LIMIT_MB="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 2 ;;
  esac
done

if [[ -z "$PID" ]]; then
  PID="$(pgrep -f '/Applications/Rockshot.app/Contents/MacOS/Rockshot$' | head -n 1 || true)"
fi

if [[ -z "$PID" ]]; then
  echo "ERROR: Running /Applications/Rockshot.app process not found." >&2
  exit 1
fi

SAMPLES=$(( DURATION + 1 ))
TOP_OUT="$(top -l "$SAMPLES" -s 1 -pid "$PID" -stats pid,cpu,idlew,mem)"

# Skip the first snapshot (cumulative since launch), average the remaining per-second samples.
METRICS="$(awk -v target_pid="$PID" '
  $1 == target_pid {
    count++
    if (count > 1) {
      cpu_sum += $2 + 0
      idlew = $3 + 0
      idlew_sum += idlew
      last_mem = $4
      samples++
    }
  }
  END {
    if (samples == 0) {
      print "0 0 0"
    } else {
      printf "%.3f %.3f %s\n", cpu_sum / samples, idlew_sum / samples, last_mem
    }
  }
' <<<"$TOP_OUT")"

AVG_CPU="$(awk '{print $1}' <<<"$METRICS")"
AVG_IDLEW="$(awk '{print $2}' <<<"$METRICS")"
TOP_MEM="$(awk '{print $3}' <<<"$METRICS")"

MEM_MB=""
if command -v footprint >/dev/null 2>&1; then
  FP_OUT="$(footprint -p "$PID" 2>/dev/null || true)"
  MEM_MB="$(awk '
    /phys_footprint:/ {
      val = $2
      unit = $3
      if (unit == "GB") printf "%.1f", val * 1024
      else if (unit == "KB") printf "%.1f", val / 1024
      else if (unit == "B") printf "%.1f", val / 1048576
      else printf "%.1f", val
      exit
    }
  ' <<<"$FP_OUT")"
fi

if [[ -z "$MEM_MB" ]]; then
  RSS_KB="$(ps -o rss= -p "$PID" | tr -d ' ')"
  MEM_MB="$(awk -v kb="$RSS_KB" 'BEGIN { printf "%.1f", kb / 1024 }')"
fi

check_limit() {
  local val="$1" limit="$2"
  awk -v v="$val" -v l="$limit" 'BEGIN { print (v <= l) ? "PASS" : "WARN" }'
}

CPU_STATUS="$(check_limit "$AVG_CPU" "$CPU_LIMIT")"
WAKE_STATUS="$(check_limit "$AVG_IDLEW" "$WAKEUPS_LIMIT")"
MEM_STATUS="$(check_limit "$MEM_MB" "$MEM_LIMIT_MB")"

echo "=== Rockshot Idle Power & Memory Check ==="
echo "PID:      $PID"
echo "Duration: ${DURATION}s (first cumulative sample skipped)"
echo
printf "%-20s %-14s %-14s %s\n" "Metric" "Measured" "Target" "Status"
printf "%-20s %-14s %-14s %s\n" "Avg Idle CPU" "${AVG_CPU}%" "<= ${CPU_LIMIT}%" "$CPU_STATUS"
printf "%-20s %-14s %-14s %s\n" "Avg Idle Wakeups" "${AVG_IDLEW}/s" "<= ${WAKEUPS_LIMIT}/s" "$WAKE_STATUS"
printf "%-20s %-14s %-14s %s\n" "Memory Footprint" "${MEM_MB} MB" "<= ${MEM_LIMIT_MB} MB" "$MEM_STATUS"
echo "Top mem column: $TOP_MEM"
