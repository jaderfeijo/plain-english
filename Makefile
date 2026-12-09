PREFIX ?= /usr/local
BINDIR := $(PREFIX)/bin
NAME := pe
VERSION := $(shell sed -n 's/^let version = "\(.*\)"/\1/p' Sources/pe/main.swift)
RELEASE_BIN := .build/release/$(NAME)
DIST := dist/$(NAME)-$(VERSION)-macos-arm64.tar.gz

.PHONY: all build release run install uninstall dist clean help

all: build

help: ## Show the available targets
	@grep -E '^[a-z]+:.*##' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  make %-10s %s\n", $$1, $$2}'

build: ## Build a debug binary at .build/debug/pe
	swift build

release: ## Build an optimised binary at .build/release/pe
	swift build -c release

run: build ## Run the debug build, e.g. make run ARGS="-i 'list my files'"
	.build/debug/$(NAME) $(ARGS)

install: release ## Install pe to $(PREFIX)/bin (override with PREFIX=...)
	install -d "$(BINDIR)"
	install -m 755 $(RELEASE_BIN) "$(BINDIR)/$(NAME)"

uninstall: ## Remove pe from $(PREFIX)/bin
	rm -f "$(BINDIR)/$(NAME)"

dist: release ## Package the release binary into dist/ for a GitHub release
	mkdir -p dist
	tar -czf $(DIST) -C .build/release $(NAME)
	shasum -a 256 $(DIST)

clean: ## Remove build output
	swift package clean
	rm -rf .build dist
