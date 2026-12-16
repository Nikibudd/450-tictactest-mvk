# Setzt die Variablen für die Deploy-Skripte aus den OpenTofu-Outputs einer Umgebung.
# Aufruf: source scripts/env-from-tofu.sh <staging|prod>   (bewusst ohne Standardwert: nie aus Versehen prod)
if [ "$1" != staging ] && [ "$1" != prod ]; then
  echo "usage: source scripts/env-from-tofu.sh <staging|prod>" >&2
  return 1 2>/dev/null || exit 1
fi
_outputs=$(tofu -chdir="$(git rev-parse --show-toplevel)/infra/envs/$1" output -json)
_out() { jq -r ".$1.value" <<< "$_outputs"; }
export TICTACTEST_ENV=$(_out environment)
export AWS_PROFILE=learnerlab
export AWS_REGION=$(_out region)
export REPO=Nikibudd/450-tictactest-mvk
export INSTANCE_ID=$(_out instance_id)
export ARTIFACT_BUCKET=$(_out artifact_bucket)
export FRONTEND_BUCKET=$(_out frontend_bucket)
export BACKEND_URL=$(_out backend_url)
export FRONTEND_URL=$(_out frontend_url)
echo "Umgebung: $TICTACTEST_ENV ($FRONTEND_URL)" >&2
unset _outputs
unset -f _out
