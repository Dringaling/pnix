#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Mock BATS tests for scripts/vm-test.sh and Makefile test-vm* targets (Modules 214/215).

load ../../helper

setup() {
	export PNIX_ROOT
	PNIX_ROOT="$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)"
	export PNIX_VM_LOG_ROOT="$BATS_TEST_TMPDIR/logs"
	export PNIX_VM_LOCK_DIR="$BATS_TEST_TMPDIR/locks"
	export MOCK_VM_LOG="$BATS_TEST_TMPDIR/vm.log"
	export MOCK_VM_RC=0
	MOCK_VM="$BATS_TEST_TMPDIR/mock-pnix-vm"
	cat >"$MOCK_VM" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_VM_LOG:?}"
exit "${MOCK_VM_RC:-0}"
EOF
	chmod +x "$MOCK_VM"
	export PNIX_VM="$MOCK_VM"
}

@test "vm-test: fails clearly when PNIX_VM binary is missing" {
	PNIX_VM="/nonexistent/pnix-vm" run bash "$PNIX_ROOT/scripts/vm-test.sh"
	[ "$status" -ne 0 ]
	[[ "$output" == *"pnix-vm-lab"* ]]
}

@test "vm-test: rejects out-of-range VM slot outside t1..t10" {
	run bash "$PNIX_ROOT/scripts/vm-test.sh" --vm pnix-void-t11
	[ "$status" -ne 0 ]
	[[ "$output" == *"invalid VM slot"* ]]
}

@test "vm-test: install phase invokes pnix-vm test with baseline capture and writes meta.env" {
	run bash "$PNIX_ROOT/scripts/vm-test.sh" --vm pnix-void-t1 --profile tmux --phase install
	[ "$status" -eq 0 ]
	grep -q 'test pnix-void-t1 --transfer ssh' "$MOCK_VM_LOG"
	grep -q 'baseline-pkgs.txt' "$MOCK_VM_LOG"
	grep -q "pnix-install -y 'tmux'" "$MOCK_VM_LOG"
	! grep -q 'pnix-remove' "$MOCK_VM_LOG"
	local meta
	meta="$(find "$PNIX_VM_LOG_ROOT" -name meta.env | head -n1)"
	[ -f "$meta" ]
	grep -q '^EXIT_CODE=0$' "$meta"
	grep -q '^PROFILE=tmux$' "$meta"
}

@test "vm-test: remove phase with --no-reset runs pnix-remove, pnix-gc and baseline diff" {
	run bash "$PNIX_ROOT/scripts/vm-test.sh" --vm pnix-void-t2 --profile tmux --phase remove --no-reset --stop
	[ "$status" -eq 0 ]
	grep -q -- '--no-reset' "$MOCK_VM_LOG"
	grep -q -- '--stop' "$MOCK_VM_LOG"
	grep -q "pnix-remove -y 'tmux'" "$MOCK_VM_LOG"
	grep -q 'pnix-gc -y' "$MOCK_VM_LOG"
	grep -q 'lost-pkgs.txt' "$MOCK_VM_LOG"
}

@test "vm-test: --release creates temporary tarball and uses http transfer" {
	run bash "$PNIX_ROOT/scripts/vm-test.sh" --release --vm pnix-void-t1
	[ "$status" -eq 0 ]
	grep -q -- '--transfer http' "$MOCK_VM_LOG"
	grep -q 'pnix-release-.*\.tar\.gz' "$MOCK_VM_LOG"
}

@test "vm-test: propagates non-zero exit code from pnix-vm" {
	MOCK_VM_RC=17 run bash "$PNIX_ROOT/scripts/vm-test.sh" --vm pnix-void-t1 --profile tmux
	[ "$status" -eq 17 ]
	local meta
	meta="$(find "$PNIX_VM_LOG_ROOT" -name meta.env | head -n1)"
	grep -q '^EXIT_CODE=17$' "$meta"
}

@test "vm-test: Makefile test-vm-profile requires PROFILE=<name>" {
	run make -C "$PNIX_ROOT" test-vm-profile
	[ "$status" -eq 2 ]
	[[ "$output" == *"PROFILE=<name> is required"* ]]
}

@test "vm-test multi-worker: rejects --jobs out of 1..10 range" {
	run bash "$PNIX_ROOT/scripts/vm-test.sh" --jobs 11 --profiles "a,b"
	[ "$status" -eq 2 ]
	[[ "$output" == *"invalid --jobs"* ]]
}

@test "vm-test multi-worker: runs batch across slots with auto --stop and prints summary" {
	run bash "$PNIX_ROOT/scripts/vm-test.sh" --jobs 2 --profiles "tmux,git,vim"
	[ "$status" -eq 0 ]
	[[ "$output" == *"PROFILE"* ]]
	[[ "$output" == *"tmux"* ]]
	[[ "$output" == *"git"* ]]
	[[ "$output" == *"vim"* ]]
	[[ "$output" == *"PASS"* ]]
	grep -q 'pnix-void-t1.*--stop' "$MOCK_VM_LOG"
	grep -q 'pnix-void-t2.*--stop' "$MOCK_VM_LOG"
}

@test "vm-test multi-worker: warns when --jobs exceeds recommended 3 workers" {
	run bash "$PNIX_ROOT/scripts/vm-test.sh" --jobs 4 --profiles "tmux,git"
	[ "$status" -eq 0 ]
	[[ "$output" == *"exceeds recommended 2-3 workers"* ]]
}
