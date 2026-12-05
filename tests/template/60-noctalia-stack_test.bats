#!/usr/bin/env bats
# Unit tests for build/60-noctalia-stack.clj.
#
# The phase installs packages and rewrites system state, so the suite exercises
# its --dry-run mode: it prints the command sequence and generated files without
# executing or writing anything. Babashka is needed for the test; CI installs it
# with build/25-babashka.sh.
#
# Run with: bats tests/template/60-noctalia-stack_test.bats

SCRIPT_DIR="$(cd "$(dirname "${BATS_TEST_FILENAME}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
STACK_SRC="${REPO_ROOT}/build/60-noctalia-stack.clj"

setup() {
	TEST_ROOT="${BATS_TEST_TMPDIR:-${BATS_TMPDIR}}/60-noctalia.${BATS_TEST_NUMBER:-0}.$$"
	STUB_BIN="${TEST_ROOT}/stub-bin"
	MARKER="${TEST_ROOT}/command-ran"
	mkdir -p "${STUB_BIN}"

	if ! command -v bb >/dev/null 2>&1; then
		skip "bb is not installed"
	fi
}

teardown() {
	if [[ -n "${TEST_ROOT:-}" ]]; then
		rm -rf "${TEST_ROOT}"
	fi
}

@test "60-noctalia-stack: installs Fedora packages before Terra and removes Terra again" {
	run bb "${STACK_SRC}" --dry-run
	[ "$status" -eq 0 ]

	# Fedora packages are installed first, so a name in both repos resolves to
	# Fedora's. Terra is added only for the Noctalia-family packages.
	[[ "$output" == *"dnf5 install -y greetd"*"dnf5 install -y --nogpgcheck"* ]]
	[[ "$output" == *"noctalia-nightly umbriel-nightly luciole-nightly noctalia-greeter xdg-desktop-portal-umbriel-nightly"* ]]
	[[ "$output" == *"noctalia-nightly"*"dnf5 remove -y terra-release"* ]]
	[[ "$output" == *"dnf5 remove -y terra-gpg-keys"* ]]
}

@test "60-noctalia-stack: configures Noctalia Greeter and the Umbriel session" {
	run bb "${STACK_SRC}" --dry-run
	[ "$status" -eq 0 ]

	[[ "$output" == *'command = "/usr/bin/noctalia-greeter-session -- --session umbriel"'* ]]
	[[ "$output" == *'user = "greetd"'* ]]
	[[ "$output" == *"WantedBy=umbriel-session.target"* ]]
	[[ "$output" == *"add greetd to group video"* ]]
	[[ "$output" == *"add greetd to group input"* ]]
	[[ "$output" == *"add greetd to group render"* ]]
	[[ "$output" == *"systemctl disable gdm.service"* ]]
	[[ "$output" == *"systemctl enable greetd.service"* ]]
	[[ "$output" == *"systemctl --global enable noctalia.service"* ]]
}

@test "60-noctalia-stack: dry run executes no external commands" {
	for command in dnf5 systemctl usermod rpm getent systemd-sysusers; do
		cat >"${STUB_BIN}/${command}" <<EOF
#!/usr/bin/env bash
touch "${MARKER}"
exit 99
EOF
		chmod +x "${STUB_BIN}/${command}"
	done

	run env PATH="${STUB_BIN}:${PATH}" bb "${STACK_SRC}" --dry-run
	[ "$status" -eq 0 ]
	[ ! -e "${MARKER}" ]
}

@test "60-noctalia-stack: is executable and uses the Babashka shebang" {
	[ -x "${STACK_SRC}" ]

	run head -n 1 "${STACK_SRC}"
	[ "$status" -eq 0 ]
	[ "$output" = "#!/usr/bin/env bb" ]
}
