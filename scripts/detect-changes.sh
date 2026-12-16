#!/usr/bin/env bash
# Ermittelt, ob Backend (Jar) und Frontend gegenüber der Version, die in der Zielumgebung läuft, geändert sind.
# Verglichen wird mit dem, was dort wirklich läuft (/version.txt, version.json), nicht mit dem vorherigen Tag:
# Mit staging und prod laufen oft verschiedene Versionen, und Backend und Frontend können verschieden alt sein.
# usage: scripts/detect-changes.sh <tag>   Braucht BACKEND_URL, FRONTEND_URL und die Tags im Git-Repo (fetch-depth: 0)
# Ausgabe im Format von $GITHUB_OUTPUT: running_backend=, running_frontend=, backend=, frontend=
set -euo pipefail

TAG=${1:?"usage: scripts/detect-changes.sh <tag>"}
: "${BACKEND_URL:?}" "${FRONTEND_URL:?}"

RUNNING_BACKEND=$(curl -fsS --max-time 5 "$BACKEND_URL/version.txt" 2>/dev/null | tr -d '[:space:]' || true)
RUNNING_FRONTEND=$(curl -fsS --max-time 5 "$FRONTEND_URL/version.json" 2>/dev/null | jq -r '.version // empty' 2>/dev/null || true)

# <part> <laufende Version> <Pfad-Regex>: true, wenn der Teil deployt werden muss
changed() {
  local part=$1 running=$2 paths=$3
  if [ -z "$running" ]; then
    echo "$part: keine laufende Version gefunden, wird deployt" >&2
    echo true
  elif [ "v$running" = "$TAG" ]; then
    echo "$part: $TAG läuft bereits" >&2
    echo false
  elif ! git rev-parse -q --verify "refs/tags/v$running" > /dev/null; then
    echo "$part: laufende Version $running hat keinen Tag, wird deployt" >&2
    echo true
  elif git diff --name-only "v$running" "$TAG" | grep -qE "$paths"; then
    echo "$part: geändert seit v$running" >&2
    echo true
  else
    echo "$part: unverändert seit v$running" >&2
    echo false
  fi
}

echo "running_backend=$RUNNING_BACKEND"
echo "running_frontend=$RUNNING_FRONTEND"
# Backend: alles, was im Jar landet oder seinen Build bestimmt
echo "backend=$(changed Backend "$RUNNING_BACKEND" '^(src/main/|build\.gradle$|settings\.gradle$|gradle\.properties$|gradle/|gradlew)')"
echo "frontend=$(changed Frontend "$RUNNING_FRONTEND" '^frontend/')"
