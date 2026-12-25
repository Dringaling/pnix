# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# The Makefile is only a router: install.sh, uninstall.sh, and scripts/ hold
# the real logic (XDG user install, vendor extraction, test routing, lint).

_TEST_CMD := $(firstword $(MAKECMDGOALS))

ifneq ($(filter test-core test-drivers test-driver test-profiles test-profile,$(_TEST_CMD)),)
_POS_ARGS := $(wordlist 2,$(words $(MAKECMDGOALS)),$(MAKECMDGOALS))
.PHONY: test-core test-drivers test-driver test-profiles test-profile $(_POS_ARGS)

test-core:
	@PNIX_ROOT=$(CURDIR) $(CURDIR)/scripts/test-runner.sh core $(TARGET) $(_POS_ARGS)

test-drivers:
	@PNIX_ROOT=$(CURDIR) $(if $(ALL),ALL="$(ALL)") $(if $(DRIVER),DRIVER="$(DRIVER)") $(if $(TARGET),DRIVER="$(TARGET)") $(CURDIR)/scripts/test-runner.sh drivers $(_POS_ARGS)

test-driver:
	@PNIX_ROOT=$(CURDIR) $(if $(DRIVER),DRIVER="$(DRIVER)") $(if $(TARGET),DRIVER="$(TARGET)") $(CURDIR)/scripts/test-runner.sh driver $(_POS_ARGS)

test-profiles:
	@PNIX_ROOT=$(CURDIR) $(if $(ALL),ALL="$(ALL)") $(if $(DISTRO),DISTRO="$(DISTRO)") $(if $(TARGET),DISTRO="$(TARGET)") $(CURDIR)/scripts/test-runner.sh profiles $(_POS_ARGS)

test-profile:
	@PNIX_ROOT=$(CURDIR) $(if $(DISTRO),DISTRO="$(DISTRO)") $(CURDIR)/scripts/test-runner.sh profile $(TARGET) $(_POS_ARGS)

$(foreach arg,$(sort $(_POS_ARGS)),$(eval $(arg):;@:))
else
PNIX_VM ?= pnix-vm

.PHONY: all build build-core test-go install uninstall tests test-host test-cores test-drivers test-profiles test-vm test-vm-profile test-vm-release lint configure reconfig-views check-profiles

all:
	@echo "Dùng 'make build-core' để biên dịch binary Go pnix-core (cần profile pnix-dev)"
	@echo "Dùng 'make test-go' để chạy Go unit tests trong core/"
	@echo "Dùng 'make install' để cài pnix cho người dùng hiện tại (chuẩn XDG)"
	@echo "Dùng 'make uninstall' để gỡ bỏ"
	@echo "Dùng 'make configure' để chọn lại ngôn ngữ và editor"
	@echo "Dùng 'make reconfig-views' để tùy chỉnh và kiểm tra ~/.config/pnix/views.tsv"
	@echo "Dùng 'make tests' để chạy toàn bộ bộ test (core + mọi driver + mọi distro profile)"
	@echo "Dùng 'make test-host' để chạy nhanh bộ test cho đúng máy hiện tại (core + driver máy + profile distro máy)"
	@echo "Dùng 'make test-cores' hoặc 'make test-core <nhóm|suite>' để chạy test core"
	@echo "Dùng 'make test-drivers [backend|all]' hoặc 'make test-driver <backend>' để chạy test driver"
	@echo "Dùng 'make test-profiles [distro|all]' hoặc 'make test-profile [<distro>/]<tên>' để chạy test profile"

configure:
	@PNIX_ROOT=$(CURDIR) bash $(CURDIR)/scripts/install-configure.sh

reconfig-views:
	@PNIX_ROOT=$(CURDIR) bash $(CURDIR)/scripts/reconfig-views.sh

tests:
	@if command -v go > /dev/null 2>&1; then \
		$(MAKE) build-core && $(MAKE) test-go; \
	else \
		echo "[WARN] 'go' not found in PATH — skipping build-core & test-go; running BATS with existing binary" >&2; \
	fi
	@PNIX_ROOT=$(CURDIR) $(CURDIR)/scripts/test-runner.sh all

test-host:
	@if command -v go > /dev/null 2>&1; then \
		$(MAKE) build-core && $(MAKE) test-go; \
	else \
		echo "[WARN] 'go' not found in PATH — skipping build-core & test-go; running BATS with existing binary" >&2; \
	fi
	@PNIX_ROOT=$(CURDIR) $(CURDIR)/scripts/test-runner.sh host

test-go:
	@if ! command -v go > /dev/null 2>&1; then \
		echo "[WARN] 'go' not found in PATH — skipping Go unit tests (install profile 'pnix-dev')" >&2; \
		exit 0; \
	fi
	@cd $(CURDIR)/core && CGO_ENABLED=0 go test -timeout "$${PNIX_GO_TEST_TIMEOUT:-1m}" ./...

test-cores:
	@PNIX_ROOT=$(CURDIR) $(CURDIR)/scripts/test-runner.sh cores

test-drivers:
	@PNIX_ROOT=$(CURDIR) $(if $(ALL),ALL="$(ALL)") $(if $(DRIVER),DRIVER="$(DRIVER)") $(CURDIR)/scripts/test-runner.sh drivers

test-profiles:
	@PNIX_ROOT=$(CURDIR) $(if $(ALL),ALL="$(ALL)") $(if $(DISTRO),DISTRO="$(DISTRO)") $(CURDIR)/scripts/test-runner.sh profiles

check-profiles:
	@scripts/check-profiles.sh

test-vm:
	@PNIX_ROOT=$(CURDIR) PNIX_VM="$(PNIX_VM)" $(CURDIR)/scripts/vm-test.sh \
		$(if $(VM),--vm "$(VM)") \
		$(if $(NO_RESET),--no-reset) \
		$(if $(STOP),--stop) \
		$(if $(SKIP_REMOVE),--skip-remove)

test-vm-profile:
	@test -n "$(PROFILE)" || { echo "error: PROFILE=<name> is required (e.g. make test-vm-profile PROFILE=tmux)" >&2; exit 2; }
	@PNIX_ROOT=$(CURDIR) PNIX_VM="$(PNIX_VM)" $(CURDIR)/scripts/vm-test.sh \
		--profile "$(PROFILE)" \
		$(if $(VM),--vm "$(VM)") \
		$(if $(PHASE),--phase "$(PHASE)") \
		$(if $(NO_RESET),--no-reset) \
		$(if $(STOP),--stop) \
		$(if $(SKIP_REMOVE),--skip-remove)

test-vm-release:
	@PNIX_ROOT=$(CURDIR) PNIX_VM="$(PNIX_VM)" $(CURDIR)/scripts/vm-test.sh \
		--release \
		$(if $(PROFILE),--profile "$(PROFILE)") \
		$(if $(VM),--vm "$(VM)") \
		$(if $(NO_RESET),--no-reset) \
		$(if $(STOP),--stop)

build: build-core

build-core:
	@if ! command -v go > /dev/null 2>&1; then \
		echo "[WARN] 'go' not found in PATH — skipping pnix-core build (install profile 'pnix-dev' or use pnix-installer release tarball)" >&2; \
		exit 1; \
	fi
	@mkdir -p $(CURDIR)/libexec
	@cd $(CURDIR)/core && CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o $(CURDIR)/libexec/pnix-core ./cmd/pnix-core
	@echo "[INFO] Built $(CURDIR)/libexec/pnix-core"

lint:
	@shfmt -w .
	@shellcheck -x bin/*.sh drivers/*/*.sh utils/*.sh scripts/*.sh install.sh uninstall.sh tests/cleanup.sh tests/helper.bash tests/mocks/*
	@scripts/check-frontend-neutral.sh

install:
	@bash $(CURDIR)/install.sh

uninstall:
	@bash $(CURDIR)/uninstall.sh
endif
