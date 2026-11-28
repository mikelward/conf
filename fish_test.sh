#!/bin/bash
#
# Tests for non-prompt helpers in config/fish/config.fish.
# Mirrors shrc_test.sh but exercises the fish implementation via
# `fish -c`. Skips gracefully when fish is not installed.
#

. "$(dirname "$0")/shrc_test_lib.sh"

if ! command -v fish >/dev/null 2>&1; then
    skip_all "fish not installed"
    test_summary "fish_test"
    exit 0
fi

_config="$_srcdir/config/fish/config.fish"
_config_q=$(shell_quote "$_config")

# Run a fish snippet with config.fish preloaded. Uses a fake HOME so
# config.fish's interactive setup (history file, ssh alias parsing,
# shpool startup) runs against a clean workspace. The have_command stub
# runs AFTER source so it overrides any definition config.fish installs.
_fish_have_command_stub='
        function have_command
            switch $argv[1]
                case shpool autoshpool brew yum apt-get; return 1
                case "*"; command -v $argv[1] >/dev/null 2>&1
            end
        end
'

_fish_run() {
    _fish_run_config "" "$_fish_have_command_stub" "$1"
}

# Same, but leaving stdin connected to the caller's. The default detaches it,
# so a test that pipes input to a helper which reads stdin -- confirm -- would
# otherwise be feeding /dev/null and asserting against end-of-input behavior
# without knowing it.
_fish_run_stdin() {
    _fish_run_config_stdin "" "$_fish_have_command_stub" "$1"
}

###############
# TEST: log_history writes to HISTORY_FILE

start_test "fish log_history writes argv to HISTORY_FILE"
result="$(_fish_run '
    set -g HISTORY_FILE $HOME/history-test
    log_history "hello world"
    cat $HISTORY_FILE
')"
assert_contains "hello world" "$result"

start_test "fish log_history no-op when HISTORY_FILE empty"
result="$(_fish_run '
    set -g HISTORY_FILE ""
    log_history "ignored"
    echo done
')"
assert_equal "done" "$result"

###############
# TEST: confirm

start_test "fish confirm prints its prompt to stderr"
printf 'y\n' | _fish_run 'confirm "are you sure"' >"$_testdir/confirm.out" 2>"$_testdir/confirm.err"
assert_equal "" "$(cat "$_testdir/confirm.out")"
assert_equal "are you sure? [Y/n] " "$(cat "$_testdir/confirm.err")"

start_test "fish confirm takes yes, no, and a bare Enter"
printf 'y\n' | _fish_run_stdin 'confirm x' 2>/dev/null
assert_equal "0" "$?"
printf 'n\n' | _fish_run_stdin 'confirm x' 2>/dev/null
assert_equal "1" "$?"
printf '\n' | _fish_run_stdin 'confirm x' 2>/dev/null
assert_equal "0" "$?"

# Nothing to read at all is a decline: a caller with no one at the keyboard
# must not have the prompt answered yes on its behalf.
start_test "fish confirm declines at end of input"
_fish_run_stdin 'confirm x' </dev/null 2>/dev/null
assert_equal "1" "$?"

# fish's read reports success for a final line with no trailing newline, unlike
# shrc's, so this needs no content check beside the status -- asserted so the
# difference is pinned rather than assumed.
start_test "fish confirm reads a final line with no trailing newline"
printf 'y' | _fish_run_stdin 'confirm x' 2>/dev/null
assert_equal "0" "$?"

###############
# TEST: shift_options moves leading -x options past the target argument

start_test "fish shift_options moves leading options past target"
result="$(_fish_run '
    function fake_ssh
        printf "%s\n" $argv
    end
    shift_options fake_ssh target -t -v
')"
expected="-t
-v
target"
assert_equal "$expected" "$result"

start_test "fish shift_options leaves positional args alone"
result="$(_fish_run '
    function fake_ssh
        printf "%s\n" $argv
    end
    shift_options fake_ssh target foo bar
')"
expected="target
foo
bar"
assert_equal "$expected" "$result"

start_test "fish shift_options stops at --"
result="$(_fish_run '
    function fake_ssh
        printf "%s\n" $argv
    end
    shift_options fake_ssh target -t -- -v
')"
expected="-t
target
--
-v"
assert_equal "$expected" "$result"

###############
# TEST: vm reads ~/.vm, caching the result

start_test "fish vm prints the name in ~/.vm, cached"
result="$(_fish_run '
    printf "host1\n" >$HOME/.vm
    set --erase VM
    vm
    printf "host2\n" >$HOME/.vm
    vm
    rm -f $HOME/.vm
')"
assert_equal "host1
host1" "$result"

start_test "fish vm prints nothing without ~/.vm, and caches that too"
result="$(_fish_run '
    rm -f $HOME/.vm
    set --erase VM
    echo "[$(vm)]"
    printf "host1\n" >$HOME/.vm
    echo "[$(vm)]"
    rm -f $HOME/.vm
')"
assert_equal "[]
[]" "$result"

###############
# TEST: set_up_ssh_aliases parses ~/.ssh/config and defines functions

start_test "fish set_up_ssh_aliases defines foo"
result="$(_fish_run '
    mkdir -p $HOME/.ssh
    printf "%s\n" "Host foo foo.example.com" "    HostName foo.example.com" "Host bar" "Host *.wild" "Host nope-wild" >$HOME/.ssh/config
    set_up_ssh_aliases
    # foo, foo.example.com, bar should all be functions; wildcards and
    # entries containing - or ? or * are skipped.
    functions --query foo; and echo foo-ok
    functions --query foo.example.com; and echo foo-fqdn-ok
    functions --query bar; and echo bar-ok
    functions --query nope-wild; or echo no-nope
    functions --query "*.wild"; or echo no-wild
')"
assert_contains "foo-ok" "$result"
start_test "fish set_up_ssh_aliases defines foo.example.com"
assert_contains "foo-fqdn-ok" "$result"
start_test "fish set_up_ssh_aliases defines bar"
assert_contains "bar-ok" "$result"
start_test "fish set_up_ssh_aliases skips entries with -"
assert_contains "no-nope" "$result"
start_test "fish set_up_ssh_aliases skips wildcard entries"
assert_contains "no-wild" "$result"

start_test "fish set_up_ssh_aliases no-op without ~/.ssh/config"
result="$(_fish_run '
    # No config file: set_up_ssh_aliases should silently return without error.
    rm -rf $HOME/.ssh
    set_up_ssh_aliases
    echo ok
')"
assert_equal "ok" "$result"

###############
# TEST: in_shpool / want_shpool / connected_via_ssh gating

start_test "fish in_shpool false when SHPOOL_SESSION_NAME unset"
result="$(_fish_run '
    if in_shpool; echo yes; else; echo no; end
')"
assert_equal "no" "$result"

start_test "fish in_shpool true when SHPOOL_SESSION_NAME set"
result="$(_fish_run '
    set -gx SHPOOL_SESSION_NAME main
    if in_shpool; echo yes; else; echo no; end
')"
assert_equal "yes" "$result"

start_test "fish connected_via_ssh false when SSH_CONNECTION unset"
result="$(_fish_run '
    if connected_via_ssh; echo yes; else; echo no; end
')"
assert_equal "no" "$result"

start_test "fish connected_via_ssh true when SSH_CONNECTION set"
result="$(_fish_run '
    set -gx SSH_CONNECTION "1.2.3.4 1 2.3.4.5 22"
    if connected_via_ssh; echo yes; else; echo no; end
')"
assert_equal "yes" "$result"

###############
# TEST: ssh_client_host (reader) and ssh_to (sender)

start_test "fish ssh_client_host returns LC_CLIENT_HOST when set"
result="$(_fish_run '
    set -gx LC_CLIENT_HOST laptop
    ssh_client_host
')"
assert_equal "laptop" "$result"

start_test "fish ssh_client_host empty when not an ssh session"
result="$(_fish_run '
    set -e LC_CLIENT_HOST
    set -e SSH_CONNECTION
    set _h (ssh_client_host)
    echo "[$_h]"
')"
assert_equal "[]" "$result"

start_test "fish ssh_client_host reverse-resolves the client IP"
result="$(_fish_run '
    set -e LC_CLIENT_HOST
    set -gx SSH_CONNECTION "1.2.3.4 5555 10.0.0.1 22"
    function have_command; test $argv[1] = getent; end
    function getent; printf "%s\n" "1.2.3.4   client.example.com   alias"; end
    ssh_client_host
')"
assert_equal "client" "$result"

start_test "fish ssh_client_host falls back to the client IP"
result="$(_fish_run '
    set -e LC_CLIENT_HOST
    set -gx SSH_CONNECTION "1.2.3.4 5555 10.0.0.1 22"
    function have_command; return 1; end
    ssh_client_host
')"
assert_equal "1.2.3.4" "$result"

start_test "fish ssh_to sends client host via LC_CLIENT_HOST and SendEnv"
result="$(_fish_run '
    function short_hostname; echo clienthost; end
    function have_command; test $argv[1] = ssh; end
    function ssh; echo "ssh LC_CLIENT_HOST=$LC_CLIENT_HOST args=$argv"; end
    ssh_to myhost
')"
assert_contains "LC_CLIENT_HOST=clienthost" "$result"
assert_contains "-oSendEnv=LC_CLIENT_HOST" "$result"
assert_contains "myhost" "$result"

start_test "fish ssh_to moves user ssh flags before the host"
# Regression: -t used to be shift_options' target, so user flags
# landed after the hostname and ssh ran them as the remote command.
result="$(_fish_run '
    function short_hostname; echo clienthost; end
    function have_command; test $argv[1] = ssh; end
    function ssh; echo "args=$argv"; end
    ssh_to myhost -v uptime
')"
assert_equal "args=-t -oSendEnv=LC_CLIENT_HOST -v myhost uptime" "$result"

start_test "fish ssh_to keeps a flag's separate value with the flag"
# Regression: shift_options stopped collecting at the first
# non-dash word, so `-p 2222` became `-p myhost 2222 ...` with the
# host consumed as the port.
result="$(_fish_run '
    function short_hostname; echo clienthost; end
    function have_command; test $argv[1] = ssh; end
    function ssh; echo "args=$argv"; end
    ssh_to myhost -p 2222 -v uptime now
')"
assert_equal "args=-t -oSendEnv=LC_CLIENT_HOST -p 2222 -v myhost uptime now" "$result"

# Regression: the scan matched a dash plus exactly one letter, so a cluster
# ending in a value-taking option fell through as a value-less flag and the
# rotation put the host where the value belonged -- ssh then read `myhost`
# as -p's port.
start_test "fish ssh_to keeps a clustered flag's separate value with the flag"
result="$(_fish_run '
    function short_hostname; echo clienthost; end
    function have_command; return 1; end
    function ssh; echo "args=$argv"; end
    ssh_to myhost -vp 2222 uptime
')"
assert_equal "args=-t -oSendEnv=LC_CLIENT_HOST -vp 2222 myhost uptime" "$result"

# The mirror image: a value attached in the same word means the next word is
# the remote command, not the value.
start_test "fish ssh_to treats an attached port value as one word"
result="$(_fish_run '
    function short_hostname; echo clienthost; end
    function have_command; return 1; end
    function ssh; echo "args=$argv"; end
    ssh_to myhost -p2222 uptime
')"
assert_equal "args=-t -oSendEnv=LC_CLIENT_HOST -p2222 myhost uptime" "$result"

start_test "fish ssh_to treats an attached login name as one word"
result="$(_fish_run '
    function short_hostname; echo clienthost; end
    function have_command; return 1; end
    function ssh; echo "args=$argv"; end
    ssh_to myhost -lBob uptime
')"
assert_equal "args=-t -oSendEnv=LC_CLIENT_HOST -lBob myhost uptime" "$result"

start_test "fish ssh_to keeps a boolean cluster's next word as the command"
result="$(_fish_run '
    function short_hostname; echo clienthost; end
    function have_command; return 1; end
    function ssh; echo "args=$argv"; end
    ssh_to myhost -vvA uptime
')"
assert_equal "args=-t -oSendEnv=LC_CLIENT_HOST -vvA myhost uptime" "$result"

# The classifier behind those cases, exercised directly.
start_test "fish ssh_option_takes_value classifies option words"
result="$(_fish_run '
    for opt in -p -v -vp -p2222 -lBob -vvA
        ssh_option_takes_value $opt; and echo "$opt yes"; or echo "$opt no"
    end
')"
assert_equal "-p yes
-v no
-vp yes
-p2222 no
-lBob no
-vvA no" "$result"

start_test "fish ssh_to keeps -P's tag value with the flag (uppercase P)"
result="$(_fish_run '
    function short_hostname; echo clienthost; end
    function have_command; test $argv[1] = ssh; end
    function ssh; echo "args=$argv"; end
    ssh_to myhost -P prod uptime
')"
assert_equal "args=-t -oSendEnv=LC_CLIENT_HOST -P prod myhost uptime" "$result"

start_test "fish ssh_to stops option collection at -- (dashed remote command)"
result="$(_fish_run '
    function short_hostname; echo clienthost; end
    function have_command; test $argv[1] = ssh; end
    function ssh; echo "args=$argv"; end
    ssh_to myhost -- -v
')"
assert_equal "args=-t -oSendEnv=LC_CLIENT_HOST -- myhost -v" "$result"

start_test "fish ssh_to with only a remote command and no flags"
result="$(_fish_run '
    function short_hostname; echo clienthost; end
    function have_command; test $argv[1] = ssh; end
    function ssh; echo "args=$argv"; end
    ssh_to myhost uptime
')"
assert_equal "args=-t -oSendEnv=LC_CLIENT_HOST myhost uptime" "$result"

start_test "fish ssh_to rw path also sets LC_CLIENT_HOST"
result="$(_fish_run '
    function short_hostname; echo clienthost; end
    function have_command; test $argv[1] = rw; end
    function rw; echo "rw LC_CLIENT_HOST=$LC_CLIENT_HOST args=$argv"; end
    ssh_to myhost
')"
assert_contains "rw LC_CLIENT_HOST=clienthost" "$result"
assert_contains "args=-r myhost" "$result"

start_test "fish ssh_to does not leak LC_CLIENT_HOST"
result="$(_fish_run '
    function short_hostname; echo clienthost; end
    function have_command; test $argv[1] = ssh; end
    function ssh; true; end
    ssh_to myhost
    echo "after=[$LC_CLIENT_HOST]"
')"
assert_equal "after=[]" "$result"

start_test "fish ssh_to restores an inherited LC_CLIENT_HOST"
result="$(_fish_run '
    set -gx LC_CLIENT_HOST inbound
    function short_hostname; echo clienthost; end
    function have_command; test $argv[1] = ssh; end
    function ssh; echo "ssh saw $LC_CLIENT_HOST"; end
    ssh_to myhost
    echo "after=[$LC_CLIENT_HOST]"
')"
assert_contains "ssh saw clienthost" "$result"
assert_contains "after=[inbound]" "$result"

# want_shpool now also requires `have_command shpool`, `stdin_is_tty`,
# and `! in_shpool`. The "true" cases stub have_command to return success
# for shpool and stdin_is_tty to return true (the fish snippet runs with
# stdin redirected from /dev/null). _fish_run's default have_command
# refuses shpool, so the "false" case already exercises that branch.
start_test "fish want_shpool false when not remote and not in project"
result="$(_fish_run '
    function projectroot; return 1; end
    if want_shpool; echo yes; else; echo no; end
')"
assert_equal "no" "$result"

start_test "fish want_shpool true when remote"
result="$(_fish_run '
    set -gx SSH_CONNECTION "1.2.3.4 1 2.3.4.5 22"
    function projectroot; return 1; end
    function have_command; return 0; end
    function stdin_is_tty; return 0; end
    if want_shpool; echo yes; else; echo no; end
')"
assert_equal "yes" "$result"

start_test "fish want_shpool true when inside project"
result="$(_fish_run '
    function projectroot; echo /some/project; end
    function have_command; return 0; end
    function stdin_is_tty; return 0; end
    if want_shpool; echo yes; else; echo no; end
')"
assert_equal "yes" "$result"

start_test "fish want_shpool false when WANT_SHPOOL=0"
result="$(_fish_run '
    set -gx WANT_SHPOOL 0
    set -gx SSH_CONNECTION "1.2.3.4 1 2.3.4.5 22"
    function projectroot; echo /some/project; end
    function have_command; return 0; end
    function stdin_is_tty; return 0; end
    if want_shpool; echo yes; else; echo no; end
')"
assert_equal "no" "$result"

start_test "fish want_shpool false when already in shpool"
result="$(_fish_run '
    set -gx SHPOOL_SESSION_NAME main
    set -gx SSH_CONNECTION "1.2.3.4 1 2.3.4.5 22"
    function projectroot; echo /some/project; end
    function have_command; return 0; end
    function stdin_is_tty; return 0; end
    if want_shpool; echo yes; else; echo no; end
')"
assert_equal "no" "$result"

start_test "fish want_shpool false when stdin is not a tty"
result="$(_fish_run '
    set -gx SSH_CONNECTION "1.2.3.4 1 2.3.4.5 22"
    function projectroot; echo /some/project; end
    function have_command; return 0; end
    function stdin_is_tty; return 1; end
    if want_shpool; echo yes; else; echo no; end
')"
assert_equal "no" "$result"

start_test "fish want_shpool false when inside tmux"
result="$(_fish_run '
    set -gx TMUX /tmp/tmux-fake/default,12345,0
    set -gx SSH_CONNECTION "1.2.3.4 1 2.3.4.5 22"
    function projectroot; echo /some/project; end
    function have_command; return 0; end
    function stdin_is_tty; return 0; end
    if want_shpool; echo yes; else; echo no; end
')"
assert_equal "no" "$result"

start_test "fish want_shpool false when autoshpool not installed"
result="$(_fish_run '
    set -gx SSH_CONNECTION "1.2.3.4 1 2.3.4.5 22"
    function projectroot; echo /some/project; end
    function have_command; test $argv[1] = shpool; end
    function stdin_is_tty; return 0; end
    if want_shpool; echo yes; else; echo no; end
')"
assert_equal "no" "$result"

###############
# TEST: want_tmux gating (mirrors want_shpool but on the tmux binary)

start_test "fish want_tmux true when remote"
result="$(_fish_run '
    set -gx SSH_CONNECTION "1.2.3.4 1 2.3.4.5 22"
    function projectroot; return 1; end
    function have_command; return 0; end
    function stdin_is_tty; return 0; end
    if want_tmux; echo yes; else; echo no; end
')"
assert_equal "yes" "$result"

start_test "fish want_tmux true when inside project"
result="$(_fish_run '
    function projectroot; echo /some/project; end
    function have_command; return 0; end
    function stdin_is_tty; return 0; end
    if want_tmux; echo yes; else; echo no; end
')"
assert_equal "yes" "$result"

start_test "fish want_tmux false when not remote and not in project"
result="$(_fish_run '
    function projectroot; return 1; end
    function have_command; return 0; end
    function stdin_is_tty; return 0; end
    if want_tmux; echo yes; else; echo no; end
')"
assert_equal "no" "$result"

start_test "fish want_tmux false when WANT_TMUX=0"
result="$(_fish_run '
    set -gx WANT_TMUX 0
    set -gx SSH_CONNECTION "1.2.3.4 1 2.3.4.5 22"
    function projectroot; echo /some/project; end
    function have_command; return 0; end
    function stdin_is_tty; return 0; end
    if want_tmux; echo yes; else; echo no; end
')"
assert_equal "no" "$result"

start_test "fish want_tmux false when tmux not installed"
result="$(_fish_run '
    set -gx SSH_CONNECTION "1.2.3.4 1 2.3.4.5 22"
    function projectroot; echo /some/project; end
    function have_command; return 1; end
    function stdin_is_tty; return 0; end
    if want_tmux; echo yes; else; echo no; end
')"
assert_equal "no" "$result"

start_test "fish want_tmux false when autotmux not installed"
result="$(_fish_run '
    set -gx SSH_CONNECTION "1.2.3.4 1 2.3.4.5 22"
    function projectroot; echo /some/project; end
    function have_command; test $argv[1] = tmux; end
    function stdin_is_tty; return 0; end
    if want_tmux; echo yes; else; echo no; end
')"
assert_equal "no" "$result"

start_test "fish want_tmux false when already inside tmux"
result="$(_fish_run '
    set -gx TMUX /tmp/tmux-fake/default,12345,0
    set -gx SSH_CONNECTION "1.2.3.4 1 2.3.4.5 22"
    function projectroot; echo /some/project; end
    function have_command; return 0; end
    function stdin_is_tty; return 0; end
    if want_tmux; echo yes; else; echo no; end
')"
assert_equal "no" "$result"

start_test "fish want_tmux false when inside shpool"
result="$(_fish_run '
    set -gx SHPOOL_SESSION_NAME main
    set -gx SSH_CONNECTION "1.2.3.4 1 2.3.4.5 22"
    function projectroot; echo /some/project; end
    function have_command; return 0; end
    function stdin_is_tty; return 0; end
    if want_tmux; echo yes; else; echo no; end
')"
assert_equal "no" "$result"

start_test "fish want_tmux false when stdin is not a tty"
result="$(_fish_run '
    set -gx SSH_CONNECTION "1.2.3.4 1 2.3.4.5 22"
    function projectroot; echo /some/project; end
    function have_command; return 0; end
    function stdin_is_tty; return 1; end
    if want_tmux; echo yes; else; echo no; end
')"
assert_equal "no" "$result"

###############
# TEST: session_backend picks shpool by default, tmux as fallback

start_test "fish session_backend prefers shpool when both available"
result="$(_fish_run '
    function have_command; return 0; end
    session_backend
')"
assert_equal "shpool" "$result"

start_test "fish session_backend uses tmux when WANT_SHPOOL=0"
result="$(_fish_run '
    set -gx WANT_SHPOOL 0
    function have_command; return 0; end
    session_backend
')"
assert_equal "tmux" "$result"

start_test "fish session_backend uses tmux when shpool missing"
result="$(_fish_run '
    function have_command; contains $argv[1] tmux autotmux; end
    session_backend
')"
assert_equal "tmux" "$result"

start_test "fish session_backend uses shpool when autotmux missing"
result="$(_fish_run '
    function have_command; contains $argv[1] tmux shpool autoshpool; end
    session_backend
')"
assert_equal "shpool" "$result"

start_test "fish session_backend uses tmux when autoshpool missing"
result="$(_fish_run '
    function have_command; contains $argv[1] tmux autotmux shpool; end
    session_backend
')"
assert_equal "tmux" "$result"

start_test "fish session_backend empty when nothing available"
result="$(_fish_run '
    function have_command; return 1; end
    set _b (session_backend)
    echo "[$_b]"
')"
assert_equal "[]" "$result"

# SESSION_BACKEND=tmux flips the preference: tmux preferred, shpool fallback.
start_test "fish session_backend prefers tmux when SESSION_BACKEND=tmux"
result="$(_fish_run '
    set -gx SESSION_BACKEND tmux
    function have_command; return 0; end
    session_backend
')"
assert_equal "tmux" "$result"

start_test "fish session_backend SESSION_BACKEND=tmux falls back to shpool when tmux missing"
result="$(_fish_run '
    set -gx SESSION_BACKEND tmux
    function have_command; contains $argv[1] shpool autoshpool; end
    session_backend
')"
assert_equal "shpool" "$result"

start_test "fish session_backend honours WANT_TMUX=0 over SESSION_BACKEND=tmux"
result="$(_fish_run '
    set -gx SESSION_BACKEND tmux
    set -gx WANT_TMUX 0
    function have_command; return 0; end
    session_backend
')"
assert_equal "shpool" "$result"

###############
# TEST: sessionattach / sessionlist dispatch to the backend

start_test "fish sessionattach runs tmux attach on the tmux backend"
result="$(_fish_run '
    function session_backend; echo tmux; end
    function tmux; echo "tmux $argv"; end
    sessionattach work
')"
assert_equal "tmux attach work" "$result"

start_test "fish sessionattach runs shpool attach on the shpool backend"
result="$(_fish_run '
    function session_backend; echo shpool; end
    function shpool; echo "shpool $argv"; end
    sessionattach work
')"
assert_equal "shpool attach work" "$result"

start_test "fish sessionlist runs tmuxlist on the tmux backend"
result="$(_fish_run '
    function session_backend; echo tmux; end
    function tmuxlist; echo tmuxlist-called; end
    sessionlist
')"
assert_equal "tmuxlist-called" "$result"

start_test "fish sessionlist runs shpoollist on the shpool backend"
result="$(_fish_run '
    function session_backend; echo shpool; end
    function shpoollist; echo shpoollist-called; end
    sessionlist
')"
assert_equal "shpoollist-called" "$result"

###############
# TEST: the {verb}{backend} session aliases forward args to their command
# (a shell function for auto*, a script on PATH for change*/detach*/make*).
# Each is stubbed by name so this checks the wiring without a real backend.

for _pair in \
    "as autosession" "asp autoshpool" "atm autotmux" \
    "cs changesession" "csp changeshpool" "ctm changetmux" \
    "ds detachsession" "dsp detachshpool" "dtm detachtmux" \
    "ms makesession" "msp makeshpool" "mtm maketmux"; do
    set -- $_pair
    _alias="$1"; _target="$2"
    start_test "fish $_alias calls $_target"
    # cs/ds/ms no-op unless a backend is selected, so stub session_backend; the
    # auto* aliases call their (stubbed) target directly and ignore it.
    result="$(_fish_run "
        function session_backend; echo tmux; end
        function $_target; echo \"$_target \$argv\"; end
        $_alias work
    ")"
    assert_equal "$_target work" "$result"
done

# The switch only happens on the no-arg picker path: in a shpool session it
# detaches us, so cs/csp must exit afterwards (the trailing echo must not run).
# --list/--preview/--help return 0 too but only print, so an arg means no exit.
start_test "fish csp exits the shell after a shpool switch"
result="$(_fish_run '
    function changeshpool; echo switched; end
    set -gx SHPOOL_SESSION_NAME work
    csp
    echo stayed
')"
assert_equal "switched" "$result"

start_test "fish cs exits the shell after a shpool switch"
result="$(_fish_run '
    function changesession; echo switched; end
    set -gx SHPOOL_SESSION_NAME work
    cs
    echo stayed
')"
assert_equal "switched" "$result"

start_test "fish csp does not exit for a non-switch subcommand"
result="$(_fish_run '
    function changeshpool; echo "changeshpool $argv"; end
    set -gx SHPOOL_SESSION_NAME work
    csp --list
    echo stayed
')"
expected="changeshpool --list
stayed"
assert_equal "$expected" "$result"

start_test "fish cs does not exit outside a shpool session"
result="$(_fish_run '
    function session_backend; echo tmux; end
    function changesession; echo switched; end
    set -e SHPOOL_SESSION_NAME
    cs
    echo stayed
')"
expected="switched
stayed"
assert_equal "$expected" "$result"

# make* mirror change*'s exit handling: inside a shpool session makeshpool hands
# the new session to autoshpool's loop via request_switch (detaching us), so the
# parked shell must exit. Unlike cs there's no no-arg gate: make always names a
# session, so it exits with an argument too.
start_test "fish ms exits the shell after a shpool make"
result="$(_fish_run '
    function makesession; echo made; end
    set -gx SHPOOL_SESSION_NAME work
    ms newproj
    echo stayed
')"
assert_equal "made" "$result"

start_test "fish msp exits the shell after a shpool make"
result="$(_fish_run '
    function makeshpool; echo made; end
    set -gx SHPOOL_SESSION_NAME work
    msp newproj
    echo stayed
')"
assert_equal "made" "$result"

start_test "fish ms does not exit outside a shpool session"
result="$(_fish_run '
    function session_backend; echo tmux; end
    function makesession; echo made; end
    set -e SHPOOL_SESSION_NAME
    ms newproj
    echo stayed
')"
expected="made
stayed"
assert_equal "$expected" "$result"

# tmux nested in shpool sets both vars; maketmux switches the tmux client in
# place, so ms must stay (not exit) there.
start_test "fish ms does not exit for tmux nested in shpool"
result="$(_fish_run '
    function makesession; echo made; end
    set -gx TMUX /tmp/sock
    set -gx SHPOOL_SESSION_NAME work
    ms newproj
    echo stayed
')"
expected="made
stayed"
assert_equal "$expected" "$result"

# A make that succeeds but does not exit must return its own status (0), not the
# failed exit guard's 1.
start_test "fish ms returns success when a successful make does not exit"
result="$(_fish_run '
    function session_backend; echo tmux; end
    function makesession; return 0; end
    set -e TMUX SHPOOL_SESSION_NAME
    ms newproj
    echo "rc=$status"
')"
assert_equal "rc=0" "$result"

start_test "fish msp returns success when a successful make does not exit"
result="$(_fish_run '
    function makeshpool; return 0; end
    set -e SHPOOL_SESSION_NAME
    msp newproj
    echo "rc=$status"
')"
assert_equal "rc=0" "$result"

start_test "fish ms returns a failed make's status"
result="$(_fish_run '
    function session_backend; echo tmux; end
    function makesession; return 3; end
    set -e TMUX SHPOOL_SESSION_NAME
    ms newproj
    echo "rc=$status"
')"
assert_equal "rc=3" "$result"

# When no backend is wanted/available and we aren't in a session, cs/ds/ms
# do nothing rather than let the script fall back to tmux; inside a session
# they still act on it ($TMUX/$SHPOOL_SESSION_NAME win in the script).
start_test "fish cs is a no-op when no backend is selected"
result="$(_fish_run '
    function session_backend; echo ""; end
    function changesession; echo "changesession $argv"; end
    set -e TMUX
    set -e SHPOOL_SESSION_NAME
    cs work
    echo done
')"
assert_equal "done" "$result"

start_test "fish cs still runs in a session when no backend is selected"
result="$(_fish_run '
    function session_backend; echo ""; end
    function changesession; echo "changesession $argv"; end
    set -gx TMUX /tmp/sock
    set -e SHPOOL_SESSION_NAME
    cs work
    echo done
')"
expected="changesession work
done"
assert_equal "$expected" "$result"

# tmux nested in shpool sets both $TMUX and $SHPOOL_SESSION_NAME; changesession
# switches the tmux client in place, so cs must stay (not exit) there.
start_test "fish cs does not exit for tmux nested in shpool"
result="$(_fish_run '
    function changesession; echo "changesession $argv"; end
    set -gx TMUX /tmp/sock
    set -gx SHPOOL_SESSION_NAME work
    cs work
    echo stayed
')"
expected="changesession work
stayed"
assert_equal "$expected" "$result"

# A switch that succeeds but does not exit (an in-place tmux switch, or an
# attach/detach from outside any session) must return the picker's own status
# (0), not the failed exit guard's 1.
start_test "fish cs returns success when a tmux-nested switch does not exit"
result="$(_fish_run '
    function changesession; return 0; end
    set -gx TMUX /tmp/sock
    set -gx SHPOOL_SESSION_NAME work
    cs
    echo "rc=$status"
')"
assert_equal "rc=0" "$result"

start_test "fish cs returns success when an outside-session switch does not exit"
result="$(_fish_run '
    function session_backend; echo shpool; end
    function changesession; return 0; end
    set -e TMUX SHPOOL_SESSION_NAME
    cs
    echo "rc=$status"
')"
assert_equal "rc=0" "$result"

start_test "fish csp returns success when an outside-session switch does not exit"
result="$(_fish_run '
    function changeshpool; return 0; end
    set -e SHPOOL_SESSION_NAME
    csp
    echo "rc=$status"
')"
assert_equal "rc=0" "$result"

# A cancelled picker (ESC) returns non-zero; cs must propagate that status.
start_test "fish cs returns a cancelled picker's status"
result="$(_fish_run '
    function session_backend; echo shpool; end
    function changesession; return 130; end
    set -e TMUX SHPOOL_SESSION_NAME
    cs
    echo "rc=$status"
')"
assert_equal "rc=130" "$result"

# cs/ds/ms pass session_backend's choice (which honours WANT_SHPOOL/WANT_TMUX
# and the $SESSION_BACKEND preference) as SESSION_BACKEND so the *s scripts
# don't fall back to tmux for a WANT_SHPOOL=0 user.
start_test "fish cs passes session_backend to the script as SESSION_BACKEND"
result="$(_fish_run '
    function session_backend; echo shpool; end
    function changesession; echo "SESSION_BACKEND=$SESSION_BACKEND"; end
    set -e SHPOOL_SESSION_NAME
    cs work
')"
assert_equal "SESSION_BACKEND=shpool" "$result"

###############
# TEST: maybe_start_session_and_exit prefers shpool, falls back to tmux

start_test "fish maybe_start_session_and_exit no-op without a backend"
result="$(_fish_run '
    function projectroot; return 1; end
    maybe_start_session_and_exit
    echo survived
')"
assert_equal "survived" "$result"

start_test "fish maybe_start_session_and_exit prefers shpool"
result="$(_fish_run '
    function session_backend; echo shpool; end
    function want_tmux; return 0; end
    function want_shpool; return 0; end
    function autotmux; echo autotmux-called; end
    function autoshpool; echo autoshpool-called; end
    maybe_start_session_and_exit
    echo after
')"
assert_equal "autoshpool-called" "$result"

start_test "fish maybe_start_session_and_exit falls back to tmux when session_backend is tmux"
result="$(_fish_run '
    function session_backend; echo tmux; end
    function want_tmux; return 0; end
    function want_shpool; return 1; end
    function autotmux; echo autotmux-called; end
    maybe_start_session_and_exit
    echo after
')"
assert_equal "autotmux-called" "$result"

start_test "fish maybe_start_session_and_exit skips shpool when want_shpool false"
result="$(_fish_run '
    function session_backend; echo shpool; end
    function want_shpool; return 1; end
    function autoshpool; echo autoshpool-called; end
    maybe_start_session_and_exit
    echo survived
')"
assert_equal "survived" "$result"

###############
# TEST: apply_shpool_initial_pwd cds into the directory the older
# scripts-repo helpers stamp on the session, and clears the stamp only
# once the cd worked.

start_test "fish apply_shpool_initial_pwd cds and erases the variable"
result="$(_fish_run '
    function in_shpool; return 0; end
    mkdir -p $HOME/initial
    set -gx SHPOOL_INITIAL_PWD $HOME/initial
    apply_shpool_initial_pwd
    echo "rc=$status dir="(basename $PWD)" initial=[$SHPOOL_INITIAL_PWD]"
')"
assert_equal "rc=0 dir=initial initial=[]" "$result"

# Regression: the variable was erased whatever the cd did, throwing away
# the one record of where the session was meant to open.
start_test "fish apply_shpool_initial_pwd keeps the variable when the cd fails"
result="$(_fish_run '
    function in_shpool; return 0; end
    set -gx SHPOOL_INITIAL_PWD $HOME/no-such-initial-pwd
    apply_shpool_initial_pwd 2>/dev/null
    echo "rc=$status initial=[$SHPOOL_INITIAL_PWD]"
')"
assert_contains "rc=1 initial=[" "$result"
assert_contains "no-such-initial-pwd]" "$result"

start_test "fish apply_shpool_initial_pwd is a no-op outside a shpool session"
result="$(_fish_run '
    function in_shpool; return 1; end
    mkdir -p $HOME/initial
    set -gx SHPOOL_INITIAL_PWD $HOME/initial
    apply_shpool_initial_pwd
    echo "rc=$status initial=["(basename $SHPOOL_INITIAL_PWD)"]"
')"
assert_equal "rc=0 initial=[initial]" "$result"

###############
# TEST: TTY falls back to empty rather than storing `tty`'s diagnostic
#
# Regression: `tty` prints "not a tty" on *stdout* and exits nonzero when
# stdin isn't a terminal, so the plain capture stored that diagnostic in
# TTY -- and publish_jobs_file, log_history and every child saw it.

start_test "fish TTY is empty when stdin is not a terminal"
result="$(_fish_run 'echo "[$TTY]"')"
assert_equal "[]" "$result"

###############
# TEST: CDPATH is set for all shells (not just interactive)

start_test "fish CDPATH contains HOME"
result="$(HOME=$_testdir/fakehome run_with_timeout 15 fish --no-config -c "source $_config_q; echo \$CDPATH" 2>/dev/null)"
assert_contains "$_testdir/fakehome" "$result"
start_test "fish CDPATH does not contain conf"
assert_not_contains "$_testdir/fakehome/conf" "$result"

###############
# TEST: EDITRC is exported when ~/.editrc exists

start_test "fish EDITRC exported when ~/.editrc exists"
result="$(_fish_run '
    touch $HOME/.editrc
    # Re-source to pick up the newly-created file.
    source '"$_config_q"'
    echo $EDITRC
')"
assert_contains ".editrc" "$result"

###############
# TEST: environment-only vars (BLOCKSIZE, GREP_COLOR, CLICOLOR, LSCOLORS)
# are set even in a non-interactive fish

start_test "fish BLOCKSIZE/GREP_COLOR/CLICOLOR set in non-interactive shell"
result="$(HOME=$_testdir/fakehome run_with_timeout 15 fish --no-config -c "source $_config_q; echo \$BLOCKSIZE \$GREP_COLOR \$CLICOLOR" 2>/dev/null)"
assert_equal "1024 4 true" "$result"

start_test "fish LSCOLORS for xterm"
result="$(HOME=$_testdir/fakehome TERM=xterm run_with_timeout 15 fish --no-config -c "source $_config_q; echo \$LSCOLORS" 2>/dev/null)"
assert_equal "exfxxxxxcxxxxx" "$result"

start_test "fish LSCOLORS for linux terminal"
result="$(HOME=$_testdir/fakehome TERM=linux run_with_timeout 15 fish --no-config -c "source $_config_q; echo \$LSCOLORS" 2>/dev/null)"
assert_equal "ExFxxxxxCxxxxx" "$result"

###############
# TEST: fnm (Fast Node Manager) integration

_fnm_home=$(mktemp -d)
_fnm_bin=$(mktemp -d)
cat > "$_fnm_bin/fnm" << 'SCRIPT'
#!/bin/sh
echo 'set -gx FNM_MARKER loaded'
SCRIPT
chmod +x "$_fnm_bin/fnm"

start_test "fish loads fnm env when fnm present"
result="$(HOME=$_testdir/fakehome FNM_PATH=$_fnm_home PATH="$_fnm_bin:$PATH" run_with_timeout 15 fish --no-config -c "source $_config_q; echo \$FNM_MARKER" 2>/dev/null)"
assert_equal "loaded" "$result"

start_test "fish adds FNM_PATH dir to PATH when fnm present"
result="$(HOME=$_testdir/fakehome FNM_PATH=$_fnm_home PATH="$_fnm_bin:$PATH" run_with_timeout 15 fish --no-config -c "source $_config_q; contains $_fnm_home \$PATH; and echo yes" 2>/dev/null)"
assert_equal "yes" "$result"

# A brew/cargo/release install has fnm on PATH but no data dir yet; the
# eval must still run (fnm env creates the dir) rather than being skipped.
start_test "fish runs fnm env when fnm present even if FNM_PATH dir missing"
result="$(HOME=$_testdir/fakehome FNM_PATH=/nonexistent-fnm-xyz PATH="$_fnm_bin:$PATH" run_with_timeout 15 fish --no-config -c "source $_config_q; echo done:\$FNM_MARKER" 2>/dev/null)"
assert_equal "done:loaded" "$result"

# The marker is quoted: fish drops an unquoted word containing an unset
# variable entirely, so a bare done:$FNM_MARKER would echo nothing. PATH is
# trimmed to the system dirs so a real fnm on the runner can't satisfy
# have_command, and fish is invoked by absolute path since the trimmed PATH
# may not contain it (see the brew off-PATH note).
start_test "fish skips fnm env when fnm not installed"
result="$(HOME=$_testdir/fakehome FNM_PATH=/nonexistent-fnm-xyz PATH="/usr/bin:/bin" run_with_timeout 15 "$(command -v fish)" --no-config -c "source $_config_q; echo \"done:\$FNM_MARKER\"" 2>/dev/null)"
assert_equal "done:" "$result"

# With FNM_PATH unset, the default install dir honours $XDG_DATA_HOME,
# so a standalone install under $XDG_DATA_HOME/fnm is found and loaded.
start_test "fish honours XDG_DATA_HOME for the default fnm dir"
_xdg=$(mktemp -d)
mkdir -p "$_xdg/fnm"
cp "$_fnm_bin/fnm" "$_xdg/fnm/fnm"
result="$(HOME=$_testdir/fakehome FNM_PATH= XDG_DATA_HOME=$_xdg run_with_timeout 15 fish --no-config -c "source $_config_q; echo \$FNM_MARKER" 2>/dev/null)"
assert_equal "loaded" "$result"
rm -rf "$_xdg"

# Legacy ~/.fnm takes precedence over $XDG_DATA_HOME, matching the
# installer's directory-resolution order. Both dirs hold an fnm emitting
# a distinct marker, so the asserted value proves ~/.fnm won.
start_test "fish prefers legacy ~/.fnm over XDG_DATA_HOME"
_legacy_home=$(mktemp -d)
_legacy_xdg=$(mktemp -d)
mkdir -p "$_legacy_home/.fnm" "$_legacy_xdg/fnm"
printf '#!/bin/sh\necho %s\n' "'set -gx FNM_MARKER legacy'" > "$_legacy_home/.fnm/fnm"
printf '#!/bin/sh\necho %s\n' "'set -gx FNM_MARKER xdg'" > "$_legacy_xdg/fnm/fnm"
chmod +x "$_legacy_home/.fnm/fnm" "$_legacy_xdg/fnm/fnm"
result="$(HOME=$_legacy_home FNM_PATH= XDG_DATA_HOME=$_legacy_xdg run_with_timeout 15 fish --no-config -c "source $_config_q; echo \$FNM_MARKER" 2>/dev/null)"
assert_equal "legacy" "$result"
rm -rf "$_legacy_home" "$_legacy_xdg"

# On macOS (Darwin), with no override/legacy/XDG dir, fnm installs under
# ~/Library/Application Support/fnm. A fake `uname` forces the Darwin path.
start_test "fish uses the macOS Application Support dir on Darwin"
_mac_home=$(mktemp -d)
_mac_unamebin=$(mktemp -d)
mkdir -p "$_mac_home/Library/Application Support/fnm"
cp "$_fnm_bin/fnm" "$_mac_home/Library/Application Support/fnm/fnm"
printf '#!/bin/sh\necho Darwin\n' > "$_mac_unamebin/uname"
chmod +x "$_mac_unamebin/uname"
result="$(HOME=$_mac_home FNM_PATH= XDG_DATA_HOME= PATH="$_mac_unamebin:$PATH" run_with_timeout 15 fish --no-config -c "source $_config_q; echo \$FNM_MARKER" 2>/dev/null)"
assert_equal "loaded" "$result"
rm -rf "$_mac_home" "$_mac_unamebin"

rm -rf "$_fnm_home" "$_fnm_bin"

###############
# TEST: brew shell environment is loaded (and discovered off-PATH)

# brew on PATH: `brew shellenv | source` runs. The fake brew emits a fish env
# line standing in for the real HOMEBREW_PREFIX/PATH exports; prepending its
# dir makes it win over any real brew later on PATH, keeping the test
# deterministic.
_brew_bin=$(mktemp -d)
printf '#!/bin/sh\necho %s\n' "'set -gx BREW_MARKER onpath'" > "$_brew_bin/brew"
chmod +x "$_brew_bin/brew"

start_test "fish loads brew shellenv when brew on PATH"
result="$(HOME=$_testdir/fakehome PATH="$_brew_bin:$PATH" run_with_timeout 15 fish --no-config -c "source $_config_q; echo \$BREW_MARKER" 2>/dev/null)"
assert_equal "onpath" "$result"

# brew off PATH (the Linuxbrew case: it installs under a prefix that isn't on
# the default PATH): fall back to a known location. $BREW stands in for the
# fixed install paths, and PATH is trimmed to the system dirs so no real brew
# is discovered instead.
_brew_off=$(mktemp -d)
printf '#!/bin/sh\necho %s\n' "'set -gx BREW_MARKER discovered'" > "$_brew_off/brew"
chmod +x "$_brew_off/brew"

# fish by absolute path: the trimmed PATH is the point of the test, but it
# must not also hide fish itself (it does whenever fish isn't in /usr/bin,
# e.g. a Homebrew or ~/.local install).
start_test "fish discovers brew off-PATH via a known location"
result="$(HOME=$_testdir/fakehome BREW="$_brew_off/brew" PATH="/usr/bin:/bin" run_with_timeout 15 "$(command -v fish)" --no-config -c "source $_config_q; echo \$BREW_MARKER" 2>/dev/null)"
assert_equal "discovered" "$result"

rm -rf "$_brew_bin" "$_brew_off"

###############
# TEST: rd cds to project root

_rd_proj="$_testdir/rd_proj"
mkdir -p "$_rd_proj/.git" "$_rd_proj/src/lib"

start_test "fish rd cds to project root"
result="$(_fish_run '
    function projectroot; echo '"$_rd_proj"'; end
    cd '"$_rd_proj/src/lib"'
    rd
    pwd
')"
assert_equal "$_rd_proj" "$result"

start_test "fish rd outside a repo stays in cwd instead of cd-ing to HOME"
result="$(_fish_run '
    function projectroot; return 1; end
    cd '"$_rd_proj/src/lib"'
    rd
    set -l rc $status
    echo "$rc:"(pwd)
')"
assert_equal "1:$_rd_proj/src/lib" "$result"

###############
# TEST: find_up finds file in ancestor directory

_find_up_dir="$_testdir/find_up_proj"
mkdir -p "$_find_up_dir/a/b/c"
touch "$_find_up_dir/a/marker.txt"

start_test "fish find_up finds file in ancestor"
result="$(_fish_run '
    cd '"$_find_up_dir/a/b/c"'
    find_up marker.txt '"$_find_up_dir/a/b/c"'
')"
assert_equal "$_find_up_dir/a/marker.txt" "$result"

start_test "fish find_up finds file in current dir"
result="$(_fish_run '
    cd '"$_find_up_dir/a"'
    find_up marker.txt '"$_find_up_dir/a"'
')"
assert_equal "$_find_up_dir/a/marker.txt" "$result"

# Run find_up with a missing file and have the snippet echo a specific
# marker if it returns 1. Don't rely on $? from _fish_run alone: a fish
# crash, timeout (124), or missing-binary (127) would also be non-zero
# and pass a naive "exit code is 1" check for the wrong reason.
start_test "fish find_up returns 1 for missing file"
result="$(_fish_run '
    cd '"$_find_up_dir/a/b/c"'
    if not find_up nonexistent_file_xyz '"$_find_up_dir/a/b/c"'
        echo FIND_UP_MISSING
    end
')"
assert_contains \
    "FIND_UP_MISSING" "$result"

rm -rf "$_find_up_dir"

###############
# TEST: jd/hd/gd & mjd/mhd/mgd run autosession after the underlying
# command succeeds, and skip it when the command fails.

start_test "fish jd runs jjd then autosession"
result="$(_fish_run '
    function jjd; echo "jjd $argv"; end
    function autosession; echo autosession; end
    jd repo
')"
assert_equal "jjd repo
autosession" "$result"

start_test "fish hd runs hgd then autosession"
result="$(_fish_run '
    function hgd; echo "hgd $argv"; end
    function autosession; echo autosession; end
    hd repo
')"
assert_equal "hgd repo
autosession" "$result"

start_test "fish gd runs gitd then autosession"
result="$(_fish_run '
    function gitd; echo "gitd $argv"; end
    function autosession; echo autosession; end
    gd repo
')"
assert_equal "gitd repo
autosession" "$result"

start_test "fish mjd runs jjd -f then autosession"
result="$(_fish_run '
    function jjd; echo "jjd $argv"; end
    function autosession; echo autosession; end
    mjd repo
')"
assert_equal "jjd -f repo
autosession" "$result"

start_test "fish mhd runs hgd -f then autosession"
result="$(_fish_run '
    function hgd; echo "hgd $argv"; end
    function autosession; echo autosession; end
    mhd repo
')"
assert_equal "hgd -f repo
autosession" "$result"

start_test "fish mgd runs gitd -f then autosession"
result="$(_fish_run '
    function gitd; echo "gitd $argv"; end
    function autosession; echo autosession; end
    mgd repo
')"
assert_equal "gitd -f repo
autosession" "$result"

start_test "fish mjd skips autosession when jjd fails"
result="$(_fish_run '
    function jjd; echo "jjd $argv"; return 1; end
    function autosession; echo autosession; end
    mjd repo
')"
assert_equal "jjd -f repo" "$result"

###############
# TEST: FAILSAFE=1 bails out of config.fish before defining functions
# Mirrors shrc's FAILSAFE=1 escape hatch.

start_test "fish FAILSAFE=1 prints failsafe mode and skips heavy setup"
_failsafe_out="$(HOME=$_testdir/fakehome FAILSAFE=1 run_with_timeout 15 \
    fish --no-config -c "source $_config_q; echo AFTER; functions --query switchshpool; and echo switchshpool-defined" 2>&1)"
assert_contains "failsafe mode" "$_failsafe_out"
assert_contains "AFTER" "$_failsafe_out"
# `asp` / wrappers like `jd` / switchshpool are defined past the early-return point.
assert_not_contains "switchshpool-defined" "$_failsafe_out"

start_test "fish FAILSAFE unset loads config.fish normally"
_failsafe_out="$(HOME=$_testdir/fakehome run_with_timeout 15 \
    fish --no-config -c "source $_config_q; echo AFTER; functions --query switchshpool; and echo switchshpool-defined" 2>&1)"
assert_not_contains "failsafe mode" "$_failsafe_out"
assert_contains "AFTER" "$_failsafe_out"
# switchshpool lives past the failsafe early-return, so a normal load defines it.
assert_contains "switchshpool-defined" "$_failsafe_out"

# 1 and true are the two spellings of on, 0 and false the two of off. Only
# these four: anything else is reported rather than read as off in silence,
# since someone writing FAILSAFE=yes meant *on*.
start_test "fish FAILSAFE=true triggers failsafe mode"
_failsafe_out="$(HOME=$_testdir/fakehome FAILSAFE=true run_with_timeout 15 \
    fish --no-config -c "source $_config_q; echo AFTER" 2>&1)"
assert_contains "failsafe mode" "$_failsafe_out"
assert_contains "AFTER" "$_failsafe_out"

start_test "fish LC_FAILSAFE=true triggers failsafe mode"
_failsafe_out="$(HOME=$_testdir/fakehome LC_FAILSAFE=true run_with_timeout 15 \
    fish --no-config -c "source $_config_q; echo AFTER" 2>&1)"
assert_contains "failsafe mode" "$_failsafe_out"

for _failsafe_off in 0 false; do
    start_test "fish FAILSAFE=$_failsafe_off loads config.fish and says nothing"
    _failsafe_out="$(HOME=$_testdir/fakehome FAILSAFE="$_failsafe_off" run_with_timeout 15 \
        fish --no-config -c "source $_config_q; echo AFTER" 2>&1)"
    assert_not_contains "failsafe mode" "$_failsafe_out"
    assert_not_contains "is not 1/0/true/false" "$_failsafe_out"
    assert_contains "AFTER" "$_failsafe_out"
done

start_test "fish FAILSAFE=yes is reported and read as off"
_failsafe_out="$(HOME=$_testdir/fakehome FAILSAFE=yes run_with_timeout 15 \
    fish --no-config -c "source $_config_q; echo AFTER" 2>&1)"
assert_contains "FAILSAFE=yes is not 1/0/true/false" "$_failsafe_out"
assert_not_contains "failsafe mode" "$_failsafe_out"
assert_contains "AFTER" "$_failsafe_out"

# The helper is private to the failsafe check and must not survive into the
# session's function namespace.
start_test "fish failsafe helper does not outlive the check"
_failsafe_out="$(HOME=$_testdir/fakehome run_with_timeout 15 \
    fish --no-config -c "source $_config_q; functions -q __failsafe_flag; and echo LEAKED; or echo GONE" 2>&1)"
assert_contains "GONE" "$_failsafe_out"
assert_not_contains "LEAKED" "$_failsafe_out"

# LC_FAILSAFE=1 is the ssh-survivable alias (most sshd configs
# AcceptEnv LC_*), so `LC_FAILSAFE=1 ssh host` reaches the remote.
start_test "fish LC_FAILSAFE=1 also triggers failsafe mode"
_failsafe_out="$(HOME=$_testdir/fakehome LC_FAILSAFE=1 run_with_timeout 15 \
    fish --no-config -c "source $_config_q; echo AFTER" 2>&1)"
assert_contains "failsafe mode" "$_failsafe_out"
assert_contains "AFTER" "$_failsafe_out"

# ~/.failsafe file is a persistent opt-in: presence of the file alone
# forces failsafe mode for every new shell.
_fish_failsafe_home="$_testdir/fish_failsafe_home"
mkdir -p "$_fish_failsafe_home"
touch "$_fish_failsafe_home/.failsafe"
start_test "fish ~/.failsafe file triggers failsafe mode"
_failsafe_out="$(HOME=$_fish_failsafe_home run_with_timeout 15 \
    fish --no-config -c "source $_config_q; echo AFTER" 2>&1)"
assert_contains "failsafe mode" "$_failsafe_out"
assert_contains "AFTER" "$_failsafe_out"

###############
# TEST: session_shell prints the explicitly started shell for autoshpool's
# session creation, gated on SHLVL showing a parent shell; the handoff scopes
# it to the launcher invocation. SHLVL is fish's own read-only variable, so it
# can only be steered from outside: export a value from this harness and the
# spawned `fish -i` increments it once. (That is also why there is no
# non-numeric case here, unlike shrc/nu/mesh: fish sanitizes SHLVL before
# config can see it.)

_saved_shlvl="$SHLVL"

start_test "fish session_shell prints a nested shell's own binary"
SHLVL=1 # the spawned fish is level 2
export SHLVL
result="$(_fish_run '
    set -e SESSION_SHELL
    if test "$(session_shell)" = "$(status fish-path) -l"; echo yes; else; echo no; end
')"
assert_equal "yes" "$result"

start_test "fish session_shell empty for the first (login) shell"
SHLVL=0 # the spawned fish is level 1
export SHLVL
result="$(_fish_run '
    set -e SESSION_SHELL
    echo "[$(session_shell)]"
')"
assert_equal "[]" "$result"

start_test "fish session_shell prefers an inherited value"
SHLVL=1
export SHLVL
result="$(_fish_run '
    set -gx SESSION_SHELL "/opt/other-shell -l"
    echo "[$(session_shell)]"
')"
assert_equal "[/opt/other-shell -l]" "$result"

start_test "fish handoff passes SESSION_SHELL to the launcher without keeping it"
SHLVL=1 # the spawned fish is level 2
export SHLVL
result="$(_fish_run '
    set -e SESSION_SHELL
    function session_backend; echo shpool; end
    function want_shpool; return 0; end
    function autoshpool
        if test "$SESSION_SHELL" = "$(status fish-path) -l"
            echo "launcher saw own shell"
        else
            echo "launcher saw [$SESSION_SHELL]"
        end
        return 1
    end
    maybe_start_session_and_exit
    echo "after [$SESSION_SHELL]"
')"
assert_contains "launcher saw own shell" "$result"
assert_contains "after []" "$result"

start_test "fish session_prefix is TIDE_WORKSPACE and the launcher's separator, unless a prefix is set"
result="$(_fish_run '
    set -e SHPOOL_PREFIX; set -e TMUX_PREFIX; set -e TMUX_SEP
    set -gx TIDE_WORKSPACE PR12login
    echo "[$(session_prefix shpool)] [$(session_prefix tmux)]"
    set -gx TIDE_WORKSPACE ""
    echo "[$(session_prefix shpool)]"
    set -gx TIDE_WORKSPACE docs; set -gx TMUX_PREFIX mine/
    echo "[$(session_prefix tmux)]"
')"
assert_equal "[PR12login:] [PR12login/]
[]
[mine/]" "$result"

# tidemo SPEC.md §6.3: with TIDE_WORKSPACE unset, a macOS shell reads tide for macOS's
# file instead. Mirrors shrc_test.sh.
_macws_home="$_testdir/fish-tide-home"
mkdir -p "$_macws_home/Library/Caches/tide"
_macws_file="$_macws_home/Library/Caches/tide/workspace"
_macws_home_q=$(shell_quote "$_macws_home")

start_test "fish session_prefix reads tide for macOS's workspace file when TIDE_WORKSPACE is unset, and a set one wins"
printf 'PR12login\n' >"$_macws_file"
result="$(_fish_run '
    set -gx HOME '"$_macws_home_q"'
    set -e SHPOOL_PREFIX; set -e TMUX_PREFIX; set -e TMUX_SEP; set -e TIDE_WORKSPACE
    echo "[$(session_prefix shpool)] [$(session_prefix tmux)]"
    set -gx TIDE_WORKSPACE docs
    echo "[$(session_prefix shpool)]"
    set -gx TIDE_WORKSPACE ""
    echo "[$(session_prefix shpool)]"
')"
assert_equal "[PR12login:] [PR12login/]
[docs:]
[]" "$result"

start_test "fish session_prefix takes tide for macOS's file without a final newline, and is quiet without one"
printf 'docs' >"$_macws_file"
result="$(_fish_run '
    set -gx HOME '"$_macws_home_q"'
    set -e SHPOOL_PREFIX; set -e TIDE_WORKSPACE
    echo "[$(session_prefix shpool)]"
' 2>&1)"
assert_equal "[docs:]" "$result"
rm -f "$_macws_file"
result="$(_fish_run '
    set -gx HOME '"$_macws_home_q"'
    set -e SHPOOL_PREFIX; set -e TIDE_WORKSPACE
    echo "[$(session_prefix shpool)]"
' 2>&1)"
assert_equal "[]" "$result"

start_test "fish session_prefix takes letters and digits in any script from tide for macOS's file, whatever the locale"
# é composed, Cyrillic, CJK, Arabic-Indic digits, a Roman numeral.
for _good in 'caf\303\251' '\320\227\320\260\320\274\320\265\321\202\320\272\320\2700' \
    '\346\227\245\346\234\254\350\252\236' 'build\331\241\331\242' '\342\205\253'; do
    printf "$_good\\n" >"$_macws_file"
    for _locale in C C.UTF-8; do
        result="$(_fish_run '
            set -gx LC_ALL '"$_locale"'
            set -gx HOME '"$_macws_home_q"'
            set -e SHPOOL_PREFIX; set -e TIDE_WORKSPACE
            echo "[$(session_prefix shpool)]"
        ' 2>&1)"
        assert_equal "[$(printf "$_good"):]" "$result"
    done
done

start_test "fish session_prefix warns about and ignores a name in tide for macOS's file that isn't letters and digits"
# Punctuation, a space, a quote, a decomposed é (a combining mark), an emoji,
# a tab, bytes that aren't UTF-8 (a lone lead byte, an overlong /, a
# surrogate), and a terminal escape.
for _bad in 'my-repo' 'a b' "x'y" 'cafe\314\201' '\360\237\232\200' 'a\tb' 'a\303' '\300\257' \
    '\355\240\200' '\033]0;x\007'; do
    printf "$_bad\\n" >"$_macws_file"
    result="$(_fish_run '
        set -gx HOME '"$_macws_home_q"'
        set -e SHPOOL_PREFIX; set -e TIDE_WORKSPACE
        echo "[$(session_prefix shpool)]"
    ' 2>"$_testdir/fish-tide.err")"
    assert_equal "[]" "$result"
    assert_contains "tide: ignoring the workspace in $_macws_file" "$(cat "$_testdir/fish-tide.err")"
done

start_test "fish session_prefix warns when tide for macOS's file can't be read"
rm -f "$_macws_file"
mkdir "$_macws_file"
result="$(_fish_run '
    set -gx HOME '"$_macws_home_q"'
    set -e SHPOOL_PREFIX; set -e TIDE_WORKSPACE
    echo "[$(session_prefix shpool)]"
' 2>"$_testdir/fish-tide.err")"
assert_equal "[]" "$result"
assert_contains "tide: can't read the workspace from $_macws_file" "$(cat "$_testdir/fish-tide.err")"
rmdir "$_macws_file"

start_test "fish handoff names the session for the tide workspace without keeping it"
result="$(_fish_run '
    set -e SHPOOL_PREFIX
    set -gx TIDE_WORKSPACE PR12login
    function session_backend; echo shpool; end
    function want_shpool; return 0; end
    function autoshpool; echo "launcher saw [$SHPOOL_PREFIX]"; return 1; end
    maybe_start_session_and_exit
    set -q SHPOOL_PREFIX; and echo kept; or echo "after unset"
')"
assert_contains "launcher saw [PR12login:]" "$result"
assert_contains "after unset" "$result"

SHLVL="$_saved_shlvl"

###############
# TEST: set_up_ssh_aliases is deferred into the interactive block (after the
# handoff), so a launcher that hands off never builds the aliases. WANT_TMUX/
# WANT_SHPOOL=0 keep maybe_start_session_and_exit from firing here.

# The interactive block runs set_up_ssh_aliases, so a Host alias function is built.
start_test "fish interactive block builds ssh aliases after the handoff"
result="$(_fish_run_config '
    set -gx WANT_TMUX 0
    set -gx WANT_SHPOOL 0
    mkdir -p $HOME/.ssh
    printf "%s\n" "Host foo" >$HOME/.ssh/config
' '' '
    if functions --query foo; echo built; else; echo skipped; end
')"
assert_equal "built" "$result"

###############
# TEST: rg shells out to ripgrep with --follow to follow symlinks.

_fish_rg_dir=$(mktemp -d)
cat > "$_fish_rg_dir/rg" << 'STUB'
#!/bin/sh
printf '%s\n' "$@"
STUB
chmod +x "$_fish_rg_dir/rg"

start_test "fish rg invokes ripgrep with --follow"
result="$(_fish_run "
    set -gx PATH $_fish_rg_dir \$PATH
    rg pattern path
")"
assert_contains "--follow" "$result"

start_test "fish rg forces --line-number so piped output keeps line numbers"
result="$(_fish_run "
    set -gx PATH $_fish_rg_dir \$PATH
    rg pattern path
")"
assert_contains "--line-number" "$result"

start_test "fish rg passes through user arguments"
result="$(_fish_run "
    set -gx PATH $_fish_rg_dir \$PATH
    rg pattern path
")"
assert_contains "pattern" "$result"
assert_contains "path" "$result"

rm -rf "$_fish_rg_dir"

###############
# TEST: publish_jobs_file resolves a per-tty file under
# $XDG_RUNTIME_DIR; publish_jobs writes a "%N command" summary
# string; unpublish_jobs removes it.

start_test "fish publish_jobs_file empty when TTY isn't /dev/..."
result="$(_fish_run '
    set -gx XDG_RUNTIME_DIR (mktemp -d)
    set -gx TTY "not a tty"
    set --erase _publish_jobs_file 2>/dev/null
    echo "[" (publish_jobs_file | string collect) "]"
')"
assert_equal "[  ]" "$result"

start_test "fish publish_jobs_file empty when XDG_RUNTIME_DIR unset"
# We deliberately don't fall back to /tmp -- a predictable per-uid
# path under /tmp is a symlink-truncation vector.
result="$(_fish_run '
    set --erase XDG_RUNTIME_DIR 2>/dev/null
    set -gx TTY /dev/pts/99
    set --erase _publish_jobs_file 2>/dev/null
    echo "[" (publish_jobs_file | string collect) "]"
')"
assert_equal "[  ]" "$result"

start_test "fish publish_jobs_file builds path under XDG_RUNTIME_DIR"
result="$(_fish_run '
    set -gx XDG_RUNTIME_DIR (mktemp -d)
    set -gx TTY /dev/pts/99
    set --erase _publish_jobs_file 2>/dev/null
    publish_jobs_file
')"
expected_suffix="/shell-jobs/dev/pts/99"
case "$result" in
    *"$expected_suffix") assert_contains "$expected_suffix" "$result";;
    *) assert_equal "<path ending in $expected_suffix>" "$result";;
esac

start_test "fish publish_jobs writes empty file with no jobs, unpublish removes it"
result="$(_fish_run '
    set -gx XDG_RUNTIME_DIR (mktemp -d)
    set -gx TTY /dev/pts/99
    set --erase _publish_jobs_file 2>/dev/null
    function job_info; end
    publish_jobs
    set _file (publish_jobs_file | string collect)
    if test -f $_file
        echo wrote
    end
    cat $_file
    echo "<eof>"
    unpublish_jobs
    if test -e $_file
        echo lingered
    else
        echo gone
    end
')"
expected="wrote
<eof>
gone"
assert_equal "$expected" "$result"

start_test "fish job_info parses fish jobs table into %N command args"
# Stub `jobs` with the tabular header+rows format fish emits and
# confirm job_info turns it into the same single-line "%N command
# args & %M command args &" shape shrc produces.
result="$(_fish_run '
    function jobs
        printf "%s\t%s\t%s\t%s\t%s\n" Job Group CPU State Command
        printf "%s\t%s\t%s\t%s\t%s\n" 2 - 0% running "tail -f syslog &"
        printf "%s\t%s\t%s\t%s\t%s\n" 1 - 0% running "vi notes.txt &"
    end
    job_info
')"
assert_equal "%2 tail -f syslog & %1 vi notes.txt &" "$result"

start_test "fish publish_jobs writes %N command per job, space-separated"
# Drive through the now-correct job_info: stubbing `jobs` exercises
# both functions together. The trailing space matches awk format so
# consumers can concatenate without inserting their own separator.
result="$(_fish_run '
    set -gx XDG_RUNTIME_DIR (mktemp -d)
    set -gx TTY /dev/pts/99
    set --erase _publish_jobs_file 2>/dev/null
    function jobs
        printf "%s\t%s\t%s\t%s\t%s\n" Job Group CPU State Command
        printf "%s\t%s\t%s\t%s\t%s\n" 2 - 0% running "tail -f syslog &"
        printf "%s\t%s\t%s\t%s\t%s\n" 1 - 0% running "vi notes.txt &"
    end
    publish_jobs
    cat (publish_jobs_file | string collect)
')"
assert_equal "%2 tail %1 vi " "$result"

start_test "fish publish_jobs sees real fish background jobs"
# Regression: previously job_info's bash-style sed silently dropped
# every fish job because fish `jobs` is tabular, not `[N]+ Running
# cmd`. Run a real backgrounded job and confirm the parser picks it
# up end-to-end (jobs -> job_info -> publish_jobs).
result="$(_fish_run '
    set -gx XDG_RUNTIME_DIR (mktemp -d)
    set -gx TTY /dev/pts/99
    set --erase _publish_jobs_file 2>/dev/null
    sleep 30 &
    publish_jobs
    cat (publish_jobs_file | string collect)
    kill (jobs -p) 2>/dev/null
')"
# Job id varies across runs, so we only assert on the shape.
assert_contains "sleep " "$result"
case "$result" in
    %[0-9]*\ sleep\ ) ;;
    *) assert_equal "%N sleep " "$result";;
esac

###############
# TEST: cg builds rg-style glob filters

start_test "fish cg passes rg-style --glob filters, one per pattern"
result="$(_fish_run '
    function rg
        printf "%s\n" $argv
    end
    cg PATTERN | head -n 1
')"
assert_equal "--glob=*.c" "$result"

start_test "fish cg passes the search pattern through"
result="$(_fish_run '
    function rg
        printf "%s\n" $argv
    end
    cg PATTERN | tail -n 1
')"
assert_equal "PATTERN" "$result"

###############
# TEST: envgrep / peg argument handling

start_test "fish envgrep drops the pattern from the pid list"
result="$(_fish_run '
    # echo, not printf: printf cycles its format per argument, which would
    # print each grep argument on its own line.
    function grep
        echo grep $argv
    end
    envgrep PAT 1 2
')"
assert_equal "grep -z PAT /proc/1/environ
grep -z PAT /proc/2/environ" "$result"

start_test "fish peg forwards its arguments to pegrep"
result="$(_fish_run '
    function pegrep
        printf "%s\n" $argv
    end
    peg A B
')"
assert_equal "A
B" "$result"

###############
# TEST: path resolves executables

start_test "fish path prints the executable path"
result="$(_fish_run 'path ls')"
assert_equal "$(command -v ls)" "$result"

###############
# TEST: body header/body split

start_test "fish body passes header and filters body"
result="$(_fish_run 'printf "h1\nb1\nb2\n" | body grep b2')"
assert_equal "h1
b2" "$result"

start_test "fish body -2 keeps two header lines"
result="$(_fish_run 'printf "h1\nh2\nb1\nb2\n" | body -2 grep b2')"
assert_equal "h1
h2
b2" "$result"

###############
# TEST: recent numeric option

start_test "fish recent -1 shows only the newest file"
result="$(_fish_run '
    mkdir -p $HOME/recent_t
    cd $HOME/recent_t
    touch -t 202001010000 old
    touch -t 202501010000 new
    recent -1
')"
assert_equal "new" "$result"

###############
# TEST: tz2tz runs date (rather than assigning $TZ)

start_test "fish tz2tz converts timezone"
result="$(_fish_run 'tz2tz UTC UTC "2020-01-01 12:34:56"')"
assert_contains "12:34:56" "$result"

start_test "fish tz2tz leaves TZ unset"
result="$(_fish_run '
    set --erase TZ 2>/dev/null
    tz2tz UTC UTC "2020-01-01 12:34:56" >/dev/null
    set --query TZ; and echo polluted; or echo clean
')"
assert_equal "clean" "$result"

###############
# TEST: projectname is the basename of projectroot

start_test "fish projectname takes the basename of projectroot"
result="$(_fish_run '
    function projectroot
        echo /tmp/proj/dir
    end
    projectname
')"
assert_equal "dir" "$result"

###############
# TEST: unbak keeps files in their directory

start_test "fish unbak restores next to the original, not into PWD"
result="$(_fish_run '
    mkdir -p $HOME/unbak_t
    touch $HOME/unbak_t/f.bak
    unbak $HOME/unbak_t/f.bak
    test -e $HOME/unbak_t/f; and echo restored
    test -e f; or echo no-stray
')"
assert_equal "restored
no-stray" "$result"

start_test "fish unbak restores from the original name"
result="$(_fish_run '
    mkdir -p $HOME/unbak_t2
    touch $HOME/unbak_t2/g.bak
    unbak $HOME/unbak_t2/g
    test -e $HOME/unbak_t2/g; and echo restored
')"
assert_equal "restored" "$result"

# Without the option terminator `mv` reads a `--`-leading name as an option of
# its own and refuses the rename, in both directions.
start_test "fish bak and unbak handle a name that looks like an option"
result="$(_fish_run '
    mkdir -p $HOME/unbak_t3
    cd $HOME/unbak_t3
    touch ./--weird
    bak --weird
    test -e ./--weird.bak; and echo backed-up
    unbak --weird.bak
    test -e ./--weird; and echo restored
')"
assert_equal "backed-up
restored" "$result"

###############
# TEST: find_test_file / trydiff do what their names say

start_test "fish find_test_file finds the sibling _test file"
result="$(_fish_run '
    mkdir -p $HOME/ftf
    cd $HOME/ftf
    touch foo.sh foo_test.sh
    find_test_file foo.sh
')"
assert_equal "./foo_test.sh" "$result"

start_test "fish find_test_file handles extension-less names"
# Regression: splitting on "." with no dot present produced an empty
# base and ext ".foo", so "foo" looked for "_test.foo" instead of
# "foo_test".
result="$(_fish_run '
    mkdir -p $HOME/ftf2
    cd $HOME/ftf2
    touch foo foo_test
    find_test_file foo
')"
assert_equal "./foo_test" "$result"

###############
# TEST: builddir mirrors shrc: "." at the root, root-relative path
# (no leading slash) below it, and no error outside a project.

start_test "fish builddir prints . at the project root"
result="$(_fish_run '
    mkdir -p $HOME/proj
    cd $HOME/proj
    function projectroot; echo $HOME/proj; end
    builddir
')"
assert_equal "." "$result"

start_test "fish builddir strips the root and its slash below the root"
result="$(_fish_run '
    mkdir -p $HOME/proj/sub/dir
    cd $HOME/proj/sub/dir
    function projectroot; echo $HOME/proj; end
    builddir
')"
assert_equal "sub/dir" "$result"

start_test "fish builddir degrades quietly outside a project"
# projectroot prints nothing (the default stub); shrc strips the
# empty-root prefix "/" and prints $PWD without its leading slash,
# with no test(1) errors on stderr.
result="$(_fish_run '
    cd $HOME
    builddir
' 2>&1)"
assert_not_contains "test:" "$result"
assert_contains "fakehome" "$result"

###############
# TEST: auth runs ssh-add (it was a silent no-op, diverging from
# shrc/nushell, and `a`/startup auth did nothing in fish)

start_test "fish auth runs ssh-add"
result="$(_fish_run '
    function ssh-add; echo "ssh-add ran"; end
    auth
')"
assert_equal "ssh-add ran" "$result"

start_test "fish a is an alias for auth"
result="$(_fish_run '
    function ssh-add; echo "ssh-add ran"; end
    a
')"
assert_equal "ssh-add ran" "$result"

start_test "fish trydiff diffs command output against the file"
result="$(_fish_run '
    cd $HOME
    printf "a\n" > td.txt
    function upcase
        tr a-z A-Z < $argv[1]
    end
    trydiff upcase td.txt
    cat td.txt
    ls td.txt.trydiff.* 2>/dev/null; or echo clean
')"
assert_contains "> A" "$result"
assert_contains "clean" "$result"

###############
# TEST: isort stages its output and keeps the original when sort fails
#
# Regression: the sorted output was moved over the original whatever sort
# did, so a sort that died partway replaced the file with what had been
# written before it stopped.

start_test "fish isort sorts the file in place"
result="$(_fish_run '
    cd $HOME
    printf "cherry\napple\n" > is.txt
    isort is.txt
    cat is.txt
')"
assert_equal "apple
cherry" "$result"

start_test "fish isort keeps the original when sort fails"
result="$(_fish_run '
    cd $HOME
    printf "cherry\napple\n" > isfail.txt
    function sort; printf "truncated\n"; return 3; end
    isort isfail.txt 2>/dev/null
    echo "rc=$status"
    cat isfail.txt
    ls isfail.txt.bak 2>/dev/null; or echo clean
')"
assert_equal "rc=3
cherry
apple
clean" "$result"

start_test "fish isort reports the failure"
result="$(_fish_run '
    cd $HOME
    printf "cherry\n" > isreport.txt
    function sort; return 3; end
    isort isreport.txt 2>&1 >/dev/null
' 2>&1)"
assert_contains "isort: sort failed" "$result"

###############
# TEST: download only fetches once the cd into ~/Downloads worked
#
# Regression: the cd and the fetch were separate statements, so a missing
# ~/Downloads left wget saving into whatever directory the caller was in.

start_test "fish download fetches after a successful cd"
result="$(_fish_run '
    mkdir -p $HOME/Downloads
    function wget; echo "wget $argv in "(basename $PWD); end
    download http://example.invalid/f
')"
assert_equal "wget http://example.invalid/f in Downloads" "$result"

start_test "fish download does not fetch when the cd fails"
result="$(_fish_run '
    set -g HOME $HOME/no-such-home
    function wget; echo "wget ran"; end
    download http://example.invalid/f 2>/dev/null
    echo "rc=$status"
')"
assert_equal "rc=1" "$result"

###############
# TEST: daemon forwards its extra arguments
#
# Regression: daemon read only $argv[1], so `bindkeys --poll-rc` silently
# started a plain xbindkeys.

start_test "fish daemon kills the old copy and starts a detached one"
result="$(_fish_run '
    function pkill; echo "pkill $argv"; end
    function setsid; echo "setsid $argv"; end
    daemon xbindkeys
    wait
')"
assert_equal "pkill xbindkeys
setsid xbindkeys" "$result"

start_test "fish daemon passes its extra arguments to the program"
result="$(_fish_run '
    function pkill; echo "pkill $argv"; end
    function setsid; echo "setsid $argv"; end
    daemon xbindkeys --poll-rc
    wait
')"
assert_equal "pkill xbindkeys
setsid xbindkeys --poll-rc" "$result"

start_test "fish bindkeys reaches xbindkeys with its arguments"
result="$(_fish_run '
    function pkill; end
    function setsid; echo "setsid $argv"; end
    bindkeys --poll-rc
    wait
')"
assert_equal "setsid xbindkeys --poll-rc" "$result"

###############
# TEST: e falls back when EDITOR is unset

start_test "fish e falls back to vim when EDITOR is unset"
result="$(_fish_run '
    set --erase EDITOR 2>/dev/null
    function vim
        echo "vim $argv"
    end
    e file.txt
')"
assert_equal "vim file.txt" "$result"

start_test "fish e uses EDITOR when set"
result="$(_fish_run '
    set -gx EDITOR myeditor
    function myeditor
        echo "myeditor $argv"
    end
    e file.txt
')"
assert_equal "myeditor file.txt" "$result"

###############
# TEST: retry supports --sleep and --sleep=

start_test "fish retry --sleep=0 retries until success"
result="$(_fish_run '
    function bell; end
    set -g tries 0
    function flaky
        set -g tries (math $tries + 1)
        test $tries -ge 2
    end
    retry --sleep=0 flaky
    echo $tries
')"
assert_equal "2" "$result"

start_test "fish retry --sleep 0 retries until success"
result="$(_fish_run '
    function bell; end
    set -g tries 0
    function flaky
        set -g tries (math $tries + 1)
        test $tries -ge 2
    end
    retry --sleep 0 flaky
    echo $tries
')"
assert_equal "2" "$result"

###############
# TEST: psgrep signals no-match failure

# The pattern is assembled at runtime: written literally it would appear in
# this fish's own `-c` command line, and psgrep's `pgrep -f` would match the
# test runner itself instead of finding nothing.
start_test "fish psgrep returns 1 on no match"
result="$(_fish_run 'psgrep (string join "" no_such_ process_xyz) 2>/dev/null; echo $status')"
assert_equal "1" "$result"

###############
# TEST: clone dispatch matches shrc.vcs

start_test "fish clone prefers jj for git URLs"
result="$(_fish_run '
    function have_command
        test $argv[1] = jj
    end
    function jj
        echo "jj $argv"
    end
    clone https://example.com/r.git
')"
assert_equal "jj git clone https://example.com/r.git" "$result"

start_test "fish clone uses hg only for hg-ish URLs"
result="$(_fish_run '
    function hg
        echo "hg $argv"
    end
    clone https://example.com/hg/repo
')"
assert_equal "hg clone https://example.com/hg/repo" "$result"

###############
# TEST: inherited GOPATH survives config.fish

start_test "fish keeps an inherited GOPATH"
result="$(_fish_run_config 'set -gx GOPATH /custom/gopath' '' 'echo $GOPATH')"
assert_equal "/custom/gopath" "$result"

# A set-but-empty GOPATH still gets the $HOME default, matching shrc's
# \${GOPATH:-\$HOME} (set --query alone would treat empty as present).
start_test "fish treats an empty GOPATH as missing"
result="$(_fish_run_config 'set -gx GOPATH ""' '' 'echo $GOPATH')"
assert_equal "$_testdir/fakehome" "$result"

# Relative order, not absolute position. The config's contract is that these
# come *before* the system directories, which is what this test's name says; it
# does not own position 1. A host with brew installed has `brew shellenv`
# legitimately prepending its own entries -- the GitHub runner is one -- and
# pinning $PATH[1..6] failed there on a correct config, which is a test
# asserting the machine rather than the code.
#
# Positions are compared rather than the string matched, because these paths
# are substrings of each other (/bin inside /usr/bin) and of the temp home.
_path_positions() {
    _joined=$1
    shift
    _out=
    for _want in "$@"; do
        _i=0
        _found=
        # Colon-terminated so the last element still has a separator to strip:
        # `${_rest#*:}` cannot shrink a colon-less string, so a value that is
        # absent would otherwise spin here forever rather than reporting itself.
        _rest="$_joined:"
        while test -n "$_rest"; do
            if test "${_rest%%:*}" = "$_want"; then
                _found=$_i
                break
            fi
            _rest=${_rest#*:}
            _i=$((_i + 1))
        done
        test -n "$_found" || { puts "missing:$_want"; return 1; }
        _out="$_out $_found"
    done
    puts "$_out"
}

result="$(_fish_run_config '
    mkdir -p $HOME/.cargo/bin $HOME/.local/bin $HOME/android-sdk-linux/platform-tools
    set -gx PATH /usr/bin /bin
' '' 'string join : $PATH')"
_positions="$(_path_positions "$result" \
    "$_testdir/fakehome/.cargo/bin" \
    "$_testdir/fakehome/.local/bin" \
    "$_testdir/fakehome/android-sdk-linux/platform-tools" \
    /usr/local/bin /usr/bin /bin)"
# Assert presence before order. On a miss _path_positions prints `missing:<p>`
# and returns 1; capturing that without checking the status left the order
# assertion comparing the diagnostic against its own sorted form, which passes
# -- so dropping a directory from PATH entirely would have gone unseen.
_positions_status=$?
start_test "fish has every expected directory on PATH"
assert_equal "0" "$_positions_status"

start_test "fish puts home bins and /usr/local/bin before system PATH"
assert_equal "$(puts "$_positions" | tr ' ' '\n' | sort -n | tr '\n' ' ')" \
    "$(puts "$_positions" | tr ' ' '\n' | tr '\n' ' ')"

###############
# TEST: interactive tool integrations (fzf, zoxide, carapace, atuin).
# Each is skipped when its tool isn't installed; when one is, its
# generated init is sourced. Failure is detected by empty output rather
# than $status: `set` reports its own status, not the substitution's.

_fish_tool_dir=$(mktemp -d)
cat > "$_fish_tool_dir/zoxide" << 'STUB'
#!/bin/sh
printf 'function zoxide_init_marker; echo %s; end\n' "$2"
STUB
chmod +x "$_fish_tool_dir/zoxide"
cat > "$_fish_tool_dir/brokentool" << 'STUB'
#!/bin/sh
echo "boom" >&2
exit 1
STUB
chmod +x "$_fish_tool_dir/brokentool"
cat > "$_fish_tool_dir/carapace" << 'STUB'
#!/bin/sh
printf '# carapace %s\n' "$2"
STUB
chmod +x "$_fish_tool_dir/carapace"
# Echoes its own arguments back as a fish function, so a test can see
# exactly how init_atuin invoked it.
cat > "$_fish_tool_dir/atuin" << 'STUB'
#!/bin/sh
printf 'function atuin_init_args; echo "%s"; end\n' "$*"
STUB
chmod +x "$_fish_tool_dir/atuin"

start_test "fish init_zoxide sources zoxide's generated init"
result="$(_fish_run "
    set -gx PATH $_fish_tool_dir \$PATH
    init_zoxide
    zoxide_init_marker
")"
assert_equal "fish" "$result"

start_test "fish eval_tool_init warns when the generator produces nothing"
result="$(_fish_run "
    set -gx PATH $_fish_tool_dir \$PATH
    eval_tool_init brokentool brokentool init fish 2>&1
")"
assert_contains "brokentool" "$result"

start_test "fish init functions are no-ops when the tool isn't installed"
result="$(_fish_run '
    set -gx PATH /nonexistent-tool-dir
    init_shell_tools
    echo survived
')"
assert_contains "survived" "$result"

start_test "fish init_atuin keeps atuin off Up, leaving fish's own prefix search"
# atuin's pane draws below the prompt; Up is the key that rewrites the line in
# place, so it stays fish's -- the same split shrc takes for zsh. Down stays
# fish's too (it walks the matches Up found), which is why Ctrl-R is atuin's
# only entry point here: a custom binding on either arrow ends fish's history
# search rather than continuing it. Asserted per shell because each config
# invokes atuin itself -- the bash and zsh assertion in shrc_test.sh can't see
# this one.
result="$(_fish_run "
    set -gx PATH $_fish_tool_dir \$PATH
    init_atuin
    atuin_init_args
")"
assert_equal "init fish --disable-up-arrow" "$result"

# The arrows must stay on fish's own bindings: the config binds neither, so a
# future wrapper (which would silently break the walk) shows up here.
start_test "fish binds neither arrow itself, leaving both to fish"
assert_not_contains "bind -M \$mode up " "$(cat "$_srcdir/config/fish/config.fish")"
assert_not_contains "bind -M \$mode down " "$(cat "$_srcdir/config/fish/config.fish")"

start_test "fish init_carapace sets up the completer bridges"
result="$(_fish_run "
    set -gx PATH $_fish_tool_dir \$PATH
    set -e CARAPACE_BRIDGES
    init_carapace
    echo \$CARAPACE_BRIDGES
")"
assert_contains "bash" "$result"

###############
# TERMINAL WIDTH
# $COLUMNS is unset or 0 whenever the prompt renders without a terminal -- a
# redirected prompt, a test harness, a CI runner. 0 is not a width, and `bar`
# then renders nothing, so the separator vanished exactly where nobody was
# looking. config/mesh/rc.mesh got this right first; this is the same fallback.
start_test "fish terminal_width falls back to 80 with no COLUMNS"
result="$(_fish_run_config '' 'set -e COLUMNS' 'terminal_width')"
assert_equal "80" "$result"

start_test "fish terminal_width falls back to 80 when COLUMNS is 0"
result="$(_fish_run_config '' 'set -g COLUMNS 0' 'terminal_width')"
assert_equal "80" "$result"

start_test "fish terminal_width uses COLUMNS when it is a real width"
result="$(_fish_run_config '' 'set -g COLUMNS 132' 'terminal_width')"
assert_equal "132" "$result"

# my_vi_key_bindings runs in every interactive fish. fish 4 dropped `bind -k`,
# so a terminfo key name there errors on every start and leaves the key unbound.
_fish_keys() {
    fish --no-config -c "source $_srcdir_q/config/fish/functions/my_vi_key_bindings.fish
my_vi_key_bindings
$1"
}

start_test "fish my_vi_key_bindings loads without errors"
_fish_keys '' >/dev/null 2>"$_testdir/keys.err"
assert_equal "" "$(cat "$_testdir/keys.err")"

start_test "fish binds Home, Delete and Shift-Tab by fish 4 key names"
result="$(_fish_keys 'bind -M insert home; bind -M default delete; bind -M insert shift-tab')"
assert_contains "beginning-of-line" "$result"
assert_contains "delete-char" "$result"
assert_contains "complete-and-search" "$result"

start_test "fish word keys move and cut whole tokens, as in bash and zsh"
result="$(_fish_keys '
bind -M insert ctrl-left; bind -M default ctrl-right
bind -M insert ctrl-delete; bind -M default ctrl-delete
bind -M insert ctrl-backspace; bind -M insert ctrl-h; bind -M insert alt-backspace
')"
assert_contains "bind -M insert ctrl-left backward-token" "$result"
assert_contains "bind ctrl-right forward-token" "$result"
assert_contains "bind -M insert ctrl-delete kill-token" "$result"
assert_contains "bind ctrl-delete kill-token" "$result"
assert_contains "bind -M insert ctrl-backspace backward-kill-token" "$result"
assert_contains "bind -M insert ctrl-h backward-kill-token" "$result"
assert_contains "bind -M insert alt-backspace backward-kill-token" "$result"

start_test "fish backward token cuts stay out of normal mode"
result="$(_fish_keys 'bind -M default ctrl-h')"
assert_contains "backward-delete-char" "$result"

start_test "fish separator is non-empty with no terminal"
result="$(_fish_run_config '' 'set -e COLUMNS' 'bar (terminal_width) | string length')"
assert_equal "80" "$result"

###############
# tide_grant hands the line to tide-grant, faked here.

_qs_bin="$_testdir/qs-bin"
mkdir -p "$_qs_bin"
cat > "$_qs_bin/tide-grant" <<'FAKE'
#!/bin/sh
printf '%s\n' "$*" >> "$QS_LOG"
FAKE
chmod +x "$_qs_bin/tide-grant"
export QS_LOG="$_testdir/qs-log"

start_test "fish tide_grant passes the line and fish's pid"
: > "$QS_LOG"
result="$(PATH="$_qs_bin:$PATH" XDG_CURRENT_DESKTOP=tide:Hyprland \
    _fish_run 'tide_grant "env A=1 nautilus ."; echo $fish_pid')"
assert_equal "--pid $result -- env A=1 nautilus ." "$(cat "$QS_LOG")"

start_test "fish grants from the fish_preexec event"
: > "$QS_LOG"
PATH="$_qs_bin:$PATH" XDG_CURRENT_DESKTOP=tide:Hyprland \
    _fish_run 'emit fish_preexec "nohup firefox"' >/dev/null
assert_contains "-- nohup firefox" "$(cat "$QS_LOG")"

start_test "fish tide_grant does nothing outside tide"
: > "$QS_LOG"
PATH="$_qs_bin:$PATH" XDG_CURRENT_DESKTOP=KDE _fish_run 'tide_grant "nautilus ."' >/dev/null
assert_equal "" "$(cat "$QS_LOG")"

start_test "fish tide_grant reports a missing tide-grant"
result="$(XDG_CURRENT_DESKTOP=tide _fish_run 'tide_grant "nautilus ."; echo status=$status' 2>&1)"
assert_contains "no tide-grant, so this command gets no focus grant" "$result"
assert_contains "status=1" "$result"

test_summary "fish_test"
