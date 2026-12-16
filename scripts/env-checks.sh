#!/usr/bin/env bash
# Umgebungsprüfungen (Auftrag 450-2): Erfüllt die Umgebung die Anforderungen aus der Umgebungsmatrix
# (docs/environments.md)? Liest nur, ändert nichts. Schreibt einen JUnit-Report (für den Testreport als Artefakt).
# usage: scripts/env-checks.sh <staging|prod> [report.xml]
# Braucht: INSTANCE_ID, BACKEND_URL, FRONTEND_URL und AWS-Credentials mit Leserechten (AWS_REGION).
# Nicht umgesetzte Anforderungen erscheinen als "skipped" mit Begründung, nicht als bestanden.
set -uo pipefail

ENV=${1:?"usage: scripts/env-checks.sh <staging|prod> [report.xml]"}
REPORT=${2:-env-checks-$ENV.xml}
: "${INSTANCE_ID:?}" "${BACKEND_URL:?}" "${FRONTEND_URL:?}"
ROOT=$(cd "$(dirname "$0")/.." && pwd)

CASES=""
TESTS=0 FAILURES=0 SKIPPED=0
xml() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g' <<< "$1"; }
pass() { TESTS=$((TESTS + 1)); echo "ok    $1"; CASES+="  <testcase classname=\"env.$ENV\" name=\"$(xml "$1")\"/>"$'\n'; }
fail() {
  TESTS=$((TESTS + 1)); FAILURES=$((FAILURES + 1)); echo "FAIL  $1: $2" >&2
  CASES+="  <testcase classname=\"env.$ENV\" name=\"$(xml "$1")\"><failure message=\"$(xml "$2")\"/></testcase>"$'\n'
}
skip() {
  TESTS=$((TESTS + 1)); SKIPPED=$((SKIPPED + 1)); echo "skip  $1: $2"
  CASES+="  <testcase classname=\"env.$ENV\" name=\"$(xml "$1")\"><skipped message=\"$(xml "$2")\"/></testcase>"$'\n'
}
expect() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "erwartet '$2', erhalten '$3'"; fi; }
# TCP-Verbindung mit 4 Sekunden Timeout (python3 statt nc: dessen Optionen unterscheiden sich zwischen Linux und macOS)
port_open() {
  python3 -c 'import socket, sys; socket.create_connection((sys.argv[1], int(sys.argv[2])), timeout=4)' "$1" "$2" 2> /dev/null
}

INSTANCE=$(aws ec2 describe-instances --instance-ids "$INSTANCE_ID" --output json | jq '.Reservations[0].Instances[0]')
HOST=${BACKEND_URL#http://}
HOST=${HOST%%/*}
SG_IDS=$(jq -r '.SecurityGroups[].GroupId' <<< "$INSTANCE")
INGRESS=$(aws ec2 describe-security-groups --group-ids $SG_IDS --query 'SecurityGroups[].IpPermissions[]' --output json)

# Zuordnung: Jede Ressource gehört erkennbar zu genau einer Umgebung
expect "Instanz trägt Tag Environment=$ENV" "$ENV" "$(jq -r '.Tags[] | select(.Key == "Environment") | .Value' <<< "$INSTANCE")"
expect "Frontend meldet Umgebung $ENV (config.js)" "$ENV" \
  "$(curl -fsS --max-time 10 "$FRONTEND_URL/config.js" | sed -n 's/.*environment: "\([^"]*\)".*/\1/p')"

# Produktionsnähe: gleiches Image und gleicher Instanztyp wie im Modul festgelegt (für staging und prod gleich)
EXPECTED_AMI=$(sed -n '/variable "ami_name"/,/}/s/.*default *= *"\(.*\)"/\1/p' "$ROOT/infra/modules/tictactest/variables.tf")
AMI_NAME=$(aws ec2 describe-images --image-ids "$(jq -r .ImageId <<< "$INSTANCE")" --query 'Images[0].Name' --output text)
expect "Image wie im Modul festgelegt" "$EXPECTED_AMI" "$AMI_NAME"
expect "Instanztyp" "t2.micro" "$(jq -r .InstanceType <<< "$INSTANCE")"

# Sicherheit, für beide Umgebungen
expect "Metadata-Service nur mit IMDSv2" "required" "$(jq -r .MetadataOptions.HttpTokens <<< "$INSTANCE")"
if port_open "$HOST" 7681; then fail "ttyd-Port 7681 von aussen zu" "Port 7681 ist erreichbar"; else pass "ttyd-Port 7681 von aussen zu"; fi
expect "Port 80 offen (Web-Konsole)" "open" "$(port_open "$HOST" 80 && echo open || echo closed)"

# Unterschiede staging/prod aus der Matrix
SSH_RULES=$(jq '[.[] | select(.FromPort != null and .FromPort <= 22 and .ToPort >= 22)] | length' <<< "$INGRESS")
TERMINATION=$(aws ec2 describe-instance-attribute --instance-id "$INSTANCE_ID" --attribute disableApiTermination \
  --query DisableApiTermination.Value --output text)
if [ "$ENV" = prod ]; then
  expect "prod: keine SSH-Regel in der Security Group" "0" "$SSH_RULES"
  if port_open "$HOST" 22; then fail "prod: Port 22 von aussen zu" "Port 22 ist erreichbar"; else pass "prod: Port 22 von aussen zu"; fi
  expect "prod: kein Key Pair an der Instanz" "null" "$(jq -r '.KeyName // "null"' <<< "$INSTANCE")"
  expect "prod: Löschschutz der Instanz an" "True" "$TERMINATION"
  skip "prod: keine Versionsangaben nach aussen (Server-Header)" \
    "nicht umgesetzt: nginx meldet seine Version; server_tokens off würde die Einrichtung und damit die Instanz ändern"
  skip "prod: gelöschte Frontend-Dateien wiederherstellbar" \
    "nicht umgesetzt: kein S3-Versioning; das Frontend lässt sich aus jedem Release neu deployen"
else
  expect "staging: SSH nur für eine Adresse (/32)" "1" \
    "$(jq '[.[] | select(.FromPort == 22) | .IpRanges[] | select(.CidrIp | endswith("/32"))] | length' <<< "$INGRESS")"
  expect "staging: kein Löschschutz (darf jederzeit abgebaut werden)" "False" "$TERMINATION"
fi

{
  echo '<?xml version="1.0" encoding="UTF-8"?>'
  echo "<testsuite name=\"Umgebungsprüfungen $ENV\" tests=\"$TESTS\" failures=\"$FAILURES\" skipped=\"$SKIPPED\" timestamp=\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\">"
  printf '%s' "$CASES"
  echo '</testsuite>'
} > "$REPORT"

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  echo "### Umgebungsprüfungen $ENV: $((TESTS - FAILURES - SKIPPED)) bestanden, $FAILURES fehlgeschlagen, $SKIPPED nicht umgesetzt" >> "$GITHUB_STEP_SUMMARY"
fi
echo "Report: $REPORT ($TESTS Tests, $FAILURES fehlgeschlagen, $SKIPPED übersprungen)"
[ "$FAILURES" -eq 0 ]
