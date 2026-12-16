#!/usr/bin/env bash
# Überträgt die Learner-Lab-Credentials aus dem AWS-Profil als Secrets in die GitHub-Environments staging und prod.
# Nach jedem "Start Lab" ausführen, die Credentials laufen mit der Session ab.
# Die Werte gehen über stdin an gh, sie erscheinen weder in der Kommandozeile noch in der Shell-History.
#
# Beide Umgebungen liegen im selben Lab-Konto, die Werte sind also gleich. Sie liegen trotzdem als Environment-Secrets
# vor und nicht als Repository-Secrets: Repository-Secrets könnte jeder Workflow auf jedem Branch benutzen,
# Environment-Secrets nur Jobs, die das Environment angeben, also nur auf main und Tags v*.
set -euo pipefail

REPO=${REPO:-Nikibudd/450-tictactest-mvk}
# bewusst nicht $AWS_PROFILE: das zeigt in der Shell evtl. auf ein ganz anderes Konto
PROFILE=${LAB_PROFILE:-learnerlab}

# abgelaufene Credentials gar nicht erst hochladen; Konto anzeigen, damit ein falsches Lab auffällt
ACCOUNT=$(aws sts get-caller-identity --profile "$PROFILE" --query Account --output text)
echo "Konto: $ACCOUNT"

for env in staging prod; do
  for key in aws_access_key_id aws_secret_access_key aws_session_token; do
    aws configure get "$key" --profile "$PROFILE" \
      | gh secret set "$(tr '[:lower:]' '[:upper:]' <<< "$key")" -R "$REPO" --env "$env"
  done
  echo "AWS-Credentials aus Profil $PROFILE im Environment $env gesetzt"
done
