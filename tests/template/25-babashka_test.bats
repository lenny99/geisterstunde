#!/usr/bin/env bats
# Unit tests for build/25-babashka.sh.
#
# The phase downloads a release tarball, so every test stubs curl and tar and
# installs into a throwaway destination. The real sha256sum still runs, which
# keeps the checksum path honest while the network stays out of the suite.
#
# Run with: bats tests/template/25-babashka_test.bats

SCRIPT_DIR="$(cd "$(dirname "${BATS_TEST_FILENAME}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
BABASHKA_SRC="${REPO_ROOT}/build/25-babashka.sh"

setup() {
	TEST_ROOT="${BATS_TEST_TMPDIR:-${BATS_TMPDIR}}/25-babashka.${BATS_TEST_NUMBER:-0}.$$"
	STUB_BIN="${TEST_ROOT}/stub-bin"
	DEST="${TEST_ROOT}/usr/bin/bb"
	CURL_LOG="${TEST_ROOT}/logs/curl.log"
	PAYLOAD="${TEST_ROOT}/payload"

	mkdir -p "${STUB_BIN}" "${TEST_ROOT}/logs" "$(dirname "${DEST}")"
	printf 'fake babashka tarball\n' >"${PAYLOAD}"

	EXPECTED_SHA="$(sha256sum "${PAYLOAD}" | cut -d' ' -f1)"
	export EXPECTED_SHA PAYLOAD CURL_LOG
	export PATH="${STUB_BIN}:${PATH}"

	cat >"${STUB_BIN}/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

out=""
url=""
while [ $# -gt 0 ]; do
	case "$1" in
		--output)
			out="$2"
			shift 2
			;;
		--retry | --retry-delay)
			shift 2
			;;
		--fail | --location | --retry-all-errors | --silent | --show-error)
			shift
			;;
		*)
			url="$1"
			shift
			;;
	esac
done

printf '%s\n' "${url}" >>"${CURL_LOG}"
case "${url}" in
	*.tar.gz) cp "${PAYLOAD}" "${out}" ;;
	*.sha256) printf '%s\n' "${EXPECTED_SHA}" >"${out}" ;;
	*) exit 64 ;;
esac
EOF

	cat >"${STUB_BIN}/tar" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

dir=""
while [ $# -gt 0 ]; do
	case "$1" in
		--directory | -C)
			dir="$2"
			shift 2
			;;
		*)
			shift
			;;
	esac
done

printf '#!/usr/bin/env bash\necho "babashka test"\n' >"${dir}/bb"
chmod +x "${dir}/bb"
EOF

	chmod +x "${STUB_BIN}/curl" "${STUB_BIN}/tar"
}

teardown() {
	rm -rf "${TEST_ROOT}"
}

@test "25-babashka: installs the pinned amd64 release" {
	run env BABASHKA_DEST="${DEST}" BABASHKA_ARCH=x86_64 bash "${BABASHKA_SRC}"
	[ "$status" -eq 0 ]
	[ -x "${DEST}" ]

	run "${DEST}" --version
	[[ "$output" == *"babashka test"* ]]

	grep -q "releases/download/v1.13.230/babashka-1.13.230-linux-amd64-static.tar.gz$" "${CURL_LOG}"
	grep -q "babashka-1.13.230-linux-amd64-static.tar.gz.sha256$" "${CURL_LOG}"
}

@test "25-babashka: maps aarch64 to the aarch64 asset" {
	run env BABASHKA_DEST="${DEST}" BABASHKA_ARCH=aarch64 bash "${BABASHKA_SRC}"
	[ "$status" -eq 0 ]
	grep -q "linux-aarch64-static.tar.gz$" "${CURL_LOG}"
}

@test "25-babashka: rejects an unsupported architecture" {
	run env BABASHKA_DEST="${DEST}" BABASHKA_ARCH=riscv64 bash "${BABASHKA_SRC}"
	[ "$status" -ne 0 ]
	[[ "$output" == *"unsupported architecture"* ]]
	[ ! -e "${DEST}" ]
	[ ! -e "${CURL_LOG}" ]
}

@test "25-babashka: fails before installing when the checksum does not match" {
	export EXPECTED_SHA="0000000000000000000000000000000000000000000000000000000000000000"
	run env BABASHKA_DEST="${DEST}" BABASHKA_ARCH=x86_64 bash "${BABASHKA_SRC}"
	[ "$status" -ne 0 ]
	[[ "$output" == *"checksum"* ]]
	[ ! -e "${DEST}" ]
}
