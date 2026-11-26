#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# drivers/apt/remove-guards.sh - apt-specific removal flag guards.
# Sourced by pnix_reject_recursive_flags in utils/common.sh.

pnix_backend_reject_recursive_flags() {
  local flag
  for flag in "$@"; do
    case "$flag" in
      --autoremove* | --auto-remove*) ;;
      *) continue ;;
    esac
    log_err_t msg.refusing_recursive_dependency_removal_flag "$flag"
    log_err_t msg.pnix_remove_only_removes_its_own
    return 1
  done
  return 0
}
