#!/usr/bin/env bash
# staging: publish locally built images. production: copy staging digests, never build.
set -Eeuo pipefail
export AWS_PAGER=""
environment="${1:?Usage: publish.sh staging|production FULL_SHA [staging-release.json]}"
sha="${2:?Full Git SHA required}"
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || exit 1
[[ "$environment" == staging || "$environment" == production ]] || exit 1
: "${AWS_REGION:?Set AWS_REGION}"
if [[ "$environment" == production ]]; then
  manifest="${3:?Verified staging release required}"
  # Validate the complete pair before authentication, pulls, or registry writes.
  jq -e --arg sha "$sha" '
    .verified == true and .environment == "staging" and .sha == $sha and
    ([.images["orders-api"], .images["notify-svc"]] |
      all(type == "string" and test("^sha256:[0-9a-f]{64}$")))' "$manifest" >/dev/null
fi
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
account=$(aws sts get-caller-identity --query Account --output text)
registry="${account}.dkr.ecr.${AWS_REGION}.amazonaws.com"
aws ecr get-login-password | docker login --username AWS --password-stdin "$registry"
for service in orders-api notify-svc; do
  target="$registry/ea-food-$environment/$service:$sha"
  if [[ "$environment" == production ]]; then
    expected=$(jq -er --arg name "$service" '.images[$name]' "$manifest")
    source="$registry/ea-food-staging/$service@$expected"
    docker pull "$source"
    docker tag "$source" "$target"
  else
    source="ea-food-${service}:${sha}"
    docker tag "$source" "$target"
    expected=""
  fi
  # Immutable repositories reject overwrite. An existing SHA is authoritative
  # on rerun; production still verifies that it equals the tested staging digest.
  if ! existing=$(aws ecr describe-images --repository-name "ea-food-$environment/$service" \
    --image-ids "imageTag=$sha" --query 'imageDetails[0].imageDigest' --output text 2>"$work/ecr-error"); then
    # An authorization/network failure is not evidence that an image is absent.
    if ! grep -q 'ImageNotFoundException' "$work/ecr-error"; then
      cat "$work/ecr-error" >&2
      exit 1
    fi
    docker push "$target"
    existing=$(aws ecr describe-images --repository-name "ea-food-$environment/$service" \
      --image-ids "imageTag=$sha" --query 'imageDetails[0].imageDigest' --output text)
  fi
  [[ "$existing" =~ ^sha256:[0-9a-f]{64}$ ]] || exit 1
  if [[ -n "$expected" && "$expected" != "$existing" ]]; then
    echo "Production digest differs from verified staging image" >&2
    exit 1
  fi
done
