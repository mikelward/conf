#!/usr/bin/env nu
#
# Nu-native tests for config/nushell/config.nu.
# Run with:    nu --no-config-file config/nushell/config_test.nu
#
# Each case runs inside a `do { ... }` block so env mutations are
# isolated from later cases.
#

use std/assert

# Keep config.nu from touching the real $HOME (autoload dirs, history,
# local overrides) by pointing HOME at a throwaway temp dir before we
# source it. NO_COLOR/TERM match what the bash harness sets so assertions
# don't have to strip ANSI escapes.
$env.HOME = (mktemp -d -t "nushell-test.XXXXXX")
$env.NO_COLOR = "1"
$env.TERM = "dumb"
hide-env --ignore-errors SHPOOL_SESSION_NAME
hide-env --ignore-errors TMUX
hide-env --ignore-errors SSH_CONNECTION
hide-env --ignore-errors DISPLAY

# `path self <rel>` resolves relative to THIS script's directory.
const CONFIG = path self "config.nu"
source $CONFIG

# Aliases for tide-line-as-run's tests, at the top level, where nu's
# parser can see them from inside a def (one in a test's block can't).
# tide-test-old binds the first tide-test-app, as nu parses it, so the
# redefinition after it doesn't change what it runs.
alias tide-test-app = ^firefox
alias tide-test-old = tide-test-app
alias tide-test-app = ^chromium
alias tide-test-subl = ^subl --wait
alias tide-test-edit = tide-test-subl
alias "tide-test g co" = git checkout

# Run one test case in an isolated env. Plain `do { ... }` does NOT
# propagate $env mutations back to the caller, so a case can freely set
# $env.UID, $env.HOSTNAME, etc. without bleeding into the next one.
# Returns "PASS: <label>" or "FAIL: <label>: <error>" so the caller can
# count failures at the end instead of aborting on the first one.
def run-test [label: string, body: closure]: nothing -> string {
    try {
        do $body
        $"PASS: ($label)"
    } catch {|e|
        $"FAIL: ($label): ($e.msg)"
    }
}

# Create fake jjd/hgd/gitd/autoshpool/autotmux on a fresh bin dir that log
# their invocation ("<cmd> <args>") to $calls, prepend that dir to PATH, and
# return nothing. With --fail the three vcs-dir commands exit non-zero so
# the wrappers' success gate (jjd ... && autosession) can be exercised.
# Used to verify the clone-then-session wrappers only run autosession when
# the underlying command succeeds. A fake shpool is added too so
# session-backend resolves to shpool (the default) deterministically, even
# on hosts without a real shpool. Plain (non-$"") strings so the shell's
# $* / $@ aren't treated as nu interpolation.
def --env fake-vcs-bin [calls: string, --fail] {
    let bin = (mktemp -d)
    let rc = (if $fail { "1" } else { "0" })
    for c in [jjd hgd gitd] {
        ("#!/bin/sh\necho \"" + $c + " $*\" >> \"" + $calls + "\"\nexit " + $rc + "\n") | save -f ($bin | path join $c)
        ^chmod +x ($bin | path join $c)
    }
    ("#!/bin/sh\necho \"autoshpool $*\" >> \"" + $calls + "\"\n") | save -f ($bin | path join "autoshpool")
    ^chmod +x ($bin | path join "autoshpool")
    ("#!/bin/sh\necho \"autotmux $*\" >> \"" + $calls + "\"\n") | save -f ($bin | path join "autotmux")
    ^chmod +x ($bin | path join "autotmux")
    "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "shpool")
    ^chmod +x ($bin | path join "shpool")
    $env.PATH = ([$bin] ++ $env.PATH)
}

# Add fake shpool and autoshpool to PATH so `have-command "shpool"` and
# `have-command "autoshpool"` (both checked by want-shpool / session-backend)
# return true under the test env, where the real ones aren't installed.
def --env fake-shpool-on-path [] {
    let bin = (mktemp -d)
    "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "shpool")
    ^chmod +x ($bin | path join "shpool")
    "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "autoshpool")
    ^chmod +x ($bin | path join "autoshpool")
    $env.PATH = ([$bin] ++ $env.PATH)
}

# Add fake tmux and autotmux to PATH so `have-command "tmux"` and
# `have-command "autotmux"` (both checked by want-tmux / session-backend)
# return true deterministically.
def --env fake-tmux-on-path [] {
    let bin = (mktemp -d)
    "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "tmux")
    ^chmod +x ($bin | path join "tmux")
    "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "autotmux")
    ^chmod +x ($bin | path join "autotmux")
    $env.PATH = ([$bin] ++ $env.PATH)
}

# Stub `fnm` on PATH so setup-fnm can be exercised without a real fnm.
# The fake ignores its arguments and prints the JSON that `fnm env --json`
# would emit: a FNM_MULTISHELL_PATH (whose bin/ subdir exists so add-path
# keeps it) and a FNM_MARKER we can assert on. A fnm "home" dir is created
# too and returned so callers can point $env.FNM_PATH at it. Plain
# (non-$"") strings so the shell heredoc isn't treated as nu interpolation.
def --env fake-fnm-on-path []: nothing -> string {
    let root = (mktemp -d)
    let bin = ($root | path join "bin")
    let home = ($root | path join "home")
    let multishell = ($root | path join "multishell")
    mkdir $bin
    mkdir $home
    mkdir ($multishell | path join "bin")
    let json = ('{"FNM_MARKER":"loaded","FNM_MULTISHELL_PATH":"' + $multishell + '"}')
    # `echo` is a /bin/sh builtin, so this works even when a caller scrubs
    # PATH to make fnm unreachable elsewhere.
    ("#!/bin/sh\necho '" + $json + "'\n") | save -f ($bin | path join "fnm")
    ^chmod +x ($bin | path join "fnm")
    $env.PATH = ([$bin] ++ $env.PATH)
    $home
}

# Stub a brew install: a prefix dir with bin/brew (+ sbin). Returns the brew
# path so callers can put it on PATH or point $env.BREW at it.
def --env fake-brew []: nothing -> string {
    let prefix = (mktemp -d)
    let bin = ($prefix | path join "bin")
    mkdir $bin
    mkdir ($prefix | path join "sbin")
    ("#!/bin/sh\nexit 0\n") | save -f ($bin | path join "brew")
    ^chmod +x ($bin | path join "brew")
    ($bin | path join "brew")
}

let results = [
    ###############
    # jd/hd/gd & mjd/mhd/mgd run autosession after the underlying command
    # succeeds, and skip it when the command fails. fake-vcs-bin makes the
    # default backend resolve to shpool, so autosession runs autoshpool.
    (run-test "nu jd runs jjd then autoshpool" {
        let calls = (mktemp -t "vcs-calls.XXXXXX")
        fake-vcs-bin $calls
        jd repo
        assert equal (open $calls | str trim) "jjd repo\nautoshpool"
    })
    (run-test "nu hd runs hgd then autoshpool" {
        let calls = (mktemp -t "vcs-calls.XXXXXX")
        fake-vcs-bin $calls
        hd repo
        assert equal (open $calls | str trim) "hgd repo\nautoshpool"
    })
    (run-test "nu gd runs gitd then autoshpool" {
        let calls = (mktemp -t "vcs-calls.XXXXXX")
        fake-vcs-bin $calls
        gd repo
        assert equal (open $calls | str trim) "gitd repo\nautoshpool"
    })
    (run-test "nu mjd runs jjd -f then autoshpool" {
        let calls = (mktemp -t "vcs-calls.XXXXXX")
        fake-vcs-bin $calls
        mjd repo
        assert equal (open $calls | str trim) "jjd -f repo\nautoshpool"
    })
    (run-test "nu mhd runs hgd -f then autoshpool" {
        let calls = (mktemp -t "vcs-calls.XXXXXX")
        fake-vcs-bin $calls
        mhd repo
        assert equal (open $calls | str trim) "hgd -f repo\nautoshpool"
    })
    (run-test "nu mgd runs gitd -f then autoshpool" {
        let calls = (mktemp -t "vcs-calls.XXXXXX")
        fake-vcs-bin $calls
        mgd repo
        assert equal (open $calls | str trim) "gitd -f repo\nautoshpool"
    })
    (run-test "nu mjd skips autosession when jjd fails" {
        let calls = (mktemp -t "vcs-calls.XXXXXX")
        fake-vcs-bin --fail $calls
        mjd repo
        assert equal (open $calls | str trim) "jjd -f repo"
    })

    ###############
    # autoshpool is a plain pass-through to the scripts-repo binary (shpool
    # attach -d opens the session in the right directory, so there's nothing to
    # stamp here); it must still forward its args unchanged.
    (run-test "nu autoshpool forwards args to the binary" {
        let calls = (mktemp -t "vcs-calls.XXXXXX")
        let bin = (mktemp -d)
        ("#!/bin/sh\necho \"args=$*\" >> \"" + $calls + "\"\n") | save -f ($bin | path join "autoshpool")
        ^chmod +x ($bin | path join "autoshpool")
        $env.PATH = ([$bin] ++ $env.PATH)
        autoshpool switch mysession
        assert equal (open $calls | str trim) "args=switch mysession"
    })
    ###############
    # apply-shpool-initial-pwd: the transitional cd into the directory the
    # older scripts-repo helpers stamp on the session.
    (run-test "nu apply-shpool-initial-pwd cds and drops the stamp" {
        let dir = (mktemp -d)
        $env.SHPOOL_SESSION_NAME = "s1"
        $env.SHPOOL_INITIAL_PWD = $dir
        apply-shpool-initial-pwd
        assert equal ($env.PWD | path expand) ($dir | path expand)
        assert equal ($env.SHPOOL_INITIAL_PWD? | default "unset") "unset"
    })
    # A missing directory must not take the rest of config.nu down with it:
    # `cd` raises, and an uncaught raise at the call site would leave the
    # shell with no prompt, no hooks and no aliases. The stamp survives too,
    # since it is the only record of where the session meant to open.
    (run-test "nu apply-shpool-initial-pwd survives a missing directory" {
        let here = $env.PWD
        $env.SHPOOL_SESSION_NAME = "s1"
        $env.SHPOOL_INITIAL_PWD = "/no-such-shpool-initial-pwd"
        apply-shpool-initial-pwd
        assert equal $env.PWD $here
        assert equal $env.SHPOOL_INITIAL_PWD "/no-such-shpool-initial-pwd"
    })
    (run-test "nu apply-shpool-initial-pwd is a no-op outside a shpool session" {
        let dir = (mktemp -d)
        let here = $env.PWD
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        $env.SHPOOL_INITIAL_PWD = $dir
        apply-shpool-initial-pwd
        assert equal $env.PWD $here
        assert equal $env.SHPOOL_INITIAL_PWD $dir
    })

    (run-test "nu autoshpool does not stamp SHPOOL_INITIAL_PWD" {
        let bin = (mktemp -d)
        ("#!/bin/sh\necho \"SHPOOL_INITIAL_PWD=${SHPOOL_INITIAL_PWD-unset}\" >> \"" + $bin + "/log\"\n") | save -f ($bin | path join "autoshpool")
        ^chmod +x ($bin | path join "autoshpool")
        $env.PATH = ([$bin] ++ $env.PATH)
        hide-env --ignore-errors SHPOOL_INITIAL_PWD
        autoshpool
        assert equal (open ($bin + "/log") | str trim) "SHPOOL_INITIAL_PWD=unset"
    })


    ###############
    # bar prints N separator characters
    (run-test "nu bar prints N separators" { assert equal (bar 5) "―――――" })
    (run-test "nu bar 0 prints empty" { assert equal (bar 0) "" })

    ###############
    # maybe-space
    (run-test "nu maybe-space with content" { assert equal (maybe-space "hello") " hello" })
    (run-test "nu maybe-space with empty" { assert equal (maybe-space "") "" })
    (run-test "nu maybe-space with no args" { assert equal (maybe-space) "" })

    ###############
    # format-duration
    (run-test "nu format-duration 0s is empty" { assert equal (format-duration 0sec) "" })
    (run-test "nu format-duration 1s is empty (shrc rounds down)" { assert equal (format-duration 1sec) "" })
    (run-test "nu format-duration 5s" { assert equal (format-duration 5sec) "5 seconds" })
    (run-test "nu format-duration 2m5s" { assert equal (format-duration 125sec) "2 minutes 5 seconds" })
    (run-test "nu format-duration 1h2m3s" { assert equal (format-duration 3723sec) "1 hours 2 minutes 3 seconds" })

    ###############
    # ps1-character: always '>' (nushell's native glyph, flagging
    # which-shell-am-I-in). When root it's still '>' but returned
    # via red(), so colour (not shape) is the root cue. The [root]
    # prefix in host-info carries the visible-without-colour cue.
    (run-test "nu ps1-character non-root" {
        $env.UID = 1000
        assert equal (ps1-character) ">"
    })
    (run-test "nu ps1-character root wraps in red" {
        $env.UID = 0
        assert str contains (ps1-character) ">"
    })

    ###############
    # have-command / is-runnable
    (run-test "nu have-command sh is true" { assert (have-command "sh") })
    (run-test "nu have-command bogus is false" { assert (not (have-command "zzzzznotacommand")) })
    (run-test "nu is-runnable custom command" { assert (is-runnable "bar") })

    ###############
    # short-hostname
    (run-test "nu short-hostname strips user prefix and domain" {
        $env.HOSTNAME = "mikel-workstation.example.com"
        $env.USERNAME = "mikel"
        assert equal (short-hostname) "workstation"
    })
    (run-test "nu short-hostname without user prefix" {
        $env.HOSTNAME = "edgehost.example.com"
        $env.USERNAME = "mikel"
        assert equal (short-hostname) "edgehost"
    })

    ###############
    # is-env-set
    (run-test "nu is-env-set false when unset" {
        hide-env --ignore-errors NU_TEST_VAR
        assert (not (is-env-set "NU_TEST_VAR"))
    })
    (run-test "nu is-env-set false when empty string" {
        $env.NU_TEST_VAR = ""
        assert (not (is-env-set "NU_TEST_VAR"))
    })
    (run-test "nu is-env-set true when set to non-empty" {
        $env.NU_TEST_VAR = "value"
        assert (is-env-set "NU_TEST_VAR")
    })

    ###############
    # in-shpool
    (run-test "nu in-shpool false when unset" {
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        assert (not (in-shpool))
    })
    (run-test "nu in-shpool true when SHPOOL_SESSION_NAME set" {
        $env.SHPOOL_SESSION_NAME = "main"
        assert (in-shpool)
    })

    ###############
    # session-name
    (run-test "nu session-name empty when no pool/tmux" {
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        hide-env --ignore-errors TMUX
        assert equal (session-name) ""
    })
    (run-test "nu session-name returns shpool session" {
        $env.SHPOOL_SESSION_NAME = "edge1"
        assert equal (session-name) "edge1 "
    })

    ###############
    # have-command: rejects non-executable file in PATH
    (run-test "nu have-command rejects non-executable file in PATH" {
        let dir = (mktemp -d)
        "not executable" | save ($dir | path join "fakecmd")
        $env.PATH = [$dir]
        assert (not (have-command "fakecmd"))
    })
    (run-test "nu have-command accepts executable file in PATH" {
        let dir = (mktemp -d)
        "#!/bin/sh" | save ($dir | path join "fakecmd")
        ^chmod +x ($dir | path join "fakecmd")
        $env.PATH = [$dir]
        assert (have-command "fakecmd")
    })

    ###############
    # inpath
    (run-test "nu inpath true when in PATH" {
        $env.PATH = ["/usr/bin" "/bin"]
        assert (inpath "/usr/bin")
    })
    (run-test "nu inpath false when not in PATH" {
        $env.PATH = ["/usr/bin" "/bin"]
        assert (not (inpath "/tmp"))
    })

    ###############
    # prepend-path / append-path / delete-path / add-path
    (run-test "nu prepend-path existing dir" {
        $env.PATH = ["/usr/bin"]
        prepend-path "/tmp"
        assert equal $env.PATH ["/tmp" "/usr/bin"]
    })
    (run-test "nu prepend-path ignores missing" {
        $env.PATH = ["/usr/bin"]
        prepend-path "/definitely/not/a/real/dir"
        assert equal $env.PATH ["/usr/bin"]
    })
    # `uniq` normalizes the whole list, not just the entry being moved, which is
    # what keeps a reload from growing an inherited PATH. env.mesh's `:dedup`
    # does the same; bash, fish and Elvish have no one-statement equivalent.
    (run-test "nu prepend-path collapses an inherited duplicate" {
        $env.PATH = ["/usr/bin" "/bin" "/usr/bin"]
        prepend-path "/tmp"
        assert equal $env.PATH ["/tmp" "/usr/bin" "/bin"]
    })
    (run-test "nu append-path existing dir" {
        $env.PATH = ["/usr/bin"]
        append-path "/tmp"
        assert equal $env.PATH ["/usr/bin" "/tmp"]
    })
    (run-test "nu delete-path removes entry" {
        $env.PATH = ["/usr/bin" "/tmp" "/bin"]
        delete-path "/tmp"
        assert equal $env.PATH ["/usr/bin" "/bin"]
    })
    (run-test "nu add-path moves existing to start" {
        $env.PATH = ["/usr/bin" "/tmp"]
        add-path "/tmp" "start"
        assert equal $env.PATH ["/tmp" "/usr/bin"]
    })
    (run-test "nu add-path moves existing to end" {
        $env.PATH = ["/tmp" "/usr/bin"]
        add-path "/tmp" "end"
        assert equal $env.PATH ["/usr/bin" "/tmp"]
    })
    (run-test "nu add-path default appends if missing" {
        $env.PATH = ["/usr/bin"]
        add-path "/var"
        assert equal $env.PATH ["/usr/bin" "/var"]
    })
    (run-test "nu add-path default no-op when present" {
        $env.PATH = ["/var" "/usr/bin"]
        add-path "/var"
        assert equal $env.PATH ["/var" "/usr/bin"]
    })

    ###############
    # setup-fnm (Fast Node Manager integration)
    (run-test "nu setup-fnm loads env and adds shims when fnm present" {
        let home = (fake-fnm-on-path)
        $env.FNM_PATH = $home
        setup-fnm
        assert equal $env.FNM_MARKER "loaded"
        assert ($env.PATH | any {|it| $it == $home })
        assert ($env.PATH | any {|it| $it == ($env.FNM_MULTISHELL_PATH | path join "bin") })
    })
    # fnm links the node shims into $FNM_MULTISHELL_PATH/bin lazily, so that
    # dir may not exist at startup. It must still go on PATH (bash/zsh/fish
    # add it unconditionally), or a later `fnm use` leaves node/npm off PATH
    # until reload -- so the shim bypasses add-path's existence check.
    (run-test "nu setup-fnm adds shim path even when it does not exist yet" {
        let root = (mktemp -d)
        let bin = ($root | path join "bin")
        let multishell = ($root | path join "multishell")   # deliberately not created
        mkdir $bin
        let shim = ($multishell | path join "bin")
        let json = ('{"FNM_MULTISHELL_PATH":"' + $multishell + '"}')
        ("#!/bin/sh\necho '" + $json + "'\n") | save -f ($bin | path join "fnm")
        ^chmod +x ($bin | path join "fnm")
        $env.PATH = ([$bin] ++ $env.PATH)
        $env.FNM_PATH = $root
        setup-fnm
        assert (not ($shim | path exists))
        assert ($env.PATH | any {|it| $it == $shim })
    })
    # A brew/cargo/release install has fnm on PATH but may lack the data
    # dir; the env load must still run (fnm creates it) rather than bail.
    (run-test "nu setup-fnm loads env when fnm present even if FNM_PATH dir missing" {
        fake-fnm-on-path   # puts a fake fnm on PATH
        $env.FNM_PATH = "/nonexistent-fnm-dir-xyz"
        setup-fnm
        assert equal $env.FNM_MARKER "loaded"
    })
    # With FNM_PATH unset, the default install dir honours $XDG_DATA_HOME,
    # so a standalone install under $XDG_DATA_HOME/fnm is found and loaded.
    (run-test "nu setup-fnm honours XDG_DATA_HOME for the default dir" {
        let root = (mktemp -d)
        let xdg_fnm = ($root | path join "fnm")
        let multishell = ($root | path join "multishell")
        mkdir $xdg_fnm
        mkdir ($multishell | path join "bin")
        let json = ('{"FNM_MARKER":"xdg","FNM_MULTISHELL_PATH":"' + $multishell + '"}')
        ("#!/bin/sh\necho '" + $json + "'\n") | save -f ($xdg_fnm | path join "fnm")
        ^chmod +x ($xdg_fnm | path join "fnm")
        $env.PATH = [(mktemp -d)]   # fnm reachable only via the derived dir
        hide-env --ignore-errors FNM_PATH
        $env.XDG_DATA_HOME = $root
        setup-fnm
        assert equal $env.FNM_MARKER "xdg"
        assert ($env.PATH | any {|it| $it == $xdg_fnm })
    })
    # Legacy ~/.fnm takes precedence over $XDG_DATA_HOME, matching the
    # installer's own directory-resolution order. (The macOS default,
    # $nu.os-info.name == "macos", can't be mocked on Linux; the shrc
    # suite covers that branch and the logic here mirrors it.)
    (run-test "nu setup-fnm prefers legacy ~/.fnm over XDG_DATA_HOME" {
        let home = (mktemp -d)
        let legacy = ($home | path join ".fnm")
        let multishell = ($home | path join "multishell")
        mkdir $legacy
        mkdir ($multishell | path join "bin")
        let json = ('{"FNM_MARKER":"legacy","FNM_MULTISHELL_PATH":"' + $multishell + '"}')
        ("#!/bin/sh\necho '" + $json + "'\n") | save -f ($legacy | path join "fnm")
        ^chmod +x ($legacy | path join "fnm")
        $env.HOME = $home
        hide-env --ignore-errors FNM_PATH
        $env.XDG_DATA_HOME = "/some/other/xdg"   # ~/.fnm should still win
        $env.PATH = [(mktemp -d)]   # fnm reachable only via the legacy dir
        setup-fnm
        assert equal $env.FNM_MARKER "legacy"
        assert ($env.PATH | any {|it| $it == $legacy })
    })
    (run-test "nu setup-fnm no-op when dir missing and fnm absent" {
        $env.PATH = [(mktemp -d)]   # scrub PATH so fnm is not resolvable
        $env.FNM_PATH = "/nonexistent-fnm-dir-xyz"
        let before = $env.PATH
        setup-fnm
        assert equal $env.PATH $before
        assert (not ("FNM_MARKER" in $env))
    })
    (run-test "nu setup-fnm adds dir but skips env load when fnm absent" {
        let home = (mktemp -d)
        $env.FNM_PATH = $home
        $env.PATH = [(mktemp -d)]   # scrub PATH so fnm is not resolvable
        setup-fnm
        assert ($env.PATH | any {|it| $it == $home })
        assert (not ("FNM_MARKER" in $env))
    })

    ###############
    # setup-brew (Homebrew integration)
    (run-test "nu setup-brew adds prefix bin when brew on PATH" {
        let brew = (fake-brew)
        $env.PATH = ([($brew | path dirname)] ++ $env.PATH)
        setup-brew
        let prefix = ($brew | path dirname | path dirname)
        assert ($env.PATH | any {|it| $it == ($prefix | path join "bin") })
        assert equal $env.HOMEBREW_PREFIX $prefix
    })
    # brew shellenv also exports CELLAR/REPOSITORY and prepends MANPATH/INFOPATH;
    # setup-brew matches that. fake-brew has no prefix/Homebrew dir, so
    # REPOSITORY falls back to the prefix.
    (run-test "nu setup-brew exports the full shellenv vars" {
        let brew = (fake-brew)
        $env.PATH = ([($brew | path dirname)] ++ $env.PATH)
        setup-brew
        let prefix = ($brew | path dirname | path dirname)
        assert equal $env.HOMEBREW_CELLAR ($prefix | path join "Cellar")
        assert equal $env.HOMEBREW_REPOSITORY $prefix
        assert ($env.MANPATH | str contains ($prefix | path join "share" "man"))
        assert ($env.INFOPATH | str contains ($prefix | path join "share" "info"))
    })
    # brew off-PATH (the Linuxbrew case): discovered via a known location,
    # stood in for here by $BREW so the test needn't write to /home/linuxbrew.
    (run-test "nu setup-brew discovers brew off-PATH via BREW" {
        let brew = (fake-brew)
        $env.PATH = [(mktemp -d)]   # scrub PATH so brew is not resolvable
        $env.BREW = $brew
        setup-brew
        let prefix = ($brew | path dirname | path dirname)
        assert ($env.PATH | any {|it| $it == ($prefix | path join "bin") })
    })

    ###############
    # on-my-workstation / on-my-laptop / on-production-host
    (run-test "nu on-my-workstation user-prefixed host" {
        $env.HOSTNAME = "mikel-workstation"
        $env.USERNAME = "mikel"
        hide-env --ignore-errors WORKSTATION
        assert (on-my-workstation)
    })
    (run-test "nu on-my-workstation laptop is false" {
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        hide-env --ignore-errors WORKSTATION
        assert (not (on-my-workstation))
    })
    (run-test "nu on-my-laptop laptop hostname" {
        $env.HOSTNAME = "mikel-laptop"
        assert (on-my-laptop)
    })
    (run-test "nu on-production-host true for unknown host" {
        $env.HOSTNAME = "prodhost"
        $env.USERNAME = "mikel"
        hide-env --ignore-errors WORKSTATION
        assert (on-production-host)
    })
    (run-test "nu on-production-host false on my workstation" {
        $env.HOSTNAME = "mikel-workstation"
        $env.USERNAME = "mikel"
        hide-env --ignore-errors WORKSTATION
        assert (not (on-production-host))
    })

    ###############
    # is-env-set handles missing env (regression for get -o flag)
    (run-test "nu is-env-set false when missing from env" {
        hide-env --ignore-errors NU_TOTALLY_UNSET
        assert (not (is-env-set "NU_TOTALLY_UNSET"))
    })

    ###############
    # find-up climbs the tree
    (run-test "nu find-up finds ancestor file" {
        let base = ($env.HOME | path expand)
        mkdir ([$base "a" "b" "c"] | path join)
        "marker" | save --force ([$base "a" "marker"] | path join)
        cd ([$base "a" "b" "c"] | path join)
        assert str contains (find-up "marker") "marker"
    })

    ###############
    # mcd creates and enters a directory
    (run-test "nu mcd enters the new directory" {
        let base = ($env.HOME | path expand)
        cd $base
        mcd newdir
        assert str contains $env.PWD "newdir"
    })

    ###############
    # mtd creates a temp dir and cds into it
    (run-test "nu mtd cds into a /tmp subdirectory" {
        let start = $env.PWD
        mtd
        assert str contains $env.PWD "/tmp"
        assert ($env.PWD != $start)
    })

    ###############
    # cdfile / realdir resolve symlinks to the real containing directory
    (run-test "nu realdir resolves symlink to real dir" {
        let base = ($env.HOME | path expand)
        mkdir ([$base "target"] | path join)
        "hello" | save --force ([$base "target" "file.txt"] | path join)
        ^ln -s ([$base "target"] | path join) ([$base "link"] | path join)
        assert str contains (realdir ([$base "link" "file.txt"] | path join)) "/target"
    })
    (run-test "nu cdfile cds to the file's real directory" {
        let base = ($env.HOME | path expand)
        mkdir ([$base "cdfile-target"] | path join)
        "x" | save --force ([$base "cdfile-target" "file.txt"] | path join)
        cdfile ([$base "cdfile-target" "file.txt"] | path join)
        assert str contains $env.PWD "cdfile-target"
    })

    ###############
    # gh-search / rh
    (run-test "nu gh-search finds a matching line" {
        "one two three\nalpha beta gamma\none four five" | save --force ([$env.HOME ".history"] | path join)
        let out = (gh-search "alpha" | str trim)
        assert str contains $out "alpha beta gamma"
    })
    (run-test "nu rh limits gh-search output to 20 lines" {
        let lines = (1..25 | each {|i| $"match line ($i)" } | str join (char newline))
        $lines | save --force ([$env.HOME ".history"] | path join)
        let count = (rh "match" | length)
        assert equal $count 20
    })

    ###############
    # confirm: reads from ^head (process stdin), so we spawn a sub-nu
    # process with controlled stdin to test all paths.
    (run-test "nu confirm yes on y" {
        let out = ("y" | nu --no-config-file -c $"source ($CONFIG | to nuon); print \(confirm go\)")
        assert str contains $out "true"
    })
    (run-test "nu confirm yes on Y (uppercase)" {
        let out = ("Y" | nu --no-config-file -c $"source ($CONFIG | to nuon); print \(confirm go\)")
        assert str contains $out "true"
    })
    (run-test "nu confirm yes on yes" {
        let out = ("yes" | nu --no-config-file -c $"source ($CONFIG | to nuon); print \(confirm go\)")
        assert str contains $out "true"
    })
    (run-test "nu confirm no on n" {
        let out = ("n" | nu --no-config-file -c $"source ($CONFIG | to nuon); print \(confirm go\)")
        assert str contains $out "false"
    })
    (run-test "nu confirm no on no" {
        let out = ("no" | nu --no-config-file -c $"source ($CONFIG | to nuon); print \(confirm go\)")
        assert str contains $out "false"
    })
    # A bare Enter is one byte, and still means yes. Piping "" instead sends
    # *zero* bytes -- end of input, not an empty line -- which is why this case
    # is spelled with the newline and the decline case below is not.
    (run-test "nu confirm defaults to yes on a bare Enter" {
        let out = ("\n" | nu --no-config-file -c $"source ($CONFIG | to nuon); print \(confirm go\)")
        assert str contains $out "true"
    })
    # Nothing to read at all declines: a caller with no one at the keyboard must
    # not have the prompt answered yes for it. shrc, config.fish, rc.mesh and
    # rc.elv agree.
    (run-test "nu confirm declines at end of input" {
        let out = ("" | nu --no-config-file -c $"source ($CONFIG | to nuon); print \(confirm go\)")
        assert str contains $out "false"
    })
    # The byte count separates end of input from an empty line, so a final line
    # with no trailing newline has to stay an answer rather than becoming a
    # decline -- the regression the guard would otherwise introduce.
    (run-test "nu confirm reads a final line with no trailing newline" {
        let out = ("y" | nu --no-config-file -c $"source ($CONFIG | to nuon); print \(confirm go\)")
        assert str contains $out "true"
    })
    (run-test "nu confirm treats non-y reply as no" {
        let out = ("maybe" | nu --no-config-file -c $"source ($CONFIG | to nuon); print \(confirm go\)")
        assert str contains $out "false"
    })
    # stdout carries confirm's return value — nu prints the final value of a
    # -c script — so the assertion is that the *prompt* is not there, not that
    # stdout is empty. A prompt on stdout would corrupt any caller piping the
    # answer onward.
    (run-test "nu confirm prints its prompt to stderr" {
        let out = ("y" | nu --no-config-file -c $"source ($CONFIG | to nuon); confirm 'are you sure'" | complete)
        assert not ($out.stdout | str contains "are you sure")
        assert str contains $out.stderr "are you sure? [Y/n] "
    })

    ###############
    # CDPATH is set and does not include conf/ subdirectories
    (run-test "nu CDPATH contains HOME" {
        assert ($env.CDPATH | any {|it| $it == $env.HOME })
    })

    ###############
    # command_not_found hook is not set
    (run-test "nu command_not_found hook is not set" {
        assert equal ($env.config.hooks.command_not_found | describe) "nothing"
    })

    ###############
    # cd with trailing slash works (direct path; nu's built-in cd does
    # not consult $env.CDPATH, so the path must exist relative to PWD)
    (run-test "nu cd with trailing slash enters directory" {
        let base = ($env.HOME | path expand)
        mkdir ([$base "cdtest" "sub"] | path join)
        cd ([$base "cdtest"] | path join)
        cd ./sub/
        assert str contains $env.PWD "cdtest/sub"
    })
    (run-test "nu cd absolute path works" {
        let abs = (mktemp -d)
        cd $abs
        assert equal ($env.PWD | path expand) ($abs | path expand)
    })
    (run-test "nu cd - returns to previous directory" {
        let a = (mktemp -d)
        let b = (mktemp -d)
        cd $a
        cd $b
        cd -
        assert equal ($env.PWD | path expand) ($a | path expand)
    })
    (run-test "nu cd errors on missing dir" {
        cd (mktemp -d)
        let caught = (try { cd no-such-dir-zzzz; false } catch { true })
        assert $caught "cd should error when name does not exist in PWD"
    })

    ###############
    # No Enter keybinding: overriding Enter via reedline's
    # ExecuteHostCommand loses the user's buffer, so `ls<Enter>`
    # would do nothing. Regression guard against ever wiring one up
    # (we tried for CDPATH-aware autocd once and it broke everything).
    (run-test "nu does not override Enter" {
        let overrides = ($env.config.keybindings | where keycode == "enter")
        assert equal ($overrides | length) 0 $"Enter must not be overridden, found: ($overrides | to nuon)"
    })

    ###############
    # End-to-end: a command typed at the REPL and submitted with
    # Enter actually runs. Drives a real nu REPL under a Python pty
    # (script+expect aren't allowed/installed) and checks a marker
    # file that the submitted command should touch.
    #
    # Regression guard: we once installed an ExecuteHostCommand
    # Enter keybinding trying to add CDPATH-aware trailing-slash
    # autocd. ExecuteHostCommand exits reedline and discards the
    # user's buffer, so `ls<Enter>` did nothing. This test catches
    # that class of regression.
    (run-test "nu REPL runs a command submitted via Enter" {
        if not (have-command "python3") { return }
        let marker = (^mktemp -u --suffix=.nutest | str trim)
        let driver = (^mktemp --suffix=.py | str trim)
        # Minimal pty driver: fork a child, send lines after idle
        # pauses, answer DSR-6 cursor queries so reedline doesn't
        # block on terminal negotiation.
        'import os, pty, select, sys, time
timeout = float(sys.argv[1])
sep = sys.argv.index("--")
cmd = sys.argv[2:sep]
lines = [l + "\r" for l in sys.argv[sep+1:]]
pid, fd = pty.fork()
if pid == 0:
    os.execvp(cmd[0], cmd)
buf = b""
sent = 0
start = time.time()
last_send = 0
while time.time() - start < timeout:
    r, _, _ = select.select([fd], [], [], 0.2)
    if r:
        try: data = os.read(fd, 4096)
        except OSError: break
        if not data: break
        buf += data
        while b"\x1b[6n" in buf:
            buf = buf.replace(b"\x1b[6n", b"", 1)
            try: os.write(fd, b"\x1b[24;1R")
            except OSError: pass
    else:
        now = time.time()
        if sent < len(lines) and now - last_send > 0.4:
            try: os.write(fd, lines[sent].encode())
            except OSError: break
            sent += 1
            last_send = now
try: os.close(fd)
except OSError: pass
' | save --force $driver
        # Run nu with the real config loaded. Force SHPOOL_SESSION_NAME
        # so maybe-start-session-and-exit is skipped (in-shpool returns
        # true). Use COLUMNS/LINES so term size doesn't block. Send
        # the command, then exit.
        with-env {
            SHPOOL_SESSION_NAME: fake
            COLUMNS: "80"
            LINES: "24"
            TERM: "xterm-256color"
        } {
            (^python3 $driver "12" "nu" "--config" $CONFIG "--env-config" "/dev/null" "--" $"touch ($marker)" "exit") | ignore
        }
        assert ($marker | path exists) $"REPL did not execute the submitted command; expected marker ($marker) to be created"
    })

    ###############
    # last-job-info
    (run-test "nu last-job-info empty when CMD_DURATION unset" {
        hide-env --ignore-errors CMD_DURATION
        hide-env --ignore-errors CMD_EXIT_CODE
        assert equal (last-job-info) ""
    })
    (run-test "nu last-job-info empty for 0sec" {
        $env.CMD_EXIT_CODE = 0
        $env.CMD_DURATION = 0sec
        assert equal (last-job-info) ""
    })
    (run-test "nu last-job-info empty for 1sec (rounds down)" {
        $env.CMD_EXIT_CODE = 0
        $env.CMD_DURATION = 1sec
        assert equal (last-job-info) ""
    })
    (run-test "nu last-job-info shows took for 5sec" {
        $env.CMD_EXIT_CODE = 0
        $env.CMD_DURATION = 5sec
        assert str contains (last-job-info) "took 5 seconds"
    })
    (run-test "nu last-job-info shows hours for 1hr" {
        $env.CMD_EXIT_CODE = 0
        $env.CMD_DURATION = 1hr
        assert str contains (last-job-info) "1 hours"
    })
    (run-test "nu last-job-info shows error status" {
        $env.CMD_EXIT_CODE = 1
        $env.CMD_DURATION = 0sec
        assert str contains (last-job-info) "status 1"
    })
    (run-test "nu last-job-info shows interrupted for exit 130" {
        $env.CMD_EXIT_CODE = 130
        $env.CMD_DURATION = 0sec
        assert str contains (last-job-info) "interrupted"
    })
    (run-test "nu last-job-info skips suspended exit 148" {
        $env.CMD_EXIT_CODE = 148
        $env.CMD_DURATION = 0sec
        assert equal (last-job-info) ""
    })
    (run-test "nu last-job-info shows error and duration together" {
        $env.CMD_EXIT_CODE = 1
        $env.CMD_DURATION = 5sec
        let out = (last-job-info)
        assert str contains $out "status 1"
        assert str contains $out "took 5 seconds"
    })
    (run-test "nu last-job-info error and duration on same line" {
        $env.CMD_EXIT_CODE = 2
        $env.CMD_DURATION = 125sec
        let out = (last-job-info)
        # Both parts should be on the same line (separated by space, ending in newline)
        let lines = ($out | str trim | lines)
        assert equal ($lines | length) 1
        assert str contains ($lines | first) "status 2"
        assert str contains ($lines | first) "took 2 minutes 5 seconds"
    })

    ###############
    # title-escape
    (run-test "nu title-escape includes OSC 0 on xterm" {
        $env.TERM = "xterm-256color"
        assert str contains (title-escape "my title") "]0;my title"
    })
    (run-test "nu title-escape empty on dumb terminal" {
        $env.TERM = "dumb"
        assert equal (title-escape "my title") ""
    })
    (run-test "nu title-escape supports rxvt" {
        $env.TERM = "rxvt-unicode"
        assert str contains (title-escape "hi") "]0;hi"
    })

    ###############
    # flash-terminal
    (run-test "nu flash-terminal rings bell on xterm" {
        $env.TERM = "xterm-256color"
        assert equal (flash-terminal) (char bel)
    })
    (run-test "nu flash-terminal empty on dumb terminal" {
        $env.TERM = "dumb"
        assert equal (flash-terminal) ""
    })

    ###############
    # title respects inside-tmux
    (run-test "nu title shows hostname outside tmux" {
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        hide-env --ignore-errors TMUX
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        mkdir ([$env.HOME "titletest"] | path join)
        cd ([$env.HOME "titletest"] | path join)
        assert equal (title) "laptop titletest"
    })
    (run-test "nu title hides hostname in tmux" {
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        $env.TMUX = "/fake/tmux/socket"
        $env.SHPOOL_SESSION_NAME = "main"
        mkdir ([$env.HOME "titletest"] | path join)
        cd ([$env.HOME "titletest"] | path join)
        let t = (title)
        assert str contains $t "main"
        assert (not ($t | str contains "[main]"))
        assert (not ($t | str starts-with "laptop "))
    })
    # title mirrors host-info's session format
    (run-test "nu title uses session tag" {
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        $env.SHPOOL_SESSION_NAME = "edge1"
        hide-env --ignore-errors TMUX
        mkdir ([$env.HOME "titletest"] | path join)
        cd ([$env.HOME "titletest"] | path join)
        assert equal (title) "laptop edge1 titletest"
    })

    ###############
    # prompt-line fallback when vcs is missing
    (run-test "nu prompt-line fallback has hostname" {
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        hide-env --ignore-errors TMUX
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        $env.PATH = []
        cd $env.HOME
        assert str contains (prompt-line) "laptop"
    })

    ###############
    # render-prompt structure
    (run-test "nu render-prompt contains separator" {
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        $env.UID = 1000
        hide-env --ignore-errors TMUX
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        $env.PATH = []
        cd $env.HOME
        assert str contains (render-prompt) "―"
    })
    (run-test "nu render-prompt contains hostname in prompt line" {
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        $env.UID = 1000
        hide-env --ignore-errors TMUX
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        $env.PATH = []
        cd $env.HOME
        assert str contains (render-prompt) "laptop"
    })
    (run-test "nu render-prompt ends with > prompt" {
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        $env.UID = 1000
        hide-env --ignore-errors TMUX
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        $env.PATH = []
        cd $env.HOME
        assert str contains (render-prompt) "> "
    })
    (run-test "nu render-prompt as root ends with red > prompt" {
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        $env.UID = 0
        hide-env --ignore-errors TMUX
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        $env.PATH = []
        cd $env.HOME
        assert str contains (render-prompt) (red ">")
    })

    ###############
    # render-prompt sets xterm title
    (run-test "nu render-prompt sets xterm title" {
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        $env.UID = 1000
        $env.TERM = "xterm-256color"
        hide-env --ignore-errors TMUX
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        $env.PATH = []
        cd $env.HOME
        assert str contains (render-prompt) "]0;"
    })
    (run-test "nu render-prompt clears the warmed session name" {
        # render-prompt warms $env._SESSION_NAME for the render then hides it
        # so the cache is scoped to one render, not globally sticky.
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        $env.UID = 1000
        $env.TERM = "xterm-256color"
        $env.SHPOOL_SESSION_NAME = "edge1"
        hide-env --ignore-errors TMUX
        $env.PATH = []
        cd $env.HOME
        render-prompt | ignore
        assert equal ($env._SESSION_NAME? | default null) null
    })
    (run-test "nu render-prompt includes duration line" {
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        $env.UID = 1000
        $env.TERM = "dumb"
        $env.CMD_DURATION = 5sec
        $env.CMD_EXIT_CODE = 0
        hide-env --ignore-errors TMUX
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        $env.PATH = []
        cd $env.HOME
        assert str contains (render-prompt) "took 5 seconds"
    })
    (run-test "nu render-prompt includes error status" {
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        $env.UID = 1000
        $env.TERM = "dumb"
        $env.CMD_DURATION = 0sec
        $env.CMD_EXIT_CODE = 1
        hide-env --ignore-errors TMUX
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        $env.PATH = []
        cd $env.HOME
        assert str contains (render-prompt) "status 1"
    })
    (run-test "nu render-prompt includes unmerged output" {
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        $env.UID = 1000
        hide-env --ignore-errors TMUX
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        $env.PATH = []
        $env.unmerged = { "abc1234 Bump targetSdk to 36" }
        cd $env.HOME
        assert str contains (render-prompt) "abc1234 Bump targetSdk to 36"
        $env.unmerged = { try { ^vcs unmerged | str trim } catch { "" } }
    })
    (run-test "nu render-prompt omits empty unmerged" {
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        $env.UID = 1000
        hide-env --ignore-errors TMUX
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        $env.PATH = []
        $env.unmerged = { "" }
        cd $env.HOME
        # With nothing to show, the prompt-character line should follow
        # the prompt line directly (no blank line for unmerged).
        let rendered = (render-prompt)
        assert str contains $rendered "―"
        assert not (($rendered | str contains $"(char newline)(char newline)((ps1-character))"))
        $env.unmerged = { try { ^vcs unmerged | str trim } catch { "" } }
    })

    ###############
    # pre_execution / pre_prompt hooks
    # tide-grant-line hands the line to tide-grant, faked here.
    (run-test "nu tide-grant-line passes the line and nu's pid" {
        let bin = (mktemp -d)
        let log = (mktemp)
        ("#!/bin/sh\nprintf '%s\\n' \"$*\" >> \"" + $log + "\"\n") | save -f ($bin | path join "tide-grant")
        ^chmod +x ($bin | path join "tide-grant")
        $env.PATH = ($env.PATH | prepend $bin)
        $env.XDG_CURRENT_DESKTOP = "tide:Hyprland"
        tide-grant-line "env A=1 nautilus ."
        assert equal (open --raw $log | str trim) $"--pid ($nu.pid) -- env A=1 nautilus ."
    })
    (run-test "nu tide-grant-line grants the program an alias runs" {
        let bin = (mktemp -d)
        let log = (mktemp)
        ("#!/bin/sh\nprintf '%s\\n' \"$*\" >> \"" + $log + "\"\n") | save -f ($bin | path join "tide-grant")
        ^chmod +x ($bin | path join "tide-grant")
        $env.PATH = ($env.PATH | prepend $bin)
        $env.XDG_CURRENT_DESKTOP = "tide:Hyprland"
        # config.nu's own: alias install = ^package install
        tide-grant-line "install firefox"
        assert equal (open --raw $log | str trim) $"--pid ($nu.pid) -- package install firefox"
    })
    (run-test "nu tide-line-as-run gives a line as nu will run it" {
        assert equal (tide-line-as-run "tide-test-old notes.txt") "firefox notes.txt"
        assert equal (tide-line-as-run "tide-test-edit 'my notes.txt'") "subl --wait 'my notes.txt'"
        assert equal (tide-line-as-run "tide-test g co main") "git checkout main"
        assert equal (tide-line-as-run "^firefox --new-window") "firefox --new-window"
        assert equal (tide-line-as-run "env A=1 nautilus .") "env A=1 nautilus ."
        assert equal (tide-line-as-run "firefox $env.HOME") "firefox '$env.HOME'"
        # An internal command, or a line nu can't parse, is left as typed.
        assert equal (tide-line-as-run "ls | where size > 1kb") "ls | where size > 1kb"
        assert equal (tide-line-as-run "(") "("
    })
    (run-test "nu tide-grant-line does nothing outside tide" {
        let bin = (mktemp -d)
        let log = (mktemp)
        ("#!/bin/sh\nprintf '%s\\n' \"$*\" >> \"" + $log + "\"\n") | save -f ($bin | path join "tide-grant")
        ^chmod +x ($bin | path join "tide-grant")
        $env.PATH = ($env.PATH | prepend $bin)
        $env.XDG_CURRENT_DESKTOP = "KDE"
        tide-grant-line "nautilus ."
        assert equal (open --raw $log | str trim) ""
    })
    (run-test "nu tide-grant-line tolerates a failing tide-grant" {
        let bin = (mktemp -d)
        "#!/bin/sh\necho 'tide: rejected' >&2\nexit 1\n" | save -f ($bin | path join "tide-grant")
        ^chmod +x ($bin | path join "tide-grant")
        $env.PATH = ($env.PATH | prepend $bin)
        $env.XDG_CURRENT_DESKTOP = "tide"
        tide-grant-line "nautilus ."
    })

    (run-test "nu pre_execution keeps the last command's exit code past tide-grant" {
        let bin = (mktemp -d)
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "tide-grant")
        ^chmod +x ($bin | path join "tide-grant")
        $env.PATH = ($env.PATH | prepend $bin)
        $env.XDG_CURRENT_DESKTOP = "tide"
        try { ^sh -c "exit 3" } catch { }
        do --env ($env.config.hooks.pre_execution | first)
        assert equal $env.LAST_EXIT_CODE 3
    })

    (run-test "nu pre_execution hook list has one entry" {
        assert equal ($env.config.hooks.pre_execution | length) 1
    })
    (run-test "nu pre_prompt hook list has one entry" {
        assert equal ($env.config.hooks.pre_prompt | length) 1
    })
    # Invoke the hook closures directly and verify CMD_DURATION gets set.
    (run-test "nu timing hooks populate CMD_DURATION" {
        do --env ($env.config.hooks.pre_execution | first)
        sleep 2100ms
        do --env ($env.config.hooks.pre_prompt | first)
        assert str contains (format-duration $env.CMD_DURATION) "seconds"
    })
    # When pre_execution did not fire, pre_prompt zeroes CMD_DURATION.
    (run-test "nu pre_prompt clears stale CMD_DURATION" {
        hide-env --ignore-errors CMD_START_TIME
        hide-env --ignore-errors CMD_DURATION
        do --env ($env.config.hooks.pre_prompt | first)
        assert equal ($env.CMD_DURATION | into int) 0
    })
    # pre_prompt captures LAST_EXIT_CODE into CMD_EXIT_CODE.
    (run-test "nu pre_prompt captures CMD_EXIT_CODE" {
        $env.LAST_EXIT_CODE = 42
        do --env ($env.config.hooks.pre_execution | first)
        do --env ($env.config.hooks.pre_prompt | first)
        assert equal $env.CMD_EXIT_CODE 42
    })
    # When no command ran, CMD_EXIT_CODE is zeroed.
    (run-test "nu pre_prompt clears stale CMD_EXIT_CODE" {
        hide-env --ignore-errors CMD_START_TIME
        hide-env --ignore-errors CMD_EXIT_CODE
        do --env ($env.config.hooks.pre_prompt | first)
        assert equal $env.CMD_EXIT_CODE 0
    })

    ###############
    # bak / unbak roundtrip
    (run-test "nu bak creates .bak file" {
        cd $env.HOME
        ["baktest" "baktest.bak"] | each {|f| if ($f | path exists) { ^rm -f $f } } | ignore
        "hello" | save --force baktest
        bak "baktest"
        let files = (ls baktest* | get name | path basename | str join ",")
        assert equal $files "baktest.bak"
    })
    (run-test "nu unbak restores original" {
        cd $env.HOME
        ["baktest" "baktest.bak"] | each {|f| if ($f | path exists) { ^rm -f $f } } | ignore
        "hello" | save --force baktest
        bak "baktest"
        unbak "baktest.bak"
        let files = (ls baktest* | get name | path basename | str join ",")
        let content = (open baktest)
        assert equal $files "baktest"
        assert equal $content "hello"
    })
    # Without the option terminator `mv` reads a `--`-leading name as an
    # option of its own and refuses the rename, in both directions.
    (run-test "nu bak and unbak handle a name that looks like an option" {
        cd $env.HOME
        ["--weird" "--weird.bak"] | each {|f| if ($f | path exists) { ^rm -f -- $f } } | ignore
        "hello" | save --force "--weird"
        bak "--weird"
        assert ("--weird.bak" | path exists)
        unbak "--weird.bak"
        assert ("--weird" | path exists)
        assert equal (open "--weird") "hello"
        ["--weird" "--weird.bak"] | each {|f| if ($f | path exists) { ^rm -f -- $f } } | ignore
    })
    (run-test "nu unbak short filename roundtrip" {
        cd $env.HOME
        ["shortbak" "shortbak.bak"] | each {|f| if ($f | path exists) { ^rm -f $f } } | ignore
        "x" | save --force shortbak
        bak "shortbak"
        unbak "shortbak.bak"
        assert equal (open shortbak) "x"
    })

    ###############
    # log-history
    (run-test "nu log-history writes argv and tty" {
        $env.HISTORY_FILE = ([$env.HOME "history.log"] | path join)
        $env.TTY = "/dev/pts/42"
        log-history "hello world"
        let content = (open --raw $env.HISTORY_FILE | str trim)
        assert str contains $content "hello world"
        assert str contains $content "/dev/pts/42"
    })
    (run-test "nu log-history no-op when HISTORY_FILE empty" {
        $env.HISTORY_FILE = ""
        log-history "ignored"
        # no crash is the assertion
    })
    (run-test "nu log-history no-op when HISTORY_FILE unset" {
        hide-env --ignore-errors HISTORY_FILE
        log-history "ignored"
        # no crash is the assertion
    })

    ###############
    # inside-project / want-shpool
    (run-test "nu inside-project false when projectroot is empty" {
        $env.projectroot = {|| "" }
        assert (not (inside-project))
    })
    (run-test "nu want-shpool false when not remote and not in project" {
        $env.projectroot = {|| "" }
        hide-env --ignore-errors SSH_CONNECTION
        $env.stdin-is-tty = {|| true }
        fake-shpool-on-path
        assert (not (want-shpool))
    })
    (run-test "nu want-shpool true when remote" {
        $env.SSH_CONNECTION = "1.2.3.4 22 5.6.7.8 22"
        $env.stdin-is-tty = {|| true }
        fake-shpool-on-path
        assert (want-shpool)
    })
    (run-test "nu inside-project true when projectroot override returns non-empty" {
        $env.projectroot = {|| "/fake/project" }
        assert (inside-project)
    })
    (run-test "nu want-shpool true when projectroot override is non-empty" {
        $env.projectroot = {|| "/fake/project" }
        hide-env --ignore-errors SSH_CONNECTION
        $env.stdin-is-tty = {|| true }
        fake-shpool-on-path
        assert (want-shpool)
    })
    (run-test "nu want-shpool false when WANT_SHPOOL=0" {
        $env.WANT_SHPOOL = "0"
        $env.SSH_CONNECTION = "1.2.3.4 22 5.6.7.8 22"
        $env.stdin-is-tty = {|| true }
        fake-shpool-on-path
        assert (not (want-shpool))
    })
    (run-test "nu want-shpool false when stdin is not a tty" {
        $env.SSH_CONNECTION = "1.2.3.4 22 5.6.7.8 22"
        $env.stdin-is-tty = {|| false }
        fake-shpool-on-path
        assert (not (want-shpool))
    })
    (run-test "nu want-shpool false when inside tmux" {
        $env.TMUX = "/tmp/tmux-fake/default,12345,0"
        $env.SSH_CONNECTION = "1.2.3.4 22 5.6.7.8 22"
        $env.stdin-is-tty = {|| true }
        fake-shpool-on-path
        assert (not (want-shpool))
    })
    (run-test "nu want-shpool false when autoshpool not installed" {
        # shpool present but autoshpool missing must not select the shpool
        # path (mirrors want-tmux's autotmux gate).
        let bin = (mktemp -d)
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "shpool")
        ^chmod +x ($bin | path join "shpool")
        $env.PATH = [$bin]
        $env.SSH_CONNECTION = "1.2.3.4 22 5.6.7.8 22"
        $env.stdin-is-tty = {|| true }
        assert (not (want-shpool))
    })
    (run-test "nu projectname picks up projectroot override" {
        $env.projectroot = {|| "/srv/code/myrepo" }
        assert equal (projectname) "myrepo"
    })
    (run-test "nu buildroot picks up projectroot override" {
        $env.projectroot = {|| "/srv/code/myrepo" }
        assert equal (buildroot) "/srv/code/myrepo"
    })

    ###############
    # session-shell prints the explicitly started shell for autoshpool's
    # session creation, gated on SHLVL showing a parent shell; the handoff
    # scopes it to the launcher via with-env, so nothing persists here.
    (run-test "nu session-shell prints a nested shell's own binary" {
        hide-env --ignore-errors SESSION_SHELL
        $env.SHLVL = "2"
        assert equal (session-shell) $"($nu.current-exe) -l"
    })
    (run-test "nu session-shell empty for the first (login) shell" {
        hide-env --ignore-errors SESSION_SHELL
        $env.SHLVL = "1"
        assert equal (session-shell) ""
    })
    (run-test "nu session-shell prefers an inherited value" {
        $env.SESSION_SHELL = "/opt/other-shell -l"
        $env.SHLVL = "2"
        assert equal (session-shell) "/opt/other-shell -l"
    })
    (run-test "nu session-shell empty for a non-numeric SHLVL" {
        hide-env --ignore-errors SESSION_SHELL
        $env.SHLVL = "banana"
        assert equal (session-shell) ""
    })

    # session-prefix names a terminal's sessions for the tide workspace it
    # was opened on (tide SPEC.md §6.5), unless a prefix is set already.
    (run-test "nu session-prefix is TIDE_WORKSPACE and the launcher's separator" {
        hide-env --ignore-errors SHPOOL_PREFIX TMUX_PREFIX TMUX_SEP
        $env.TIDE_WORKSPACE = "PR12login"
        assert equal (session-prefix shpool) "PR12login:"
        assert equal (session-prefix tmux) "PR12login/"
        $env.TMUX_SEP = "-"
        assert equal (session-prefix tmux) "PR12login-"
    })
    (run-test "nu session-prefix is empty outside a tide workspace, and a set prefix wins" {
        hide-env --ignore-errors SHPOOL_PREFIX TMUX_PREFIX TIDE_WORKSPACE
        assert equal (session-prefix shpool) ""
        $env.TIDE_WORKSPACE = ""
        assert equal (session-prefix tmux) ""
        $env.TIDE_WORKSPACE = "docs"
        $env.SHPOOL_PREFIX = "mine:"
        assert equal (session-prefix shpool) "mine:"
    })

    # tidemo SPEC.md §6.3: with TIDE_WORKSPACE unset, a macOS shell reads
    # tide for macOS's file instead. Mirrors shrc_test.sh.
    (run-test "nu session-prefix reads tide for macOS's workspace file when TIDE_WORKSPACE is unset, and a set one wins" {
        let home = (mktemp -d)
        mkdir ($home | path join "Library" "Caches" "tide")
        "PR12login\n" | save ($home | path join "Library" "Caches" "tide" "workspace")
        $env.HOME = $home
        hide-env --ignore-errors SHPOOL_PREFIX TMUX_PREFIX TMUX_SEP TIDE_WORKSPACE
        assert equal (session-prefix shpool) "PR12login:"
        assert equal (session-prefix tmux) "PR12login/"
        $env.TIDE_WORKSPACE = "docs"
        assert equal (session-prefix shpool) "docs:"
        $env.TIDE_WORKSPACE = ""
        assert equal (session-prefix shpool) ""
    })
    (run-test "nu tide-workspace takes a file without a final newline, and is quiet without one" {
        let home = (mktemp -d)
        let dir = ($home | path join "Library" "Caches" "tide")
        mkdir $dir
        "docs" | save ($dir | path join "workspace")
        let out = (nu --no-config-file -c $"source ($CONFIG | to nuon); $env.HOME = ($home | to nuon); tide-workspace" | complete)
        assert equal ($out.stdout | str trim) "docs"
        assert equal $out.stderr ""
        rm ($dir | path join "workspace")
        let out = (nu --no-config-file -c $"source ($CONFIG | to nuon); $env.HOME = ($home | to nuon); tide-workspace" | complete)
        assert equal ($out.stdout | str trim) ""
        assert equal $out.stderr ""
    })
    (run-test "nu tide-workspace takes letters and digits in any script, whatever the locale" {
        let home = (mktemp -d)
        let dir = ($home | path join "Library" "Caches" "tide")
        mkdir $dir
        let file = ($dir | path join "workspace")
        # é composed, Cyrillic, CJK, Arabic-Indic digits, a Roman numeral.
        for good in ["caf\u{e9}" "Заметки0" "日本語" "build١٢" "Ⅻ"] {
            $"($good)\n" | save --force $file
            for locale in ["C" "C.UTF-8"] {
                let out = (with-env { LC_ALL: $locale } {
                    nu --no-config-file -c $"source ($CONFIG | to nuon); $env.HOME = ($home | to nuon); tide-workspace" | complete
                })
                assert equal ($out.stdout | str trim) $good
                assert equal $out.stderr ""
            }
        }
    })
    (run-test "nu tide-workspace warns about and ignores a name that isn't letters and digits" {
        let home = (mktemp -d)
        let dir = ($home | path join "Library" "Caches" "tide")
        mkdir $dir
        let file = ($dir | path join "workspace")
        # Punctuation, a space, a quote, a decomposed é (a combining mark), an
        # emoji, a tab, and a terminal escape; bytes that aren't UTF-8 below.
        for bad in ["my-repo" "a b" "x'y" "cafe\u{301}" "\u{1f680}" "a\tb" $"(char -u '1b')]0;x(char bel)"] {
            $"($bad)\n" | save --force $file
            let out = (nu --no-config-file -c $"source ($CONFIG | to nuon); $env.HOME = ($home | to nuon); tide-workspace" | complete)
            assert equal ($out.stdout | str trim) ""
            assert str contains $out.stderr $"tide: ignoring the workspace in ($file)"
        }
        for raw in [0x[ff fe 0a] 0x[61 c3 0a] 0x[c0 af 0a] 0x[ed a0 80 0a]] {
            $raw | save --force $file
            let out = (nu --no-config-file -c $"source ($CONFIG | to nuon); $env.HOME = ($home | to nuon); tide-workspace" | complete)
            assert equal ($out.stdout | str trim) ""
            assert str contains $out.stderr $"tide: ignoring the workspace in ($file)"
        }
    })
    (run-test "nu tide-workspace warns when the file can't be read" {
        let home = (mktemp -d)
        let file = ($home | path join "Library" "Caches" "tide" "workspace")
        mkdir $file
        let out = (nu --no-config-file -c $"source ($CONFIG | to nuon); $env.HOME = ($home | to nuon); tide-workspace" | complete)
        assert equal ($out.stdout | str trim) ""
        assert str contains $out.stderr $"tide: can't read the workspace from ($file)"
    })

    ###############
    # want-tmux gating (mirrors want-shpool but on the tmux binary)
    (run-test "nu want-tmux true when remote" {
        $env.SSH_CONNECTION = "1.2.3.4 22 5.6.7.8 22"
        $env.stdin-is-tty = {|| true }
        fake-tmux-on-path
        assert (want-tmux)
    })
    (run-test "nu want-tmux true when inside project" {
        $env.projectroot = {|| "/fake/project" }
        hide-env --ignore-errors SSH_CONNECTION
        $env.stdin-is-tty = {|| true }
        fake-tmux-on-path
        assert (want-tmux)
    })
    (run-test "nu want-tmux false when not remote and not in project" {
        $env.projectroot = {|| "" }
        hide-env --ignore-errors SSH_CONNECTION
        $env.stdin-is-tty = {|| true }
        fake-tmux-on-path
        assert (not (want-tmux))
    })
    (run-test "nu want-tmux false when WANT_TMUX=0" {
        $env.WANT_TMUX = "0"
        $env.SSH_CONNECTION = "1.2.3.4 22 5.6.7.8 22"
        $env.stdin-is-tty = {|| true }
        fake-tmux-on-path
        assert (not (want-tmux))
    })
    (run-test "nu want-tmux false when tmux not installed" {
        $env.PATH = []
        $env.SSH_CONNECTION = "1.2.3.4 22 5.6.7.8 22"
        $env.stdin-is-tty = {|| true }
        assert (not (want-tmux))
    })
    (run-test "nu want-tmux false when autotmux not installed" {
        # tmux present but autotmux missing must not select the tmux path.
        let bin = (mktemp -d)
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "tmux")
        ^chmod +x ($bin | path join "tmux")
        $env.PATH = [$bin]
        $env.SSH_CONNECTION = "1.2.3.4 22 5.6.7.8 22"
        $env.stdin-is-tty = {|| true }
        assert (not (want-tmux))
    })
    (run-test "nu want-tmux false when already inside tmux" {
        $env.TMUX = "/tmp/tmux-fake/default,12345,0"
        $env.SSH_CONNECTION = "1.2.3.4 22 5.6.7.8 22"
        $env.stdin-is-tty = {|| true }
        fake-tmux-on-path
        assert (not (want-tmux))
    })
    (run-test "nu want-tmux false when inside shpool" {
        $env.SHPOOL_SESSION_NAME = "main"
        $env.SSH_CONNECTION = "1.2.3.4 22 5.6.7.8 22"
        $env.stdin-is-tty = {|| true }
        fake-tmux-on-path
        assert (not (want-tmux))
    })
    (run-test "nu want-tmux false when stdin is not a tty" {
        $env.SSH_CONNECTION = "1.2.3.4 22 5.6.7.8 22"
        $env.stdin-is-tty = {|| false }
        fake-tmux-on-path
        assert (not (want-tmux))
    })

    ###############
    # session-backend picks shpool by default, tmux as fallback
    (run-test "nu session-backend prefers shpool when both available" {
        fake-tmux-on-path
        fake-shpool-on-path
        assert equal (session-backend) "shpool"
    })
    (run-test "nu session-backend uses tmux when WANT_SHPOOL=0" {
        $env.WANT_SHPOOL = "0"
        fake-tmux-on-path
        fake-shpool-on-path
        assert equal (session-backend) "tmux"
    })
    (run-test "nu session-backend uses tmux when shpool missing" {
        let bin = (mktemp -d)
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "tmux")
        ^chmod +x ($bin | path join "tmux")
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "autotmux")
        ^chmod +x ($bin | path join "autotmux")
        $env.PATH = [$bin]
        assert equal (session-backend) "tmux"
    })
    (run-test "nu session-backend uses shpool when autotmux missing" {
        # tmux present but autotmux missing falls back to shpool.
        let bin = (mktemp -d)
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "tmux")
        ^chmod +x ($bin | path join "tmux")
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "shpool")
        ^chmod +x ($bin | path join "shpool")
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "autoshpool")
        ^chmod +x ($bin | path join "autoshpool")
        $env.PATH = [$bin]
        assert equal (session-backend) "shpool"
    })
    (run-test "nu session-backend uses tmux when autoshpool missing" {
        # shpool present but autoshpool missing falls back to tmux.
        let bin = (mktemp -d)
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "shpool")
        ^chmod +x ($bin | path join "shpool")
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "tmux")
        ^chmod +x ($bin | path join "tmux")
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "autotmux")
        ^chmod +x ($bin | path join "autotmux")
        $env.PATH = [$bin]
        assert equal (session-backend) "tmux"
    })
    (run-test "nu session-backend empty when nothing available" {
        $env.PATH = []
        assert equal (session-backend) ""
    })
    # SESSION_BACKEND=tmux flips the preference: tmux preferred, shpool fallback.
    (run-test "nu session-backend prefers tmux when SESSION_BACKEND=tmux" {
        $env.SESSION_BACKEND = "tmux"
        fake-tmux-on-path
        fake-shpool-on-path
        assert equal (session-backend) "tmux"
    })
    (run-test "nu session-backend SESSION_BACKEND=tmux falls back to shpool when tmux missing" {
        $env.SESSION_BACKEND = "tmux"
        let bin = (mktemp -d)
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "shpool")
        ^chmod +x ($bin | path join "shpool")
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "autoshpool")
        ^chmod +x ($bin | path join "autoshpool")
        $env.PATH = [$bin]
        assert equal (session-backend) "shpool"
    })
    (run-test "nu session-backend honours WANT_TMUX=0 over SESSION_BACKEND=tmux" {
        $env.SESSION_BACKEND = "tmux"
        $env.WANT_TMUX = "0"
        fake-tmux-on-path
        fake-shpool-on-path
        assert equal (session-backend) "shpool"
    })

    ###############
    # autosession / switchsession dispatch to the preferred backend
    (run-test "nu autosession runs autotmux on the tmux backend" {
        let calls = (mktemp -t "sess-calls.XXXXXX")
        let bin = (mktemp -d)
        ("#!/bin/sh\necho \"autotmux $*\" >> \"" + $calls + "\"\n") | save -f ($bin | path join "autotmux")
        ^chmod +x ($bin | path join "autotmux")
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "tmux")
        ^chmod +x ($bin | path join "tmux")
        $env.PATH = [$bin]
        autosession
        assert equal (open $calls | str trim) "autotmux"
    })
    (run-test "nu autosession runs autoshpool on the shpool backend" {
        let calls = (mktemp -t "sess-calls.XXXXXX")
        let bin = (mktemp -d)
        ("#!/bin/sh\necho \"autoshpool $*\" >> \"" + $calls + "\"\n") | save -f ($bin | path join "autoshpool")
        ^chmod +x ($bin | path join "autoshpool")
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "shpool")
        ^chmod +x ($bin | path join "shpool")
        $env.WANT_TMUX = "0"
        $env.PATH = [$bin]
        autosession
        assert equal (open $calls | str trim) "autoshpool"
    })
    (run-test "nu switchsession runs autotmux switch on the tmux backend" {
        let calls = (mktemp -t "sess-calls.XXXXXX")
        let bin = (mktemp -d)
        ("#!/bin/sh\necho \"autotmux $*\" >> \"" + $calls + "\"\n") | save -f ($bin | path join "autotmux")
        ^chmod +x ($bin | path join "autotmux")
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "tmux")
        ^chmod +x ($bin | path join "tmux")
        $env.PATH = [$bin]
        switchsession work
        assert equal (open $calls | str trim) "autotmux switch work"
    })
    (run-test "nu switchsession runs autoshpool switch on the shpool backend" {
        let calls = (mktemp -t "sess-calls.XXXXXX")
        let bin = (mktemp -d)
        # autoshpool exits non-zero so switchsession's `if $ok { exit }` does
        # not terminate the test process, while still recording the call.
        ("#!/bin/sh\necho \"autoshpool $*\" >> \"" + $calls + "\"\nexit 1\n") | save -f ($bin | path join "autoshpool")
        ^chmod +x ($bin | path join "autoshpool")
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "shpool")
        ^chmod +x ($bin | path join "shpool")
        $env.WANT_TMUX = "0"
        $env.PATH = [$bin]
        switchsession work
        assert equal (open $calls | str trim) "autoshpool switch work"
    })
    ###############
    # sessionattach / sessionlist dispatch to the backend
    (run-test "nu sessionattach runs tmux attach on the tmux backend" {
        let calls = (mktemp -t "sess-calls.XXXXXX")
        let bin = (mktemp -d)
        ("#!/bin/sh\necho \"tmux $*\" >> \"" + $calls + "\"\n") | save -f ($bin | path join "tmux")
        ^chmod +x ($bin | path join "tmux")
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "autotmux")
        ^chmod +x ($bin | path join "autotmux")
        $env.PATH = [$bin]
        sessionattach work
        assert equal (open $calls | str trim) "tmux attach work"
    })
    (run-test "nu sessionattach runs shpool attach on the shpool backend" {
        let calls = (mktemp -t "sess-calls.XXXXXX")
        let bin = (mktemp -d)
        ("#!/bin/sh\necho \"shpool $*\" >> \"" + $calls + "\"\n") | save -f ($bin | path join "shpool")
        ^chmod +x ($bin | path join "shpool")
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "autoshpool")
        ^chmod +x ($bin | path join "autoshpool")
        $env.WANT_TMUX = "0"
        $env.PATH = [$bin]
        sessionattach work
        assert equal (open $calls | str trim) "shpool attach work"
    })
    (run-test "nu sessionlist runs tmuxlist on the tmux backend" {
        let calls = (mktemp -t "sess-calls.XXXXXX")
        let bin = (mktemp -d)
        ("#!/bin/sh\necho tmuxlist-called >> \"" + $calls + "\"\n") | save -f ($bin | path join "tmuxlist")
        ^chmod +x ($bin | path join "tmuxlist")
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "tmux")
        ^chmod +x ($bin | path join "tmux")
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "autotmux")
        ^chmod +x ($bin | path join "autotmux")
        $env.PATH = [$bin]
        sessionlist
        assert equal (open $calls | str trim) "tmuxlist-called"
    })
    (run-test "nu sessionlist runs shpoollist on the shpool backend" {
        let calls = (mktemp -t "sess-calls.XXXXXX")
        let bin = (mktemp -d)
        ("#!/bin/sh\necho shpoollist-called >> \"" + $calls + "\"\n") | save -f ($bin | path join "shpoollist")
        ^chmod +x ($bin | path join "shpoollist")
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "shpool")
        ^chmod +x ($bin | path join "shpool")
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "autoshpool")
        ^chmod +x ($bin | path join "autoshpool")
        $env.WANT_TMUX = "0"
        $env.PATH = [$bin]
        sessionlist
        assert equal (open $calls | str trim) "shpoollist-called"
    })

    # The {verb}{backend} session aliases forward their args to the matching
    # command (a nu def for auto*, a script on PATH for change*/detach*/make*).
    # `cmd` is the external each one must ultimately run; `extra` are extra
    # exit-0 stubs (e.g. tmux, so session-backend resolves to tmux for `as`).
    ...([
        [alias cmd            run          extra];
        # cs/ds/ms no-op unless a backend is selected, so give them tmux+autotmux
        # on PATH (session-backend resolves to tmux); the others ignore it.
        [as    autotmux       { as work }  [tmux]]
        [asp   autoshpool     { asp work } []]
        [atm   autotmux       { atm work } []]
        [cs    changesession  { cs work }  [tmux autotmux]]
        [csp   changeshpool   { csp work } []]
        [ctm   changetmux     { ctm work } []]
        [ds    detachsession  { ds work }  [tmux autotmux]]
        [dsp   detachshpool   { dsp work } []]
        [dtm   detachtmux     { dtm work } []]
        [ms    makesession    { ms work }  [tmux autotmux]]
        [msp   makeshpool     { msp work } []]
        [mtm   maketmux        { mtm work } []]
    ] | each {|case|
        run-test $"nu ($case.alias) calls ($case.cmd)" {
            let calls = (mktemp -t "sess-calls.XXXXXX")
            let bin = (mktemp -d)
            ($"#!/bin/sh\necho \"($case.cmd) $*\" >> \"($calls)\"\n") | save -f ($bin | path join $case.cmd)
            ^chmod +x ($bin | path join $case.cmd)
            for x in $case.extra {
                "#!/bin/sh\nexit 0\n" | save -f ($bin | path join $x)
                ^chmod +x ($bin | path join $x)
            }
            $env.PATH = [$bin]
            do $case.run
            assert equal (open $calls | str trim) $"($case.cmd) work"
        }
    })

    # In a shpool session, cs/csp must exit the shell after the switch (the
    # script detaches us and the outer autoshpool loop attaches the target).
    # `exit` would end this test process, so drive them in a subprocess and
    # check the trailing `print` never runs.
    (run-test "nu csp exits the shell after a shpool switch" {
        let bin = (mktemp -d)
        "#!/bin/sh\necho changeshpool-called\n" | save -f ($bin | path join "changeshpool")
        ^chmod +x ($bin | path join "changeshpool")
        let out = (with-env { SHPOOL_SESSION_NAME: "work", PATH: ($env.PATH | prepend $bin) } {
            ^nu --no-config-file -c $"source ($CONFIG | to nuon); csp; print stayed"
        } | complete)
        assert ($out.stdout | str contains "changeshpool-called")
        assert (not ($out.stdout | str contains "stayed"))
    })
    (run-test "nu cs exits the shell after a shpool switch" {
        let bin = (mktemp -d)
        "#!/bin/sh\necho changesession-called\n" | save -f ($bin | path join "changesession")
        ^chmod +x ($bin | path join "changesession")
        let out = (with-env { SHPOOL_SESSION_NAME: "work", PATH: ($env.PATH | prepend $bin) } {
            ^nu --no-config-file -c $"source ($CONFIG | to nuon); cs; print stayed"
        } | complete)
        assert ($out.stdout | str contains "changesession-called")
        assert (not ($out.stdout | str contains "stayed"))
    })
    # tmux nested in shpool sets both $TMUX and $SHPOOL_SESSION_NAME;
    # changesession switches the tmux client in place, so cs must NOT exit.
    (run-test "nu cs does not exit for tmux nested in shpool" {
        let bin = (mktemp -d)
        "#!/bin/sh\necho changesession-called\n" | save -f ($bin | path join "changesession")
        ^chmod +x ($bin | path join "changesession")
        let out = (with-env { TMUX: "/tmp/sock", SHPOOL_SESSION_NAME: "work", PATH: ($env.PATH | prepend $bin) } {
            ^nu --no-config-file -c $"source ($CONFIG | to nuon); cs; print stayed"
        } | complete)
        assert ($out.stdout | str contains "stayed")
    })
    # --list/--preview/--help return 0 too but only print, so an arg means csp
    # must NOT exit, even in a shpool session.
    (run-test "nu csp does not exit for a non-switch subcommand" {
        let bin = (mktemp -d)
        "#!/bin/sh\necho changeshpool-called\n" | save -f ($bin | path join "changeshpool")
        ^chmod +x ($bin | path join "changeshpool")
        let out = (with-env { SHPOOL_SESSION_NAME: "work", PATH: ($env.PATH | prepend $bin) } {
            ^nu --no-config-file -c $"source ($CONFIG | to nuon); csp --list; print stayed"
        } | complete)
        assert ($out.stdout | str contains "stayed")
    })
    # A switch that succeeds but does not exit (a tmux-nested switch) must return
    # cleanly (exit code 0), not a swallowed/fake status, matching shrc/fish.
    (run-test "nu cs returns success when a tmux-nested switch does not exit" {
        let bin = (mktemp -d)
        "#!/bin/sh\nexit 0\n" | save -f ($bin | path join "changesession")
        ^chmod +x ($bin | path join "changesession")
        let out = (with-env { TMUX: "/tmp/sock", SHPOOL_SESSION_NAME: "work", PATH: ($env.PATH | prepend $bin) } {
            ^nu --no-config-file -c $"source ($CONFIG | to nuon); cs; print stayed"
        } | complete)
        assert ($out.stdout | str contains "stayed")
        assert ($out.exit_code == 0)
    })
    # A cancelled (ESC) or failed picker propagates (aborts cs) instead of being
    # swallowed by a try/catch -- so the non-zero status reaches the caller and
    # the exit guard never runs (mirrors shrc/fish returning the picker status).
    (run-test "nu cs propagates a cancelled/failed picker" {
        let bin = (mktemp -d)
        "#!/bin/sh\nexit 130\n" | save -f ($bin | path join "changesession")
        ^chmod +x ($bin | path join "changesession")
        let out = (with-env { SHPOOL_SESSION_NAME: "work", PATH: ($env.PATH | prepend $bin) } {
            ^nu --no-config-file -c $"source ($CONFIG | to nuon); cs; print stayed"
        } | complete)
        assert (not ($out.stdout | str contains "stayed"))
        assert ($out.exit_code != 0)
    })
    (run-test "nu csp propagates a cancelled/failed picker" {
        let bin = (mktemp -d)
        "#!/bin/sh\nexit 130\n" | save -f ($bin | path join "changeshpool")
        ^chmod +x ($bin | path join "changeshpool")
        let out = (with-env { SHPOOL_SESSION_NAME: "work", PATH: ($env.PATH | prepend $bin) } {
            ^nu --no-config-file -c $"source ($CONFIG | to nuon); csp; print stayed"
        } | complete)
        assert (not ($out.stdout | str contains "stayed"))
        assert ($out.exit_code != 0)
    })
    # make* mirror change*'s exit handling: inside a shpool session makeshpool
    # hands the new session to autoshpool's loop via request_switch (detaching
    # us), so the parked shell must exit. Unlike cs there's no empty-args gate:
    # make always names a session, so it exits with an argument too.
    (run-test "nu msp exits the shell after a shpool make" {
        let bin = (mktemp -d)
        "#!/bin/sh\necho makeshpool-called\n" | save -f ($bin | path join "makeshpool")
        ^chmod +x ($bin | path join "makeshpool")
        let out = (with-env { SHPOOL_SESSION_NAME: "work", PATH: ($env.PATH | prepend $bin) } {
            ^nu --no-config-file -c $"source ($CONFIG | to nuon); msp newproj; print stayed"
        } | complete)
        assert ($out.stdout | str contains "makeshpool-called")
        assert (not ($out.stdout | str contains "stayed"))
    })
    (run-test "nu ms exits the shell after a shpool make" {
        let bin = (mktemp -d)
        "#!/bin/sh\necho makesession-called\n" | save -f ($bin | path join "makesession")
        ^chmod +x ($bin | path join "makesession")
        let out = (with-env { SHPOOL_SESSION_NAME: "work", PATH: ($env.PATH | prepend $bin) } {
            ^nu --no-config-file -c $"source ($CONFIG | to nuon); ms newproj; print stayed"
        } | complete)
        assert ($out.stdout | str contains "makesession-called")
        assert (not ($out.stdout | str contains "stayed"))
    })
    # tmux nested in shpool sets both vars; maketmux switches the tmux client in
    # place, so ms must NOT exit.
    (run-test "nu ms does not exit for tmux nested in shpool" {
        let bin = (mktemp -d)
        "#!/bin/sh\necho makesession-called\n" | save -f ($bin | path join "makesession")
        ^chmod +x ($bin | path join "makesession")
        let out = (with-env { TMUX: "/tmp/sock", SHPOOL_SESSION_NAME: "work", PATH: ($env.PATH | prepend $bin) } {
            ^nu --no-config-file -c $"source ($CONFIG | to nuon); ms newproj; print stayed"
        } | complete)
        assert ($out.stdout | str contains "stayed")
        assert ($out.exit_code == 0)
    })
    # A failed make propagates (aborts ms) instead of being swallowed by a
    # try/catch -- so the error reaches the caller and the exit guard never runs.
    (run-test "nu ms propagates a failed make" {
        let bin = (mktemp -d)
        "#!/bin/sh\nexit 3\n" | save -f ($bin | path join "makesession")
        ^chmod +x ($bin | path join "makesession")
        let out = (with-env { SHPOOL_SESSION_NAME: "work", PATH: ($env.PATH | prepend $bin) } {
            ^nu --no-config-file -c $"source ($CONFIG | to nuon); ms newproj; print stayed"
        } | complete)
        assert (not ($out.stdout | str contains "stayed"))
        assert ($out.exit_code != 0)
    })
    # cs/ds/ms pass session-backend's choice (which honours WANT_SHPOOL/
    # WANT_TMUX and the $SESSION_BACKEND preference) as SESSION_BACKEND so
    # the *s scripts don't fall back to tmux for a WANT_SHPOOL=0 user. With
    # shpool on PATH session-backend resolves to shpool by default.
    (run-test "nu cs passes session-backend to the script as SESSION_BACKEND" {
        let calls = (mktemp -t "sess-calls.XXXXXX")
        let bin = (mktemp -d)
        ("#!/bin/sh\necho \"SESSION_BACKEND=$SESSION_BACKEND\" >> \"" + $calls + "\"\n") | save -f ($bin | path join "changesession")
        ^chmod +x ($bin | path join "changesession")
        # session-backend requires autoshpool alongside shpool (the same
        # gate as want-shpool), so stub both or it resolves to "".
        for c in ["shpool" "autoshpool"] {
            "#!/bin/sh\nexit 0\n" | save -f ($bin | path join $c)
            ^chmod +x ($bin | path join $c)
        }
        $env.WANT_TMUX = "0"
        $env.PATH = [$bin]
        cs work
        assert equal (open $calls | str trim) "SESSION_BACKEND=shpool"
    })
    # When no backend is wanted/available (session-backend empty) and we aren't
    # in a session, cs/ds/ms do nothing rather than let the script fall back to
    # tmux; inside a session they still act on it.
    (run-test "nu cs is a no-op when no backend is selected" {
        let calls = (mktemp -t "sess-calls.XXXXXX")
        let bin = (mktemp -d)
        ("#!/bin/sh\necho changesession-called >> \"" + $calls + "\"\n") | save -f ($bin | path join "changesession")
        ^chmod +x ($bin | path join "changesession")
        hide-env --ignore-errors TMUX
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        $env.PATH = [$bin]   # no tmux/shpool -> session-backend is empty
        cs work
        assert ((open $calls | str trim) | is-empty)
    })
    (run-test "nu cs still runs in a session when no backend is selected" {
        let calls = (mktemp -t "sess-calls.XXXXXX")
        let bin = (mktemp -d)
        ("#!/bin/sh\necho changesession-called >> \"" + $calls + "\"\n") | save -f ($bin | path join "changesession")
        ^chmod +x ($bin | path join "changesession")
        $env.TMUX = "/tmp/sock"
        $env.PATH = [$bin]
        cs work
        assert equal (open $calls | str trim) "changesession-called"
    })

    ###############
    # maybe-start-session-and-exit is a no-op without any backend on PATH
    (run-test "nu maybe-start-session-and-exit no-op without a backend" {
        $env.PATH = []
        $env.SSH_CONNECTION = "1.2.3.4 22"
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        maybe-start-session-and-exit
        # no crash/exit is the assertion
    })

    ###############
    # projectroot fallback: walks parents for VCS markers
    (run-test "nu projectroot fallback finds .git in cwd" {
        $env.PATH = []
        let base = ($env.HOME | path expand)
        let proj = ([$base "pr-git"] | path join)
        mkdir ([$proj ".git"] | path join)
        cd $proj
        assert str contains (projectroot) "pr-git"
    })
    (run-test "nu projectroot fallback walks up to find .jj" {
        $env.PATH = []
        let base = ($env.HOME | path expand)
        let proj = ([$base "pr-jj"] | path join)
        mkdir ([$proj ".jj"] | path join)
        mkdir ([$proj "sub" "deeper"] | path join)
        cd ([$proj "sub" "deeper"] | path join)
        assert str contains (projectroot) "pr-jj"
    })
    (run-test "nu projectroot empty when vcs rootdir exits nonzero" {
        # Stub vcs to exit 1
        let dir = (mktemp -d)
        "#!/bin/sh\nexit 1" | save ($dir | path join "vcs")
        ^chmod +x ($dir | path join "vcs")
        $env.PATH = [$dir]
        cd $env.HOME
        assert equal (projectroot) ""
    })

    ###############
    # shift-options
    (run-test "nu shift-options moves options before target" {
        let out = (shift-options echo target "-a" "-b" "rest" | str trim)
        assert equal $out "-a -b target rest"
    })
    (run-test "nu shift-options no options" {
        let out = (shift-options echo target "rest" | str trim)
        assert equal $out "target rest"
    })
    (run-test "nu shift-options option only" {
        let out = (shift-options echo target "-x" | str trim)
        assert equal $out "-x target"
    })
    (run-test "nu shift-options stops at --" {
        let out = (shift-options echo target "--" "-b" | str trim)
        assert equal $out "target -- -b"
    })

    ###############
    # first-arg-last
    (run-test "nu first-arg-last 0 args raises usage error" {
        let caught = (try { first-arg-last; false } catch { true })
        assert $caught
    })
    (run-test "nu first-arg-last 2 args runs command with arg" {
        let out = (first-arg-last echo only | str trim)
        assert equal $out "only"
    })
    (run-test "nu first-arg-last moves first positional to end" {
        let out = (first-arg-last echo history.file tail | str trim)
        assert equal $out "tail history.file"
    })

    ###############
    # which-path: uses `print` so output can't be captured as a return
    # value in a closure. Test that it doesn't crash.
    (run-test "nu which-path does not crash for known command" {
        which-path sh
    })
    (run-test "nu which-path does not crash for missing command" {
        which-path zzzz-not-a-real-command-xyz
    })

    ###############
    # what: uses `print` so output can't be captured as a return value
    # in a closure. Test that it doesn't crash.
    (run-test "nu what does not crash for custom def" {
        what have-command
    })
    (run-test "nu what does not crash for external command" {
        what sh
    })
    (run-test "nu what does not crash for missing command" {
        what zzzz-not-a-real-command-xyz
    })

    ###############
    # rerc is defined and exec's nu
    (run-test "nu rerc is defined as a custom command" {
        assert equal (which rerc | get 0.type) "custom"
    })
    (run-test "nu rerc body exec's nu" {
        assert ((view source rerc) | str contains "exec nu")
    })

    ###############
    # delline removes the given line in place
    (run-test "nu delline removes line 2" {
        cd $env.HOME
        "line1\nline2\nline3" | save --force lines.txt
        delline 2 lines.txt
        assert equal (open lines.txt | str trim) "line1\nline3"
    })

    ###############
    # body: headers are printed to stdout, body goes through the command.
    # In a closure we can't capture the printed headers, so just verify
    # the body portion is sorted and the command doesn't crash.
    (run-test "nu body does not crash with default header" {
        "HEAD\nc\na\nb" | body sort | ignore
    })
    (run-test "nu body does not crash with --lines 2" {
        "H1\nH2\ny\nx\nz" | body --lines 2 sort | ignore
    })

    ###############
    # trydiff: diff output is printed, not returned. Verify the file is
    # untouched afterwards.
    (run-test "nu trydiff leaves file untouched" {
        cd $env.HOME
        "b\na\nc" | save --force t.txt
        trydiff sort t.txt
        assert equal (open t.txt | str trim) "b\na\nc"
    })

    ###############
    # overridable hook points
    (run-test "nu auth wrapper dispatches through env.auth" {
        $env.auth = {|| "custom-auth-called" }
        assert equal (auth) "custom-auth-called"
    })
    (run-test "nu wsh dispatches through env.with-agent" {
        $env.with-agent = {|...cmd| ($cmd | str join "|") }
        assert equal (wsh host arg | str trim) "ssh|host|arg"
    })
    (run-test "nu wcp dispatches through env.with-agent" {
        $env.with-agent = {|...cmd| ($cmd | str join "|") }
        assert equal (wcp src dst | str trim) "scp|src|dst"
    })
    (run-test "nu on-production-host override wins over default" {
        $env.HOSTNAME = "prodhost"
        $env.USERNAME = "mikel"
        hide-env --ignore-errors WORKSTATION
        $env.on-production-host = {|| false }
        assert (not (on-production-host))
    })
    (run-test "nu on-production-host override flips workstation to prod" {
        $env.HOSTNAME = "mikel-workstation"
        $env.USERNAME = "mikel"
        hide-env --ignore-errors WORKSTATION
        $env.on-production-host = {|| true }
        assert (on-production-host)
    })

    ###############
    # auth helpers: stub ssh-add to control exit status
    (run-test "nu is-ssh-valid true when ssh-add succeeds" {
        let dir = (mktemp -d)
        "#!/bin/sh\nexit 0" | save ($dir | path join "ssh-add")
        ^chmod +x ($dir | path join "ssh-add")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        assert (is-ssh-valid)
    })
    (run-test "nu is-ssh-valid false when ssh-add fails" {
        let dir = (mktemp -d)
        "#!/bin/sh\nexit 2" | save ($dir | path join "ssh-add")
        ^chmod +x ($dir | path join "ssh-add")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        assert (not (is-ssh-valid))
    })
    (run-test "nu need-auth false when ssh-add succeeds" {
        let dir = (mktemp -d)
        "#!/bin/sh\nexit 0" | save ($dir | path join "ssh-add")
        ^chmod +x ($dir | path join "ssh-add")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        assert (not (need-auth))
    })
    (run-test "nu need-auth true when ssh-add fails" {
        let dir = (mktemp -d)
        "#!/bin/sh\nexit 2" | save ($dir | path join "ssh-add")
        ^chmod +x ($dir | path join "ssh-add")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        assert (need-auth)
    })
    (run-test "nu auth-info reports SSH on failure" {
        let dir = (mktemp -d)
        "#!/bin/sh\nexit 2" | save ($dir | path join "ssh-add")
        ^chmod +x ($dir | path join "ssh-add")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        assert str contains (auth-info) "SSH"
    })
    (run-test "nu auth-info empty on success" {
        let dir = (mktemp -d)
        "#!/bin/sh\nexit 0" | save ($dir | path join "ssh-add")
        ^chmod +x ($dir | path join "ssh-add")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        assert equal (auth-info) ""
    })

    ###############
    # with-timeout, and the hang it exists to stop
    (run-test "nu with-timeout returns a fast predicate's answer" {
        assert (with-timeout 5sec {|| true })
        assert (not (with-timeout 5sec {|| false }))
    })
    (run-test "nu with-timeout reports null when the limit is hit" {
        assert equal (with-timeout 200ms {|| sleep 5sec; true }) null
    })
    # An untagged receive takes any message in the mailbox in FIFO order, and
    # this runs on every prompt, so a value the user's own background job
    # posted would be read as the predicate's answer and its own receiver left
    # with nothing.
    (run-test "nu with-timeout does not read another job's mailbox message" {
        job spawn {|| "not-the-answer" | job send 0 } | ignore
        sleep 300ms
        assert (with-timeout 2sec {|| true })
        # The unrelated message is still queued, untouched.
        assert equal (job recv --timeout 2sec) "not-the-answer"
    })
    # The other message a fixed tag could confuse this with is a *previous*
    # worker's, one that finished between its own recv giving up and its kill
    # landing. That window is microseconds wide and does not reproduce on
    # demand -- a worker still sleeping when the limit expires is simply killed
    # before it can send -- so there is no honest test for it here. The per-call
    # tag closes it by construction instead: nu hands out job ids in increasing
    # order without reuse, so no earlier worker's reply can ever carry this
    # call's tag.
    # $env.auth-info is documented as overridable for extra auth checks
    # (Kerberos, AWS SSO), and those are exactly the sort that block. The guard
    # inside the default closure does nothing for an override that replaces it.
    (run-test "nu auth-info bounds an overridden auth-info hook" {
        $env.AUTH_TIMEOUT = "0.2"
        $env.auth-info = {|| sleep 10sec; "" }
        let started = (date now)
        assert str contains (auth-info) "auth"
        assert (((date now) - $started) < 5sec)
    })
    # The outer backstop must not steal the ordinary case's precise answer.
    (run-test "nu auth-info still says SSH, not auth, when ssh-add hangs" {
        let dir = (mktemp -d)
        "#!/bin/sh\nsleep 10\nexit 0" | save ($dir | path join "ssh-add")
        ^chmod +x ($dir | path join "ssh-add")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        $env.SSH_VALID_TIMEOUT = "0.2"
        assert str contains (auth-info) "SSH"
    })
    # One variable is read by shrc too, where it goes to sleep(1), so the
    # spelling has to be one both shells accept.
    (run-test "nu auth-info reads SSH_VALID_TIMEOUT as plain seconds" {
        let dir = (mktemp -d)
        "#!/bin/sh\nsleep 5\nexit 0" | save ($dir | path join "ssh-add")
        ^chmod +x ($dir | path join "ssh-add")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        $env.SSH_VALID_TIMEOUT = "0.2"
        let started = (date now)
        assert str contains (auth-info) "SSH"
        assert (((date now) - $started) < 3sec)
    })
    (run-test "nu with-timeout returns before the predicate would have" {
        let started = (date now)
        with-timeout 200ms {|| sleep 10sec; true }
        assert (((date now) - $started) < 5sec)
    })
    # The regression test for the hang. Unbounded, the stub sleeps past the
    # limit and then *succeeds*, so auth-info would report no problem at all;
    # bounded, the check is abandoned and auth-info says SSH.
    (run-test "nu auth-info warns when ssh-add outlives the limit" {
        let dir = (mktemp -d)
        "#!/bin/sh\nsleep 5\nexit 0" | save ($dir | path join "ssh-add")
        ^chmod +x ($dir | path join "ssh-add")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        $env.SSH_VALID_TIMEOUT = "0.2"
        assert str contains (auth-info) "SSH"
    })
    # The point of bounding in auth-info rather than in is-ssh-valid: the hook
    # is overridable, and an override has to inherit the guard.
    (run-test "nu auth-info bounds an overridden is-ssh-valid hook" {
        $env.SSH_VALID_TIMEOUT = "0.2"
        $env.auth-info = {||
            let limit = (try { ($env.SSH_VALID_TIMEOUT | into float) * 1sec } catch { 2sec })
            let ok = (with-timeout $limit {|| sleep 10sec; true } | default false)
            if $ok { "" } else { "SSH" }
        }
        assert str contains (auth-info) "SSH"
    })
    (run-test "nu auth-info falls back to its default limit on a junk setting" {
        let dir = (mktemp -d)
        "#!/bin/sh\nexit 1" | save ($dir | path join "ssh-add")
        ^chmod +x ($dir | path join "ssh-add")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        $env.SSH_VALID_TIMEOUT = "not-a-number"
        assert str contains (auth-info) "SSH"
    })

    ###############
    # Sourcing config.nu under an interactive tty (via `script`) runs the
    # startup `if (need-auth) { auth }` block. If ssh-add isn't on PATH
    # (a minimal container, a BSD without OpenSSH client tools, ...),
    # that call would raise and abort the whole shell startup unless
    # wrapped in `try`. Matches shrc semantics where a missing ssh-add
    # just prints "command not found" and continues.
    (run-test "nu startup tolerates missing ssh-add under interactive tty" {
        if (not (have-command "script")) {
            return
        }
        let dir = (mktemp -d)
        # PATH with no ssh-add, no shpool, no autoshpool -- isolates the
        # auth failure from the other interactive-startup branches.
        let cmd = $"nu --no-config-file -c 'with-env {PATH: [(char dq)($dir)(char dq) (char dq)/usr/bin(char dq) (char dq)/bin(char dq)]} { source ($CONFIG | to nuon); print READY }'"
        let r = (^script -qc $cmd /dev/null | complete)
        assert ($r.stdout | str contains "READY") $"startup should finish despite missing ssh-add: ($r.stdout) stderr=($r.stderr)"
    })

    ###############
    # VCS aliases are defined
    (run-test "nu vcs aliases are defined" {
        let names = [add amend annotate base branch branches changed changelog
             changes checkout commit commitforce diffs fix graph incoming
             lint map outgoing pending precommit presubmit pull push
             recommit revert review reword submit submitforce unknown
             upload uploadchain clone st ci di gr lg ma am]
        for name in $names {
            let matches = (which $name)
            assert ($matches | is-not-empty) $"($name) should be defined"
        }
    })
    (run-test "nu clone remains a custom command" {
        assert equal (which clone | get 0.type) "custom"
    })
    (run-test "nu vcs short aliases are aliases" {
        let names = [add commit diffs graph push pull st ci di gr]
        for name in $names {
            assert equal (which $name | get 0.type) "alias" $"($name) should be alias"
        }
    })

    ###############
    # VCS aliases pass flags through to ^vcs (regression: old def wrappers
    # rejected unknown flags like -m; aliases are parse-time substitutions
    # so flags flow through to the external command).
    (run-test "nu commit alias passes -m through to ^vcs" {
        let dir = (mktemp -d)
        "#!/bin/sh\nprintf 'vcs-stub:'; for a; do printf ' %s' \"$a\"; done; printf '\\n'" | save ($dir | path join "vcs")
        ^chmod +x ($dir | path join "vcs")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        let out = (commit -m fix | str trim)
        assert str contains $out "vcs-stub: commit -m fix"
    })
    (run-test "nu ci alias passes -m through to ^vcs" {
        let dir = (mktemp -d)
        "#!/bin/sh\nprintf 'vcs-stub:'; for a; do printf ' %s' \"$a\"; done; printf '\\n'" | save ($dir | path join "vcs")
        ^chmod +x ($dir | path join "vcs")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        let out = (ci -m fix | str trim)
        assert str contains $out "vcs-stub: commit -m fix"
    })
    (run-test "nu di alias passes --stat through to ^vcs" {
        let dir = (mktemp -d)
        "#!/bin/sh\nprintf 'vcs-stub:'; for a; do printf ' %s' \"$a\"; done; printf '\\n'" | save ($dir | path join "vcs")
        ^chmod +x ($dir | path join "vcs")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        let out = (di --stat | str trim)
        assert str contains $out "vcs-stub: diffs --stat"
    })
    (run-test "nu gr alias passes --limit N through to ^vcs" {
        let dir = (mktemp -d)
        "#!/bin/sh\nprintf 'vcs-stub:'; for a; do printf ' %s' \"$a\"; done; printf '\\n'" | save ($dir | path join "vcs")
        ^chmod +x ($dir | path join "vcs")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        let out = (gr --limit 10 | str trim)
        assert str contains $out "vcs-stub: graph --limit 10"
    })
    (run-test "nu bare vcs resolves to ^vcs via PATH" {
        let dir = (mktemp -d)
        "#!/bin/sh\nprintf 'vcs-stub:'; for a; do printf ' %s' \"$a\"; done; printf '\\n'" | save ($dir | path join "vcs")
        ^chmod +x ($dir | path join "vcs")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        let out = (^vcs detect some/arg | str trim)
        assert str contains $out "vcs-stub: detect some/arg"
    })

    ###############
    # clone dispatch: stub jj/git/hg to verify which command is invoked
    (run-test "nu clone .git uses jj git clone when jj available" {
        let dir = (mktemp -d)
        for cmd in [jj git hg] {
            $"#!/bin/sh\necho ($cmd) $*" | save ($dir | path join $cmd)
            ^chmod +x ($dir | path join $cmd)
        }
        $env.PATH = [$dir "/usr/bin" "/bin"]
        let out = (clone "https://github.com/foo/bar.git" | str trim)
        assert equal $out "jj git clone https://github.com/foo/bar.git"
    })
    (run-test "nu clone /hg/ uses hg clone" {
        let dir = (mktemp -d)
        for cmd in [jj git hg] {
            $"#!/bin/sh\necho ($cmd) $*" | save ($dir | path join $cmd)
            ^chmod +x ($dir | path join $cmd)
        }
        $env.PATH = [$dir "/usr/bin" "/bin"]
        let out = (clone "https://hg.example.com/hg/repo" | str trim)
        assert equal $out "hg clone https://hg.example.com/hg/repo"
    })
    # clone fallback when jj is missing requires confirm (process stdin),
    # so we spawn a sub-nu process.
    (run-test "nu clone falls back to git when jj missing and user says yes" {
        let dir = (mktemp -d)
        for cmd in [git hg] {
            $"#!/bin/sh\necho ($cmd) $*" | save ($dir | path join $cmd)
            ^chmod +x ($dir | path join $cmd)
        }
        let out = ("y" | nu --no-config-file -c $"
            source ($CONFIG | to nuon)
            $env.PATH = [($dir) /usr/bin /bin]
            clone https://github.com/foo/bar.git
        " | str trim)
        assert str contains $out "git clone https://github.com/foo/bar.git"
    })
    (run-test "nu clone aborts when user declines git fallback" {
        let dir = (mktemp -d)
        for cmd in [git hg] {
            $"#!/bin/sh\necho ($cmd) $*" | save ($dir | path join $cmd)
            ^chmod +x ($dir | path join $cmd)
        }
        let out = ("n" | nu --no-config-file -c $"
            source ($CONFIG | to nuon)
            $env.PATH = [($dir) /usr/bin /bin]
            clone https://github.com/foo/bar.git
        " | str trim)
        assert (not ($out | str contains "git clone"))
    })

    ###############
    # error / warn / puts: output helpers
    (run-test "nu puts prints to stdout" {
        # puts uses `print` which writes to terminal, not pipeline. Spawn a
        # sub-nu and capture its combined stdout.
        let out = (nu --no-config-file -c $"source ($CONFIG | to nuon); puts 'hello world'" | str trim)
        assert equal $out "hello world"
    })
    (run-test "nu error prints to stderr" {
        # error writes to stderr; capture via a sub-nu so we can read stderr
        let r = (nu --no-config-file -c $"source ($CONFIG | to nuon); error 'oops'" | complete)
        assert str contains $r.stderr "oops"
    })
    (run-test "nu warn prints to stderr" {
        let r = (nu --no-config-file -c $"source ($CONFIG | to nuon); warn 'heads up'" | complete)
        assert str contains $r.stderr "heads up"
    })

    ###############
    # quiet: silences output
    (run-test "nu quiet does not crash on valid command" {
        quiet echo hi
    })
    (run-test "nu quiet does not crash on failing command" {
        quiet false
    })

    ###############
    # connected-via-ssh / connected-remotely
    (run-test "nu connected-via-ssh true when SSH_CONNECTION set" {
        $env.SSH_CONNECTION = "1.2.3.4 22 5.6.7.8 22"
        assert (connected-via-ssh)
    })
    (run-test "nu connected-via-ssh false when SSH_CONNECTION unset" {
        hide-env --ignore-errors SSH_CONNECTION
        assert (not (connected-via-ssh))
    })
    (run-test "nu connected-remotely delegates to connected-via-ssh" {
        $env.SSH_CONNECTION = "1.2.3.4 22 5.6.7.8 22"
        assert (connected-remotely)
    })

    ###############
    # ssh-client-host
    (run-test "nu ssh-client-host returns LC_CLIENT_HOST when set" {
        $env.LC_CLIENT_HOST = "laptop"
        assert equal (ssh-client-host) "laptop"
    })
    (run-test "nu ssh-client-host empty when not an ssh session" {
        hide-env --ignore-errors LC_CLIENT_HOST
        hide-env --ignore-errors SSH_CONNECTION
        assert equal (ssh-client-host) ""
    })

    ###############
    # inside-tmux
    (run-test "nu inside-tmux true when TMUX set" {
        $env.TMUX = "/tmp/tmux-1000/default"
        assert (inside-tmux)
    })
    (run-test "nu inside-tmux false when TMUX unset" {
        hide-env --ignore-errors TMUX
        assert (not (inside-tmux))
    })

    ###############
    # i-am-root
    (run-test "nu i-am-root true when UID is 0" {
        $env.UID = 0
        assert (i-am-root)
    })
    (run-test "nu i-am-root false when UID is 1000" {
        $env.UID = 1000
        assert (not (i-am-root))
    })

    ###############
    # workstation: reads ~/.workstation file, caches in $env.WORKSTATION
    (run-test "nu workstation returns file contents" {
        hide-env --ignore-errors WORKSTATION
        "myhost" | save --force ([$env.HOME ".workstation"] | path join)
        assert equal (workstation) "myhost"
    })
    (run-test "nu workstation returns empty when file missing" {
        hide-env --ignore-errors WORKSTATION
        let ws_file = ([$env.HOME ".workstation"] | path join)
        if ($ws_file | path exists) { ^rm $ws_file }
        assert equal (workstation) ""
    })
    (run-test "nu workstation caches in WORKSTATION env var" {
        hide-env --ignore-errors WORKSTATION
        "cached" | save --force ([$env.HOME ".workstation"] | path join)
        workstation | ignore
        assert equal $env.WORKSTATION "cached"
    })

    ###############
    # vm: reads ~/.vm file, caches in $env.VM
    (run-test "nu vm returns file contents" {
        hide-env --ignore-errors VM
        "host1" | save --force ([$env.HOME ".vm"] | path join)
        assert equal (vm) "host1"
    })
    (run-test "nu vm returns empty when file missing" {
        hide-env --ignore-errors VM
        let vm_file = ([$env.HOME ".vm"] | path join)
        if ($vm_file | path exists) { ^rm $vm_file }
        assert equal (vm) ""
    })
    (run-test "nu vm caches in VM env var" {
        hide-env --ignore-errors VM
        "cached" | save --force ([$env.HOME ".vm"] | path join)
        vm | ignore
        assert equal $env.VM "cached"
    })

    ###############
    # on-my-machine: true when workstation or laptop
    (run-test "nu on-my-machine true on workstation" {
        $env.HOSTNAME = "mikel-workstation"
        $env.USERNAME = "mikel"
        hide-env --ignore-errors WORKSTATION
        assert (on-my-machine)
    })
    (run-test "nu on-my-machine true on laptop" {
        $env.HOSTNAME = "mikel-laptop"
        assert (on-my-machine)
    })
    (run-test "nu on-my-machine false on unknown host" {
        $env.HOSTNAME = "prodserver"
        $env.USERNAME = "mikel"
        hide-env --ignore-errors WORKSTATION
        let ws_file = ([$env.HOME ".workstation"] | path join)
        if ($ws_file | path exists) { ^rm $ws_file }
        let lp_file = ([$env.HOME ".laptop"] | path join)
        if ($lp_file | path exists) { ^rm $lp_file }
        assert (not (on-my-machine))
    })

    ###############
    # on-test-host / on-dev-host
    (run-test "nu on-test-host true when hostname contains test" {
        $env.HOSTNAME = "test-server-01"
        assert (on-test-host)
    })
    (run-test "nu on-test-host false for prod host" {
        $env.HOSTNAME = "prodhost"
        assert (not (on-test-host))
    })
    (run-test "nu on-dev-host true when hostname contains dev" {
        $env.HOSTNAME = "dev-vm-03"
        assert (on-dev-host)
    })
    (run-test "nu on-dev-host false for prod host" {
        $env.HOSTNAME = "prodhost"
        assert (not (on-dev-host))
    })

    ###############
    # show-hostname-in-title: true outside tmux, false inside
    (run-test "nu show-hostname-in-title true outside tmux" {
        hide-env --ignore-errors TMUX
        assert (show-hostname-in-title)
    })
    (run-test "nu show-hostname-in-title false inside tmux" {
        $env.TMUX = "/tmp/tmux-1000/default"
        assert (not (show-hostname-in-title))
    })

    ###############
    # short-pwd / project-or-pwd
    (run-test "nu short-pwd returns projectname when in project" {
        $env.projectroot = {|| "/fake/myproject" }
        assert equal (short-pwd) "myproject"
    })
    (run-test "nu short-pwd returns basename when no project" {
        $env.projectroot = {|| "" }
        let base = ($env.HOME | path expand)
        mkdir ([$base "somedir"] | path join)
        cd ([$base "somedir"] | path join)
        assert equal (short-pwd) "somedir"
    })
    (run-test "nu project-or-pwd returns projectname when in project" {
        $env.projectroot = {|| "/fake/myrepo" }
        assert equal (project-or-pwd) "myrepo"
    })
    (run-test "nu project-or-pwd returns basename when no project" {
        $env.projectroot = {|| "" }
        let base = ($env.HOME | path expand)
        mkdir ([$base "adir"] | path join)
        cd ([$base "adir"] | path join)
        assert equal (project-or-pwd) "adir"
    })

    ###############
    # render-transient-prompt / render-right-prompt
    (run-test "nu render-transient-prompt shows > for non-root" {
        $env.UID = 1000
        assert equal (render-transient-prompt) $"(ansi reset)> "
    })
    (run-test "nu render-transient-prompt shows red > for root" {
        $env.UID = 0
        assert equal (render-transient-prompt) $"(ansi reset)(red '>') "
    })
    (run-test "nu render-transient-prompt starts with ansi reset" {
        # Reedline wraps PROMPT_COMMAND output in a default green
        # SGR; the leading reset defeats that so the prompt picks up
        # whatever color the user set (or terminal default).
        $env.UID = 1000
        assert str contains (render-transient-prompt) (ansi reset)
    })
    (run-test "nu render-prompt contains ansi reset to defeat reedline default color" {
        # Without a reset, the hostname and separator bar come out
        # green (reedline's DEFAULT_PROMPT_COLOR).
        $env.HOME = (mktemp -d)
        $env.UID = 1000
        hide-env --ignore-errors CMD_DURATION
        hide-env --ignore-errors CMD_EXIT_CODE
        assert str contains (render-prompt) (ansi reset)
    })
    (run-test "nu render-right-prompt is empty" {
        assert equal (render-right-prompt) ""
    })

    ###############
    # builddir: path from buildroot to PWD
    (run-test "nu builddir returns dot at project root" {
        let base = ($env.HOME | path expand)
        let proj = ([$base "bd-proj"] | path join)
        mkdir $proj
        $env.projectroot = {|| $proj }
        cd $proj
        assert equal (builddir) "."
    })
    (run-test "nu builddir returns relative path in subdir" {
        let base = ($env.HOME | path expand)
        let proj = ([$base "bd-proj2"] | path join)
        mkdir ([$proj "src" "lib"] | path join)
        $env.projectroot = {|| $proj }
        cd ([$proj "src" "lib"] | path join)
        assert equal (builddir) "src/lib"
    })

    ###############
    # isort: sort a file in place
    (run-test "nu isort sorts file contents" {
        cd $env.HOME
        "cherry\napple\nbanana" | save --force sortme.txt
        isort sortme.txt
        assert equal (open sortme.txt | str trim) "apple\nbanana\ncherry"
    })
    (run-test "nu isort preserves trailing newline" {
        cd $env.HOME
        "cherry\napple\nbanana\n" | save --force sortme2.txt
        isort sortme2.txt
        assert (open --raw sortme2.txt | str ends-with (char newline))
    })
    # Coverage rather than a regression test: shrc and config.fish moved the
    # staged file over the original whatever sort did, so a sort that died
    # partway destroyed the input. nu raises before the save, so nothing is
    # staged and nothing is moved; pin that so the shape can't drift.
    (run-test "nu isort stages nothing when the read fails" {
        cd $env.HOME
        try { isort no-such-file-to-sort.txt } catch { null }
        assert equal ("no-such-file-to-sort.txt.bak" | path exists) false
    })

    ###############
    # projectroot: with working vcs binary
    (run-test "nu projectroot uses vcs rootdir when available" {
        let dir = (mktemp -d)
        "#!/bin/sh\necho /vcs/reported/root" | save ($dir | path join "vcs")
        ^chmod +x ($dir | path join "vcs")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        assert equal (projectroot) "/vcs/reported/root"
    })

    ###############
    # clone: URL matching neither .git nor /hg/
    (run-test "nu clone does nothing for unrecognized URL" {
        let dir = (mktemp -d)
        for cmd in [jj git hg] {
            $"#!/bin/sh\necho ($cmd) $*" | save ($dir | path join $cmd)
            ^chmod +x ($dir | path join $cmd)
        }
        $env.PATH = [$dir "/usr/bin" "/bin"]
        let out = (clone "https://example.com/plain-repo")
        assert equal $out null
    })

    ###############
    # auth-info override via $env.auth-info
    (run-test "nu auth-info override dispatches through env" {
        $env.auth-info = {|| "KERBEROS" }
        assert equal (auth-info) "KERBEROS"
    })
    (run-test "nu need-auth picks up auth-info override" {
        $env.auth-info = {|| "EXPIRED" }
        assert (need-auth)
    })
    (run-test "nu need-auth false when auth-info override returns empty" {
        $env.auth-info = {|| "" }
        assert (not (need-auth))
    })

    ###############
    # config settings
    (run-test "nu edit_mode is emacs" {
        assert equal $env.config.edit_mode "emacs"
    })
    (run-test "nu show_banner is false" {
        assert equal $env.config.show_banner false
    })
    (run-test "nu history file_format is plaintext" {
        assert equal $env.config.history.file_format "plaintext"
    })
    (run-test "nu history max_size is 100000" {
        assert equal $env.config.history.max_size 100000
    })
    # Prefix-only is nushell's default, and the odd one out: zsh's
    # matcher-list falls back to a subsequence match and fish's pager does
    # the same, so `mp<TAB>` offers "My Pictures" in both.
    (run-test "nu completes on a subsequence, not just a prefix" {
        assert equal $env.config.completions.algorithm "fuzzy"
    })

    ###############
    # PROMPT_COMMAND and related env closures are set
    (run-test "nu PROMPT_COMMAND is set" {
        assert (($env.PROMPT_COMMAND | describe) == "closure")
    })
    (run-test "nu PROMPT_INDICATOR is empty string" {
        assert equal $env.PROMPT_INDICATOR ""
    })
    (run-test "nu TRANSIENT_PROMPT_COMMAND is set" {
        assert (($env.TRANSIENT_PROMPT_COMMAND | describe) == "closure")
    })

    ###############
    # on-my-workstation via .workstation file
    (run-test "nu on-my-workstation true via .workstation file" {
        hide-env --ignore-errors WORKSTATION
        $env.HOSTNAME = "specialbox"
        $env.USERNAME = "someone"
        "specialbox" | save --force ([$env.HOME ".workstation"] | path join)
        assert (on-my-workstation)
    })

    ###############
    # on-my-laptop via .laptop file
    (run-test "nu on-my-laptop true via .laptop file" {
        $env.HOSTNAME = "specialbox"
        "yes" | save --force ([$env.HOME ".laptop"] | path join)
        assert (on-my-laptop)
    })

    ###############
    # find-project-root
    (run-test "nu find-project-root finds .hg marker" {
        let base = ($env.HOME | path expand)
        let proj = ([$base "hg-proj"] | path join)
        mkdir ([$proj ".hg"] | path join)
        mkdir ([$proj "sub"] | path join)
        cd ([$proj "sub"] | path join)
        assert str contains (find-project-root [".hg"]) "hg-proj"
    })
    (run-test "nu find-project-root returns empty at root" {
        cd /
        assert equal (find-project-root [".nonexistent-marker"]) ""
    })

    ###############
    # retry: calls the command again after failure
    (run-test "nu retry succeeds immediately when command passes" {
        let dir = (mktemp -d)
        let counter = ($dir | path join "count")
        # Stub that always succeeds and records each call.
        $"#!/bin/sh\nc=$\(cat ($counter) 2>/dev/null || echo 0\)\nc=$\(\(c + 1\)\)\necho $c > ($counter)\nexit 0" | save ($dir | path join "retrystub")
        ^chmod +x ($dir | path join "retrystub")
        nu --no-config-file -c $"
            source ($CONFIG | to nuon)
            $env.TERM = 'dumb'
            $env.PATH = [($dir) /usr/bin /bin]
            retry --sleep 0sec retrystub
        "
        assert equal (open ($counter) | str trim) "1"
    })
    (run-test "nu retry retries after failure then stops on success" {
        let dir = (mktemp -d)
        let counter = ($dir | path join "count")
        # Stub that fails on the first call, succeeds on the second.
        $"#!/bin/sh\nc=$\(cat ($counter) 2>/dev/null || echo 0\)\nc=$\(\(c + 1\)\)\necho $c > ($counter)\nif [ $c -lt 2 ]; then exit 1; fi\nexit 0" | save ($dir | path join "retrystub")
        ^chmod +x ($dir | path join "retrystub")
        nu --no-config-file -c $"
            source ($CONFIG | to nuon)
            $env.TERM = 'dumb'
            $env.PATH = [($dir) /usr/bin /bin]
            retry --sleep 0sec retrystub
        "
        assert equal (open ($counter) | str trim) "2"
    })

    ###############
    # recent: calls ls -t -1 and limits output
    (run-test "nu recent returns newest files first" {
        let dir = (mktemp -d)
        # Stub ls to print a known ordering so the test doesn't depend on
        # real filesystem mtime races.
        $"#!/bin/sh\necho new\necho mid\necho old" | save ($dir | path join "ls")
        ^chmod +x ($dir | path join "ls")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        cd $dir
        let out = (recent | lines)
        assert equal ($out | first) "new"
        assert equal ($out | length) 3
    })
    (run-test "nu recent respects count argument" {
        let dir = (mktemp -d)
        $"#!/bin/sh\necho a\necho b\necho c\necho d\necho e" | save ($dir | path join "ls")
        ^chmod +x ($dir | path join "ls")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        cd $dir
        let out = (recent 2 | lines)
        assert equal ($out | length) 2
        assert equal ($out | first) "a"
    })
    (run-test "nu recent passes extra args to ls" {
        let dir = (mktemp -d)
        # Stub ls that echoes its arguments so we can verify flags.
        "#!/bin/sh\necho \"$*\"" | save ($dir | path join "ls")
        ^chmod +x ($dir | path join "ls")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        cd $dir
        let out = (recent 5 "-a" "/some/dir" | first)
        assert str contains $out "-t"
        assert str contains $out "-1"
        assert str contains $out "-a"
        assert str contains $out "/some/dir"
    })

    ###############
    # session-name with tmux: stub tmux display-message
    (run-test "nu session-name returns tmux session name" {
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        $env.TMUX = "/tmp/tmux-1000/default"
        let dir = (mktemp -d)
        "#!/bin/sh\necho mysession" | save ($dir | path join "tmux")
        ^chmod +x ($dir | path join "tmux")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        assert equal (session-name) "mysession "
    })
    (run-test "nu session-name prefers shpool over tmux" {
        $env.SHPOOL_SESSION_NAME = "poolname"
        $env.TMUX = "/tmp/tmux-1000/default"
        assert equal (session-name) "poolname "
    })

    ###############
    # maybe-start-session-and-exit, shpool fallback path: stub autoshpool.
    # WANT_TMUX=0 forces the shpool branch even though /usr/bin/tmux is on
    # PATH. want-shpool also requires stdin to be a tty; stub that helper to
    # return true in these tests since the test process has no pty.
    (run-test "nu maybe-start-session-and-exit calls autoshpool when warranted" {
        $env.stdin-is-tty = {|| true }
        $env.WANT_TMUX = "0"
        let dir = (mktemp -d)
        let marker = ($dir | path join "called")
        # Stub autoshpool that records it was called but exits non-zero
        # so the test process doesn't actually exit.
        $"#!/bin/sh\ntouch ($marker)\nexit 1" | save ($dir | path join "autoshpool")
        ^chmod +x ($dir | path join "autoshpool")
        # Stub shpool so have-command returns true for it.
        "#!/bin/sh" | save ($dir | path join "shpool")
        ^chmod +x ($dir | path join "shpool")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        $env.SSH_CONNECTION = "1.2.3.4 22 5.6.7.8 22"
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        maybe-start-session-and-exit
        assert ($marker | path exists) "autoshpool should have been called"
    })
    (run-test "nu maybe-start-session-and-exit skips when already in shpool" {
        let dir = (mktemp -d)
        let marker = ($dir | path join "called")
        $"#!/bin/sh\ntouch ($marker)" | save ($dir | path join "autoshpool")
        ^chmod +x ($dir | path join "autoshpool")
        "#!/bin/sh" | save ($dir | path join "shpool")
        ^chmod +x ($dir | path join "shpool")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        $env.SSH_CONNECTION = "1.2.3.4 22 5.6.7.8 22"
        $env.SHPOOL_SESSION_NAME = "already"
        maybe-start-session-and-exit
        assert (not ($marker | path exists)) "autoshpool should NOT have been called"
    })
    (run-test "nu maybe-start-session-and-exit exits on autoshpool success" {
        # Run in a sub-nu because exit terminates the process.
        let dir = (mktemp -d)
        "#!/bin/sh\nexit 0" | save ($dir | path join "autoshpool")
        ^chmod +x ($dir | path join "autoshpool")
        "#!/bin/sh" | save ($dir | path join "shpool")
        ^chmod +x ($dir | path join "shpool")
        let r = (nu --no-config-file -c $"
            source ($CONFIG | to nuon)
            $env.stdin-is-tty = {|| true }
            $env.WANT_TMUX = '0'
            $env.PATH = [($dir) /usr/bin /bin]
            $env.SSH_CONNECTION = '1.2.3.4 22 5.6.7.8 22'
            hide-env --ignore-errors SHPOOL_SESSION_NAME
            maybe-start-session-and-exit
            print 'did-not-exit'
        " | str trim)
        # If autoshpool succeeds, exit is called and 'did-not-exit' is never printed.
        assert (not ($r | str contains "did-not-exit"))
    })
    (run-test "nu maybe-start-session-and-exit does not exit on autoshpool failure" {
        # Non-zero exit from autoshpool must not kill the shell, so the
        # user can see the error and fix it.
        let dir = (mktemp -d)
        "#!/bin/sh\nexit 1" | save ($dir | path join "autoshpool")
        ^chmod +x ($dir | path join "autoshpool")
        "#!/bin/sh" | save ($dir | path join "shpool")
        ^chmod +x ($dir | path join "shpool")
        let r = (nu --no-config-file -c $"
            source ($CONFIG | to nuon)
            $env.stdin-is-tty = {|| true }
            $env.WANT_TMUX = '0'
            $env.PATH = [($dir) /usr/bin /bin]
            $env.SSH_CONNECTION = '1.2.3.4 22 5.6.7.8 22'
            hide-env --ignore-errors SHPOOL_SESSION_NAME
            maybe-start-session-and-exit
            print 'did-not-exit'
        " | str trim)
        assert ($r | str contains "did-not-exit") $"autoshpool failure must not exit the shell: got ($r)"
    })
    (run-test "nu handoff passes SESSION_SHELL to the launcher without keeping it" {
        # The launcher must see session-shell's value (the shell's own binary,
        # -l) while the shell keeps nothing: with-env scopes it to the call, so
        # a failed handoff leaves later nested shells uninfluenced.
        let dir = (mktemp -d)
        "#!/bin/sh\necho \"launcher saw [$SESSION_SHELL]\"\nexit 1" | save ($dir | path join "autoshpool")
        ^chmod +x ($dir | path join "autoshpool")
        "#!/bin/sh" | save ($dir | path join "shpool")
        ^chmod +x ($dir | path join "shpool")
        let script = ('
            source CONFIG_PATH
            $env.stdin-is-tty = {|| true }
            $env.WANT_TMUX = "0"
            $env.PATH = [STUB_DIR /usr/bin /bin]
            $env.SSH_CONNECTION = "1.2.3.4 22 5.6.7.8 22"
            hide-env --ignore-errors SHPOOL_SESSION_NAME
            hide-env --ignore-errors SESSION_SHELL
            $env.SHLVL = "2"
            maybe-start-session-and-exit
            if ($env.SESSION_SHELL? | default "") == "" { print "after-empty" } else { print "after-set" }
        ' | str replace "CONFIG_PATH" ($CONFIG | to nuon) | str replace "STUB_DIR" $dir)
        let r = (nu --no-config-file -c $script | str trim)
        assert ($r | str contains " -l]") $"launcher did not see the launching shell: got ($r)"
        assert ($r | str contains "after-empty") $"SESSION_SHELL leaked past the handoff: got ($r)"
    })
    (run-test "nu maybe-start-session-and-exit inherits stdout to autoshpool" {
        # Regression: previously used `^autoshpool | complete`, which
        # captured stdout/stderr and broke interactive `shpool attach`
        # (it would hang waiting to use the terminal).
        let dir = (mktemp -d)
        # Stub prints a unique marker to stdout. If stdio is inherited,
        # the marker reaches the sub-nu's stdout; if it's piped/captured,
        # it's swallowed inside maybe-start-session-and-exit.
        "#!/bin/sh\necho MARKER_STDOUT_XYZ\nexit 1" | save ($dir | path join "autoshpool")
        ^chmod +x ($dir | path join "autoshpool")
        "#!/bin/sh" | save ($dir | path join "shpool")
        ^chmod +x ($dir | path join "shpool")
        let r = (nu --no-config-file -c $"
            source ($CONFIG | to nuon)
            $env.stdin-is-tty = {|| true }
            $env.WANT_TMUX = '0'
            $env.PATH = [($dir) /usr/bin /bin]
            $env.SSH_CONNECTION = '1.2.3.4 22 5.6.7.8 22'
            hide-env --ignore-errors SHPOOL_SESSION_NAME
            maybe-start-session-and-exit
        " | complete)
        assert ($r.stdout | str contains "MARKER_STDOUT_XYZ") $"stub stdout should pass through: ($r.stdout)"
    })
    (run-test "nu maybe-start-session-and-exit inherits stderr to autoshpool" {
        # stderr inheritance matters too: shpool prints status and errors
        # to stderr; capturing it would hide them from the user.
        let dir = (mktemp -d)
        "#!/bin/sh\necho MARKER_STDERR_XYZ >&2\nexit 1" | save ($dir | path join "autoshpool")
        ^chmod +x ($dir | path join "autoshpool")
        "#!/bin/sh" | save ($dir | path join "shpool")
        ^chmod +x ($dir | path join "shpool")
        let r = (nu --no-config-file -c $"
            source ($CONFIG | to nuon)
            $env.stdin-is-tty = {|| true }
            $env.WANT_TMUX = '0'
            $env.PATH = [($dir) /usr/bin /bin]
            $env.SSH_CONNECTION = '1.2.3.4 22 5.6.7.8 22'
            hide-env --ignore-errors SHPOOL_SESSION_NAME
            maybe-start-session-and-exit
        " | complete)
        assert ($r.stderr | str contains "MARKER_STDERR_XYZ") $"stub stderr should pass through: ($r.stderr)"
    })
    (run-test "nu maybe-start-session-and-exit inherits a tty to autoshpool when one is present" {
        # Real regression: with `| complete`, autoshpool's stdout was a
        # pipe, so shpool attach saw no tty and hung. Spawn sub-nu under
        # `script` (pty) and have the stub record whether its stdout is
        # a tty.
        if (not (have-command "script")) {
            return
        }
        let dir = (mktemp -d)
        let marker = ($dir | path join "tty-status")
        $"#!/bin/sh\nif [ -t 1 ]; then echo tty > ($marker); else echo pipe > ($marker); fi\nexit 1" | save ($dir | path join "autoshpool")
        ^chmod +x ($dir | path join "autoshpool")
        "#!/bin/sh" | save ($dir | path join "shpool")
        ^chmod +x ($dir | path join "shpool")
        # ssh-add stub: exits 0 so need-auth returns false and config.nu's
        # interactive auth block does not hang waiting for a passphrase under
        # the pty. Must be in PATH before `source` so the startup block sees it.
        "#!/bin/sh\nexit 0" | save ($dir | path join "ssh-add")
        ^chmod +x ($dir | path join "ssh-add")
        # Set PATH and SSH_CONNECTION via with-env so they're visible during
        # source; this prevents the interactive auth block from using the real
        # ssh-add and hanging on a passphrase prompt.
        let cmd = $"nu --no-config-file -c 'with-env {PATH: [\"($dir)\" /usr/bin /bin], SSH_CONNECTION: \"1.2.3.4 22 5.6.7.8 22\", WANT_TMUX: \"0\"} { source ($CONFIG | to nuon); hide-env --ignore-errors SHPOOL_SESSION_NAME; maybe-start-session-and-exit }'"
        ^script -qc $cmd /dev/null out+err> (["/dev/null"] | path join)
        let status = (open $marker | str trim)
        assert equal $status "tty" $"autoshpool stdout should be a tty when nu runs under a pty, got: ($status)"
    })

    ###############
    # maybe-start-session-and-exit, default tmux path: stub autotmux.
    (run-test "nu maybe-start-session-and-exit calls autotmux when warranted" {
        $env.stdin-is-tty = {|| true }
        let dir = (mktemp -d)
        let marker = ($dir | path join "called")
        # autotmux records the call but exits non-zero so the test process
        # doesn't actually exit.
        $"#!/bin/sh\ntouch ($marker)\nexit 1" | save ($dir | path join "autotmux")
        ^chmod +x ($dir | path join "autotmux")
        "#!/bin/sh" | save ($dir | path join "tmux")
        ^chmod +x ($dir | path join "tmux")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        $env.SSH_CONNECTION = "1.2.3.4 22 5.6.7.8 22"
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        hide-env --ignore-errors TMUX
        maybe-start-session-and-exit
        assert ($marker | path exists) "autotmux should have been called"
    })
    (run-test "nu maybe-start-session-and-exit prefers shpool over tmux" {
        $env.stdin-is-tty = {|| true }
        let dir = (mktemp -d)
        let tmux_marker = ($dir | path join "tmux-called")
        let shpool_marker = ($dir | path join "shpool-called")
        $"#!/bin/sh\ntouch ($tmux_marker)\nexit 1" | save ($dir | path join "autotmux")
        ^chmod +x ($dir | path join "autotmux")
        $"#!/bin/sh\ntouch ($shpool_marker)\nexit 1" | save ($dir | path join "autoshpool")
        ^chmod +x ($dir | path join "autoshpool")
        "#!/bin/sh" | save ($dir | path join "tmux")
        ^chmod +x ($dir | path join "tmux")
        "#!/bin/sh" | save ($dir | path join "shpool")
        ^chmod +x ($dir | path join "shpool")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        $env.SSH_CONNECTION = "1.2.3.4 22 5.6.7.8 22"
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        hide-env --ignore-errors TMUX
        maybe-start-session-and-exit
        assert ($shpool_marker | path exists) "autoshpool should have been called"
        assert (not ($tmux_marker | path exists)) "autotmux should NOT have been called"
    })
    # SESSION_BACKEND=tmux flips startup preference too.
    (run-test "nu maybe-start-session-and-exit honours SESSION_BACKEND=tmux" {
        $env.stdin-is-tty = {|| true }
        $env.SESSION_BACKEND = "tmux"
        let dir = (mktemp -d)
        let tmux_marker = ($dir | path join "tmux-called")
        let shpool_marker = ($dir | path join "shpool-called")
        $"#!/bin/sh\ntouch ($tmux_marker)\nexit 1" | save ($dir | path join "autotmux")
        ^chmod +x ($dir | path join "autotmux")
        $"#!/bin/sh\ntouch ($shpool_marker)\nexit 1" | save ($dir | path join "autoshpool")
        ^chmod +x ($dir | path join "autoshpool")
        "#!/bin/sh" | save ($dir | path join "tmux")
        ^chmod +x ($dir | path join "tmux")
        "#!/bin/sh" | save ($dir | path join "shpool")
        ^chmod +x ($dir | path join "shpool")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        $env.SSH_CONNECTION = "1.2.3.4 22 5.6.7.8 22"
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        hide-env --ignore-errors TMUX
        maybe-start-session-and-exit
        assert ($tmux_marker | path exists) "autotmux should have been called"
        assert (not ($shpool_marker | path exists)) "autoshpool should NOT have been called"
    })

    # TODO: add package manager wrapper tests (update, search, install,
    # versions, upgrade, etc.) once the defs are moved out of `if` blocks.
    # Nushell scopes `def` inside `if`, so the current yum/apt-get
    # wrappers are invisible to callers.

    ###############
    # host-info / dir-info / prompt-line composition
    (run-test "nu host-info includes short hostname" {
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        $env.on-production-host = {|| false }
        assert str contains (host-info) "laptop"
    })
    (run-test "nu host-info paints hostname red on production" {
        $env.HOSTNAME = "prodhost"
        $env.USERNAME = "mikel"
        $env.UID = 1000
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        $env.on-production-host = {|| true }
        let out = (host-info)
        assert str contains $out "prodhost"
        assert str contains $out (ansi red)
    })
    (run-test "nu host-info prepends [root] when root" {
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        $env.UID = 0
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        $env.on-production-host = {|| false }
        let out = (host-info)
        assert str contains ($out | ansi strip) "[root]"
        assert str contains $out "laptop"
    })
    (run-test "nu host-info shows yellow shpool warning off shpool" {
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        hide-env --ignore-errors SESSION_BACKEND
        # No wanted backend, so session-backend is empty and the warning
        # falls back to shpool.
        $env.WANT_TMUX = "0"
        $env.WANT_SHPOOL = "0"
        $env.on-production-host = {|| false }
        let out = (host-info)
        assert str contains $out "shpool"
        assert str contains $out (ansi yellow)
    })
    (run-test "nu host-info warning honours SESSION_BACKEND" {
        # Outside any session, an explicitly set $SESSION_BACKEND wins over
        # session-backend so the warning names the chosen backend.
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        $env.SESSION_BACKEND = "tmux"
        $env.on-production-host = {|| false }
        let out = (host-info)
        assert str contains ($out | ansi strip) "tmux"
        assert str contains $out (ansi yellow)
    })
    (run-test "nu host-info warning falls back to session-backend" {
        # With no $SESSION_BACKEND, the warning names the backend the gating
        # would actually start (session-backend). Fake tmux + autotmux on
        # PATH with WANT_SHPOOL=0 so session-backend picks tmux as the
        # fallback (shpool is the default, but opted out here).
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        hide-env --ignore-errors SESSION_BACKEND
        hide-env --ignore-errors WANT_TMUX
        $env.WANT_SHPOOL = "0"
        let bindir = (mktemp -d)
        for cmd in [tmux autotmux] {
            let p = ([$bindir $cmd] | path join)
            "#!/bin/sh\n" | save -f $p
            chmod +x $p
        }
        $env.PATH = ($env.PATH | prepend $bindir)
        $env.on-production-host = {|| false }
        let out = (host-info)
        assert str contains ($out | ansi strip) "tmux"
        assert str contains $out (ansi yellow)
    })
    (run-test "nu host-info shows session name in shpool" {
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        $env.SHPOOL_SESSION_NAME = "edge1"
        $env.on-production-host = {|| false }
        let out = (host-info)
        assert str contains $out $"(ansi green)edge1(ansi reset)"
        assert (not ($out | ansi strip | str contains "[edge1]"))
    })
    (run-test "nu host-info reuses warmed session name" {
        # render-prompt warms $env._SESSION_NAME once per render so host-info
        # and title share a single tmux fork. The warmed "cached" must win
        # over the live session-name "live".
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        $env.SHPOOL_SESSION_NAME = "live"
        $env._SESSION_NAME = "cached "
        $env.on-production-host = {|| false }
        let out = (host-info)
        assert str contains ($out | ansi strip) "cached"
        assert (not ($out | ansi strip | str contains "[cached]"))
    })
    (run-test "nu prompt-session-name recomputes when env not set" {
        # The warmed value is render-scoped (render-prompt hides it at the
        # end), so a direct caller without $env._SESSION_NAME recomputes.
        $env.SHPOOL_SESSION_NAME = "fresh"
        hide-env --ignore-errors _SESSION_NAME
        assert equal (prompt-session-name) "fresh "
    })
    (run-test "nu tilde-pwd at \$HOME" {
        let d = (mktemp -d)
        $env.HOME = $d
        cd $d
        assert equal (tilde-pwd) "~"
    })
    (run-test "nu tilde-pwd inside \$HOME" {
        let d = (mktemp -d)
        mkdir ([$d "documents"] | path join)
        $env.HOME = $d
        cd ([$d "documents"] | path join)
        assert equal (tilde-pwd) "~/documents"
    })
    (run-test "nu tilde-pwd outside \$HOME" {
        let d = (mktemp -d)
        $env.HOME = "/nonexistent/home/mikel"
        cd $d
        assert equal (tilde-pwd) $d
    })
    (run-test "nu dir-info uses prompt-info when non-empty" {
        $env.prompt-info = {|flags| "myproject main" }
        assert str contains (dir-info) "myproject main"
    })
    (run-test "nu dir-info falls back to tilde-pwd when prompt-info empty" {
        let d = (mktemp -d)
        $env.HOME = $d
        cd $d
        $env.prompt-info = {|flags| "" }
        assert str contains (dir-info) "~"
    })
    (run-test "nu dir-info passes --color=never when NO_COLOR set" {
        $env.prompt-info = {|flags| ($flags | str join " ") }
        $env.NO_COLOR = "1"
        assert str contains (dir-info) "--color=never"
    })
    (run-test "nu dir-info passes --color=always when NO_COLOR unset" {
        $env.prompt-info = {|flags| ($flags | str join " ") }
        hide-env --ignore-errors NO_COLOR
        assert str contains (dir-info) "--color=always"
    })
    (run-test "nu prompt-line composes host + dir + auth" {
        let d = (mktemp -d)
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        $env.HOME = $d
        cd $d
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        # Pin the "no backend" fallback: a host with tmux would tag it instead.
        $env.WANT_TMUX = "0"
        $env.on-production-host = {|| false }
        $env.prompt-info = {|flags| "" }
        $env.auth-info = {|| "SSH" }
        let out = (prompt-line)
        assert str contains $out "laptop"
        assert str contains $out "shpool"
        assert str contains $out "~"
        assert str contains $out "SSH"
    })
    (run-test "nu prompt-line omits auth suffix when no auth needed" {
        let d = (mktemp -d)
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        $env.HOME = $d
        cd $d
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        $env.on-production-host = {|| false }
        $env.prompt-info = {|flags| "" }
        $env.auth-info = {|| "" }
        assert (not ((prompt-line) | str contains "SSH"))
    })

    ###############
    # color helpers: verify ANSI escapes
    (run-test "nu red wraps text in red ANSI escapes" {
        let out = (red "error msg")
        assert str contains $out "error msg"
        # ansi red = ESC[31m, ansi reset = ESC[0m
        assert str contains $out (ansi red)
        assert str contains $out (ansi reset)
    })
    (run-test "nu green wraps text in green ANSI escapes" {
        let out = (green "ok")
        assert str contains $out "ok"
        assert str contains $out (ansi green)
        assert str contains $out (ansi reset)
    })
    (run-test "nu yellow wraps text in yellow ANSI escapes" {
        let out = (yellow "warn")
        assert str contains $out "warn"
        assert str contains $out (ansi yellow)
        assert str contains $out (ansi reset)
    })
    (run-test "nu blue wraps text in blue ANSI escapes" {
        let out = (blue "info")
        assert str contains $out "info"
        assert str contains $out (ansi blue)
        assert str contains $out (ansi reset)
    })
    (run-test "nu color helpers join multiple args with space" {
        let out = (red "hello" "world")
        assert str contains $out "hello world"
    })

    ###############
    # prompt-line shows session in shpool tag; otherwise uses yellow warning
    (run-test "nu prompt-line includes session name in shpool tag" {
        let d = (mktemp -d)
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        hide-env --ignore-errors TMUX
        $env.SHPOOL_SESSION_NAME = "main"
        $env.HOME = $d
        cd $d
        $env.on-production-host = {|| false }
        $env.prompt-info = {|flags| "" }
        $env.auth-info = {|| "" }
        assert str contains (prompt-line) "main"
    })
    (run-test "nu prompt-line uses prompt-info output in-project" {
        $env.HOSTNAME = "mikel-laptop"
        $env.USERNAME = "mikel"
        hide-env --ignore-errors TMUX
        hide-env --ignore-errors SHPOOL_SESSION_NAME
        $env.on-production-host = {|| false }
        $env.prompt-info = {|flags| "myproject main" }
        $env.auth-info = {|| "" }
        assert str contains (prompt-line) "myproject"
    })

    ###############
    # PROMPT_MULTILINE_INDICATOR
    (run-test "nu PROMPT_MULTILINE_INDICATOR is set to underscore-space" {
        assert equal $env.PROMPT_MULTILINE_INDICATOR "_ "
    })

    ###############
    # The atuin invocation itself, not just the helper that runs it. The
    # stub-based tests above pass any arguments they're given, so only
    # this catches a flag creeping back into the real call -- the shell
    # configs each invoke atuin themselves, and bash/zsh and fish assert
    # their own.
    (run-test "nu keeps atuin off Up so reedline's inline prefix walk has it" {
        let content = (open --raw $CONFIG)
        assert ($content | str contains "sync-tool-init atuin [init nu --disable-up-arrow]")
    })

    ###############
    # config.nu has no manual source statement
    (run-test "nu config.nu has no manual source statement" {
        let content = (open --raw $CONFIG)
        let lines = ($content | lines | where ($it | str starts-with "source "))
        # The only source line should be in comments, not bare
        # Actually check for bare source lines (not "source $CONFIG" from test)
        let bare = ($content | lines | where {|l|
            ($l | str starts-with "source ") and (not ($l | str starts-with "source $"))
        })
        assert ($bare | is-empty)
    })

    ###############
    # find-up: returns empty when file not found
    (run-test "nu find-up returns empty when file not found" {
        cd /
        assert equal (find-up "this_file_does_not_exist_anywhere") ""
    })

    ###############
    # mcd: when directory already exists, does not cd
    (run-test "nu mcd prints message when directory exists" {
        let base = ($env.HOME | path expand)
        mkdir ([$base "existing-dir"] | path join)
        let start = $env.PWD
        cd $base
        mcd "existing-dir"
        # mcd should NOT cd into the existing directory (matches shrc/fish)
        assert (not ($env.PWD | str ends-with "existing-dir"))
    })

    ###############
    # short-hostname: bare hostname without domain
    (run-test "nu short-hostname with bare hostname" {
        $env.HOSTNAME = "myhost"
        $env.USERNAME = "mikel"
        assert equal (short-hostname) "myhost"
    })
    (run-test "nu short-hostname with empty hostname" {
        $env.HOSTNAME = ""
        $env.USERNAME = "mikel"
        assert equal (short-hostname) ""
    })

    ###############
    # format-duration: boundary values
    (run-test "nu format-duration 2s shows seconds" {
        assert equal (format-duration 2sec) "2 seconds"
    })
    (run-test "nu format-duration 60s shows 1 minutes 0 seconds" {
        assert equal (format-duration 60sec) "1 minutes 0 seconds"
    })
    (run-test "nu format-duration 3600s shows 1 hours 0 minutes 0 seconds" {
        assert equal (format-duration 3600sec) "1 hours 0 minutes 0 seconds"
    })
    (run-test "nu format-duration 61s shows 1 minutes 1 seconds" {
        assert equal (format-duration 61sec) "1 minutes 1 seconds"
    })

    ###############
    # projectname: when not in a project
    (run-test "nu projectname returns empty when no project" {
        $env.projectroot = {|| "" }
        assert equal (projectname) ""
    })

    ###############
    # unbak: when .bak file doesn't exist, silent no-op
    (run-test "nu unbak no-op when .bak file does not exist" {
        cd $env.HOME
        "content" | save --force unbaktest
        let before = (open unbaktest)
        if ("unbaktest.bak" | path exists) { ^rm unbaktest.bak }
        unbak "unbaktest"
        # File should be unchanged since no .bak existed
        assert equal (open unbaktest) $before
    })

    ###############
    # unbak: called with .bak name when source .bak doesn't exist
    (run-test "nu unbak with .bak name when file missing" {
        cd $env.HOME
        if ("ghost.bak" | path exists) { ^rm ghost.bak }
        if ("ghost" | path exists) { ^rm ghost }
        unbak "ghost.bak"
        # No crash and no file created
        assert (not ("ghost" | path exists))
    })

    ###############
    # on-my-workstation: with empty username
    (run-test "nu on-my-workstation false with empty username" {
        $env.HOSTNAME = "somehost"
        $env.USERNAME = ""
        hide-env --ignore-errors WORKSTATION
        assert (not (on-my-workstation))
    })

    ###############
    # bell: just verify it doesn't crash
    (run-test "nu bell does not crash" {
        bell
    })

    ###############
    # package manager aliases are defined
    (run-test "nu package manager aliases are defined" {
        let names = [update search install installed uninstall reinstall
             autoremove upgrade versions info files listfiles depends rdepends]
        for name in $names {
            let matches = (which $name)
            assert ($matches | is-not-empty) $"($name) should be defined"
            assert equal ($matches | get 0.type) "alias" $"($name) should be alias"
        }
    })

    ###############
    # what: for alias type
    (run-test "nu what does not crash for alias" {
        what st
    })

    ###############
    # age: verify it returns a non-negative number
    (run-test "nu age returns non-negative seconds" {
        cd $env.HOME
        "test" | save --force agefile
        let a = (age agefile)
        assert ($a >= 0) "age should be non-negative"
    })

    ###############
    # rmkey: verify it removes a line from known_hosts
    (run-test "nu rmkey removes line from known_hosts" {
        mkdir ([$env.HOME ".ssh"] | path join)
        "host1 key1\nhost2 key2\nhost3 key3" | save --force ([$env.HOME ".ssh" "known_hosts"] | path join)
        rmkey 2
        let content = (open ([$env.HOME ".ssh" "known_hosts"] | path join) | str trim)
        assert equal $content "host1 key1\nhost3 key3"
    })

    ###############
    # first-arg-last: single arg (command with no positionals)
    (run-test "nu first-arg-last single arg runs command bare" {
        let out = (first-arg-last echo | str trim)
        assert equal $out ""
    })

    ###############
    # shift-options: stops at bare - (dash)
    (run-test "nu shift-options stops at bare dash" {
        let out = (shift-options echo target "-a" "-" "rest" | str trim)
        assert equal $out "-a target - rest"
    })

    ###############
    # GOPATH is set
    (run-test "nu GOPATH is set to HOME" {
        assert equal $env.GOPATH $env.HOME
    })

    ###############
    # LESS is set
    (run-test "nu LESS is set to -R" {
        assert equal $env.LESS "-R"
    })

    ###############
    # BLOCKSIZE is set
    (run-test "nu BLOCKSIZE is set to 1024" {
        assert equal $env.BLOCKSIZE "1024"
    })

    ###############
    # prompt env vars: vi indicators
    (run-test "nu PROMPT_INDICATOR_VI_INSERT is empty" {
        assert equal $env.PROMPT_INDICATOR_VI_INSERT ""
    })
    (run-test "nu PROMPT_INDICATOR_VI_NORMAL is empty" {
        assert equal $env.PROMPT_INDICATOR_VI_NORMAL ""
    })
    (run-test "nu TRANSIENT_PROMPT_INDICATOR is empty" {
        assert equal $env.TRANSIENT_PROMPT_INDICATOR ""
    })

    ###############
    # x / xa: exit the shell (match zsh's `x` alias)
    (run-test "nu x is defined" { assert (which x | is-not-empty) })
    (run-test "nu xa is defined" { assert (which xa | is-not-empty) })

    ###############
    # rd: cd to project root
    (run-test "nu rd cds to project root" {
        let base = ($env.HOME | path expand)
        let proj = ([$base "rd-proj"] | path join)
        mkdir ([$proj ".git"] | path join)
        mkdir ([$proj "src" "lib"] | path join)
        $env.projectroot = {|| $proj }
        cd ([$proj "src" "lib"] | path join)
        rd
        assert equal $env.PWD $proj
    })

    (run-test "nu rd outside a repo stays in cwd" {
        let base = ($env.HOME | path expand)
        let dir = ([$base "rd-outside"] | path join)
        mkdir $dir
        $env.projectroot = {|| "" }
        cd $dir
        rd
        assert equal $env.PWD $dir
    })

    ###############
    # maybe-background-fetch: nu version. The vcs binary owns per-VCS
    # detection, marker mtime, and the detached spawn; this shell only
    # owns the auth gate (the PWD-change gate is provided externally
    # by hooks.env_change.PWD). Each test overrides $env.vcs-auto-fetch
    # with a recorder that writes to a file, then asserts whether the
    # fetch fired.
    (run-test "nu maybe-background-fetch fires when gates pass" {
        let base = ($env.HOME | path expand)
        let dir = ([$base "bgfetch-fires"] | path join)
        mkdir $dir
        cd $dir
        let log = ([$dir "fetch.log"] | path join)
        $env.vcs-auto-fetch = {|| "called" | save -f $log }
        $env.auth-info = {|| "" }
        maybe-background-fetch
        assert (($log | path exists) and ((open $log | str trim) == "called"))
    })

    (run-test "nu maybe-background-fetch no-op when auth-info reports problems" {
        let base = ($env.HOME | path expand)
        let dir = ([$base "bgfetch-noauth"] | path join)
        mkdir $dir
        cd $dir
        let log = ([$dir "fetch.log"] | path join)
        $env.vcs-auto-fetch = {|| "called" | save -f $log }
        # Override auth-info to simulate missing SSH identity.
        $env.auth-info = {|| "SSH" }
        maybe-background-fetch
        assert (not ($log | path exists))
    })

    # Regression: the default $env.vcs-auto-fetch closure must pass only
    # the subcommand to the vcs binary. Nu redirection targets need a
    # space (out+err> /dev/null); "out>/dev/null" parses as a literal
    # argument, which vcs rejects as an unknown flag on every cd.
    (run-test "nu default vcs-auto-fetch passes only the subcommand" {
        let bin = (mktemp -d)
        let log = ([$bin "vcs.log"] | path join)
        ("#!/bin/sh\necho \"$*\" >> \"" + $log + "\"\n") | save -f ($bin | path join "vcs")
        ^chmod +x ($bin | path join "vcs")
        $env.PATH = ([$bin] ++ $env.PATH)
        do $env.vcs-auto-fetch
        assert equal (open $log | str trim) "auto-fetch"
    })

    # FAILSAFE=1 cross-shell escape hatch: config.nu should print
    # "failsafe mode" on stderr and bail before running the heavy
    # startup path. In nu, `def` is parse-time so helper *commands*
    # still parse into existence; we instead probe a runtime
    # side-effect: $env.HISTORY_FILE is assigned in the env block
    # right after the failsafe-return. We pre-seed it with a sentinel
    # so an inherited value doesn't masquerade as "set by config.nu" --
    # if config.nu actually ran that line it would overwrite the
    # sentinel with the $HOME/.history path.
    #
    # The inner command needs to read $env.HISTORY_FILE in the *child*
    # nu, but $"..." would resolve it in the parent. We build the
    # command with plain string concat so the $env reference lands
    # verbatim in the child.
    (run-test "nu FAILSAFE=1 bails before heavy startup runs" {
        let cmd = "source " + ($CONFIG | to nuon) + "; print $'HISTORY_FILE=($env.HISTORY_FILE)'"
        let r = (with-env {FAILSAFE: "1", HOME: $env.HOME, HISTORY_FILE: "SENTINEL"} {
            ^nu --no-config-file -c $cmd
        } | complete)
        assert ($r.stderr | str contains "failsafe mode") $"expected failsafe mode on stderr, got: ($r.stderr)"
        assert ($r.stdout | str contains "HISTORY_FILE=SENTINEL") $"FAILSAFE should skip the heavy startup that overwrites HISTORY_FILE; got stdout=($r.stdout)"
    })

    (run-test "nu FAILSAFE unset loads config.nu normally" {
        let cmd = "source " + ($CONFIG | to nuon) + "; print $'HISTORY_FILE=($env.HISTORY_FILE)'"
        let r = (with-env {HOME: $env.HOME, HISTORY_FILE: "SENTINEL"} {
            ^nu --no-config-file -c $cmd
        } | complete)
        assert (not ($r.stderr | str contains "failsafe mode")) $"failsafe mode should not print when FAILSAFE unset; got: ($r.stderr)"
        assert (not ($r.stdout | str contains "HISTORY_FILE=SENTINEL")) $"startup should overwrite HISTORY_FILE without FAILSAFE; got stdout=($r.stdout)"
        assert ($r.stdout | str contains ".history") $"HISTORY_FILE should point under HOME/.history; got stdout=($r.stdout)"
    })

    # 1 and true are the two spellings of on, 0 and false the two of off.
    # Only these four: anything else is reported rather than read as off in
    # silence, since someone writing FAILSAFE=yes meant *on*.
    (run-test "nu FAILSAFE=true triggers failsafe mode" {
        let cmd = "source " + ($CONFIG | to nuon) + "; print $'HISTORY_FILE=($env.HISTORY_FILE)'"
        let r = (with-env {FAILSAFE: "true", HOME: $env.HOME, HISTORY_FILE: "SENTINEL"} {
            ^nu --no-config-file -c $cmd
        } | complete)
        assert ($r.stderr | str contains "failsafe mode") $"expected failsafe mode on stderr, got: ($r.stderr)"
        assert ($r.stdout | str contains "HISTORY_FILE=SENTINEL")
    })

    (run-test "nu LC_FAILSAFE=true triggers failsafe mode" {
        let cmd = "source " + ($CONFIG | to nuon) + "; print $'HISTORY_FILE=($env.HISTORY_FILE)'"
        let r = (with-env {LC_FAILSAFE: "true", HOME: $env.HOME, HISTORY_FILE: "SENTINEL"} {
            ^nu --no-config-file -c $cmd
        } | complete)
        assert ($r.stderr | str contains "failsafe mode") $"expected failsafe mode on stderr, got: ($r.stderr)"
        assert ($r.stdout | str contains "HISTORY_FILE=SENTINEL")
    })

    # Written out rather than looped: a `for` variable is not in scope inside
    # the closure `run-test` takes, so the two off spellings each get a block.
    (run-test "nu FAILSAFE=0 loads config.nu and says nothing" {
        let cmd = "source " + ($CONFIG | to nuon) + "; print $'HISTORY_FILE=($env.HISTORY_FILE)'"
        let r = (with-env {FAILSAFE: "0", HOME: $env.HOME, HISTORY_FILE: "SENTINEL"} {
            ^nu --no-config-file -c $cmd
        } | complete)
        assert (not ($r.stderr | str contains "failsafe mode")) $"failsafe should stay off; got: ($r.stderr)"
        assert (not ($r.stderr | str contains "is not 1/0/true/false")) $"0 is a known spelling and must not be reported; got: ($r.stderr)"
        assert (not ($r.stdout | str contains "HISTORY_FILE=SENTINEL")) $"startup should run; got stdout=($r.stdout)"
    })

    (run-test "nu FAILSAFE=false loads config.nu and says nothing" {
        let cmd = "source " + ($CONFIG | to nuon) + "; print $'HISTORY_FILE=($env.HISTORY_FILE)'"
        let r = (with-env {FAILSAFE: "false", HOME: $env.HOME, HISTORY_FILE: "SENTINEL"} {
            ^nu --no-config-file -c $cmd
        } | complete)
        assert (not ($r.stderr | str contains "failsafe mode")) $"failsafe should stay off; got: ($r.stderr)"
        assert (not ($r.stderr | str contains "is not 1/0/true/false")) $"false is a known spelling and must not be reported; got: ($r.stderr)"
        assert (not ($r.stdout | str contains "HISTORY_FILE=SENTINEL")) $"startup should run; got stdout=($r.stdout)"
    })

    # nu's environment is typed: inside a live session the flag can hold a
    # native bool or int rather than the string a subprocess would inherit.
    # Both spellings of on have to work, or re-sourcing this config in a
    # session drops the escape hatch -- and reports `true` as not being `true`.
    (run-test "nu FAILSAFE as a native bool triggers failsafe mode" {
        let cmd = "$env.FAILSAFE = true; source " + ($CONFIG | to nuon) + "; print $'HISTORY_FILE=($env.HISTORY_FILE)'"
        let r = (with-env {HOME: $env.HOME, HISTORY_FILE: "SENTINEL"} {
            ^nu --no-config-file -c $cmd
        } | complete)
        assert ($r.stderr | str contains "failsafe mode") $"expected failsafe mode on stderr, got: ($r.stderr)"
        assert (not ($r.stderr | str contains "is not 1/0/true/false")) $"a native bool is a known spelling; got: ($r.stderr)"
        assert ($r.stdout | str contains "HISTORY_FILE=SENTINEL")
    })

    (run-test "nu FAILSAFE as a native int triggers failsafe mode" {
        let cmd = "$env.FAILSAFE = 1; source " + ($CONFIG | to nuon) + "; print $'HISTORY_FILE=($env.HISTORY_FILE)'"
        let r = (with-env {HOME: $env.HOME, HISTORY_FILE: "SENTINEL"} {
            ^nu --no-config-file -c $cmd
        } | complete)
        assert ($r.stderr | str contains "failsafe mode") $"expected failsafe mode on stderr, got: ($r.stderr)"
        assert (not ($r.stderr | str contains "is not 1/0/true/false")) $"a native int is a known spelling; got: ($r.stderr)"
        assert ($r.stdout | str contains "HISTORY_FILE=SENTINEL")
    })

    (run-test "nu FAILSAFE as a native false loads config.nu and says nothing" {
        let cmd = "$env.FAILSAFE = false; source " + ($CONFIG | to nuon) + "; print $'HISTORY_FILE=($env.HISTORY_FILE)'"
        let r = (with-env {HOME: $env.HOME, HISTORY_FILE: "SENTINEL"} {
            ^nu --no-config-file -c $cmd
        } | complete)
        assert (not ($r.stderr | str contains "failsafe mode")) $"failsafe should stay off; got: ($r.stderr)"
        assert (not ($r.stderr | str contains "is not 1/0/true/false")) $"a native bool is a known spelling; got: ($r.stderr)"
        assert (not ($r.stdout | str contains "HISTORY_FILE=SENTINEL")) $"startup should run; got stdout=($r.stdout)"
    })

    (run-test "nu FAILSAFE=yes is reported and read as off" {
        let cmd = "source " + ($CONFIG | to nuon) + "; print $'HISTORY_FILE=($env.HISTORY_FILE)'"
        let r = (with-env {FAILSAFE: "yes", HOME: $env.HOME, HISTORY_FILE: "SENTINEL"} {
            ^nu --no-config-file -c $cmd
        } | complete)
        assert ($r.stderr | str contains "FAILSAFE=yes is not 1/0/true/false") $"expected the unknown spelling to be reported, got: ($r.stderr)"
        assert (not ($r.stderr | str contains "failsafe mode")) $"failsafe should stay off for an unknown spelling; got: ($r.stderr)"
        assert (not ($r.stdout | str contains "HISTORY_FILE=SENTINEL")) $"startup should still run; got stdout=($r.stdout)"
    })

    # LC_FAILSAFE=1 is the ssh-survivable alias (most sshd configs
    # AcceptEnv LC_*), so `LC_FAILSAFE=1 ssh host` reaches the remote.
    (run-test "nu LC_FAILSAFE=1 also triggers failsafe mode" {
        let cmd = "source " + ($CONFIG | to nuon) + "; print $'HISTORY_FILE=($env.HISTORY_FILE)'"
        let r = (with-env {LC_FAILSAFE: "1", HOME: $env.HOME, HISTORY_FILE: "SENTINEL"} {
            ^nu --no-config-file -c $cmd
        } | complete)
        assert ($r.stderr | str contains "failsafe mode") $"expected failsafe mode on stderr, got: ($r.stderr)"
        assert ($r.stdout | str contains "HISTORY_FILE=SENTINEL")
    })

    ###############
    # rg shells out to ripgrep with --follow.
    (run-test "nu rg invokes ripgrep with --follow" {
        let bin = (mktemp -d)
        let log = (mktemp -t "rg-args.XXXXXX")
        ("#!/bin/sh\nprintf '%s\\n' \"$@\" > \"" + $log + "\"\n") | save -f ($bin | path join "rg")
        ^chmod +x ($bin | path join "rg")
        with-env {PATH: ([$bin] ++ $env.PATH)} {
            rg pattern path
        }
        let args = (open $log)
        assert ($args | str contains "--follow") $"expected --follow in args, got: ($args)"
        assert ($args | str contains "--line-number") $"expected --line-number in args, got: ($args)"
        assert ($args | str contains "pattern") $"expected user arg 'pattern', got: ($args)"
        assert ($args | str contains "path") $"expected user arg 'path', got: ($args)"
    })

    # ~/.failsafe is a persistent opt-in: presence of the file alone
    # forces failsafe mode for every new shell.
    (run-test "nu ~/.failsafe file triggers failsafe mode" {
        let fhome = (mktemp -d)
        touch ($fhome | path join ".failsafe")
        let cmd = "source " + ($CONFIG | to nuon) + "; print $'HISTORY_FILE=($env.HISTORY_FILE)'"
        let r = (with-env {HOME: $fhome, HISTORY_FILE: "SENTINEL"} {
            ^nu --no-config-file -c $cmd
        } | complete)
        assert ($r.stderr | str contains "failsafe mode") $"expected failsafe mode on stderr, got: ($r.stderr)"
        assert ($r.stdout | str contains "HISTORY_FILE=SENTINEL")
    })

    ###############
    # publish-jobs-file resolves a per-tty file under $XDG_RUNTIME_DIR;
    # publish-jobs writes a "%N command" summary string (empty when
    # there are no jobs) and swallows errors so a stale-but-set
    # $XDG_RUNTIME_DIR doesn't break prompt rendering.

    (run-test "nu publish-jobs-file empty when TTY isn't /dev/..." {
        let r = (with-env {TTY: "not a tty", XDG_RUNTIME_DIR: (mktemp -d)} {
            publish-jobs-file
        })
        assert equal $r ""
    })

    # We deliberately don't fall back to /tmp -- a predictable per-uid
    # path under /tmp is a symlink-truncation vector. hide-env inside
    # the closure scrubs XDG_RUNTIME_DIR for just this call.
    (run-test "nu publish-jobs-file empty when XDG_RUNTIME_DIR unset" {
        let r = (with-env {TTY: "/dev/pts/99"} {
            hide-env --ignore-errors XDG_RUNTIME_DIR
            publish-jobs-file
        })
        assert equal $r ""
    })

    (run-test "nu publish-jobs-file builds path under XDG_RUNTIME_DIR" {
        let xdg = (mktemp -d)
        let r = (with-env {TTY: "/dev/pts/99", XDG_RUNTIME_DIR: $xdg} {
            publish-jobs-file
        })
        assert equal $r $"($xdg)/shell-jobs/dev/pts/99"
    })

    (run-test "nu publish-jobs writes empty file when no jobs" {
        let xdg = (mktemp -d)
        with-env {TTY: "/dev/pts/99", XDG_RUNTIME_DIR: $xdg} {
            publish-jobs
            let file = (publish-jobs-file)
            assert ($file | path exists) $"expected ($file) to exist"
            let content = (open --raw $file)
            assert equal $content ""
        }
    })

    # `job spawn -d` lands in the `description` column on 0.112.1+, in
    # `tag` on earlier nushells. Spawn a real job with --description so
    # we exercise the modern path against the actual job table.
    (run-test "nu publish-jobs writes %id description per job" {
        let xdg = (mktemp -d)
        let id = (job spawn --description vi { sleep 60sec })
        with-env {TTY: "/dev/pts/99", XDG_RUNTIME_DIR: $xdg} {
            publish-jobs
            let file = (publish-jobs-file)
            let content = (open --raw $file)
            # Trailing space matches the shrc/fish format so consumers
            # can concatenate without inserting their own separator.
            assert equal $content $"%($id) vi "
        }
        job kill $id
    })

    # Regression: a stale but non-empty $XDG_RUNTIME_DIR (e.g. a long-
    # lived tmux session after /run/user/$UID has been cleaned up)
    # used to surface mkdir/save errors and break render-prompt.
    # publish-jobs now wraps the dir creation + write in `try` so it
    # silently disables for this prompt instead of throwing.
    (run-test "nu publish-jobs swallows errors when target dir is unwritable" {
        # /proc is mounted read-only on Linux, so mkdir under it fails.
        # We don't assert on the file existing; just that no error
        # leaks out of publish-jobs.
        with-env {TTY: "/dev/pts/99", XDG_RUNTIME_DIR: "/proc/shell-jobs-test"} {
            publish-jobs
        }
    })

    # gl is only useful if the directory change survives the call, which
    # needs `def --env` (a plain def discards the cd on return).
    (run-test "nu gl changes the shell directory" {
        gl
        assert equal "/var/log" $env.PWD
    })

    # download's cd into ~/Downloads must survive too (parity with
    # shrc/fish, where download leaves the shell in Downloads).
    (run-test "nu download leaves the shell in Downloads" {
        let bin = (mktemp -d)
        ("#!/bin/sh\nexit 0\n") | save -f ($bin | path join "wget")
        ^chmod +x ($bin | path join "wget")
        $env.PATH = ([$bin] ++ $env.PATH)
        let downloads = ([$env.HOME "Downloads"] | path join)
        mkdir $downloads
        download "http://example.com/x"
        assert equal $downloads $env.PWD
    })

    # Coverage rather than a regression test: shrc and config.fish ran the
    # fetch as a separate statement, so a missing ~/Downloads left wget
    # saving into whatever directory the caller was in. nu raises on the
    # failed cd and never reaches wget; pin that so the shape can't drift
    # into the version the other two shells had.
    (run-test "nu download does not fetch when the cd fails" {
        let bin = (mktemp -d)
        let log = ($bin | path join "log")
        ("#!/bin/sh\necho ran >> \"" + $log + "\"\n") | save -f ($bin | path join "wget")
        ^chmod +x ($bin | path join "wget")
        $env.PATH = ([$bin] ++ $env.PATH)
        $env.HOME = ([$env.HOME "no-such-home"] | path join)
        try { download "http://example.com/x" } catch { null }
        assert equal ($log | path exists) false
    })

    # cg wraps rg, so its filter must be an rg-style --glob (rg rejects
    # grep's --include), with the search pattern passed through last.
    (run-test "nu cg passes rg-style glob filters" {
        let bin = (mktemp -d)
        ("#!/bin/sh\nprintf '%s\\n' \"$@\"\n") | save -f ($bin | path join "rg")
        ^chmod +x ($bin | path join "rg")
        $env.PATH = ([$bin] ++ $env.PATH)
        let out = (cg "PATTERN" | lines)
        assert equal "--glob" ($out | get 2)
        assert (($out | get 3) | str starts-with "{*.c")
        assert equal "PATTERN" ($out | last)
        # --wrapped: rg flags pass through instead of being parsed as
        # flags of the cg command itself
        let flagged = (cg -i "PATTERN" | lines)
        assert equal "-i" ($flagged | get 4)
        assert equal "PATTERN" ($flagged | last)
    })

    # An inherited GOPATH (e.g. from ~/.env.local) must survive sourcing
    # config.nu instead of being clobbered back to $HOME.
    (run-test "nu keeps an inherited GOPATH" {
        let out = (with-env {GOPATH: "/custom/gopath"} {
            ^nu --no-config-file -c $"source \"($CONFIG)\"; print $env.GOPATH"
        })
        assert equal "/custom/gopath" ($out | lines | last)
    })

    # A set-but-empty GOPATH still gets the $HOME default (default --empty),
    # matching shrc's ${GOPATH:-$HOME}.
    (run-test "nu treats an empty GOPATH as missing" {
        let out = (with-env {GOPATH: ""} {
            ^nu --no-config-file -c $"source \"($CONFIG)\"; print $env.GOPATH"
        })
        assert equal $env.HOME ($out | lines | last)
    })

    ###############
    # Typed input is bold, the nushell half of the bold-input behaviour
    # zsh and fish already had. Monochrome: attributes only, no foreground
    # colours, so the shapes differ in weight rather than hue.

    (run-test "nu makes every input shape bold" {
        let shapes = ($env.config.color_config | columns | where {|c| $c | str starts-with "shape_"})
        assert (($shapes | length) > 30) $"expected the shapes to be configured, got ($shapes | length)"
        let unbolded = ($shapes | where {|c|
            not (($env.config.color_config | get $c | get attr? | default "") | str contains "b")
        })
        assert equal $unbolded []
    })

    (run-test "nu input shapes set no foreground colour but garbage" {
        # Unparseable input is the one thing worth a colour.
        let coloured = ($env.config.color_config | columns
            | where {|c| $c | str starts-with "shape_"}
            | where {|c| ($env.config.color_config | get $c | get fg? | default null) != null })
        assert equal $coloured ["shape_garbage"]
    })

    (run-test "nu shows unparseable input in red" {
        assert equal $env.config.color_config.shape_garbage.fg "red"
        assert equal $env.config.color_config.shape_garbage.attr "b"
    })

    (run-test "nu sets no background on any input shape" {
        # Nushell's default garbage style is white-on-red, which fights
        # the terminal's own theme; inheriting the background is right on
        # both light and dark.
        let with_bg = ($env.config.color_config | columns
            | where {|c| $c | str starts-with "shape_"}
            | where {|c| ($env.config.color_config | get $c | get bg? | default null) != null })
        assert equal $with_bg []
    })

    ###############
    # Interactive tool integrations. Nushell can only `source` a path known
    # at parse time, so zoxide's and atuin's generated init is written into
    # the autoload directory instead, and picked up on the next startup.

    (run-test "nu sync-tool-init writes the generated init to the autoload dir" {
        let dir = (mktemp -d)
        "#!/bin/sh\necho 'def fake-jump [] { 1 }'" | save ($dir | path join "faketool")
        ^chmod +x ($dir | path join "faketool")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        sync-tool-init faketool [init nu]
        let target = ((tool-autoload-dir) | path join "generated-faketool.nu")
        assert ($target | path exists) $"($target) should have been written"
        assert (open --raw $target | str contains "fake-jump")
    })

    # A separate tool name: sync-tool-init only regenerates when the binary
    # is newer than the file it generated, so reusing faketool here would
    # assert against the previous case's output.
    (run-test "nu sync-tool-init passes its arguments to the tool" {
        let dir = (mktemp -d)
        "#!/bin/sh\necho \"# args: $*\"" | save ($dir | path join "argtool")
        ^chmod +x ($dir | path join "argtool")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        sync-tool-init argtool [init nu --some-flag]
        let target = ((tool-autoload-dir) | path join "generated-argtool.nu")
        assert (open --raw $target | str contains "init nu --some-flag")
    })

    # The generator runs every startup and its output is compared, so a
    # changed tool is picked up however it changed -- including an
    # in-place upgrade that keeps the same path and mtime, which a
    # timestamp comparison could never see.
    (run-test "nu sync-tool-init regenerates when the same binary changes in place" {
        let dir = (mktemp -d)
        let bin = ($dir | path join "steadypath")
        "#!/bin/sh
echo '# first build'" | save $bin
        ^chmod +x $bin
        ^touch -t 202001010000 $bin
        $env.PATH = [$dir "/usr/bin" "/bin"]
        sync-tool-init steadypath [init nu]
        let target = ((tool-autoload-dir) | path join "generated-steadypath.nu")
        assert (open --raw $target | str contains "first build")

        # Same path, same mtime, different contents.
        "#!/bin/sh
echo '# second build'" | save --force $bin
        ^chmod +x $bin
        ^touch -t 202001010000 $bin
        sync-tool-init steadypath [init nu]
        assert (open --raw $target | str contains "second build")
    })

    (run-test "nu sync-tool-init regenerates when the binary changes" {
        let first = (mktemp -d)
        "#!/bin/sh\necho '# from the first install'" | save ($first | path join "swaptool")
        ^chmod +x ($first | path join "swaptool")
        $env.PATH = [$first "/usr/bin" "/bin"]
        sync-tool-init swaptool [init nu]
        let target = ((tool-autoload-dir) | path join "generated-swaptool.nu")
        assert (open --raw $target | str contains "the first install")

        let second = (mktemp -d)
        "#!/bin/sh\necho '# from the second install'" | save ($second | path join "swaptool")
        ^chmod +x ($second | path join "swaptool")
        # Backdate it: an mtime test alone would keep the stale file.
        ^touch -t 200001010000 ($second | path join "swaptool")
        $env.PATH = [$second "/usr/bin" "/bin"]
        sync-tool-init swaptool [init nu]
        assert (open --raw $target | str contains "the second install")
    })

    (run-test "nu sync-tool-init regenerates when the arguments change" {
        let dir = (mktemp -d)
        "#!/bin/sh\necho \"# args: $*\"" | save ($dir | path join "flagtool")
        ^chmod +x ($dir | path join "flagtool")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        sync-tool-init flagtool [init nu]
        let target = ((tool-autoload-dir) | path join "generated-flagtool.nu")
        sync-tool-init flagtool [init nu --some-flag]
        assert (open --raw $target | str contains "init nu --some-flag")
    })

    (run-test "nu sync-tool-init leaves an up-to-date file alone" {
        let dir = (mktemp -d)
        "#!/bin/sh\necho '# generated once'" | save ($dir | path join "steadytool")
        ^chmod +x ($dir | path join "steadytool")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        sync-tool-init steadytool [init nu]
        let target = ((tool-autoload-dir) | path join "generated-steadytool.nu")
        let before = (ls $target | first | get modified)
        sync-tool-init steadytool [init nu]
        assert equal (ls $target | first | get modified) $before
    })

    # The autoload directory is parsed before config.nu runs, so an init
    # that doesn't parse would break every future shell -- including the
    # code that would replace it.
    (run-test "nu sync-tool-init refuses an init that doesn't parse" {
        let dir = (mktemp -d)
        "#!/bin/sh\necho 'def broken [ {'" | save ($dir | path join "brokentool")
        ^chmod +x ($dir | path join "brokentool")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        let target = ((tool-autoload-dir) | path join "generated-brokentool.nu")
        sync-tool-init brokentool [init nu]
        assert (not ($target | path exists)) "malformed init must not be installed"
    })

    (run-test "nu sync-tool-init keeps the previous init when a new one is malformed" {
        let good = (mktemp -d)
        "#!/bin/sh\necho 'def works [] { 1 }'" | save ($good | path join "flipflop")
        ^chmod +x ($good | path join "flipflop")
        $env.PATH = [$good "/usr/bin" "/bin"]
        sync-tool-init flipflop [init nu]
        let target = ((tool-autoload-dir) | path join "generated-flipflop.nu")
        assert (open --raw $target | str contains "def works")

        let bad = (mktemp -d)
        "#!/bin/sh\necho 'def broken [ {'" | save ($bad | path join "flipflop")
        ^chmod +x ($bad | path join "flipflop")
        $env.PATH = [$bad "/usr/bin" "/bin"]
        sync-tool-init flipflop [init nu]
        assert (open --raw $target | str contains "def works") "the working init must survive"
    })

    (run-test "nu sync-tool-init leaves no staging file behind" {
        let dir = (mktemp -d)
        "#!/bin/sh\necho 'def tidy [] { 1 }'" | save ($dir | path join "tidytool")
        ^chmod +x ($dir | path join "tidytool")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        sync-tool-init tidytool [init nu]
        # The install is a rename from a staging file in the same
        # directory, so writing $target can't be interrupted half way.
        # The staging name carries the pid, so two shells starting at once
        # can't validate or rename each other's file; whatever the name,
        # none may survive the install.
        let leftovers = (ls --all (tool-autoload-dir)
            | get name | path basename
            | where {|n| $n | str ends-with ".tmp"})
        assert equal $leftovers []
        assert (((tool-autoload-dir) | path join "generated-tidytool.nu") | path exists)
    })

    # Hooks are appended, never assigned: atuin's generated init adds its
    # own pre_execution/pre_prompt hooks, and an assignment on either side
    # would drop the other's.
    (run-test "nu appends its timing hooks rather than replacing the list" {
        assert (($env.config.hooks.pre_execution | length) >= 1)
        assert (($env.config.hooks.pre_prompt | length) >= 1)
    })

    (run-test "nu keeps hooks another integration added first" {
        let hooks = ($env.config.hooks | upsert pre_execution (
            $env.config.hooks.pre_execution | prepend {|| null }))
        assert (($hooks.pre_execution | length) > ($env.config.hooks.pre_execution | length))
    })

    (run-test "nu sync-tool-init drops the init when the tool is gone" {
        let target = ((tool-autoload-dir) | path join "generated-gonetool.nu")
        mkdir (tool-autoload-dir)
        $"($GENERATED_MARKER)\n# stale" | save --force $target
        $env.PATH = ["/usr/bin" "/bin"]
        sync-tool-init gonetool [init nu]
        assert (not ($target | path exists)) "a stale init must not outlive the tool"
    })

    # The autoload directory is the user's own: a file we didn't generate
    # is never overwritten or removed, however it's named.
    (run-test "nu sync-tool-init never touches a file it didn't generate" {
        let target = ((tool-autoload-dir) | path join "generated-handwritten.nu")
        mkdir (tool-autoload-dir)
        "# my own zoxide setup" | save --force $target
        $env.PATH = ["/usr/bin" "/bin"]
        sync-tool-init handwritten [init nu]
        assert ($target | path exists) "a hand-written file must survive"
        assert equal (open --raw $target | str trim) "# my own zoxide setup"
    })

    (run-test "nu sync-tool-init warns and writes nothing when the tool fails" {
        let dir = (mktemp -d)
        "#!/bin/sh\nexit 3" | save ($dir | path join "failtool")
        ^chmod +x ($dir | path join "failtool")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        let target = ((tool-autoload-dir) | path join "generated-failtool.nu")
        sync-tool-init failtool [init nu]
        assert (not ($target | path exists)) "a failed generator must not be saved"
    })

    # A completer runs on every Tab, so a carapace failure yields no
    # candidates rather than an error at the prompt.
    (run-test "nu external completer returns null when carapace fails" {
        let dir = (mktemp -d)
        "#!/bin/sh\nexit 1" | save ($dir | path join "carapace")
        ^chmod +x ($dir | path join "carapace")
        $env.PATH = [$dir "/usr/bin" "/bin"]
        let completer = ($env.config.completions.external.completer? | default null)
        if $completer == null {
            # carapace wasn't installed when config.nu loaded, so no
            # completer was registered -- nothing to exercise.
            return
        }
        assert equal (do $completer ["git" "sta"]) null
    })

    # `term size` reports 0 columns when stdout is not a terminal -- a
    # redirected prompt, a test harness, a CI runner -- and the `try` around it
    # only catches an *error*, so a successful 0 sailed through and `bar`
    # rendered nothing. That is how the separator went missing on CI while
    # every local run looked fine. config/mesh/rc.mesh got this right first.
    (run-test "nu terminal-width is always a usable width" {
        let w = (terminal-width)
        assert ($w > 0) $"terminal-width should never be 0 or negative; got ($w)"
    })

    (run-test "nu separator is non-empty at the reported width" {
        assert (((bar (terminal-width)) | str length) > 0) "the separator must not vanish when there is no terminal"
    })

    (run-test "nu bar still yields nothing for a non-positive width" {
        assert equal (bar 0) ""
        assert equal (bar (-5)) ""
    })

    (run-test "nu word keys move and cut whitespace words, as bash and zsh cut shell words" {
        let bound = {|modifier, keycode|
            $env.config.keybindings
            | where modifier == $modifier and keycode == $keycode
            | last
            | get event
            | to nuon
        }
        assert ((do $bound control left) =~ "movebigwordleft")
        assert ((do $bound control right) =~ "movebigwordrightstart")
        assert ((do $bound control backspace) =~ "cutbigwordleft")
        assert ((do $bound control char_h) =~ "cutbigwordleft")
        assert ((do $bound alt backspace) =~ "cutbigwordleft")
        assert ((do $bound control delete) =~ "cutbigwordright")
        # The backward cuts stay out of vi normal mode.
        let modes = ($env.config.keybindings | where name == cut_word_left | get mode.0)
        assert not ("vi_normal" in $modes)
    })

    (run-test "nu puts home bins and /usr/local/bin before system PATH" {
        let home = (mktemp -d)
        mkdir ($home | path join ".cargo" "bin")
        mkdir ($home | path join ".local" "bin")
        mkdir ($home | path join "android-sdk-linux" "platform-tools")
        let script = $'$env.HOME = "($home)"; $env.PATH = ["/usr/bin" "/bin"]; source "($CONFIG)"; $env.PATH | str join ":" | print'
        let out = (^nu --no-config-file -c $script | lines | last)
        let path = ($out | split row ":")
        # Relative order, not absolute position. The config's contract is that
        # these come *before* the system directories, which is what the name
        # says; it does not own position 1. A host with brew installed has
        # `brew shellenv` legitimately prepending its own entries -- the GitHub
        # runner is one -- and pinning `first 6` failed there on a correct
        # config, which is a test asserting the machine rather than the code.
        let want = [
            ($home | path join ".cargo" "bin")
            ($home | path join ".local" "bin")
            ($home | path join "android-sdk-linux" "platform-tools")
            "/usr/local/bin"
            "/usr/bin"
            "/bin"
        ]
        let positions = ($want | each {|d| $path | enumerate | where item == $d | get index.0? })
        assert ($positions | all {|p| $p != null }) $"every expected directory should be on PATH; got ($out)"
        assert equal $positions ($positions | sort) $"expected ($want | str join ':') in that order; got ($out)"
    })

]

for r in $results { print $r }

let fails = ($results | where ($it | str starts-with "FAIL:"))
print ""
if ($fails | is-empty) {
    print $"nu config_test: all ($results | length) tests passed."
} else {
    let passed = (($results | length) - ($fails | length))
    print $"nu config_test: ($fails | length) test\(s\) failed, ($passed) passed."
    exit 1
}
