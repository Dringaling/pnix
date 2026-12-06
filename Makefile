# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# The Makefile is only a router: install.sh, uninstall.sh, and scripts/ hold
# the real logic (XDG user install, vendor extraction, test routing, lint).

_TEST_CMD := $(firstword $(MAKECMDGOALS))

ifneq ($(filter test-core test-profile,$(_TEST_CMD)),)
_POS_ARGS := $(wordlist 2,$(words $(MAKECMDGOALS)),$(MAKECMDGOALS))
.PHONY: test-core test-profile $(_POS_ARGS)

test-core:
	@PNIX_ROOT=$(CURDIR) $(CURDIR)/scripts/test-runner.sh core $(TARGET) $(_POS_ARGS)

test-profile:
	@PNIX_ROOT=$(CURDIR) $(CURDIR)/scripts/test-runner.sh profile $(TARGET) $(_POS_ARGS)

$(foreach arg,$(sort $(_POS_ARGS)),$(eval $(arg):;@:))
else
.PHONY: all install uninstall tests test-cores test-profiles lint configure check-profiles

all:
	@echo "Dùng 'make install' để cài pnix cho người dùng hiện tại (chuẩn XDG)"
	@echo "Dùng 'make uninstall' để gỡ bỏ"
	@echo "Dùng 'make configure' để chọn lại ngôn ngữ và editor"
	@echo "Dùng 'make tests' để chạy toàn bộ bộ test (core + profiles)"
	@echo "Dùng 'make test-cores' hoặc 'make test-core <nhóm|suite>' để chạy test core"
	@echo "Dùng 'make test-profiles' hoặc 'make test-profile <tên>' để chạy test profile"

configure:
	@PNIX_ROOT=$(CURDIR) bash $(CURDIR)/scripts/install-configure.sh

tests:
	@PNIX_ROOT=$(CURDIR) $(CURDIR)/scripts/test-runner.sh all

test-cores:
	@PNIX_ROOT=$(CURDIR) $(CURDIR)/scripts/test-runner.sh cores

test-profiles:
	@PNIX_ROOT=$(CURDIR) $(CURDIR)/scripts/test-runner.sh profiles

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
endif
