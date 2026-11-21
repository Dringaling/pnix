# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
PREFIX ?= /usr/local
BINDIR ?= $(DESTDIR)$(PREFIX)/bin
SCRIPTS = init install remove gc list why edit search select create-profile update-profile add-profile

.PHONY: all install uninstall test lint configure

all:
	@echo "Dùng 'sudo make install' để tạo symlink vào $(BINDIR)"
	@echo "Dùng 'sudo make uninstall' để gỡ bỏ"
	@echo "Dùng 'make configure' để chọn lại ngôn ngữ và editor"
	@echo "Dùng 'make test' để chạy bộ test BATS"

configure:
	@PNIX_ROOT=$(CURDIR) $(CURDIR)/scripts/install-configure.sh

test:
	@bats tests/

lint:
	@shfmt -w .
	@shellcheck -x bin/*.sh drivers/*/*.sh utils/*.sh scripts/*.sh install.sh uninstall.sh tests/cleanup.sh tests/helper.bash tests/mocks/*

install:
	@chmod +x bin/*.sh scripts/*.sh
	@PNIX_ROOT=$(CURDIR) $(CURDIR)/scripts/extract-vendor-docs.sh
	@for t in micro gum fzf; do \
		for b in vendor/$$t/$$(uname -m)/$$t vendor/$$t/$$t; do \
			[ -f "$$b" ] && chmod +x "$$b"; \
		done; \
	done
	@mkdir -p $(BINDIR)
	@for s in $(SCRIPTS); do \
		echo "Symlink: bin/pnix-$$s.sh -> $(BINDIR)/pnix-$$s"; \
		ln -sf $(CURDIR)/bin/pnix-$$s.sh $(BINDIR)/pnix-$$s; \
	done
	@PNIX_ROOT=$(CURDIR) $(CURDIR)/scripts/install-configure.sh
	@echo "==> Đã cài đặt thành công toàn bộ lệnh pnix-* vào $(BINDIR)"

uninstall:
	@for s in $(SCRIPTS); do \
		echo "Xóa: $(BINDIR)/pnix-$$s"; \
		rm -f $(BINDIR)/pnix-$$s; \
	done
	@echo "==> Đã gỡ bỏ toàn bộ lệnh pnix-*"
