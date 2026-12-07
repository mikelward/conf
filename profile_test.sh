#!/bin/bash
#
# Tests for `profile` (~/.profile, ~/.bash_profile and ~/.zlogin): a login
# with no terminal, as a display manager's, says in the journal which
# session it starts and how far it got.

. "$(dirname "$0")/shrc_test_lib.sh"

_tmp=$(mktemp -d)
trap 'rm -rf "$_tmp"' EXIT
_home="$_tmp/home"
_bin="$_tmp/bin"
_log="$_tmp/log"
mkdir "$_home" "$_bin"
ln -s "$_srcdir/profile" "$_home/.bash_profile"
# logger records what it's asked to log, in place of the journal.
cat > "$_bin/logger" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >> "$LOGGER_OUT"
STUB
chmod +x "$_bin/logger"

# login [ENV=VALUE...]: source ~/.bash_profile in a non-interactive bash
# with no terminal, as a display manager starts a login shell; prints what
# it logged. --noprofile keeps /etc/profile from overwriting PATH and hiding
# our stub logger behind /usr/bin/logger.
login() {
    : > "$_log"
    env -i HOME="$_home" PATH="$_bin:/usr/bin:/bin" LOGGER_OUT="$_log" \
        SHELL=/bin/bash "$@" bash --noprofile --norc -c \
        '. "$HOME/.bash_profile"; type profile_log >/dev/null 2>&1 && echo LEFT_DEFINED' \
        </dev/null >"$_tmp/out" 2>&1
    cat "$_log"
}

start_test "a login with no terminal logs the session it starts"
_out=$(login XDG_SESSION_DESKTOP=plasma)
assert_contains "-t profile -- starting plasma session as bash login" "$_out"
assert_contains "-t profile -- starting the session after " "$_out"

start_test "the session name falls back to DESKTOP_SESSION"
_out=$(login DESKTOP_SESSION=tide-tidewm)
assert_contains "starting tide-tidewm session" "$_out"

start_test "a login with no session named says so"
_out=$(login)
assert_contains "starting unnamed session" "$_out"

start_test "reading .shrc is logged on both sides"
printf 'true\n' > "$_home/.shrc"
_out=$(login XDG_SESSION_DESKTOP=plasma)
assert_contains "reading .shrc" "$_out"
assert_contains "read .shrc" "$_out"
rm "$_home/.shrc"

start_test "a .shrc that never returns shows where the login stopped"
printf 'exit 7\n' > "$_home/.shrc"
_out=$(login XDG_SESSION_DESKTOP=plasma)
assert_contains "reading .shrc" "$_out"
assert_not_contains "starting the session" "$_out"
rm "$_home/.shrc"

start_test "the logging helper doesn't outlive the profile"
login >/dev/null
assert_not_contains "LEFT_DEFINED" "$(cat "$_tmp/out")"

# --- vcs auto-install on login ---
# Build a fresh home with a fake conf/vcs/Makefile and stub go/santactl so
# we can verify which make target profile runs (and that built binaries are
# never executed under Santa Lockdown or when portable vcs is installed).
_vcs_case() {
    rm -rf "$_tmp/vhome" "$_tmp/vbin" "$_tmp/make_log" "$_tmp/vcs_exec"
    mkdir -p "$_tmp/vhome/conf/vcs" "$_tmp/vhome/.local/bin" "$_tmp/vbin"
    ln -s "$_srcdir/profile" "$_tmp/vhome/.bash_profile"
    cp "$_bin/logger" "$_tmp/vbin/logger"
    : > "$_tmp/make_log"
    cat > "$_tmp/vhome/conf/vcs/Makefile" <<'MAKEFILE'
all:
	@echo BUILD_GO >> "$$MAKE_LOG"
	@if [ "$$BUILD_FAIL" = 1 ]; then exit 1; fi
	@printf '#!/bin/sh\necho EXEC_BUILT >> "%s"\nexit %s\n' "$$VCS_EXEC" "$${BUILT_EXIT:-0}" > vcs
	@chmod +x vcs
install: all
	@echo INSTALL_GO >> "$$MAKE_LOG"
	@mkdir -p "$(PREFIX)/bin"
	@printf '#!/bin/sh\necho EXEC_INSTALLED >> "%s"\nexit %s\n' "$$VCS_EXEC" "$${INSTALLED_EXIT:-0}" > "$(PREFIX)/bin/vcs"
	@chmod +x "$(PREFIX)/bin/vcs"
	@printf '#!/bin/sh\nexit 0\n' > "$(PREFIX)/bin/vcs-git"
	@chmod +x "$(PREFIX)/bin/vcs-git"
	@rm -f "$(PREFIX)/bin/vcs-py"
install-portable:
	@echo INSTALL_PORTABLE >> "$$MAKE_LOG"
	@mkdir -p "$(PREFIX)/bin"
	@printf '#!/bin/sh\nexit 0\n' > "$(PREFIX)/bin/vcs"
	@chmod +x "$(PREFIX)/bin/vcs"
	@printf '#!/usr/bin/env python3\n' > "$(PREFIX)/bin/vcs-py"
	@chmod +x "$(PREFIX)/bin/vcs-py"
	@rm -f "$(PREFIX)/bin/vcs-git"
.PHONY: all install install-portable
MAKEFILE
}

_vcs_login() {
    : > "$_log"
    env -i HOME="$_tmp/vhome" PATH="$_tmp/vbin:/usr/bin:/bin" LOGGER_OUT="$_log" \
        MAKE_LOG="$_tmp/make_log" VCS_EXEC="$_tmp/vcs_exec" \
        SHELL=/bin/bash "$@" bash --noprofile --norc -c \
        '. "$HOME/.bash_profile"; for v in _vcs_portable _vcs_santa; do eval "test -n \"\${$v+x}\"" && echo "LEAKED:$v"; done' \
        </dev/null >"$_tmp/vout" 2>&1
}

_stub_go() {
    printf '#!/bin/sh\nexit 0\n' > "$_tmp/vbin/go"
    chmod +x "$_tmp/vbin/go"
}

_stub_santa() {
    cat > "$_tmp/vbin/santactl" <<STUB
#!/bin/sh
printf '>>> Daemon Info\n  Mode                       | %s\n' "$1"
STUB
    chmod +x "$_tmp/vbin/santactl"
}

start_test "Santa Lockdown installs portable vcs without building or running Go vcs"
_vcs_case
_stub_go
_stub_santa Lockdown
_vcs_login
_mlog=$(cat "$_tmp/make_log")
assert_contains "INSTALL_PORTABLE" "$_mlog"
assert_not_contains "BUILD_GO" "$_mlog"
assert_not_contains "INSTALL_GO" "$_mlog"
assert_equal "0" "$(test -e "$_tmp/vcs_exec" && echo 1 || echo 0)"
assert_true test -f "$_tmp/vhome/.local/bin/vcs-py"
assert_not_contains "LEAKED:" "$(cat "$_tmp/vout")"

start_test "Santa Lockdown installs portable vcs even without Go"
_vcs_case
_stub_santa Lockdown
_vcs_login
_mlog=$(cat "$_tmp/make_log")
assert_contains "INSTALL_PORTABLE" "$_mlog"

start_test "existing portable vcs is kept and updated instead of replaced by Go vcs"
_vcs_case
_stub_go
printf '#!/bin/sh\nexit 0\n' > "$_tmp/vhome/.local/bin/vcs"
chmod +x "$_tmp/vhome/.local/bin/vcs"
printf '#!/usr/bin/env python3\n' > "$_tmp/vhome/.local/bin/vcs-py"
chmod +x "$_tmp/vhome/.local/bin/vcs-py"
_vcs_login
_mlog=$(cat "$_tmp/make_log")
assert_contains "INSTALL_PORTABLE" "$_mlog"
assert_not_contains "BUILD_GO" "$_mlog"
assert_not_contains "INSTALL_GO" "$_mlog"
assert_false test -f "$_tmp/vhome/.local/bin/vcs-git"

start_test "non-Santa machine where built vcs fails to run falls back to portable vcs"
_vcs_case
_stub_go
_vcs_login BUILT_EXIT=137
_mlog=$(cat "$_tmp/make_log")
assert_contains "BUILD_GO" "$_mlog"
assert_contains "INSTALL_PORTABLE" "$_mlog"
assert_not_contains "INSTALL_GO" "$_mlog"
assert_true test -f "$_tmp/vhome/.local/bin/vcs-py"
assert_false test -f "$_tmp/vhome/.local/bin/vcs-git"

start_test "non-Santa machine where installed vcs in ~/.local/bin fails falls back to portable"
_vcs_case
_stub_go
_vcs_login BUILT_EXIT=0 INSTALLED_EXIT=137
_mlog=$(cat "$_tmp/make_log")
assert_contains "INSTALL_PORTABLE" "$_mlog"
assert_true test -f "$_tmp/vhome/.local/bin/vcs-py"

start_test "normal machine with Go builds and installs Go vcs"
_vcs_case
_stub_go
_stub_santa Monitor
_vcs_login
_mlog=$(cat "$_tmp/make_log")
assert_contains "INSTALL_GO" "$_mlog"
assert_not_contains "INSTALL_PORTABLE" "$_mlog"
assert_true test -f "$_tmp/vhome/.local/bin/vcs-git"
assert_not_contains "LEAKED:" "$(cat "$_tmp/vout")"

start_test "warm Go vcs install uses a single make install call"
_vcs_case
_stub_go
printf '#!/bin/sh\nexit 0\n' > "$_tmp/vhome/.local/bin/vcs"
chmod +x "$_tmp/vhome/.local/bin/vcs"
printf '#!/bin/sh\nexit 0\n' > "$_tmp/vhome/.local/bin/vcs-git"
chmod +x "$_tmp/vhome/.local/bin/vcs-git"
_vcs_login
_mlog=$(cat "$_tmp/make_log")
assert_contains "INSTALL_GO" "$_mlog"
assert_not_contains "INSTALL_PORTABLE" "$_mlog"
assert_equal "1" "$(grep -c '^BUILD_GO$' "$_tmp/make_log")"

start_test "Go build failure logs failure without switching to portable vcs"
_vcs_case
_stub_go
_vcs_login BUILD_FAIL=1
_mlog=$(cat "$_tmp/make_log")
assert_contains "BUILD_GO" "$_mlog"
assert_not_contains "INSTALL_PORTABLE" "$_mlog"
assert_contains "building vcs failed" "$(cat "$_log")"

test_summary "profile_test"
