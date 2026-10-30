# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
PREFIX ?= /usr/local
BINDIR ?= $(DESTDIR)$(PREFIX)/bin
SCRIPTS = init install remove gc list why edit

.PHONY: all install uninstall test lint

all:
	@echo "Dùng 'sudo make install' để tạo symlink vào $(BINDIR)"
	@echo "Dùng 'sudo make uninstall' để gỡ bỏ"
	@echo "Dùng 'make test' để chạy bộ test BATS"

test:
	@bats tests/

lint:
	@shfmt -w .
	@shellcheck -x bin/*.sh drivers/*/*.sh utils/*.sh install.sh uninstall.sh tests/cleanup.sh tests/helper.bash tests/mocks/*

install:
	@chmod +x bin/*.sh
	@mkdir -p $(BINDIR)
	@for s in $(SCRIPTS); do \
		echo "Symlink: bin/pnix-$$s.sh -> $(BINDIR)/pnix-$$s"; \
		ln -sf $(CURDIR)/bin/pnix-$$s.sh $(BINDIR)/pnix-$$s; \
	done
	@echo "==> Đã cài đặt thành công toàn bộ lệnh pnix-* vào $(BINDIR)"

uninstall:
	@for s in $(SCRIPTS); do \
		echo "Xóa: $(BINDIR)/pnix-$$s"; \
		rm -f $(BINDIR)/pnix-$$s; \
	done
	@echo "==> Đã gỡ bỏ toàn bộ lệnh pnix-*"
