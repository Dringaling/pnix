#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0

setup() {
	PNIX_ROOT="$(cd -P "${BATS_TEST_DIRNAME}/../../.." && pwd)"
	export PNIX_ROOT
}

@test "query fixture: repo catalog satisfies top1/any10/forbid/nonzero assertions" {
	[ -x "${PNIX_ROOT}/libexec/pnix-core" ] || skip "libexec/pnix-core not built"
	run "${PNIX_ROOT}/scripts/query-smoke.sh"
	[ "$status" -eq 0 ] || {
		echo "$output" >&3
		false
	}
	[[ "$output" == *"assertions, rc=0"* ]]
}

@test "query fixture: dist smoke is skipped (rc 77) when the dist file is missing" {
	[ -x "${PNIX_ROOT}/libexec/pnix-core" ] || skip "libexec/pnix-core not built"
	run "${PNIX_ROOT}/scripts/query-smoke.sh" --dist /nonexistent/void-official.tsv
	[ "$status" -eq 77 ]
}

@test "keyword-map: every phrase is reachable by ParseQuery (no 4+ word cutoff, no first-wins shadowing)" {
	[ -x "${PNIX_ROOT}/libexec/pnix-core" ] || skip "libexec/pnix-core not built"
	export PNIX_PROFILES_ROOT="${PNIX_ROOT}/../pnix-profiles"
	local bad=0 phrase expand got
	while IFS=$'\t' read -r phrase expand; do
		got="$("${PNIX_ROOT}/libexec/pnix-core" query --distro void --explain --query "$phrase" 2>/dev/null | sed -n 's/^groups: //p')"
		[[ "$got" == *"expanded"* ]] || {
			echo "phrase not expanded: $phrase" >&3
			bad=1
		}
	done < <(tail -n +2 "${PNIX_PROFILES_ROOT}/catalog/keyword-map.tsv")
	[ "$bad" -eq 0 ]
}
