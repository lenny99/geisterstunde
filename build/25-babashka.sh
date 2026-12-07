#!/usr/bin/env bash

set -euo pipefail

###############################################################################
# Babashka
###############################################################################
# Installs the official static Babashka release at /usr/bin/bb. Babashka is the
# image's Clojure scripting runtime: it is available to the remaining build
# phases and to the installed system, and it needs no JVM or external Clojure
# dependencies.
#
# The static release is deliberate. Babashka is not packaged by Fedora or Terra,
# and the ghcr.io/babashka/babashka image ships a dynamically linked binary built
# against another distribution's glibc. The release tarball is self-contained,
# so it runs both in this Fedora build and on the installed image.
#
# Version pinning: Renovate tracks BABASHKA_VERSION below. The release's own
# .sha256 asset verifies the download, so a version bump does not require a
# hand-edited checksum. Do not hand-edit the version; let Renovate propose it.
###############################################################################

# renovate: datasource=github-releases depName=babashka/babashka
BABASHKA_VERSION="1.13.231"

# Test seams. The Containerfile build uses the defaults.
BABASHKA_BASE_URL="${BABASHKA_BASE_URL:-https://github.com/babashka/babashka/releases/download/v${BABASHKA_VERSION}}"
BABASHKA_DEST="${BABASHKA_DEST:-/usr/bin/bb}"
BABASHKA_ARCH="${BABASHKA_ARCH:-$(uname -m)}"

case "${BABASHKA_ARCH}" in
    x86_64 | amd64) asset_arch="amd64" ;;
    aarch64 | arm64) asset_arch="aarch64" ;;
    *)
        echo "ERROR: unsupported architecture for Babashka: ${BABASHKA_ARCH}" >&2
        exit 1
        ;;
esac

asset="babashka-${BABASHKA_VERSION}-linux-${asset_arch}-static.tar.gz"
tmpdir="$(mktemp -d)"
trap 'rm -rf "${tmpdir}"' EXIT

echo "::group:: Install Babashka ${BABASHKA_VERSION} (${asset_arch})"

curl --fail --location --retry 3 --retry-delay 3 --retry-all-errors \
    --silent --show-error \
    --output "${tmpdir}/${asset}" \
    "${BABASHKA_BASE_URL}/${asset}"
curl --fail --location --retry 3 --retry-delay 3 --retry-all-errors \
    --silent --show-error \
    --output "${tmpdir}/${asset}.sha256" \
    "${BABASHKA_BASE_URL}/${asset}.sha256"

# Babashka publishes the checksum as a bare hash rather than a sha256sum line,
# so extract the first SHA-256 digest and compare it directly. This also accepts
# a conventional "hash  filename" line if upstream changes the format.
expected_sha="$(grep -m1 -oE '[0-9a-f]{64}' "${tmpdir}/${asset}.sha256" || true)"
actual_sha="$(sha256sum "${tmpdir}/${asset}" | cut -d' ' -f1)"
if [[ -z "${expected_sha}" || "${expected_sha}" != "${actual_sha}" ]]; then
    echo "ERROR: checksum verification failed for ${asset}" >&2
    exit 1
fi

tar --extract --gzip --file "${tmpdir}/${asset}" --directory "${tmpdir}" bb
install -D -m0755 "${tmpdir}/bb" "${BABASHKA_DEST}"

"${BABASHKA_DEST}" --version

echo "::endgroup::"
