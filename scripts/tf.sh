#!/usr/bin/env bash
# Plan and apply one stack on the operator host: the bootstrap stack always
# (it holds IAM and the state bucket), the others only as break-glass, when
# the CI workflow cannot. Settings that must not enter this public repository
# stay in ${SITE_INFRA_CONFIG:-~/.config/site-infra}: backend.hcl (state
# bucket) and <stack>.tfvars (account id, zone ids, bucket names).
#
# The stacks of the Academy live in accounts of their own. Each has four files
# there and never falls back to the bucket or the credentials of the sites:
#   <stack>.tfvars         its variables
#   <stack>.backend.hcl    its state bucket
#   <stack>.plan.profile   name of the AWS profile that reads
#   <stack>.apply.profile  name of the AWS profile that changes, approved by the owner
# The top account (organization) is not signed in to on the operator host: with
# the sites' backend.hcl in the same folder, this script refuses.
#
#   scripts/tf.sh <stack> plan [args]  saved plan + counts-only summary for the pull request;
#                                      args go to terraform plan (-replace=..., -target=...)
#   scripts/tf.sh <stack> apply        applies the saved plan, nothing else
#   scripts/tf.sh <stack> output       stack outputs (stay on the host)
#   scripts/tf.sh <stack> push-vars    copy <stack>.tfvars to the state bucket, where CI reads it
#
# plan refuses a dirty working tree, so every plan maps to a commit.
set -euo pipefail

if [ "$#" -lt 2 ]; then
  echo "usage: $0 <stack> plan [terraform plan args] | apply | output | push-vars" >&2
  exit 2
fi
stack="$1" action="$2"
shift 2
root="$(cd "$(dirname "$0")/.." && pwd)"
dir="$root/live/$stack"
conf="${SITE_INFRA_CONFIG:-$HOME/.config/site-infra}"
plans="${SITE_INFRA_PLANS:-$HOME/.cache/site-infra}"
[ -d "$dir" ] || { echo "no stack live/$stack" >&2; exit 2; }

backend="$conf/backend.hcl"
lock=()
case "$stack" in
  organization | academy-base | academy) own_account=yes ;;
  *) own_account=no ;;
esac
if [ "$own_account" = yes ]; then
  if [ "$stack" = organization ] && [ -e "$conf/backend.hcl" ]; then
    echo "the top account is not for the operator host" >&2
    exit 1
  fi
  backend="$conf/$stack.backend.hcl"
  # Reading is enough for a plan; it takes no lock, because a lock is a write.
  profile="$conf/$stack.plan.profile"
  [ "$action" = apply ] && profile="$conf/$stack.apply.profile"
  [ "$action" = plan ] && lock=(-lock=false)
  for file in "$conf/$stack.tfvars" "$backend" "$profile"; do
    [ -s "$file" ] || { echo "$stack needs $file" >&2; exit 1; }
  done
  # Keys in the environment would win over the profile.
  unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_SECURITY_TOKEN AWS_ROLE_ARN \
    AWS_WEB_IDENTITY_TOKEN_FILE AWS_CONTAINER_CREDENTIALS_FULL_URI AWS_CONTAINER_CREDENTIALS_RELATIVE_URI \
    AWS_DEFAULT_PROFILE
  AWS_PROFILE="$(tr -d '[:space:]' < "$profile")"
  export AWS_PROFILE
  # Before anything reads or writes a state: is this the right account?
  want="$(sed -n 's/^aws_account_id *= *"\([0-9]*\)".*$/\1/p' "$conf/$stack.tfvars")"
  have="$(aws sts get-caller-identity --query Account --output text)" || { echo "not signed in as $AWS_PROFILE" >&2; exit 1; }
  if [ -z "$want" ] || [ "$want" != "$have" ]; then
    echo "$AWS_PROFILE is not the account of $stack" >&2
    exit 1
  fi
fi

tf() { terraform -chdir="$dir" "$@"; }
init() { tf init -input=false -lockfile=readonly -backend-config="$backend" >/dev/null; }

case "$action" in
  plan)
    if [ -n "$(git -C "$root" status --porcelain)" ] && [ "${ALLOW_DIRTY:-}" != 1 ]; then
      echo "working tree has changes; commit first (ALLOW_DIRTY=1 to override)" >&2
      exit 1
    fi
    init
    mkdir -p "$plans"
    tf plan -input=false ${lock[@]+"${lock[@]}"} -var-file="$conf/$stack.tfvars" -out="$plans/$stack.tfplan" "$@"
    tf show -json "$plans/$stack.tfplan" \
      | python3 "$root/scripts/plan_summary.py" --stack "$stack" --commit "$(git -C "$root" rev-parse --short HEAD)" \
      > "$plans/$stack.summary.md"
    echo
    cat "$plans/$stack.summary.md"
    ;;
  apply)
    [ -f "$plans/$stack.tfplan" ] || { echo "no saved plan; run plan first" >&2; exit 1; }
    init
    tf apply -input=false "$plans/$stack.tfplan"
    rm -f "$plans/$stack.tfplan"
    ;;
  output)
    init
    tf output
    ;;
  push-vars)
    [ "$own_account" = no ] || { echo "CI never plans $stack; its tfvars stay here" >&2; exit 1; }
    bucket="$(sed -n 's/^bucket *= *"\(.*\)"$/\1/p' "$conf/backend.hcl")"
    aws s3 cp --only-show-errors --sse AES256 "$conf/$stack.tfvars" "s3://$bucket/site-infra/tfvars/$stack.tfvars"
    echo "pushed $stack.tfvars"
    ;;
  *)
    echo "unknown action: $action" >&2
    exit 2
    ;;
esac
