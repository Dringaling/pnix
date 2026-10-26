PREFIX ?= /usr/local
BINDIR ?= $(DESTDIR)$(PREFIX)/bin
SCRIPTS = init install remove gc

.PHONY: all install uninstall

all:
	@echo "Dùng 'sudo make install' để tạo symlink vào $(BINDIR)"
	@echo "Dùng 'sudo make uninstall' để gỡ bỏ"

install:
	@chmod +x bin/*.sh
	@mkdir -p $(BINDIR)
	@for s in $(SCRIPTS); do \
		echo "Symlink: bin/voix-$$s.sh -> $(BINDIR)/voix-$$s"; \
		ln -sf $(CURDIR)/bin/voix-$$s.sh $(BINDIR)/voix-$$s; \
	done
	@echo "==> Đã cài đặt thành công toàn bộ lệnh voix-* vào $(BINDIR)"

uninstall:
	@for s in $(SCRIPTS); do \
		echo "Xóa: $(BINDIR)/voix-$$s"; \
		rm -f $(BINDIR)/voix-$$s; \
	done
	@echo "==> Đã gỡ bỏ toàn bộ lệnh voix-*"