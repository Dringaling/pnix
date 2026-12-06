# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# The Makefile is only a router: install.sh and uninstall.sh hold the real
# logic (XDG user install, vendor extraction, symlinks, PATH block, config).

.PHONY: all install uninstall test lint configure check-profiles

all:
	@echo "Dùng 'make install' để cài pnix cho người dùng hiện tại (chuẩn XDG)"
	@echo "Dùng 'make uninstall' để gỡ bỏ"
	@echo "Dùng 'make configure' để chọn lại ngôn ngữ và editor"
	@echo "Dùng 'make test' để chạy bộ test BATS"

configure:
	@PNIX_ROOT=$(CURDIR) bash $(CURDIR)/scripts/install-configure.sh

test:
	@setsid bats --tap tests/ < /dev/null 2>&1 | awk ' \
		{ print; fflush() } \
		/^not ok/ { flag=1; err=1 } \
		/^ok / { flag=0 } \
		flag { summary = summary $$0 "\n" } \
		END { \
			if (err) { \
				print "\n========== SUMMARY ERRORS TEST =========="; \
				printf "%s", summary; \
				exit 1; \
			} \
		}'

check-profiles:
	@scripts/check-profiles.sh

lint:
	@shfmt -w .
	@shellcheck -x bin/*.sh drivers/*/*.sh utils/*.sh scripts/*.sh install.sh uninstall.sh tests/cleanup.sh tests/helper.bash tests/mocks/*
	@scripts/check-frontend-neutral.sh

install:
	@bash $(CURDIR)/install.sh

uninstall:
	@bash $(CURDIR)/uninstall.sh
