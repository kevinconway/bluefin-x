#!/bin/bash
# Resolve the ghcr.io/ublue-os/akmods-nvidia-open tag matching the kernel of a
# ublue base image.
#
# Usage: resolve-akmods-tag.sh <base-image>
# e.g.   resolve-akmods-tag.sh ghcr.io/ublue-os/bluefin-dx:stable
#
# Writes "kernel=<version>" and "akmods_tag=<tag>" to $GITHUB_OUTPUT when set,
# and "akmods_tag=<tag>" to stdout.

set -euo pipefail

BASE_IMAGE="${1:?usage: $0 <base-image>}"
AKMODS_REPO="ublue-os/akmods-nvidia-open"
FEDORA_MAJOR_VERSION=45
MANIFEST_ACCEPT='application/vnd.oci.image.index.v1+json,application/vnd.docker.distribution.manifest.list.v2+json,application/vnd.oci.image.manifest.v1+json,application/vnd.docker.distribution.manifest.v2+json'

pull_token() {
	curl -fsSL "https://ghcr.io/token?scope=repository:${1}:pull" | jq -r .token
}

# --- Kernel shipped by the base image ------------------------------------
REPO_TAG="${BASE_IMAGE#ghcr.io/}"
BASE_REPO="${REPO_TAG%%:*}"
BASE_TAG="${REPO_TAG##*:}"
if [[ "$BASE_REPO" == "$REPO_TAG" ]]; then
	echo "::error::Base image $BASE_IMAGE has no tag" >&2
	exit 1
fi

BASE_TOKEN="$(pull_token "$BASE_REPO")"
BASE_MANIFEST="$(
	curl -fsSL \
		-H "Authorization: Bearer $BASE_TOKEN" \
		-H "Accept: $MANIFEST_ACCEPT" \
		"https://ghcr.io/v2/${BASE_REPO}/manifests/${BASE_TAG}"
)"
CONFIG_DIGEST="$(
	echo "$BASE_MANIFEST" |
		jq -r '
      if .manifests then
        (.manifests[] | select(.platform.architecture == "amd64" and .platform.os == "linux") | .digest) //
        (.manifests[0].digest)
      else
        .config.digest
      end
    '
)"
KERNEL_UML="$(
	curl -fsSL \
		-H "Authorization: Bearer $BASE_TOKEN" \
		"https://ghcr.io/v2/${BASE_REPO}/blobs/${CONFIG_DIGEST}" |
		jq -r '.config.Labels["ostree.linux"] // empty'
)"
if [[ -z "$KERNEL_UML" ]]; then
	echo "::error::No ostree.linux label on ${BASE_IMAGE}" >&2
	exit 1
fi

# ostree.linux is e.g. "7.3.4-300.fc45.x86_64"; akmods kernel tags drop the
# architecture suffix (coreos-stable-45-7.3.4-300.fc45).
KERNEL="${KERNEL_UML%.x86_64}"
AKMODS_TAG="coreos-stable-${FEDORA_MAJOR_VERSION}-${KERNEL}"

# --- Verify ublue published akmods for that kernel ------------------------
AKMODS_TOKEN="$(pull_token "$AKMODS_REPO")"
STATUS="$(
	curl -s -o /dev/null -w '%{http_code}' \
		-H "Authorization: Bearer $AKMODS_TOKEN" \
		-H "Accept: $MANIFEST_ACCEPT" \
		"https://ghcr.io/v2/${AKMODS_REPO}/manifests/${AKMODS_TAG}"
)"
if [[ "$STATUS" != "200" ]]; then
	echo "::error::${AKMODS_REPO}:${AKMODS_TAG} not published yet (HTTP ${STATUS}; base kernel ${KERNEL_UML} is newer than ublue's latest akmods build). Re-run this workflow once ublue publishes it." >&2
	exit 1
fi

echo "Base image ${BASE_IMAGE} kernel: ${KERNEL_UML}"
echo "Resolved ${AKMODS_REPO} tag: ${AKMODS_TAG}"
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
	{
		echo "kernel=${KERNEL}"
		echo "akmods_tag=${AKMODS_TAG}"
	} >>"$GITHUB_OUTPUT"
fi
echo "$AKMODS_TAG"
