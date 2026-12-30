#!/usr/bin/env bash
# Runs the release command on the Academy's server and waits for the outcome.
# The public log shows the state only; the server's own output stays in AWS.
#
# Env: AWS_ROLE_ARN, AWS_REGION, COMMIT, and the OIDC request variables that
# GitHub sets for jobs with id-token: write.
set -euo pipefail

document="${RELEASE_DOCUMENT:-academy-release}"
service="${RELEASE_SERVICE:-academy}"
pause="${RELEASE_PAUSE:-5}"

if [[ ! "${COMMIT:-}" =~ ^[0-9a-f]{40}$ ]]; then
  echo "::error::the input is not a full commit id (40 characters, 0-9 and a-f)"
  exit 1
fi
if [ -z "${AWS_ROLE_ARN:-}" ]; then
  echo "::error::the role ARN secret is not set for this environment"
  exit 1
fi
echo "::add-mask::$AWS_ROLE_ARN"

token=$(curl -fsS -H "Authorization: bearer ${ACTIONS_ID_TOKEN_REQUEST_TOKEN:?}" \
  "${ACTIONS_ID_TOKEN_REQUEST_URL:?}&audience=sts.amazonaws.com" | jq -r .value)
echo "::add-mask::$token"
creds=$(aws sts assume-role-with-web-identity --role-arn "$AWS_ROLE_ARN" \
  --role-session-name "academy-release-${GITHUB_RUN_ID:?}" --web-identity-token "$token" \
  --duration-seconds 3600 --query Credentials --output json)
AWS_ACCESS_KEY_ID=$(jq -r .AccessKeyId <<<"$creds")
AWS_SECRET_ACCESS_KEY=$(jq -r .SecretAccessKey <<<"$creds")
AWS_SESSION_TOKEN=$(jq -r .SessionToken <<<"$creds")
echo "::add-mask::$AWS_ACCESS_KEY_ID"
echo "::add-mask::$AWS_SECRET_ACCESS_KEY"
echo "::add-mask::$AWS_SESSION_TOKEN"
export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN
unset creds token

command_id=$(aws ssm send-command --document-name "$document" \
  --targets "Key=tag:Service,Values=$service" --max-concurrency 1 --max-errors 0 \
  --parameters "commit=$COMMIT" --timeout-seconds 120 --query Command.CommandId --output text)

for _ in $(seq 1 200); do
  sleep "$pause"
  states=$(aws ssm list-command-invocations --command-id "$command_id" \
    --query 'CommandInvocations[].Status' --output text | tr '\t' '\n' | sort -u | tr '\n' ' ')
  states="${states% }"
  case "$states" in
    "" | None | *Pending* | *InProgress* | *Delayed*) ;;
    Success)
      echo "Version $COMMIT is live."
      echo "Version \`$COMMIT\` is live." >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
      exit 0
      ;;
    *)
      echo "::error::the release ended as: $states. The server's output is in Systems Manager, Run Command."
      exit 1
      ;;
  esac
done
echo "::error::no server answered in time"
exit 1
