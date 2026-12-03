#!/usr/bin/env bash
# Installs the pinned OpenCode release from GitHub. A version this action ships a checksum
# for is verified against that; any other version against the release's own checksum file.
set -euo pipefail

if [ "${CACHE_HIT:-}" != true ] || [ ! -x "${BIN_DIR}/opencode" ]; then
  case "$(uname -s)-$(uname -m)" in
    Linux-x86_64) asset=opencode-linux-x64.tar.gz ;;
    Linux-aarch64 | Linux-arm64) asset=opencode-linux-arm64.tar.gz ;;
    Darwin-arm64) asset=opencode-darwin-arm64.zip ;;
    Darwin-x86_64) asset=opencode-darwin-x64.zip ;;
    *)
      echo "::error::no OpenCode build for $(uname -s) $(uname -m)"
      exit 1
      ;;
  esac

  url="https://github.com/anomalyco/opencode/releases/download/v${OPENCODE_VERSION}"
  work="$(mktemp -d)"
  curl -fsSL --retry 3 -o "${work}/${asset}" "${url}/${asset}"

  # The release's own checksum file catches a broken download, not a replaced release, so
  # the checksums of tested versions are part of this action.
  expected="$(awk -v version="${OPENCODE_VERSION}" -v name="${asset}" \
    '$1 == version && $2 == name { print $3 }' "${GITHUB_ACTION_PATH}/scripts/opencode-checksums.txt")"
  if [ -z "${expected}" ]; then
    echo "::notice::OpenCode ${OPENCODE_VERSION} is not a version this action pins; verifying against the release's checksum file"
    curl -fsSL --retry 3 -o "${work}/SHA256SUMS" "${url}/SHA256SUMS"
    expected="$(awk -v name="${asset}" '$2 == name || $2 == "*" name { print $1 }' "${work}/SHA256SUMS")"
  fi
  if command -v sha256sum > /dev/null; then
    actual="$(sha256sum "${work}/${asset}" | cut -d' ' -f1)"
  else
    actual="$(shasum -a 256 "${work}/${asset}" | cut -d' ' -f1)"
  fi
  if [ -z "${expected}" ] || [ "${expected}" != "${actual}" ]; then
    echo "::error::checksum mismatch for ${asset} (OpenCode ${OPENCODE_VERSION})"
    exit 1
  fi

  mkdir -p "${BIN_DIR}"
  case "${asset}" in
    *.zip) unzip -o -q "${work}/${asset}" -d "${BIN_DIR}" ;;
    *) tar -xzf "${work}/${asset}" -C "${BIN_DIR}" ;;
  esac
  rm -rf "${work}"
fi

"${BIN_DIR}/opencode" --version
echo "${BIN_DIR}" >> "${GITHUB_PATH}"
