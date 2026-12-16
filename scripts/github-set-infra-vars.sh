#!/usr/bin/env bash
# Richtet das GitHub-Environment einer Umgebung ein und überträgt deren OpenTofu-Outputs als Variablen.
# usage: scripts/github-set-infra-vars.sh <staging|prod>
# Nach jedem tofu apply ausführen, das Adressen oder Namen ändert (z. B. nach destroy + apply).
# Die Variablen heissen in beiden Environments gleich, nur die Werte unterscheiden sich.
set -euo pipefail

ENV=${1:-}
if [ "$ENV" != staging ] && [ "$ENV" != prod ]; then
  echo "usage: scripts/github-set-infra-vars.sh <staging|prod>" >&2
  exit 1
fi

source "$(dirname "$0")/env-from-tofu.sh" "$ENV"
# Schutz gegen ein falsches Verzeichnis: der Output muss zur verlangten Umgebung passen
[ "$TICTACTEST_ENV" = "$ENV" ] || { echo "OpenTofu meldet Umgebung '$TICTACTEST_ENV' statt $ENV" >&2; exit 1; }

# Environment anlegen. Nur main und Release-Tags v* (auch Hotfix-Tags wie v1.8.1) dürfen hier deployen:
# Der Release-Workflow läuft auf dem Tag, ein Deployment von Hand auf main. Feature- und Hotfix-Branches nicht.
# prod braucht zusätzlich eine Freigabe (Required Reviewers, siehe docs/TEST_CONCEPT.md, Gate G6).
REVIEWERS='[]'
if [ "$ENV" = prod ]; then
  REVIEWERS=$(gh api "users/${PROD_REVIEWER:-Nikibudd}" --jq '[{type: "User", id: .id}]')
fi
jq -n --argjson reviewers "$REVIEWERS" '{
  reviewers: $reviewers,
  prevent_self_review: false,
  deployment_branch_policy: {protected_branches: false, custom_branch_policies: true}
}' | gh api -X PUT "repos/$REPO/environments/$ENV" --input - > /dev/null
EXISTING=$(gh api "repos/$REPO/environments/$ENV/deployment-branch-policies" --jq '.branch_policies[] | "\(.type):\(.name)"')
for policy in branch:main tag:v*; do
  grep -qxF "$policy" <<< "$EXISTING" || gh api -X POST "repos/$REPO/environments/$ENV/deployment-branch-policies" \
    -f "type=${policy%%:*}" -f "name=${policy#*:}" > /dev/null
done

for name in AWS_REGION INSTANCE_ID ARTIFACT_BUCKET FRONTEND_BUCKET BACKEND_URL FRONTEND_URL; do
  gh variable set "$name" -R "$REPO" --env "$ENV" --body "${!name}"
done
gh variable list -R "$REPO" --env "$ENV"
echo "Environment $ENV: Variablen aus den OpenTofu-Outputs gesetzt"
