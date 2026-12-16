#!/usr/bin/env bash
# Hält das Ergebnis der Abnahme auf staging im GitHub-Release fest (Gate vor prod, siehe docs/TEST_CONCEPT.md).
# usage: scripts/acceptance.sh <tag> bestanden <Link zum Testprotokoll>
#        scripts/acceptance.sh <tag> abgelehnt <Grund oder Link>
# Nur Releases mit "Abnahme: bestanden" lassen sich nach prod deployen, auch von Hand.
set -euo pipefail

TAG=${1:?"usage: scripts/acceptance.sh <tag> <bestanden|abgelehnt> <Link oder Grund>"}
RESULT=${2:?}
NOTE=${3:?"Link zum Testprotokoll bzw. Grund angeben"}

case "$RESULT" in
  bestanden)
    STAGING=$("$(dirname "$0")/release-status.sh" "$TAG" staging)
    case "$STAGING" in
      bestanden*) ;;
      *) echo "Abnahme nur nach bestandenen Smoke-Tests und Umgebungsprüfungen auf staging (staging: '${STAGING:-keine}')" >&2; exit 1 ;;
    esac
    ;;
  abgelehnt) ;;
  *) echo "Ergebnis muss bestanden oder abgelehnt sein" >&2; exit 1 ;;
esac

"$(dirname "$0")/release-status.sh" "$TAG" Abnahme "$RESULT – $NOTE ($(date +%Y-%m-%d), $(gh api user --jq .login))"
