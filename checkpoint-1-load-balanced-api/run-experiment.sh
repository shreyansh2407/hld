#!/usr/bin/env bash
# Runs the full comparison: 2 situations x 2 algorithms x 3 repeats, 4 seconds each.
# The runs go one after another on purpose: two load tests at once would disturb each other.
# Needs: docker, curl and hey (https://github.com/rakyll/hey)
set -euo pipefail
cd "$(dirname "$0")"
SECONDS_PER_RUN=${SECONDS_PER_RUN:-4}
USERS=${USERS:-60}
URL=http://localhost:8080/api/hello
mkdir -p results
OUT=results/summary.csv
echo "api3_delay_ms,algorithm,run,requests_per_sec,average_ms,p50_ms,p95_ms,p99_ms,api1,api2,api3,non_200" > "$OUT"

for delay in 20 200; do
  for algo in round-robin least-connections; do
    API3_DELAY_MS=$delay LB_ALGO=$algo docker compose up -d --force-recreate -t 2 >/dev/null 2>&1
    until curl -fsS -o /dev/null "$URL" 2>/dev/null; do sleep 0.2; done
    hey -z 1s -c "$USERS" "$URL" >/dev/null   # warm-up, not counted
    for run in 1 2 3; do
      for p in 3001 3002 3003; do curl -fsS -X POST "localhost:$p/stats/reset" >/dev/null; done
      raw="results/api3-${delay}ms-${algo}-run${run}.txt"
      hey -z "${SECONDS_PER_RUN}s" -c "$USERS" "$URL" > "$raw"
      sleep 0.5
      counts=""
      for p in 3001 3002 3003; do
        counts+="$(curl -fsS "localhost:$p/stats" | sed -E 's/.*"handled":([0-9]+).*/\1/'),"
      done
      awk -v head="$delay,$algo,$run" -v counts="$counts" '
        /Requests\/sec:/ {rps=$2} /Average:/ {avg=$2*1000}
        /50%+ in/ {p50=$3*1000} /95%+ in/ {p95=$3*1000} /99%+ in/ {p99=$3*1000}
        /\[[0-9]+\].*responses/ && !/\[200\]/ {bad+=$2}
        /Error distribution/ {err=1} err && /^ *\[[0-9]+\]/ {gsub(/[\[\]]/,"",$1); bad+=$1}
        END {printf "%s,%.0f,%.1f,%.1f,%.1f,%.1f,%s%d\n", head,rps,avg,p50,p95,p99,counts,bad}' "$raw" | tee -a "$OUT"
    done
  done
done
echo "Saved to $OUT"
