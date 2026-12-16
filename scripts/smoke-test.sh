#!/usr/bin/env bash
# Smoke-Test nach jedem Deployment: Läuft die Umgebung grundsätzlich? Liest nur, ändert nichts.
# usage: scripts/smoke-test.sh <umgebung> <erwartete Backend-Version> <erwartete Frontend-Version>
# Braucht BACKEND_URL und FRONTEND_URL der Umgebung (in GitHub aus den Variablen des Environments).
# Schreibt eine Tabelle nach $GITHUB_STEP_SUMMARY (falls gesetzt) und endet mit Exit-Code 1, wenn ein Test fehlschlägt.
set -uo pipefail

ENV=${1:?"usage: scripts/smoke-test.sh <umgebung> <backend-version> <frontend-version>"}
EXPECTED_BACKEND=${2:?}
EXPECTED_FRONTEND=${3:?}
: "${BACKEND_URL:?}" "${FRONTEND_URL:?}"

FAILED=0
ROWS=""
check() {
  local name=$1 expected=$2 actual=$3
  if [ "$expected" = "$actual" ]; then
    echo "ok    $name: $actual"
    ROWS+="| ✅ | $name | $expected | $actual |"$'\n'
  else
    echo "FAIL  $name: erwartet '$expected', erhalten '$actual'" >&2
    ROWS+="| ❌ | $name | $expected | $actual |"$'\n'
    FAILED=1
  fi
}
get() { curl -fsS --max-time 10 --retry 2 --retry-delay 3 "$@" 2>/dev/null; }

# Frontend
INDEX=$(get "$FRONTEND_URL/")
check "Frontend erreichbar (Titel)" "TicTacTest" "$(grep -o '<title>TicTacTest</title>' <<< "$INDEX" | sed 's/<[^>]*>//g')"
check "Frontend-Version (version.json)" "$EXPECTED_FRONTEND" "$(get "$FRONTEND_URL/version.json" | jq -r '.version // empty' 2>/dev/null)"
CONFIG=$(get "$FRONTEND_URL/config.js")
check "config.js: Umgebung" "$ENV" "$(sed -n 's/.*environment: "\([^"]*\)".*/\1/p' <<< "$CONFIG")"
check "config.js: Adresse der Web-Konsole" "$BACKEND_URL" "$(sed -n 's/.*backendUrl: "\([^"]*\)".*/\1/p' <<< "$CONFIG")"

# Web-Konsole: nginx liefert die Seite von ttyd aus, und ttyd selbst antwortet hinter dem Proxy
check "Web-Konsole erreichbar (ttyd-Seite)" "ttyd - Terminal" "$(get "$BACKEND_URL/" | grep -o '<title>[^<]*</title>' | sed 's/<[^>]*>//g')"
check "Web-Konsole: ttyd antwortet (/token)" "200" "$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$BACKEND_URL/token")"
check "Backend-Version (/version.txt)" "$EXPECTED_BACKEND" "$(get "$BACKEND_URL/version.txt" | tr -d '[:space:]')"

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "### Smoke-Test $ENV"
    echo "| | Test | erwartet | erhalten |"
    echo "|---|---|---|---|"
    printf '%s' "$ROWS"
    echo
    echo "Spielen: $FRONTEND_URL"
  } >> "$GITHUB_STEP_SUMMARY"
fi

if [ "$FAILED" -ne 0 ]; then
  echo "::error::Smoke-Test auf $ENV fehlgeschlagen" >&2
  exit 1
fi
echo "Smoke-Test auf $ENV bestanden"
