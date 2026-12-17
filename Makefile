# make install: build, put `brave` on PATH, link the skill for Claude Code and opencode,
# register the native host of the Brave CLI Bridge extension.
PREFIX ?= $(shell [ -d /opt/homebrew/bin ] && echo /opt/homebrew || echo /usr/local)
BIN := $(CURDIR)/.build/release/brave
SKILL := $(CURDIR)/Skill/brave-browser
SKILL_DIRS := $(HOME)/.claude/skills $(HOME)/.config/opencode/skills
# Brave reads native messaging hosts from Chrome's folder, not from one of its own.
NMH := $(HOME)/Library/Application Support/Google/Chrome/NativeMessagingHosts
NMH_FILE := $(NMH)/com.brave_cli.bridge.json

.PHONY: build install uninstall test test-live

build:
	swift build -c release

install: build
	Extension/gen.sh
	ln -sf "$(BIN)" "$(PREFIX)/bin/brave"
	@for d in $(SKILL_DIRS); do \
	  if [ -d "$$(dirname "$$d")" ]; then mkdir -p "$$d" && ln -sfn "$(SKILL)" "$$d/brave-browser" && echo "skill → $$d/brave-browser"; fi; \
	done
	@mkdir -p "$(NMH)"
	@printf '{\n  "name": "com.brave_cli.bridge",\n  "description": "brave-cli: gives the Brave CLI Bridge extension its token",\n  "path": "%s",\n  "type": "stdio",\n  "allowed_origins": ["chrome-extension://kgjaabgfkmkmepajeldfoogcjcofomec/"]\n}\n' "$(BIN)" > "$(NMH_FILE)"
	@echo "native host → $(NMH_FILE)"
	@# The daemon of the new build starts with this command and the extension needs a moment to find it.
	@for i in 1 2 3 4 5 6 7 8 9 10 11 12; do "$(BIN)" --ext reload >/dev/null 2>&1 && { echo "extension reloaded"; exit 0; }; sleep 0.5; done; echo "extension NOT reloaded (not connected): run brave --ext reload once Brave is up"
	@echo "Installed $(PREFIX)/bin/brave. In Claude Code, add \"Bash(brave:*)\" to permissions.allow in ~/.claude/settings.json to skip the prompts."
	@echo "First time: at brave://extensions turn on Developer mode, Load unpacked: $(CURDIR)/Extension/bridge, then in its Details turn on Allow User Scripts (and Allow in Private for private windows)."

uninstall:
	-"$(BIN)" stop 2>/dev/null
	@if [ "$$(readlink "$(PREFIX)/bin/brave")" = "$(BIN)" ]; then rm "$(PREFIX)/bin/brave" && echo "removed $(PREFIX)/bin/brave"; fi
	@for d in $(SKILL_DIRS); do \
	  if [ "$$(readlink "$$d/brave-browser")" = "$(SKILL)" ]; then rm "$$d/brave-browser" && echo "removed $$d/brave-browser"; fi; \
	done
	@if [ -f "$(NMH_FILE)" ]; then rm "$(NMH_FILE)" && echo "removed $(NMH_FILE)"; fi

# Local checks (no CI): build, page-script syntax, CLI and daemon smoke test.
test: build
	awk '/static let source = #"""/{f=1;next} /^    """#/{f=0} f' Sources/brave/PageAgent.swift > "$${TMPDIR:-/tmp}/brave-agent.js"
	node --check "$${TMPDIR:-/tmp}/brave-agent.js"
	awk '/static let mainSource = #"""/{f=1;next} /^    """#/{f=0} f' Sources/brave/PageAgent.swift > "$${TMPDIR:-/tmp}/brave-main.js"
	node --check "$${TMPDIR:-/tmp}/brave-main.js"
	node --check Extension/bridge/background.js
	node --check Extension/bridge/options.js
	node Tests/extension.cjs
	Tests/smoke.sh
	swift test

# Live check against the real Brave (not part of `test`): needs the extension on; opens background tabs and closes them.
test-live: build
	Tests/live.sh
