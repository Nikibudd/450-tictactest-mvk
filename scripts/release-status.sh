#!/usr/bin/env bash
# Setzt oder liest eine Statuszeile im Text eines GitHub-Releases. Die Zeilen sind die Grundlage der Gates für prod:
#   Abnahme: offen | bestanden – <Link zum Testprotokoll> | abgelehnt – <Grund oder Link>
#   staging: Smoke-Tests und Umgebungsprüfungen bestanden – <Lauf> | fehlgeschlagen – <Lauf>
#   prod: deployt <Datum> – <Lauf> | zurückgerollt <Datum>
# usage: scripts/release-status.sh <tag> <Schlüssel> <Wert>     setzt die Zeile "<Schlüssel>: <Wert>"
#        scripts/release-status.sh <tag> <Schlüssel>            gibt den Wert aus (leer, wenn es die Zeile nicht gibt)
set -euo pipefail

TAG=${1:?"usage: scripts/release-status.sh <tag> <Schlüssel> [Wert]"}
KEY=${2:?}
REPO=${REPO:-${GITHUB_REPOSITORY:-Nikibudd/450-tictactest-mvk}}

BODY=$(gh release view "$TAG" -R "$REPO" --json body --jq .body)

if [ $# -lt 3 ]; then
  sed -n "s/^\*\*$KEY:\*\* //p" <<< "$BODY" | head -1
  exit 0
fi

LINE="**$KEY:** $3"
WORK=$(mktemp)
trap 'rm -f "$WORK"' EXIT
if grep -q "^\*\*$KEY:\*\* " <<< "$BODY"; then
  # bestehende Zeile ersetzen (awk statt sed: der Wert enthält Links mit / und &)
  awk -v key="**$KEY:** " -v line="$LINE" 'index($0, key) == 1 { print line; next } { print }' <<< "$BODY" > "$WORK"
else
  # neue Statuszeilen stehen oben, vor den automatisch erzeugten Release-Notes
  { echo "$LINE"; echo; printf '%s\n' "$BODY"; } > "$WORK"
fi
gh release edit "$TAG" -R "$REPO" --notes-file "$WORK" > /dev/null
echo "$TAG: $LINE"
