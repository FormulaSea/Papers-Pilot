#!/usr/bin/env bash
# Runs on YOUR machine: start, reach and drive the iOS lab (.github/workflows/ios-lab.yml).
# Needs: gh (signed in), ssh, rsync, cloudflared; an SSH key whose public half is on your GitHub
# account (default ~/.ssh/pp_ios_lab, override with LAB_KEY).
#
#   scripts/ios_lab.sh start [branch] [hours]   start a lab and wait until it is reachable
#   scripts/ios_lab.sh do <command...>          run a lab command there (build, launch, shot, tap-label, log ...)
#   scripts/ios_lab.sh shot [name]              screenshot, copied to ./ios-lab-shots/<name>.png
#   scripts/ios_lab.sh sync                     copy local PaperPilot-iOS/ edits over, rebuild, relaunch
#   scripts/ios_lab.sh ssh                      interactive shell on the lab Mac
#   scripts/ios_lab.sh stop                     close the lab (frees the runner)
set -euo pipefail
REPO_GH="${REPO_GH:-FormulaSea/Papers-Pilot}"
KEY="${LAB_KEY:-$HOME/.ssh/pp_ios_lab}"
STATE="${XDG_CACHE_HOME:-$HOME/.cache}/pp-ios-lab"; mkdir -p "$STATE"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

conn() { [ -s "$STATE/connection.txt" ] || { echo "No lab running; use: $0 start" >&2; exit 1; }; grep "^$1=" "$STATE/connection.txt" | cut -d= -f2-; }
sshopts() { printf '%s\n' -i "$KEY" -o IdentitiesOnly=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
  -o LogLevel=ERROR -o ServerAliveInterval=30 -o "ProxyCommand=cloudflared access ssh --hostname $(conn host)"; }
rsh() { local o; mapfile -t o < <(sshopts); ssh "${o[@]}" -p 2222 "$(conn user)@$(conn host)" "$@"; }
remote() { rsh "cd $(conn repo) && UDID=$(conn udid) LAB=$(conn lab) REPO=$(conn repo) .github/scripts/ios_lab.sh $(printf '%q ' "$@")"; }

case "${1:-help}" in
  start)
    ref="${2:-main}"; hours="${3:-3}"
    before=$(gh run list -R "$REPO_GH" -w ios-lab.yml -L 1 --json databaseId -q '.[0].databaseId' 2>/dev/null || true)
    gh workflow run ios-lab.yml -R "$REPO_GH" -f ref="$ref" -f hours="$hours"
    echo "Starting the lab for $ref ($hours h) ..."
    for _ in $(seq 1 30); do
      id=$(gh run list -R "$REPO_GH" -w ios-lab.yml -L 1 --json databaseId -q '.[0].databaseId')
      [ -n "$id" ] && [ "$id" != "$before" ] && break; sleep 4
    done
    echo "$id" > "$STATE/run"; rm -f "$STATE/connection.txt"
    echo "Run $id: building (about 10 minutes) ..."
    for _ in $(seq 1 120); do
      rm -rf "$STATE/dl"
      if gh run download "$id" -R "$REPO_GH" -n lab-connection -D "$STATE/dl" >/dev/null 2>&1; then
        cp "$STATE/dl/connection.txt" "$STATE/connection.txt"; break
      fi
      s=$(gh run view "$id" -R "$REPO_GH" --json status,conclusion -q '.status+"/"+.conclusion')
      case "$s" in completed/*) echo "The lab run ended ($s) before opening."; exit 1 ;; esac
      sleep 15
    done
    [ -s "$STATE/connection.txt" ] || { echo "Timed out waiting for the lab."; exit 1; }
    for _ in $(seq 1 20); do rsh true 2>/dev/null && break; sleep 5; done
    rsh true && echo "Lab ready: $(conn host)" ;;
  do) shift; remote "$@" ;;
  shot)
    name="${2:-shot-$(date +%H%M%S)}"; f=$(remote shot "$name" | tail -1)
    mkdir -p ios-lab-shots; rsh "cat '$f'" > "ios-lab-shots/$name.png"; echo "ios-lab-shots/$name.png" ;;
  sync)
    mapfile -t o < <(sshopts)
    rsync -az --delete -e "ssh ${o[*]} -p 2222" "$ROOT/PaperPilot-iOS/" "$(conn user)@$(conn host):$(conn repo)/PaperPilot-iOS/"
    shift; [ $# -gt 0 ] || set -- -PPDemo YES; remote rebuild "$@" ;;
  ssh) rsh ;;
  stop) rsh "touch $(conn lab)/stop" && rm -f "$STATE/connection.txt" && echo "Lab closing." ;;
  *) sed -n 2,12p "$0" ;;
esac
