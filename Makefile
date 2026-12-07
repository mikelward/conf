# Default target: build everything locally (no install). Running `make`
# with no args builds the binaries in-place so subsequent `make test`
# runs pick them up; it does not touch $HOME or $PREFIX, and it does
# not hit the network on a working checkout. Staying current with vcs
# is the post-merge/post-rewrite hooks' job; run `make vcs-sync` for
# an explicit update.
all: vcs-build

install: install-dotfiles install-vcs

install-dotfiles:
	confinst

# install-vcs explicitly pulls vcs to its remote HEAD before
# building+installing, so an installer always ships the latest even if
# conf hasn't been pulled recently. The recipe sequences vcs-sync and
# vcs-build via sub-make so `make -j install-vcs` doesn't run the
# clone/pull concurrently with the build. Under Santa's Lockdown mode,
# skip the Go build and install the portable version directly so macOS
# does not show a Santa block alert.
install-vcs:
	$(MAKE) vcs-sync
	@if command -v santactl >/dev/null 2>&1 \
		&& santactl status 2>/dev/null | grep -Eqi '^[[:space:]]*Mode[[:space:]]*\|[[:space:]]*Lockdown'; then \
		echo "Santa is in Lockdown mode, so installing the portable vcs" >&2; \
		$(MAKE) -C vcs install-portable; \
	else \
		$(MAKE) vcs-build && $(MAKE) install-vcs-built; \
	fi

# install-vcs-built installs the vcs just built, or, where that binary won't
# run (a Mac whose Santa is in Lockdown mode, or a policy that kills
# unapproved binaries), vcs's portable version: a sh script and a Python one,
# which run under the system's sh and python3.
install-vcs-built:
	@if command -v santactl >/dev/null 2>&1 \
		&& santactl status 2>/dev/null | grep -Eqi '^[[:space:]]*Mode[[:space:]]*\|[[:space:]]*Lockdown'; then \
		echo "Santa is in Lockdown mode, so installing the portable vcs" >&2; \
		$(MAKE) -C vcs install-portable; \
	elif vcs/vcs version >/dev/null 2>&1; then \
		$(MAKE) -C vcs install; \
	else \
		echo "The vcs just built won't run on this machine, so installing its portable version" >&2; \
		$(MAKE) -C vcs install-portable; \
	fi

# vcs-build builds the vcs binary from whatever's currently checked
# out. It does NOT pull from remote -- the post-merge/post-rewrite
# hooks handle staying current as you `git pull`, and `make vcs-sync`
# does it explicitly. Order-only dep on vcs/Makefile clones vcs on a
# fresh conf checkout. The recipe goes straight to vcs/Makefile rather
# than via vcs/vcs because vcs/vcs has no source-file deps in this
# Makefile, so only vcs/Makefile's own freshness checks see the updated
# sources after a pull.
vcs-build: | vcs/Makefile
	$(MAKE) -C vcs

# bootstrap wires the repo-local hooksPath so post-merge/post-rewrite
# keep vcs current after every pull/rebase.
bootstrap: vcs-sync

VCS_URL := https://github.com/mikelward/vcs.git

# Detect "vcs is its own checkout" by testing for vcs/.git rather than
# `git -C vcs rev-parse --git-dir`: the latter walks up and finds the
# parent conf repo when vcs/ exists as a plain directory, which would
# silently `pull` from conf instead of cloning the vcs repo.
vcs-sync:
	git config core.hooksPath gittemplates/hooks
	@if test -e vcs/.git; then git -C vcs pull; else git clone $(VCS_URL) vcs; fi

# Backwards-compatible target name for existing muscle memory.
vcs-fetch: vcs-sync

# vcs/vcs is a real-file target so depending on it from a test target
# only triggers a rebuild when the binary itself changed. vcs/Makefile
# uses real file targets internally, so `$(MAKE) -C vcs` is a no-op
# when sources are unchanged. The order-only dep on vcs/Makefile
# handles fresh clones where the submodule hasn't been checked out
# yet.
vcs/vcs: | vcs/Makefile
	$(MAKE) -C vcs

# Sentinel for "vcs is cloned". Absent on fresh clone of conf; first
# `make` triggers this rule which clones vcs and wires hooksPath.
# Subsequent `make` invocations see vcs/Makefile and skip this.
vcs/Makefile:
	$(MAKE) vcs-sync

# Number of parallel jobs to use for `make test`. Defaults to the CPU count
# (falling back to 8 if nproc isn't available). Override with e.g.
# `make test TEST_JOBS=1` to run tests sequentially.
TEST_JOBS ?= $(shell nproc 2>/dev/null || echo 8)

# .test-cache holds per-target stamp files. Each test target's recipe
# only re-runs when one of its declared source dependencies is newer
# than the stamp, so editing unrelated files (AGENTS.md, README, etc.)
# leaves the suite as a no-op. Optional-tool targets (test-zsh,
# test-fish, test-nu) only touch their stamp when the tool was
# actually present and the tests ran -- so installing the tool later
# automatically re-runs the affected target. `make test-full` wipes
# the cache to force a complete re-run.
CACHE := .test-cache

# `make test` runs every test target in parallel via a recursive make. Each
# test is its own target so GNU make can schedule them concurrently; they are
# independent (each test script creates its own temp dir via mktemp).
# --output-sync=target keeps each target's output grouped instead of
# interleaved (requires GNU make >= 4.0; older versions will warn and ignore).
#
# test-prompt-perf times prompt_line, which only means something on an idle
# machine, so it runs alone once the parallel suites are done rather than as
# part of test-all.
test:
	@$(MAKE) --no-print-directory --output-sync=target -j $(TEST_JOBS) test-all
	@$(MAKE) --no-print-directory test-prompt-perf

# Same as `test`, with TEST_VERBOSE=1 exported so shrc_test_lib's
# start_test / assert_* helpers print per-section banners and per-
# assertion "ok" lines. Useful when attributing stray stderr to the
# right test block or stepping through a debug session. Delegates
# back to `test` so the parallel / output-sync / -j flags live in
# exactly one place.
test-verbose:
	@TEST_VERBOSE=1 $(MAKE) test

# Force every test to re-run by wiping the stamp cache, then dispatch
# to `test`. Used by CI and when verifying after installing a new
# optional tool.
test-full:
	@rm -rf $(CACHE)
	@$(MAKE) test

test-all: \
	test-dash \
	test-ksh \
	test-bash \
	test-zsh \
	test-prompt \
	test-prompt-zsh \
	test-vcs \
	test-vcs-zsh \
	test-fish \
	test-nu \
	test-mesh \
	test-elvish \
	test-lint \
	test-env \
	test-profile \
	test-gitconfig \
	test-makefile \
	test-claude-settings \
	test-claude-statusline \
	test-session-start-hook \
	test-install-ci-shells \
	test-amethyst \
	test-karabiner \
	test-kitty \
	test-rule-size \
	test-portable-sed \
	test-hypr \
	test-sway \
	test-tidewm

$(CACHE):
	@mkdir -p $@

# Targets group by what's under test, not by which interpreter runs the
# driver. shrc_test.sh runs under bash and zsh (the two shells whose
# functions we actually care about). The dash target only runs
# shrc_dash_test.sh, which regression-tests that sourcing shrc under
# dash falls into the failsafe-mode short-circuit cleanly -- we don't try
# to make every shrc function work under dash semantics. The prompt and
# VCS drivers use bash/zsh-only syntax (here-strings, arrays), and run
# under both: test-prompt and test-vcs under bash, and test-prompt-zsh
# and test-vcs-zsh under zsh, which is optional like test-zsh.

# shrc_dash_test.sh sources `shrc` under dash and symlinks shrc.vcs into
# $HOME/.shrc.vcs to regression-test the failsafe-mode short-circuit, so
# both files belong in the stamp deps even though dash never sources
# shrc.vcs as a normal user.
$(CACHE)/test-dash.stamp: shrc shrc.vcs bashrc.fuzzycomplete shrc_test_lib.sh \
                          shrc_dash_test.sh | $(CACHE)
	@dash shrc_dash_test.sh
	@touch $@
test-dash: $(CACHE)/test-dash.stamp

# ksh is bottom-tier alongside dash: shrc's failsafe short-circuit routes
# it to a bare prompt, so this only parse-checks shrc and confirms the
# short-circuit fires. mksh is the proxy (most-shipped, most POSIX-strict
# ksh) and optional -- skip when it isn't installed, mirroring the other
# optional-shell targets; CI installs it via install-ci-shells.sh.
$(CACHE)/test-ksh.stamp: shrc shrc.vcs shrc_test_lib.sh shrc_ksh_test.sh | $(CACHE)
	@if command -v mksh >/dev/null 2>&1; then \
		mksh -n shrc && \
		mksh shrc_ksh_test.sh && \
		touch $@; \
	else \
		echo "SKIP: test-ksh (mksh not installed)"; \
	fi
test-ksh: $(CACHE)/test-ksh.stamp

# The suites also assert on files they don't source -- inputrc and the
# atuin config -- so those are dependencies too: editing one has to
# re-run the test that guards it, not leave a stale stamp claiming pass.
$(CACHE)/test-bash.stamp: shrc bashrc.fuzzycomplete shrc_test_lib.sh \
                          shrc_test.sh shrc_bash_test.sh \
                          inputrc config/atuin/config.toml | $(CACHE)
	@bash shrc_test.sh
	@bash shrc_bash_test.sh
	@touch $@
test-bash: $(CACHE)/test-bash.stamp

# zsh is optional; skip gracefully when it isn't installed. Only touch
# the stamp when zsh was actually present and the tests ran, otherwise
# installing zsh later wouldn't trigger a re-run.
$(CACHE)/test-zsh.stamp: shrc shrc_test_lib.sh shrc_test.sh shrc_zsh_test.sh \
                         config/atuin/config.toml | $(CACHE)
	@if command -v zsh >/dev/null 2>&1; then \
		zsh shrc_test.sh && zsh shrc_zsh_test.sh && touch $@; \
	else \
		echo "SKIP: test-zsh (zsh not installed)"; \
	fi
test-zsh: $(CACHE)/test-zsh.stamp

$(CACHE)/test-prompt.stamp: shrc shrc_test_lib.sh shrc_prompt_test.sh | $(CACHE)
	@bash shrc_prompt_test.sh
	@touch $@
test-prompt: $(CACHE)/test-prompt.stamp

$(CACHE)/test-prompt-zsh.stamp: shrc shrc_test_lib.sh shrc_prompt_test.sh | $(CACHE)
	@if command -v zsh >/dev/null 2>&1; then \
		zsh shrc_prompt_test.sh && touch $@; \
	else \
		echo "SKIP: test-prompt-zsh (zsh not installed)"; \
	fi
test-prompt-zsh: $(CACHE)/test-prompt-zsh.stamp

$(CACHE)/test-prompt-perf.stamp: shrc shrc_test_lib.sh shrc_prompt_perf_test.sh | $(CACHE)
	@bash shrc_prompt_perf_test.sh
	@touch $@
test-prompt-perf: $(CACHE)/test-prompt-perf.stamp

# test-vcs depends on vcs/vcs (the real binary, not the PHONY vcs-build)
# so a binary rebuild invalidates the stamp and the tests re-run. No
# fetch is triggered by `make test`.
$(CACHE)/test-vcs.stamp: shrc shrc.vcs shrc_test_lib.sh shrc_vcs_test.sh vcs/vcs | $(CACHE)
	@PATH="$(CURDIR)/vcs:$$PATH" bash shrc_vcs_test.sh
	@touch $@
test-vcs: $(CACHE)/test-vcs.stamp

$(CACHE)/test-vcs-zsh.stamp: shrc shrc.vcs shrc_test_lib.sh shrc_vcs_test.sh vcs/vcs | $(CACHE)
	@if command -v zsh >/dev/null 2>&1; then \
		PATH="$(CURDIR)/vcs:$$PATH" zsh shrc_vcs_test.sh && touch $@; \
	else \
		echo "SKIP: test-vcs-zsh (zsh not installed)"; \
	fi
test-vcs-zsh: $(CACHE)/test-vcs-zsh.stamp

# fish_test.sh / fish_prompt_test.sh are bash drivers that test
# config/fish/config.fish; fish itself isn't a hard requirement. The
# fish syntax check (fish -n) lives here too rather than in test-lint
# so that test-lint stays fish-free and caches normally even when fish
# isn't installed. Stamp only touched when fish is present so installing
# fish later re-runs the suite.
$(CACHE)/test-fish.stamp: config/fish/config.fish shrc_test_lib.sh \
                          fish_test.sh fish_prompt_test.sh | $(CACHE)
	@if command -v fish >/dev/null 2>&1; then \
		fish -n config/fish/config.fish && \
		bash fish_test.sh && \
		bash fish_prompt_test.sh && \
		touch $@; \
	else \
		echo "SKIP: test-fish (fish not installed)"; \
	fi
test-fish: $(CACHE)/test-fish.stamp

# Nushell parse + behavioral tests, bundled because both invoke `nu` and
# share the same skip behavior. Stamp only touched when nu is present.
$(CACHE)/test-nu.stamp: config/nushell/config.nu config/nushell/config_test.nu | $(CACHE)
	@if command -v nu >/dev/null 2>&1; then \
		nu --no-config-file --commands 'source config/nushell/config.nu' && \
		nu --no-config-file config/nushell/config_test.nu && \
		touch $@; \
	else \
		echo "SKIP: test-nu (nushell not installed)"; \
	fi
test-nu: $(CACHE)/test-nu.stamp

# mesh_test.sh is a bash driver that tests config/mesh/env.mesh and
# config/mesh/rc.mesh through `mesh -c`; mesh itself isn't a hard requirement.
# Stamp only touched when mesh is present, so installing mesh later re-runs
# the suite. There is no separate syntax-check step: mesh parses a file as one
# unit and refuses to run any of it on a syntax error, so sourcing both files
# in the first test is the parse check.
$(CACHE)/test-mesh.stamp: config/mesh/env.mesh config/mesh/rc.mesh \
                          shrc_test_lib.sh mesh_test.sh | $(CACHE)
	@if command -v mesh >/dev/null 2>&1; then \
		bash mesh_test.sh && touch $@; \
	else \
		echo "SKIP: test-mesh (mesh not installed)"; \
	fi
test-mesh: $(CACHE)/test-mesh.stamp

# elvish_test.sh is a bash driver that tests config/elvish/rc.elv and
# config/elvish/lib/interactive.elv; elvish itself isn't a hard requirement.
# Stamp only touched when elvish is present, so installing elvish later re-runs
# the suite. The parse check is the first test in the file (`elvish
# -compileonly`), so there's no separate syntax step here; lib/interactive.elv
# names $edit:, which only exists when elvish has a terminal, so the only way to
# compile it is the pty test at the end of the driver.
$(CACHE)/test-elvish.stamp: config/elvish/rc.elv config/elvish/lib/interactive.elv \
                            shrc_test_lib.sh elvish_test.sh | $(CACHE)
	@if command -v elvish >/dev/null 2>&1; then \
		bash elvish_test.sh && touch $@; \
	else \
		echo "SKIP: test-elvish (elvish not installed)"; \
	fi
test-elvish: $(CACHE)/test-elvish.stamp

# Static lint/parse checks for non-fish files; bundled into one target
# since each check is sub-second. shellcheck, dash, and bash are all
# required (no skip branch), so the stamp can be touched unconditionally
# at the end and caches normally. Fish syntax check lives in test-fish.
$(CACHE)/test-lint.stamp: shrc shrc.vcs bashrc.fuzzycomplete profile exitrc \
                          gittemplates/hooks/post-checkout \
                          gittemplates/hooks/post-commit \
                          gittemplates/hooks/post-merge \
                          gittemplates/hooks/post-rewrite \
                          gittemplates/hooks/reload-hyprland \
                          scripts/unshallow.sh \
                          scripts/check-rule-size.sh \
                          .claude/hooks/session-start.sh | $(CACHE)
	@shellcheck -s bash -S error .claude/hooks/session-start.sh
	@bash -n .claude/hooks/session-start.sh
	@shellcheck -s sh -S error scripts/unshallow.sh
	@dash -n scripts/unshallow.sh
	@shellcheck -s sh -S error scripts/check-rule-size.sh
	@dash -n scripts/check-rule-size.sh
	@shellcheck -s bash -S error shrc
	@shellcheck -s bash -S error shrc.vcs
	@shellcheck -s bash -S error bashrc.fuzzycomplete
	@dash -n shrc
	@dash -n profile
	@dash -n exitrc
	@dash -n gittemplates/hooks/post-checkout
	@dash -n gittemplates/hooks/post-commit
	@dash -n gittemplates/hooks/post-merge
	@dash -n gittemplates/hooks/post-rewrite
	@dash -n gittemplates/hooks/reload-hyprland
	@bash -n shrc
	@bash -n shrc.vcs
	@bash -n bashrc.fuzzycomplete
	@touch $@
test-lint: $(CACHE)/test-lint.stamp

$(CACHE)/test-env.stamp: env config/environment.d/env.conf env_test.sh shrc_test_lib.sh | $(CACHE)
	@sh env_test.sh
	@touch $@
test-env: $(CACHE)/test-env.stamp

$(CACHE)/test-profile.stamp: profile profile_test.sh shrc_test_lib.sh | $(CACHE)
	@bash profile_test.sh
	@touch $@
test-profile: $(CACHE)/test-profile.stamp

$(CACHE)/test-gitconfig.stamp: gitconfig gitconfig_test.sh shrc_test_lib.sh | $(CACHE)
	@sh gitconfig_test.sh
	@touch $@
test-gitconfig: $(CACHE)/test-gitconfig.stamp

# Order-only dep on vcs/Makefile guarantees the submodule is checked
# out before makefile_test.sh introspects `make -n` / `make -pRrq` --
# otherwise the assertions about bare `make` not hitting the network
# would legitimately fail on a fresh checkout where vcs-build's
# order-only path through vcs/Makefile is still the active recipe.
$(CACHE)/test-makefile.stamp: Makefile makefile_test.sh shrc_test_lib.sh \
                              $(wildcard gittemplates/hooks/*) \
                              | $(CACHE) vcs/Makefile
	@bash makefile_test.sh
	@touch $@
test-makefile: $(CACHE)/test-makefile.stamp

$(CACHE)/test-session-start-hook.stamp: .claude/hooks/session-start.sh \
                          scripts/unshallow.sh \
                          test-tool-versions.sh \
                          session_start_hook_test.sh shrc_test_lib.sh | $(CACHE)
	@sh session_start_hook_test.sh
	@touch $@
test-session-start-hook: $(CACHE)/test-session-start-hook.stamp

$(CACHE)/test-install-ci-shells.stamp: install-ci-shells.sh test-tool-versions.sh \
                          .github/workflows/ci.yml \
                          install_ci_shells_test.sh shrc_test_lib.sh | $(CACHE)
	@sh install_ci_shells_test.sh
	@touch $@
test-install-ci-shells: $(CACHE)/test-install-ci-shells.stamp

$(CACHE)/test-claude-settings.stamp: .claude/settings.json \
                          claude_settings_test.sh shrc_test_lib.sh | $(CACHE)
	@if command -v python3 >/dev/null 2>&1; then \
		sh claude_settings_test.sh && touch $@; \
	else \
		echo "SKIP: test-claude-settings (python3 not installed)"; \
	fi
test-claude-settings: $(CACHE)/test-claude-settings.stamp

$(CACHE)/test-claude-statusline.stamp: claude/statusline.sh \
                          claude_statusline_test.sh shrc_test_lib.sh | $(CACHE)
	@if command -v jq >/dev/null 2>&1; then \
		sh claude_statusline_test.sh && touch $@; \
	else \
		echo "SKIP: test-claude-statusline (jq not installed)"; \
	fi
test-claude-statusline: $(CACHE)/test-claude-statusline.stamp

$(CACHE)/test-amethyst.stamp: amethyst.yml amethyst_test.sh shrc_test_lib.sh | $(CACHE)
	@bash amethyst_test.sh
	@touch $@
test-amethyst: $(CACHE)/test-amethyst.stamp

$(CACHE)/test-karabiner.stamp: \
                          config/karabiner/assets/complex_modifications/pc-alt-tab.json \
                          config/karabiner/assets/complex_modifications/pc-arrows.json \
                          config/karabiner/assets/complex_modifications/pc-terminal.json \
                          config/karabiner/assets/complex_modifications/pc-lock.json \
                          config/karabiner/assets/complex_modifications/pc-nav.json \
                          config/karabiner/assets/complex_modifications/pc-apps.json \
                          config/kitty/kitty.conf \
                          config/ghostty/config \
                          karabiner_test.sh shrc_test_lib.sh | $(CACHE)
	@bash karabiner_test.sh
	@touch $@
test-karabiner: $(CACHE)/test-karabiner.stamp

$(CACHE)/test-kitty.stamp: config/kitty/kitty.conf config/kitty/macos.conf config/kitty/tide-bell \
                          config/kitty/notifications.py \
                          kitty_test.sh shrc_test_lib.sh | $(CACHE)
	@sh kitty_test.sh
	@touch $@
test-kitty: $(CACHE)/test-kitty.stamp

$(CACHE)/test-rule-size.stamp: scripts/check-rule-size.sh AGENTS.md agents/AGENTS.md \
                          .github/workflows/ci.yml \
                          check_rule_size_test.sh shrc_test_lib.sh | $(CACHE)
	@sh check_rule_size_test.sh
	@touch $@
test-rule-size: $(CACHE)/test-rule-size.stamp

# The config's sed calls take only what macOS's BSD sed also takes.
$(CACHE)/test-portable-sed.stamp: shrc shrc.vcs profile exitrc config/fish/config.fish \
                          config/mesh/rc.mesh config/elvish/rc.elv config/nushell/config.nu \
                          config/kitty/tide-bell portable_sed_test.sh shrc_test_lib.sh | $(CACHE)
	@sh portable_sed_test.sh
	@touch $@
test-portable-sed: $(CACHE)/test-portable-sed.stamp

# The Hyprland desktop: hyprland.lua under a stub of Hyprland's Lua API, plus
# presence/parse and script checks. Depends on every file it validates so
# editing any of them re-runs.
$(CACHE)/test-hypr.stamp: hypr_test.sh shrc_test_lib.sh \
                          config/hypr/hyprland.lua \
                          config/hypr/hyprland_test.lua \
                          config/hypr/hyprland.local.lua.template \
                          config/hypr/hyprlock.conf \
                          config/hypr/xdph.conf \
                          config/hypr/scripts/share-picker.sh \
                          config/hypr/scripts/theme.sh \
                          config/hypr/scripts/theme-daemon.sh \
                          config/tide/appearance-hook \
                          config/tide/workspaces.json \
                          config/tide/input.json \
                          config/tide/power.json \
                          config/hypr/scripts/launch-fuzzel.sh \
                          config/waybar/config.jsonc \
                          config/waybar/scripts/power-menu.sh \
                          config/waybar/style.css \
                          config/waybar/style-light.css \
                          config/waybar/common.css \
                          config/waybar/colors-dark.css \
                          config/waybar/colors-light.css \
                          config/fuzzel/fuzzel.ini \
                          config/fuzzel/fuzzel-light.ini \
                          config/swaync/config.json \
                          config/swaync/style.css \
                          config/swaync/style-light.css \
                          config/swaync/common.css \
                          config/swaync/colors-dark.css \
                          config/swaync/colors-light.css \
                          config/uwsm/env \
                          config/uwsm/env-hyprland | $(CACHE)
	@bash hypr_test.sh
	@touch $@
test-hypr: $(CACHE)/test-hypr.stamp

# Static presence/parse checks for the Sway Wayland desktop configs. Depends
# on the shared waybar/theme files too, since sway_test.sh asserts their
# Sway-side behaviour.
$(CACHE)/test-sway.stamp: sway_test.sh shrc_test_lib.sh \
                          config/sway/config \
                          config/sway/config.local.template \
                          config/sway/config.local.example-laptop \
                          config/sway/config.local.example-desktop \
                          config/sway/README.md \
                          config/sway/scripts/lid.sh \
                          config/sway/scripts/idle.sh \
                          config/swaylock/config \
                          config/waybar/config.jsonc \
                          config/waybar/scripts/power-menu.sh \
                          config/hypr/scripts/theme.sh | $(CACHE)
	@bash sway_test.sh
	@touch $@
test-sway: $(CACHE)/test-sway.stamp

# tidewm's config for tide's tidewm session, checked as tidewm reads it,
# against hyprland.lua's app keys.
$(CACHE)/test-tidewm.stamp: tidewm_test.sh shrc_test_lib.sh \
                          config/tidewm/config \
                          config/xdg-desktop-portal-wlr/tidewm \
                          config/hypr/hyprland.lua | $(CACHE)
	@sh tidewm_test.sh
	@touch $@
test-tidewm: $(CACHE)/test-tidewm.stamp

.PHONY: install-vcs-built all install install-dotfiles install-vcs bootstrap \
	vcs-build vcs-sync vcs-fetch \
	test test-verbose test-full test-all test-claude-settings test-claude-statusline test-session-start-hook \
	test-dash test-ksh test-bash test-zsh test-prompt test-prompt-zsh test-prompt-perf \
	test-vcs test-vcs-zsh \
	test-fish test-nu test-mesh test-elvish test-lint \
	test-env test-profile test-gitconfig test-makefile test-amethyst test-karabiner test-kitty \
	test-rule-size test-portable-sed test-hypr test-sway test-tidewm
