# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# The Makefile is only a router: install.sh and uninstall.sh hold the real
# logic (scope, vendor extraction, symlinks, PATH block, configuration).
PREFIX ?= /usr/local
DESTDIR ?=

.PHONY: all install uninstall test lint configure check-profiles

all:
	@echo "Dùng 'make install' để cài pnix (hỏi cài cho user hay system)"
	@echo "Dùng 'make uninstall' để gỡ bỏ"
	@echo "Dùng 'make configure' để chọn lại ngôn ngữ và editor"
	@echo "Dùng 'make test' để chạy bộ test BATS"

configure:
	@PNIX_ROOT=$(CURDIR) bash $(CURDIR)/scripts/install-configure.sh

test:
	@bats tests/

check-profiles:
	@scripts/check-profiles.sh

lint:
	@shfmt -w .
	@shellcheck -x bin/*.sh drivers/*/*.sh utils/*.sh scripts/*.sh install.sh uninstall.sh tests/cleanup.sh tests/helper.bash tests/mocks/*
	@scripts/check-frontend-neutral.sh

install:
	@DESTDIR="$(DESTDIR)" PREFIX="$(PREFIX)" bash $(CURDIR)/install.sh

uninstall:
	@DESTDIR="$(DESTDIR)" PREFIX="$(PREFIX)" bash $(CURDIR)/uninstall.sh
