#!/bin/zsh
#
# End-to-end tests that exercise shrc under a real `zsh` subshell.
# Cross-shell behaviour is verified in shrc_test.sh; only zsh-specific
# regression tests live here.
#
# Run from the Makefile via `zsh shrc_zsh_test.sh` (skipped when zsh
# isn't installed).

. "$(dirname "$0")/shrc_test_lib.sh"

# Regression: shrc must enable AUTO_CD under interactive zsh so typing
# `Downloads<ENTER>` from any directory cds into $HOME/Downloads via
# CDPATH. The flag is set in the `is_interactive` block of shrc, which
# only runs under `zsh -i`.
start_test "shrc enables AUTO_CD under interactive zsh"
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    if [[ -o AUTO_CD ]]; then print -r "ON"; else print -r "OFF"; fi
' </dev/null 2>/dev/null | grep -E '^(ON|OFF)$' | tail -1)
assert_equal "ON" "$result"

# Regression: the interactive-only zsh setopts (history/completion/prompt)
# were split out of setup_shell_compat_common into setup_shell_compat_interactive,
# which the interactive block runs only after the session handoff. Under an
# interactive zsh the block runs, so SHARE_HISTORY is enabled...
start_test "shrc enables SHARE_HISTORY under interactive zsh"
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    if [[ -o SHARE_HISTORY ]]; then print -r "ON"; else print -r "OFF"; fi
' </dev/null 2>/dev/null | grep -E '^(ON|OFF)$' | tail -1)
assert_equal "ON" "$result"

# ...but loading only the function defs + essential compat
# (SHRC_LOAD_FUNCTIONS_ONLY skips the interactive block) leaves it OFF,
# proving the setopt was deferred out of setup_shell_compat_common rather than
# run on every source -- so a launcher that re-execs or hands off skips it.
start_test "shrc defers SHARE_HISTORY out of essential setup_shell_compat_common"
result=$(zsh --no-rcs -c '
    SHRC_LOAD_FUNCTIONS_ONLY=1 source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    if [[ -o SHARE_HISTORY ]]; then print -r "ON"; else print -r "OFF"; fi
' </dev/null 2>/dev/null | grep -E '^(ON|OFF)$' | tail -1)
assert_equal "OFF" "$result"

# zsh hands preexec the line as typed ($1) and as it runs, aliases expanded
# ($3). tide-grant runs outside the shell, so it can't resolve an alias: the
# grant has to name the program the alias runs, from $3.
start_test "zsh's preexec grants the program an alias runs"
_grantdir="$_testdir/tide-grant-bin"
mkdir -p "$_grantdir"
cat >"$_grantdir/tide-grant" <<'FAKE'
#!/bin/sh
printf '%s\n' "$*" >>"$FAKE_LOG"
FAKE
chmod +x "$_grantdir/tide-grant"
: >"$_grantdir/log"
run_interactive_with_timeout 10 env WANT_TMUX=0 WANT_SHPOOL=0 FAKE_LOG="$_grantdir/log" \
    zsh --no-rcs -i -c '
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    PATH='"'$_grantdir'"':$PATH
    XDG_CURRENT_DESKTOP=tide:Hyprland
    preexec "s notes.txt" "subl --wait notes.txt" "subl --wait notes.txt" >/dev/null 2>&1
' </dev/null >/dev/null 2>&1
assert_equal "-- subl --wait notes.txt" "$(sed 's/^--pid [0-9]* //' "$_grantdir/log")"

# Regression: x, xa and f all run `command fg`. `emulate sh` turns on
# POSIX_BUILTINS, under which `command` finds builtins; without it `command`
# searches only for an external binary, `fg` becomes "command not found",
# and all three break with no other symptom. Dropping the emulate did
# exactly that and every test still passed.
#
# Job control isn't available in a non-interactive test shell, so assert on
# *which* failure comes back: "no job control" means the builtin was found,
# which is all these functions need. Matching the exact wording would pin a
# zsh version, so this only rules out the lookup failure.
start_test "command fg resolves to the fg builtin under zsh"
result=$(zsh --no-rcs -c '
    SHRC_LOAD_FUNCTIONS_ONLY=1 source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    command fg
' </dev/null 2>&1 | tail -1)
assert_not_contains "command not found" "$result"

# The same lookup, stated directly: `command` must reach builtins at all.
# `command jobs` is the same class as `command fg` without needing a tty.
start_test "command reaches zsh builtins at all"
result=$(zsh --no-rcs -c '
    SHRC_LOAD_FUNCTIONS_ONLY=1 source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    command jobs >/dev/null 2>&1 && print -r "FOUND" || print -r "MISSING"
' </dev/null 2>/dev/null | grep -E '^(FOUND|MISSING)$' | tail -1)
assert_equal "FOUND" "$result"

# The options shrc's own code depends on, asserted as a contract rather than
# left implicit in `emulate sh`. Each has already been lost once, silently,
# and each cost a hand-found bug:
#
#   POSIX_BUILTINS  `command fg` in x / xa / f
#   SH_WORD_SPLIT   psgrep's $ps_args, the IFS=: PATH loops, shift_options,
#                   set_up_ssh_aliases' multi-host Host line
#   KSH_ARRAYS      zle_highlight[0] -- index 0 is invalid without it
#   NOMATCH off     an unmatched glob stays a literal word instead of
#                   aborting the rc mid-source
#
# If the emulate line changes again, this fails immediately and names which
# guarantee went away, rather than surfacing as a broken command weeks later.
start_test "shrc establishes the zsh options its code depends on"
result=$(zsh --no-rcs -c '
    SHRC_LOAD_FUNCTIONS_ONLY=1 source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    for _o in POSIX_BUILTINS SH_WORD_SPLIT KSH_ARRAYS NOMATCH; do
        if [[ -o $_o ]]; then print -r "$_o=on"; else print -r "$_o=off"; fi
    done
' </dev/null 2>/dev/null)
assert_contains "POSIX_BUILTINS=on" "$result"
assert_contains "SH_WORD_SPLIT=on" "$result"
assert_contains "KSH_ARRAYS=on" "$result"
assert_contains "NOMATCH=off" "$result"

# x, xa and f are defined in shrc's interactive block, so nothing above
# reaches them. Check they exist under a real interactive zsh -- a rename or
# an accidental removal would otherwise go unnoticed by the whole suite.
#
# `whence -w`, not `$+functions[...]`: shrc's `emulate sh` turns KSH_ARRAYS
# on, under which `$+functions[x]` expands as `$+functions` followed by a
# literal `[x]` and is always true. The first draft of this test used it and
# reported all three missing.
#
# Match `: function` in the output rather than testing the exit status.
# `whence -w` succeeds for any name it can classify, so on a host with an
# external `x`, `xa` or `f` on PATH it reports `x: command` and exits 0 --
# passing even if the shrc function had been deleted, which is the one thing
# this test exists to notice.
start_test "x, xa and f are defined as functions under interactive zsh"
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    for _f in x xa f; do
        case "$(whence -w "$_f" 2>/dev/null)" in
            *": function") print -r "$_f=defined" ;;
            *)             print -r "$_f=missing" ;;
        esac
    done
' </dev/null 2>/dev/null)
assert_contains "x=defined" "$result"
assert_contains "xa=defined" "$result"
assert_contains "f=defined" "$result"

# Regression: zsh-autosuggestions is written for native zsh, but shrc runs the
# shell under `emulate sh` (KSH_ARRAYS on). Under KSH_ARRAYS the plugin's
# `(( $#POSTDISPLAY ))` parses as `$#` then `POSTDISPLAY`, so its highlight
# widget floods the terminal with `bad math expression: operator expected at
# POSTDISPLAY`. init_zsh_autosuggestions sources the plugin via `emulate zsh
# -c`, giving its functions sticky zsh emulation so they run clean while the
# shell keeps KSH_ARRAYS on. Drop a stub plugin using that exact construct on
# the plugin search path, source shrc, and check the function both loaded and
# ran without the math error. The `probe:set` assertion guards against a
# vacuous pass where the plugin was never sourced at all.
start_test "zsh-autosuggestions runs in native zsh despite shrc's emulate sh"
_ghosthome="$_testdir/ghost-emulate-home"
mkdir -p "$_ghosthome/.zsh/zsh-autosuggestions"
cat >"$_ghosthome/.zsh/zsh-autosuggestions/zsh-autosuggestions.zsh" <<'PLUGIN'
_ghost_math_probe() {
    typeset -g _ghost_hl
    if (( $#POSTDISPLAY )); then _ghost_hl="set"; fi
    print -r "probe:${_ghost_hl:-unset}"
}
PLUGIN
result=$(HOME="$_ghosthome" run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    POSTDISPLAY=hello
    _ghost_math_probe
' </dev/null 2>&1)
assert_contains "probe:set" "$result"
assert_not_contains "bad math expression" "$result"

# Regression: init_zsh_autosuggestions loads the plugin inside `emulate zsh -c`,
# which attaches sticky default-zsh emulation (AUTO_CD off, EXTENDED_GLOB off,
# KSH_ARRAYS off) to every function the plugin defines -- including its widget
# wrappers. Without restoring the shell's live options around the delegated
# original widget in _zsh_autosuggest_invoke_original_widget, every wrapped
# completion widget runs with AUTO_CD off, so `_autocd` skips `_cd` and bare
# directory completion (like `Down<TAB>` -> `Downloads/`) silently fails.
# Verify that (1) the delegated widget sees shrc's live options, (2) plugin code
# after delegation still runs in native zsh (no KSH_ARRAYS math error), and
# (3) interactive option changes (unsetopt AUTO_CD) take effect on the next
# precmd.
start_test "zsh-autosuggestions preserves shell options across wrapped widgets"
_zasopt_home="$_testdir/zas-opts-home"
mkdir -p "$_zasopt_home/.zsh/zsh-autosuggestions"
cat >"$_zasopt_home/.zsh/zsh-autosuggestions/zsh-autosuggestions.zsh" <<'PLUGIN'
_zsh_autosuggest_invoke_original_widget() {
    (( $# )) || return 0
    local original_widget_name="$1"
    shift
    if (( ${+widgets[$original_widget_name]} )); then
        zle $original_widget_name -- $@
    fi
}
_zas_nested_inner() {
    # Mirrors _zsh_autosuggest_highlight_apply running when a wrapped widget
    # (e.g. fzf-completion) recursively invokes another wrapped widget
    # (expand-or-complete): sticky emulation must re-enter native zsh so
    # $#POSTDISPLAY does not fail under KSH_ARRAYS.
    if (( $#POSTDISPLAY )); then
        print -r -- "nested:native-ok"
    fi
}
_zas_wrapped_probe() {
    _zsh_autosuggest_invoke_original_widget _zas_orig_probe
    # Runs after the original widget returns: must still be native zsh
    # (localoptions restored), or $#POSTDISPLAY fails under KSH_ARRAYS.
    if (( $#POSTDISPLAY )); then
        print -r -- "post:native-ok"
    fi
}
PLUGIN
result=$(HOME="$_zasopt_home" run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    _zas_orig_probe_fn() {
        print -r -- "opts:autocd=$([[ -o autocd ]] && echo on || echo off) extglob=$([[ -o extendedglob ]] && echo on || echo off) ksharrays=$([[ -o ksharrays ]] && echo on || echo off)"
        _zas_nested_inner
    }
    builtin zle -N _zas_orig_probe _zas_orig_probe_fn
    zle() { _zas_orig_probe_fn }
    POSTDISPLAY=hello
    _zas_wrapped_probe
    unsetopt AUTO_CD
    for _fn in "${precmd_functions[@]}"; do "$_fn"; done
    _zas_wrapped_probe
' </dev/null 2>&1)
assert_contains "opts:autocd=on extglob=on ksharrays=on" "$result"
assert_contains "nested:native-ok" "$result"
assert_contains "post:native-ok" "$result"
assert_contains "opts:autocd=off extglob=on ksharrays=on" "$result"
assert_not_contains "bad math expression" "$result"


# The ghost renders in a recessive, non-bold gray. shrc bolds only the typed
# buffer (via the _shrc_bold_input region_highlight hook), not the whole zle
# line, so the ghost -- drawn in POSTDISPLAY past $#BUFFER -- is never in the
# bold span. fg=8 is the terminal's gray, readable on light and dark. Assert
# the style is set regardless of whether the plugin itself is installed.
start_test "the ghost's highlight style is set to a non-bold gray under zsh"
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    print -r -- "ghost-style:${ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE:-unset}"
' </dev/null 2>/dev/null)
assert_contains "ghost-style:fg=8" "$result"

# The typed-input bold is applied to just the buffer (0..$#BUFFER) via a
# region_highlight hook, so the ghost in POSTDISPLAY stays unbolded. Drive the
# hook with a set BUFFER and assert its span ends exactly at $#BUFFER -- never
# reaching into the POSTDISPLAY (ghost) region beyond it.
start_test "the bold-input hook bolds only the typed buffer, not the ghost"
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    if (( ${+functions[_shrc_bold_input]} )); then
        region_highlight=(); BUFFER="git commit"; POSTDISPLAY=" --amend"
        _shrc_bold_input
        print -rl -- "${region_highlight[@]}"
    else
        print -r -- "hook:absent"
    fi
' </dev/null 2>/dev/null)
assert_contains "0 10 bold" "$result"          # 0..${#BUFFER}, ${#git commit}=10
assert_not_contains "hook:absent" "$result"

# Re-source path: an older shell had zle_highlight=(default:bold) from the
# prior init; when rerc re-sources shrc, the hook branch must drop that stale
# whole-line bold, or the ghost stays bolded until a fresh shell. Seed the
# stale value, source, and assert it's cleared.
start_test "re-sourcing shrc clears a stale whole-line default:bold"
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    typeset -a zle_highlight; zle_highlight=(default:bold)
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    if (( ${+functions[_shrc_bold_input]} )); then
        case "${zle_highlight[*]}" in
            *default:bold*) print -r -- "stale:present" ;;
            *)              print -r -- "stale:clear" ;;
        esac
    else
        print -r -- "hook:absent"
    fi
' </dev/null 2>/dev/null)
assert_contains "stale:clear" "$result"
assert_not_contains "hook:absent" "$result"

# Opt-in history preview: without WANT_HISTORY_PREVIEW the pick function isn't
# even defined, so the line-pre-redraw hook and its per-keystroke history scan
# stay off by default.
start_test "the history preview is off (function undefined) without WANT_HISTORY_PREVIEW"
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    if (( ${+functions[_shrc_history_preview_pick]} )); then
        print -r -- "pick:defined"
    else
        print -r -- "pick:absent"
    fi
' </dev/null 2>/dev/null)
assert_contains "pick:absent" "$result"

# Opted in but the hook mechanism is unavailable (zsh < 5.3, no
# add-zle-hook-widget): the feature can't install and there's no fallback, so it
# must warn rather than skip silently. Simulate the missing widget by emptying
# fpath, then re-run the deferred installer and check for the warning.
start_test "the history preview warns when add-zle-hook-widget is unavailable"
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    WANT_HISTORY_PREVIEW=1
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    fpath=()
    init_history_preview 2>&1
' </dev/null 2>&1)
assert_contains "needs add-zle-hook-widget" "$result"

# With WANT_HISTORY_PREVIEW=1 the pick function finds the newest history entry
# that *contains* the buffer -- a substring anywhere, not just a prefix (the
# ghost handles prefixes). A unique marker seeded newest is found first
# regardless of the developer's real history, and the query lands mid-command
# to prove it isn't prefix-only.
# The cases below add fixture commands with `print -s`. shrc sets
# HISTFILE=~/.zsh_history with SHARE_HISTORY/SAVEHIST, so an isolated HOME keeps
# `make test` from writing those markers into the developer's real history.
_hppollhome="$_testdir/hp-poll-home"
mkdir -p "$_hppollhome"
start_test "the history preview picks a mid-command substring match with WANT_HISTORY_PREVIEW"
result=$(HOME="$_hppollhome" run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    WANT_HISTORY_PREVIEW=1
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    if (( ${+functions[_shrc_history_preview_pick]} )); then
        print -s -- "qwrtp_marker echo hello world"
        print -s -- "an unrelated newer line"
        _shrc_history_preview_pick "marker echo"
        print -r -- "match:$_shrc_preview_text"
    else
        print -r -- "pick:absent"
    fi
' </dev/null 2>/dev/null)
assert_contains "match:qwrtp_marker echo hello world" "$result"
assert_not_contains "pick:absent" "$result"

# An entry equal to what is typed is skipped: once the command is fully typed
# there is nothing to preview (and the ghost, not this, extends a prefix).
start_test "the history preview skips an entry equal to the buffer"
result=$(HOME="$_hppollhome" run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    WANT_HISTORY_PREVIEW=1
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    print -s -- "qwrtp_exact_marker"
    _shrc_history_preview_pick "qwrtp_exact_marker"
    print -r -- "match:[$_shrc_preview_text]"
' </dev/null 2>/dev/null)
assert_contains "match:[]" "$result"

# A query that matches nothing leaves the preview empty rather than showing a
# stale or unrelated command.
start_test "the history preview is empty when nothing matches"
result=$(HOME="$_hppollhome" run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    WANT_HISTORY_PREVIEW=1
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    print -s -- "qwrtp_marker echo hello world"
    _shrc_history_preview_pick "no_such_zzq_sentinel"
    print -r -- "match:[$_shrc_preview_text]"
' </dev/null 2>/dev/null)
assert_contains "match:[]" "$result"

# Regression: zle -M takes everything after -M as its message, so `zle -M --
# "$msg"` renders a literal "--" ahead of the text rather than treating -- as
# an option terminator. The display widget must pass the message directly; a
# message starting with - is already safe as the -M operand.
start_test "the history preview passes its message to zle -M without a -- terminator"
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    WANT_HISTORY_PREVIEW=1
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    print -r -- "${functions[_shrc_history_preview]}"
' </dev/null 2>/dev/null)
assert_contains 'zle -M "$_shrc_preview_text"' "$result"
assert_not_contains "zle -M --" "$result"

# A multi-line command is retrieved and collapsed to one preview line: ${(V)}
# renders each embedded newline as a visible \n escape rather than injecting a
# real newline into the zle -M area. (Direct event-number indexing surfaces
# multi-line entries reliably; the earlier ${(nOk)history} scan did not.)
start_test "the history preview collapses a multi-line command to one line"
result=$(HOME="$_hppollhome" run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    WANT_HISTORY_PREVIEW=1
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    print -s -- $'\''grep foo\nbar baz\nqux'\''
    _shrc_history_preview_pick "bar baz"
    print -r -- "match:$_shrc_preview_text"
' </dev/null 2>/dev/null)
assert_contains 'match:grep foo\nbar baz\nqux' "$result"

# Opt-out path: enabling the preview registers a line-pre-redraw hook, so
# flipping WANT_HISTORY_PREVIEW off and re-sourcing (rerc) must unregister it --
# otherwise the preview couldn't be turned off without a fresh shell. Enable,
# re-source with it off, and assert the hook and its functions are gone while
# the unrelated bold-input hook on the same line-pre-redraw survives.
start_test "flipping WANT_HISTORY_PREVIEW off and re-sourcing removes the preview hook"
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    WANT_HISTORY_PREVIEW=1
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    WANT_HISTORY_PREVIEW=0
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    typeset -a out; zstyle -g out zle-line-pre-redraw widgets 2>/dev/null
    case "${out[*]}" in
        *_shrc_history_preview*) print -r -- "hook:present" ;;
        *)                       print -r -- "hook:removed" ;;
    esac
    case "${out[*]}" in
        *_shrc_bold_input*) print -r -- "bold:present" ;;
        *)                  print -r -- "bold:removed" ;;
    esac
    print -r -- "pickfn:${+functions[_shrc_history_preview_pick]}"
' </dev/null 2>/dev/null)
assert_contains "hook:removed" "$result"
assert_contains "bold:present" "$result"
assert_contains "pickfn:0" "$result"

# Regression: WANT_HISTORY_PREVIEW's natural home is ~/.shrc.local, which shrc
# sources late -- after the interactive zsh block. The install decision is
# deferred (init_history_preview runs after .shrc.local), so a flag set only
# there still installs the preview; deciding in the zsh block would miss it.
# Drop a .shrc.local that sets the flag, source with it unset in the
# environment, and assert the pick function got defined.
start_test "WANT_HISTORY_PREVIEW set in .shrc.local installs the preview"
_hplocal="$_testdir/hp-local-home"
mkdir -p "$_hplocal"
print -r -- "WANT_HISTORY_PREVIEW=1" > "$_hplocal/.shrc.local"
result=$(HOME="$_hplocal" run_interactive_with_timeout 10 env -u ZDOTDIR zsh --no-rcs -i -c '
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    print -r -- "pickfn:${+functions[_shrc_history_preview_pick]}"
' </dev/null 2>/dev/null)
assert_contains "pickfn:1" "$result"

# Regression: kitty (and normal-keypad xterm) send Home/End as the CSI forms
# \e[H / \e[F, which terminfo's khome/kend -- the SS3 or \e[1~/\e[4~ forms --
# don't cover, and shrc doesn't switch the keypad into application mode. shrc
# binds the literal forms so Home/End work there; in particular End then
# accepts the zsh-autosuggestions ghost, whose accept fires from end-of-line.
start_test "shrc binds the CSI Home/End forms under interactive zsh"
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    print -r -- "end:$(bindkey "^[[F")"
    print -r -- "home:$(bindkey "^[[H")"
' </dev/null 2>/dev/null)
assert_contains "end-of-line" "$result"
assert_contains "beginning-of-line" "$result"
assert_not_contains "undefined-key" "$result"

# Regression: kitty sends Ctrl+Left/Right as \e[1;5D / \e[1;5C, and the macOS
# Karabiner rule turns them into Option+arrow, \e[1;3D / \e[1;3C. Unbound,
# zsh inserts the sequence's tail ("5D") instead of moving by word.
start_test "shrc binds Ctrl+Left/Right and Alt+Left/Right to word motion"
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    for _map in emacs viins vicmd; do
        print -r -- "$_map:$(bindkey -M $_map "^[[1;5D") $(bindkey -M $_map "^[[1;3D")"
        print -r -- "$_map:$(bindkey -M $_map "^[[1;5C") $(bindkey -M $_map "^[[1;3C")"
    done
' </dev/null 2>/dev/null)
assert_contains 'emacs:"^[[1;5D" vi-backward-blank-word "^[[1;3D" vi-backward-blank-word' "$result"
assert_contains 'viins:"^[[1;5C" vi-forward-blank-word "^[[1;3C" vi-forward-blank-word' "$result"
assert_contains 'vicmd:"^[[1;5D" vi-backward-blank-word' "$result"
assert_not_contains "undefined-key" "$result"

# Ctrl+Backspace (^H) deletes a whole shell word -- a quoted string with its
# quotes -- not zle's default alphanumeric word. The zstyle is checked too:
# the -match widget only parses shell words when the word-style reaches it.
start_test "shrc binds Ctrl+Backspace to shell-word deletion"
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    print -r -- "emacs-bs:$(bindkey -M emacs "^H")"
    print -r -- "viins-bs:$(bindkey -M viins "^H")"
    print -r -- "vicmd-bs:$(bindkey -M vicmd "^H")"
    print -r -- "style:$(zstyle -L ":zle:shell-*")"
' </dev/null 2>/dev/null)
assert_contains 'emacs-bs:"^H" shell-backward-kill-word' "$result"
assert_contains 'viins-bs:"^H" shell-backward-kill-word' "$result"
# vicmd's cursor sits on the last character, which the kill would leave behind.
assert_not_contains 'vicmd-bs:"^H" shell-backward-kill-word' "$result"
assert_contains "word-style shell" "$result"

# Alt+Backspace deletes the shell word before the cursor like Ctrl+Backspace,
# and in the same maps; Ctrl+Delete deletes the one after it, in every map,
# since a forward kill takes the cursor's own character with it.
start_test "shrc binds Alt+Backspace and Ctrl+Delete to shell-word deletion"
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    for _map in emacs viins vicmd; do
        print -r -- "$_map-abs:$(bindkey -M $_map "^[^?")"
        print -r -- "$_map-cdel:$(bindkey -M $_map "^[[3;5~")"
    done
' </dev/null 2>/dev/null)
assert_contains 'emacs-abs:"^[^?" shell-backward-kill-word' "$result"
assert_contains 'viins-abs:"^[^?" shell-backward-kill-word' "$result"
assert_not_contains 'vicmd-abs:"^[^?" shell-backward-kill-word' "$result"
assert_contains 'emacs-cdel:"^[[3;5~" shell-kill-word' "$result"
assert_contains 'viins-cdel:"^[[3;5~" shell-kill-word' "$result"
assert_contains 'vicmd-cdel:"^[[3;5~" shell-kill-word' "$result"

# Regression: without atuin (as in CI), Up/Down fall back to a native prefix
# history search, bound to the literal arrow forms so kitty's \e[A / \e[B reach
# the widgets -- terminfo cuu1/kcuu1 alone missed kitty, which is how atuin
# used to win the Up key.
start_test "shrc binds Up/Down to the local prefix history search without atuin"
# Hide any real atuin from this subprocess. On a dev box where atuin is
# installed the inherited PATH would make have_command atuin true and bind the
# arrows to the atuin widgets, failing these native-fallback assertions (CI has
# no atuin, so this only bit locally). Drop every PATH entry that holds an atuin
# executable -- cargo/brew/local bin dirs, not the system dirs coreutils are in.
_noatuin_path=""
for _d in ${(s.:.)PATH}; do
    test -x "$_d/atuin" && continue
    _noatuin_path="${_noatuin_path:+$_noatuin_path:}$_d"
done
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    export PATH='"$_noatuin_path"'
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    print -r -- "up:$(bindkey "^[[A")"
    print -r -- "down:$(bindkey "^[[B")"
' </dev/null 2>/dev/null)
assert_contains "up-line-or-local-history" "$result"
assert_contains "down-line-or-local-history" "$result"

# Opted into the history preview but atuin is absent: the preview hints at
# atuin's fuzzy Down/Ctrl-R search, so it warns to install atuin. Reuse the
# no-atuin PATH from above and re-run the deferred installer to capture the
# warning (which warn writes to stderr).
start_test "the history preview warns to install atuin when atuin is absent"
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    export PATH='"$_noatuin_path"'
    WANT_HISTORY_PREVIEW=1
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    init_history_preview 2>&1
' </dev/null 2>&1)
assert_contains "install atuin" "$result"

# ...but the atuin nudge must be suppressed when the preview can't install at
# all (no add-zle-hook-widget): installing atuin can't fix that, so only the
# "needs add-zle-hook-widget" warning should show, never the atuin nudge.
start_test "the atuin nudge is suppressed when the preview cannot install"
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    export PATH='"$_noatuin_path"'
    WANT_HISTORY_PREVIEW=1
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    fpath=()
    init_history_preview 2>&1
' </dev/null 2>&1)
assert_contains "needs add-zle-hook-widget" "$result"
assert_not_contains "install atuin" "$result"

# With atuin present, shrc binds Down to atuin's fuzzy search
# (down-or-atuin-search -> atuin-search) but leaves Up on the native inline
# prefix search: atuin's pane draws below the prompt, and Up rewrites the line
# in place. atuin's own Up stays off (--disable-up-arrow) either way. Stub
# `atuin` on PATH so `atuin init zsh` defines the search widgets the arrow
# widget calls, then check where each arrow lands.
start_test "with atuin present Up stays the native prefix search and Down opens atuin's fuzzy pane"
_atuinbin="$_testdir/atuin-arrows-bin"
mkdir -p "$_atuinbin"
cat >"$_atuinbin/atuin" <<'ATUIN'
#!/bin/sh
# Minimal stub of `atuin init zsh`: define the search widgets shrc's arrow
# widgets call, bind only Ctrl-R (no up-arrow, mimicking --disable-up-arrow),
# and -- like real atuin -- define internal _atuin_up_search/_atuin_down_search
# functions, so a regression to those names would collide with shrc's helpers
# (this init is eval'd after shrc's key bindings, so atuin's defs win).
case "$1 $2" in
"init zsh")
    cat <<'ZSH'
_atuin_search_stub() { : }
zle -N atuin-search _atuin_search_stub
zle -N atuin-search-viins _atuin_search_stub
zle -N atuin-search-vicmd _atuin_search_stub
zle -N atuin-up-search _atuin_search_stub
zle -N atuin-up-search-viins _atuin_search_stub
zle -N atuin-up-search-vicmd _atuin_search_stub
_atuin_up_search() { : }
_atuin_down_search() { : }
bindkey -M emacs '^r' atuin-search
ZSH
    ;;
esac
exit 0
ATUIN
chmod +x "$_atuinbin/atuin"
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    export PATH='"$_atuinbin"':$PATH
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    print -r -- "up:$(bindkey "^[[A")"
    print -r -- "down:$(bindkey "^[[B")"
    print -r -- "ctrlr-emacs:$(bindkey -M emacs "^r")"
    print -r -- "ctrlr-viins:$(bindkey -M viins "^r")"
    print -r -- "downfn:${functions[down_or_atuin_search]}"
    case "${functions[down_or_atuin_search]}" in
        *atuin-up-search*) print -r -- "down-mode:prefix" ;;
        *atuin-search*)    print -r -- "down-mode:fuzzy" ;;
        *)                 print -r -- "down-mode:other" ;;
    esac
' </dev/null 2>/dev/null)
# Up is the native widget, and no atuin Up wrapper is defined at all -- the
# regression this guards is Up going back to any pane-opening widget.
assert_contains "up:\"^[[A\" up-line-or-local-history" "$result"
assert_not_contains "up:\"^[[A\" up-or-atuin-search" "$result"
assert_contains "down-or-atuin-search" "$result"
# The wrapper must call shrc's own namespaced helper, not atuin's internal
# _atuin_down_search (which atuin defines and which would clobber a shared name).
assert_contains "_shrc_atuin_down" "$result"
# Down opens the default fuzzy search.
assert_contains "down-mode:fuzzy" "$result"
# Ctrl-R is re-pointed from atuin's own binding to our wrapper (so the history
# preview line is cleared before atuin's pane opens there too), and per keymap
# so vi-insert keeps atuin's viins pane rather than the emacs one.
assert_contains "ctrlr-emacs:\"^R\" ctrl-r-atuin-search" "$result"
assert_contains "ctrlr-viins:\"^R\" ctrl-r-atuin-search-viins" "$result"

# Up is native in *every* keymap, not just the emacs one the check above reads:
# vi-insert and vi-command are where a per-keymap atuin variant used to be
# bound, so a half-reverted Up would show up here first. Both \e[A and the SS3
# \eOA form kitty sends must land on the same native widget.
start_test "Up is the native prefix search in every keymap, with atuin present"
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    export PATH='"$_atuinbin"':$PATH
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    for _map in emacs viins vicmd; do
        print -r -- "$_map-csi:$(bindkey -M $_map "^[[A")"
        print -r -- "$_map-ss3:$(bindkey -M $_map "^[OA")"
    done
' </dev/null 2>/dev/null)
for _map in emacs viins vicmd; do
    assert_contains "$_map-csi:\"^[[A\" up-line-or-local-history" "$result"
    assert_contains "$_map-ss3:\"^[OA\" up-line-or-local-history" "$result"
done
assert_not_contains "atuin" "$result"

# Down means two different things depending on where the line came from, and
# no binding check can tell them apart: from a fresh prompt it opens atuin's
# pane, but once Up has started a prefix walk it is the way back through those
# same matches, so opening the pane there would strand the walk half-done.
# _shrc_atuin_down reads $HISTNO against $HISTCMD to decide, which only means
# anything inside a live zle -- so drive one, through zsh's own zsh/zpty.
#
# The TODO entry that deferred this ("Exercise the arrow widgets, not just
# their bindings") asked for a harness that isn't flaky. This one waits on the
# log file reaching a line count after every key rather than sleeping a guessed
# interval, and fails loudly when it doesn't: every keystroke is followed by a
# probe keypress, so each step appends exactly one line and the wait is an
# ordering, not a race. The atuin stub's widgets are replaced after shrc loads
# with ones that log instead, so "did Down open the pane?" is observable rather
# than inferred.
start_test "Down walks the prefix matches mid-walk and opens atuin only from a fresh prompt"
if ! zmodload zsh/zpty 2>/dev/null; then
    # zpty ships with zsh, so its absence is a broken build, not a reason to
    # quietly cover less -- the whole point of install-ci-shells.sh.
    echo "FAIL: $_current_test (zsh/zpty unavailable; cannot drive a live zle)" >&2
    failures=$((failures + 1))
else
    _ptydir="$_testdir/zle-arrows"
    mkdir -p "$_ptydir"
    _ptylog="$_ptydir/log"
    : >"$_ptylog"
    # Seeds two commands sharing the prefix "echo alpha" (with one between
    # them that doesn't) so a walk has somewhere to go in both directions.
    # The probe reports whether the line is a recalled one, which is exactly
    # what _shrc_atuin_down branches on, plus the buffer to show the walk
    # moving. WANT_TMUX/WANT_SHPOOL are off: a real pty would otherwise hand
    # the session to tmux or shpool before any of this loads.
    # Every interpolated path is quoted in the generated file: the heredoc
    # expands them here, and a checkout under a path with spaces would
    # otherwise write `source /path with spaces/shrc`, which the child reads
    # as a one-word filename (Codex P2 on 3185a6a).
    cat >"$_ptydir/rc.zsh" <<PTYRC
PS1='PTY%% '
HISTFILE="$_ptydir/histfile"
HISTSIZE=200
SAVEHIST=0
print -r -- "STARTED" >>"$_ptylog"
source "$_srcdir/shrc" >"$_ptydir/shrc.out" 2>&1
_shrc_status=\$?
# One stub per variant: inside a widget another one called, \$WIDGET still
# names the caller, so it can't say which variant was opened.
_pty_atuin() { print -r -- "ATUIN atuin-search" >>"$_ptylog" }
_pty_atuin_viins() { print -r -- "ATUIN atuin-search-viins" >>"$_ptylog" }
_pty_atuin_vicmd() { print -r -- "ATUIN atuin-search-vicmd" >>"$_ptylog" }
zle -N atuin-search _pty_atuin
zle -N atuin-search-viins _pty_atuin_viins
zle -N atuin-search-vicmd _pty_atuin_vicmd
_pty_probe() { print -r -- "PROBE fresh=\$((HISTNO==HISTCMD)) buffer=[\$BUFFER]" >>"$_ptylog" }
zle -N _pty_probe
for _m in emacs viins vicmd; do bindkey -M \$_m '^P' _pty_probe; done
# The probe for the steps after the walk, which also need the keymap and the
# line the cursor is on. The line, not the column: where a vertical move lands
# on a shorter line depends on the column an earlier move left behind. A
# newline in the buffer is logged as | to keep one log line per step.
_pty_where() {
    local _nl=\${LBUFFER//[^\$'\n']/}
    print -r -- "WHERE keymap=\$KEYMAP line=\${#_nl} buffer=[\${BUFFER//\$'\n'/|}]" >>"$_ptylog"
}
# Set up a step's starting state directly, so no step depends on how some
# other binding edits the line. None of these log; the probe after them does.
_pty_clear() { BUFFER=; CURSOR=0 }
_pty_multi_top() { BUFFER=\$'top\nbottom'; CURSOR=0 }
_pty_multi_end() { BUFFER=\$'top\nbottom'; CURSOR=\${#BUFFER} }
_pty_emacs() { zle -K emacs }
_pty_viins() { zle -K viins }
# Not ready, and the native widget logs when it runs: from a fresh prompt its
# forward search has nowhere to go, so the line alone can't tell the fallback
# from a wrapper that did nothing.
_pty_native() { print -r -- "NATIVE" >>"$_ptylog"; down_line_or_local_history }
_pty_unready() { _shrc_atuin_ready=; zle -N down-line-or-local-history _pty_native }
for _w in _pty_where _pty_clear _pty_multi_top _pty_multi_end _pty_emacs _pty_viins _pty_unready; do
    zle -N \$_w
done
for _m in emacs viins vicmd; do
    bindkey -M \$_m '\e[90~' _pty_where
    bindkey -M \$_m '\e[91~' _pty_clear
    bindkey -M \$_m '\e[92~' _pty_multi_top
    bindkey -M \$_m '\e[93~' _pty_multi_end
    bindkey -M \$_m '\e[94~' _pty_emacs
    bindkey -M \$_m '\e[95~' _pty_viins
    bindkey -M \$_m '\e[96~' _pty_unready
done
print -s 'echo alpha one'
print -s 'echo beta'
print -s 'echo alpha two'
print -r -- "READY rc=\$_shrc_status" >>"$_ptylog"
PTYRC
    # zpty runs its command in a forked copy of *this* shell, so the child
    # inherits shrc_test_lib's `trap 'rm -rf "$_testdir"' EXIT` and takes the
    # whole suite's temp directory down with it when the pty closes -- every
    # later test then reads an empty result. Clearing the trap and exec'ing
    # leaves no shell to run it.
    zpty -b _zlepty "trap - EXIT
        export WANT_TMUX=0 WANT_SHPOOL=0 PATH=$_atuinbin:\$PATH
        export PS1='PTY-PROMPT '
        exec zsh --no-rcs -i"
    # Whatever sourcing shrc had to say. Kept out of the assertions -- a
    # missing ssh-add or a broken brew on the host writes here and is not this
    # test's business -- but printed on any failure, so a load that went wrong
    # is diagnosable rather than invisible.
    _pty_show_shrc_output() {
        if test -s "$_ptydir/shrc.out"; then
            echo "  shrc: $(tr '\n' '|' <"$_ptydir/shrc.out")" >&2
        fi
    }
    # Wait for the log to reach $1 lines within $2 seconds. The line count is
    # the ordering signal -- each key is followed by a probe keypress, so a
    # step appends exactly one line and the wait is an ordering rather than a
    # guessed interval. The seconds are only a deadline for giving up, so they
    # are generous where the thing being waited on is one-off startup: a CI
    # runner sourcing shrc under half a dozen parallel make jobs took longer
    # than the 10s this first had, and reported nothing but the timeout. On
    # timeout it prints the log and whatever the pty said, since a pty failure
    # nobody can see from the outside is worse than no test.
    _pty_wait() {   # $1: lines  $2: seconds  $3: what is being waited for
        local _deadline=$(( SECONDS + $2 ))
        while test "$(wc -l <"$_ptylog")" -lt "$1"; do
            if test $SECONDS -ge $_deadline; then
                echo "FAIL: $_current_test (waited ${2}s for $3; log has $(wc -l <"$_ptylog") of $1 lines)" >&2
                echo "  log:  $(cat "$_ptylog" | tr '\n' '|')" >&2
                zpty -r -t _zlepty _ptyout 2>/dev/null
                echo "  pty:  $(printf '%s' "${_ptyout:-<nothing>}" | tr -d '\r' | tr '\n' '|')" >&2
                _pty_show_shrc_output
                failures=$((failures + 1))
                return 1
            fi
            sleep 0.05
        done
    }
    # A key, then the probe that records what it did.
    _pty_step() { zpty -w -n _zlepty "$1"; zpty -w -n _zlepty $'\C-p'; _pty_wait "$2" 15 "$3" }
    # Read the pty until $1 shows up, or give up after $2 seconds. Nothing may
    # be typed before zsh is reading: a new pty's line discipline is still
    # being set up, and zsh flushes pending input as it takes the terminal, so
    # a `source` line written too early is swallowed whole -- it left CI with
    # an empty log and no clue, while locally the same shell was ready in
    # under a second and the race never showed. Waiting for the prompt is the
    # handshake that makes the ordering explicit rather than lucky.
    _pty_expect() {   # $1: pattern  $2: seconds  $3: what is being waited for
        local _deadline=$(( SECONDS + $2 )) _chunk=
        _ptyseen=
        while true; do
            if zpty -r -t _zlepty _chunk 2>/dev/null; then
                _ptyseen="$_ptyseen$_chunk"
                case "$_ptyseen" in *$1*) return 0 ;; esac
            fi
            if test $SECONDS -ge $_deadline; then
                echo "FAIL: $_current_test (waited ${2}s for $3)" >&2
                echo "  pty:  $(printf '%s' "${_ptyseen:-<nothing>}" | tr -d '\r' | tr '\n' '|')" >&2
                failures=$((failures + 1))
                return 1
            fi
            sleep 0.05
        done
    }
    # The prompt proves zsh has the terminal and is reading; only then is it
    # safe to type. Then two logged phases, so a later timeout says which:
    # shrc loading, and the widgets it binds being in place.
    # Sourcing shrc can stop and ask a question. Its compinit takes no -u, so
    # an insecure completion directory -- or file -- anywhere in fpath makes it
    # print "Ignore insecure ... and continue [y] or abort compinit [n]?" and
    # wait on the terminal for a key. A pty has a terminal, so it waits
    # forever: CI's runner has such an entry and this sandbox has none, which
    # is the whole of why this passed here and hung there. Answer it the way a
    # person would and let the load finish. Sanitizing fpath beforehand does
    # not work -- compaudit names insecure *files* too, which no subtraction
    # from a list of directories removes, and shrc's setup_brew evals `brew
    # shellenv`, which can add to fpath after any such pass has run.
    _pty_wait_load() {
        local _deadline=$(( SECONDS + 90 )) _chunk=
        _ptyseen=
        while test "$(wc -l <"$_ptylog")" -lt 2; do
            if zpty -r -t _zlepty _chunk 2>/dev/null; then
                _ptyseen="$_ptyseen$_chunk"
                case "$_ptyseen" in
                *"Ignore insecure"*)
                    zpty -w -n _zlepty y   # read -q takes one key, no Enter
                    _ptyseen=              # so the same prompt isn't answered twice
                    ;;
                esac
            fi
            if test $SECONDS -ge $_deadline; then
                echo "FAIL: $_current_test (waited 90s for shrc to load in the pty)" >&2
                echo "  log:  $(cat "$_ptylog" | tr '\n' '|')" >&2
                echo "  pty:  $(printf '%s' "${_ptyseen:-<nothing>}" | tr -d '\r' | tr '\n' '|')" >&2
                _pty_show_shrc_output
                failures=$((failures + 1))
                return 1
            fi
            sleep 0.05
        done
    }
    if _pty_expect 'PTY-PROMPT' 30 "the pty shell's first prompt"; then
        zpty -w -n _zlepty "source '$_ptydir/rc.zsh'"$'\n'
    fi
    if _pty_wait 1 30 "the rc file to start" && _pty_wait_load; then
        _pty_step 'echo alpha' 3 'the typed prefix'
        _pty_step $'\e[A'      4 'Up onto the newest match'
        _pty_step $'\e[A'      5 'Up onto the older match'
        _pty_step $'\e[B'      6 'Down back to the newer match'
        _pty_step $'\e[B'      7 'Down past the newest, restoring the line'
        _pty_step $'\e[B'      9 'Down from the restored prompt opening the pane'
        # The rest probe with _pty_where. Each line count is the step's probe
        # plus any pane it opened.
        _pty_where_step() { zpty -w -n _zlepty "$1"; zpty -w -n _zlepty $'\e[90~'; _pty_wait "$2" 15 "$3" }
        # Multiline guards: a newline on the cursor's side moves the cursor a
        # line rather than searching. Down from the top line of a fresh
        # two-line buffer moves to the bottom one; only then does it open the
        # pane. Up from the end moves to the top line, where a prefix search
        # for the whole buffer would have left the cursor where it was. In
        # emacs, set rather than inherited: zsh picks the starting keymap from
        # $EDITOR, which differs between hosts.
        _pty_where_step $'\e[94~\e[92~' 10 'a two-line buffer in emacs, cursor on the top line'
        _pty_where_step $'\e[B'   11 'Down onto the bottom line'
        _pty_where_step $'\e[B'   13 'Down from the bottom line opening the pane'
        _pty_where_step $'\e[93~' 14 'a two-line buffer, cursor at the end'
        _pty_where_step $'\e[A'   15 'Up onto the top line'
        # Each keymap opens its own variant of the pane.
        _pty_where_step $'\e[91~\e[95~' 16 'a fresh line in viins'
        _pty_where_step $'\e[B'   18 'Down in viins opening the pane'
        _pty_where_step $'\e'     19 'Esc into vicmd'
        _pty_where_step $'\e[B'   21 'Down in vicmd opening the pane'
        _pty_where_step $'\e[94~' 22 'switching to emacs'
        _pty_where_step $'\e[B'   24 'Down in emacs opening the pane'
        # Down when this run's atuin init didn't succeed is the native search,
        # from a fresh prompt too.
        _pty_where_step $'\e[96~\e[91~' 25 'atuin marked not ready, on a fresh line'
        _pty_where_step $'\e[B'   27 'Down with atuin not ready running the native search'
    fi
    zpty -d _zlepty 2>/dev/null
    result=$(cat "$_ptylog")
    # Sourcing shrc has to have succeeded, not merely have been followed by a
    # READY line: the interaction assertions below could otherwise pass over a
    # load that failed partway, as long as whatever broke left the arrow
    # widgets bound.
    case "$result" in
    *"READY rc=0"*) passes=$((passes + 1)) ;;
    *)  echo "FAIL: $_current_test (sourcing shrc in the pty did not succeed)" >&2
        echo "  log:  $(printf '%s' "$result" | tr '\n' '|')" >&2
        _pty_show_shrc_output
        failures=$((failures + 1))
        ;;
    esac
    # The walk: Up moves onto recalled lines (fresh=0), Down moves back within
    # them rather than opening anything, and the last Down before the prompt is
    # restored leaves the line that started the walk (fresh=1).
    assert_contains "PROBE fresh=1 buffer=[echo alpha]
PROBE fresh=0 buffer=[echo alpha two]
PROBE fresh=0 buffer=[echo alpha one]
PROBE fresh=0 buffer=[echo alpha two]
PROBE fresh=1 buffer=[echo alpha]" "$result"
    # The pane stayed shut for every one of those Downs, and opened only on the
    # one pressed from the restored prompt.
    assert_contains "PROBE fresh=1 buffer=[echo alpha]
ATUIN" "$result"
    assert_equal "1" "$(head -n 9 "$_ptylog" | grep -c '^ATUIN')"
    # After the walk, in order: the multiline guards, a pane per keymap, and
    # the native fallback, which runs the native search and opens nothing. A timeout in those steps is
    # still reported under the walk's name, since one pty drives both.
    start_test "the arrows' multiline guards, per-keymap panes and native fallback, in a live zle"
    assert_equal "WHERE keymap=emacs line=0 buffer=[top|bottom]
WHERE keymap=emacs line=1 buffer=[top|bottom]
ATUIN atuin-search
WHERE keymap=emacs line=1 buffer=[top|bottom]
WHERE keymap=emacs line=1 buffer=[top|bottom]
WHERE keymap=emacs line=0 buffer=[top|bottom]
WHERE keymap=viins line=0 buffer=[]
ATUIN atuin-search-viins
WHERE keymap=viins line=0 buffer=[]
WHERE keymap=vicmd line=0 buffer=[]
ATUIN atuin-search-vicmd
WHERE keymap=vicmd line=0 buffer=[]
WHERE keymap=emacs line=0 buffer=[]
ATUIN atuin-search
WHERE keymap=emacs line=0 buffer=[]
WHERE keymap=emacs line=0 buffer=[]
NATIVE
WHERE keymap=emacs line=0 buffer=[]" "$(tail -n +10 "$_ptylog")"
fi

# End-to-end live zle test: with zsh-autosuggestions wrapping completion
# widgets under init_zsh_autosuggestions's `emulate zsh -c`, Tab on `Down` in
# $HOME must still see AUTO_CD=on and complete `Downloads/`, rather than
# skipping `_cd` and falling through matcher-list's subsequence stage to an
# environment variable (`QT_WAYLAND_DISABLE_WINDOWDECORATION=`). Turning
# AUTO_CD off interactively at the prompt must then let the fallback happen on
# the next prompt, proving precmd tracks live option changes.
start_test "Down<TAB> completes Downloads/ with zsh-autosuggestions wrapping completion"
if ! zmodload zsh/zpty 2>/dev/null; then
    echo "FAIL: $_current_test (zsh/zpty unavailable; cannot drive completion under live zle)" >&2
    failures=$((failures + 1))
else
    _cdptydir="$_testdir/zle-autocd"
    mkdir -p "$_cdptydir/Downloads" "$_cdptydir/.zsh/zsh-autosuggestions"
    _cdptylog="$_cdptydir/log"
    : >"$_cdptylog"
    cat >"$_cdptydir/.zsh/zsh-autosuggestions/zsh-autosuggestions.zsh" <<'PLUGIN'
_zsh_autosuggest_invoke_original_widget() {
    (( $# )) || return 0
    local original_widget_name="$1"
    shift
    if (( ${+widgets[$original_widget_name]} )); then
        zle $original_widget_name -- $@
    fi
}
_zsh_autosuggest_bind_expand() {
    local w=expand-or-complete
    [[ $widgets[$w] == completion:* ]] || return 0
    eval "zle -C orig-1-$w ${${(s.:.)widgets[$w]}[2,3]}"
    _zsh_autosuggest_bound_1_expand_or_complete() {
        POSTDISPLAY=
        _zsh_autosuggest_invoke_original_widget orig-1-expand-or-complete "$@"
    }
    zle -N -- "$w" _zsh_autosuggest_bound_1_expand_or_complete
}
autoload -Uz add-zsh-hook
add-zsh-hook precmd _zsh_autosuggest_bind_expand
PLUGIN
    cat >"$_cdptydir/rc.zsh" <<PTYRC
PS1='CDPTY%% '
print -r -- "STARTED" >>"$_cdptylog"
source "$_srcdir/shrc" >"$_cdptydir/shrc.out" 2>&1
_shrc_status=\$?
_cdpty_probe() { print -r -- "BUF=[\$BUFFER]" >>"$_cdptylog" }
_cdpty_clear() { BUFFER=; CURSOR=0 }
_cdpty_prompt_ready() { print -r -- "PROMPT-READY" >>"$_cdptylog" }
zle -N _cdpty_probe
zle -N _cdpty_clear
for _m in emacs viins vicmd; do
    bindkey -M \$_m '^P' _cdpty_probe
    bindkey -M \$_m '\e[91~' _cdpty_clear
done
autoload -Uz add-zsh-hook
add-zsh-hook precmd _cdpty_prompt_ready
print -r -- "READY rc=\$_shrc_status" >>"$_cdptylog"
PTYRC
    zpty -b _cdzlepty "trap - EXIT
        export HOME='$_cdptydir' ZDOTDIR='$_cdptydir' WANT_TMUX=0 WANT_SHPOOL=0
        export QT_WAYLAND_DISABLE_WINDOWDECORATION=1
        export PS1='CDPTY-PROMPT '
        cd '$_cdptydir'
        exec zsh --no-rcs -i"
    _cdpty_wait() {
        local _deadline=$(( SECONDS + $2 ))
        while test "$(wc -l <"$_cdptylog")" -lt "$1"; do
            if test $SECONDS -ge $_deadline; then
                echo "FAIL: $_current_test (waited ${2}s for $3; log has $(wc -l <"$_cdptylog") of $1 lines)" >&2
                echo "  log:  $(cat "$_cdptylog" | tr '\n' '|')" >&2
                zpty -r -t _cdzlepty _ptyout 2>/dev/null
                echo "  pty:  $(printf '%s' "${_ptyout:-<nothing>}" | tr -d '\r' | tr '\n' '|')" >&2
                failures=$((failures + 1))
                return 1
            fi
            sleep 0.05
        done
    }
    _cdpty_expect() {
        local _deadline=$(( SECONDS + $2 )) _chunk=
        _ptyseen=
        while true; do
            if zpty -r -t _cdzlepty _chunk 2>/dev/null; then
                _ptyseen="$_ptyseen$_chunk"
                case "$_ptyseen" in *$1*) return 0 ;; esac
            fi
            if test $SECONDS -ge $_deadline; then
                echo "FAIL: $_current_test (waited ${2}s for $3)" >&2
                echo "  pty:  $(printf '%s' "${_ptyseen:-<nothing>}" | tr -d '\r' | tr '\n' '|')" >&2
                failures=$((failures + 1))
                return 1
            fi
            sleep 0.05
        done
    }
    _cdpty_wait_load() {
        local _deadline=$(( SECONDS + 90 )) _chunk=
        _ptyseen=
        while test "$(wc -l <"$_cdptylog")" -lt 3; do
            if zpty -r -t _cdzlepty _chunk 2>/dev/null; then
                _ptyseen="$_ptyseen$_chunk"
                case "$_ptyseen" in
                *"Ignore insecure"*)
                    zpty -w -n _cdzlepty y
                    _ptyseen=
                    ;;
                esac
            fi
            if test $SECONDS -ge $_deadline; then
                echo "FAIL: $_current_test (waited 90s for shrc to load in the pty)" >&2
                echo "  log:  $(cat "$_cdptylog" | tr '\n' '|')" >&2
                failures=$((failures + 1))
                return 1
            fi
            sleep 0.05
        done
    }
    if _cdpty_expect 'CDPTY-PROMPT' 30 "the pty shell's first prompt"; then
        zpty -w -n _cdzlepty "source '$_cdptydir/rc.zsh'"$'\n'
    fi
    if _cdpty_wait 1 30 "the rc file to start" && _cdpty_wait_load; then
        # Line 3 is PROMPT-READY after precmd bound the wrapper and snapshotted options.
        zpty -w -n _cdzlepty $'Down\t\C-p'
        if _cdpty_wait 4 15 "Down<TAB> with AUTO_CD on"; then
            # Turn AUTO_CD off at the prompt; line 5 is PROMPT-READY after the
            # next precmd refreshes the option snapshot.
            zpty -w -n _cdzlepty $'\e[91~unsetopt AUTO_CD\n'
            if _cdpty_wait 5 15 "precmd after unsetopt AUTO_CD"; then
                zpty -w -n _cdzlepty $'Down\t\C-p'
                _cdpty_wait 6 15 "Down<TAB> with AUTO_CD off"
            fi
        fi
    fi
    zpty -d _cdzlepty 2>/dev/null
    result=$(cat "$_cdptylog")
    assert_contains "READY rc=0" "$result"
    assert_contains "READY rc=0
PROMPT-READY
BUF=[Downloads/]
PROMPT-READY
BUF=[QT_WAYLAND_DISABLE_WINDOWDECORATION=]" "$result"
fi


start_test "the Down wrapper's missing-variant fallback is atuin's fuzzy search"
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    export PATH='"$_atuinbin"':$PATH
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    print -r -- "${functions[_shrc_atuin_down]}"
' </dev/null 2>/dev/null)
assert_contains "_shrc_open_atuin atuin-search" "$result"
assert_not_contains "_shrc_open_atuin atuin-up-search" "$result"

# Both arrow wrappers open atuin through _shrc_open_atuin, which clears the
# history preview's zle -M line first (when active) so atuin's inline pane
# isn't offset by it. Assert that clear-and-suspend logic is present.
start_test "the atuin open helper clears the history preview before opening the pane"
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    export PATH='"$_atuinbin"':$PATH
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    print -r -- "${functions[_shrc_open_atuin]}"
' </dev/null 2>/dev/null)
assert_contains "_shrc_preview_active" "$result"
assert_contains "_shrc_preview_suspend" "$result"
assert_contains "zle -R" "$result"
# The helper must return the atuin widget's exit status, not the cleanup unset's
# success, so a failed search isn't reported as success.
assert_contains 'return $_ret' "$result"

# Ctrl-R gates on _shrc_atuin_ready like the arrows: after a rerc where atuin
# broke or was removed, the stale ^r binding must fall back to the native
# reverse search rather than invoke a missing atuin widget.
start_test "the Ctrl-R wrapper falls back to native search when atuin isn't ready"
result=$(run_interactive_with_timeout 10 zsh --no-rcs -i -c '
    export PATH='"$_atuinbin"':$PATH
    source '"$_srcdir_q"'/shrc >/dev/null 2>&1
    print -r -- "${functions[_shrc_atuin_ctrlr]}"
' </dev/null 2>/dev/null)
assert_contains "_shrc_atuin_ready" "$result"
assert_contains "history-incremental-search-backward" "$result"

test_summary "shrc_zsh_test"
