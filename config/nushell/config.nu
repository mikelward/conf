# Configuration for Nushell.
#
# This is a port of the zshrc (~/conf/shrc) to Nushell. It aims to provide
# the same everyday helpers, aliases, and prompt style, adapted to Nushell's
# structured-data model. Items that are intrinsically shell-specific (POSIX
# job control, DEBUG traps, bracketed-paste escapes, zle/readline keymaps)
# are handled by Nushell itself and are not ported.
#
# Mikel Ward <mikel@mikelward.com>

# Cross-shell failsafe escape hatch. Mirrors shrc's FAILSAFE check and
# the equivalent in config.fish: bail out before defining commands,
# setting up the prompt, or jumping into shpool, so a misbehaving rc
# (e.g. an autoshpool loop) can be recovered from with `FAILSAFE=1 nu`.
# LC_FAILSAFE is accepted as an alias so the flag survives sshd's
# env sanitization (most sshd configs AcceptEnv LC_*).
# ~/.failsafe is a persistent opt-in: `touch ~/.failsafe` to keep every
# new shell in failsafe mode without having to re-set the env var.

# On for 1/true, off for 0/false or unset. Anything else is a typo rather
# than a third spelling -- someone writing FAILSAFE=yes meant *on*, and
# silently reading it as off leaves them wondering why nothing happened -- so
# it is reported and read as off. Kept in step with mesh's `:bool`, which
# config/mesh reads the same two flags with. The value is passed in rather
# than looked up by name so this needs no dynamic `$env` access.
def failsafe-flag [name: string, value: any] {
    if $value == null {
        return false
    }
    # nu's environment is typed, so the same four spellings arrive as two
    # different kinds of value: a string from the process environment
    # (`FAILSAFE=true nu`), but a native bool or int from inside a live session
    # (`$env.FAILSAFE = true`, `with-env {FAILSAFE: 1}`). Both are accepted --
    # rejecting a native `true` with a message reading "true is not
    # 1/0/true/false" would be absurd, and would drop the escape hatch on the
    # floor for anyone re-sourcing this config in a session.
    match $value {
        true | false => $value,
        1 => true,
        0 => false,
        "1" | "true" => true,
        "0" | "false" => false,
        _ => {
            print --stderr $"nu: ($name)=($value) is not 1/0/true/false, reading as false"
            false
        }
    }
}

# Outer parens wrap the multi-line condition: nu's parser otherwise
# treats `if (cond)` followed by a newline as a complete `if` missing a
# block.
if (
    (failsafe-flag "FAILSAFE" $env.FAILSAFE?)
    or (failsafe-flag "LC_FAILSAFE" $env.LC_FAILSAFE?)
    or (($env.HOME | path join ".failsafe") | path exists)
) {
    print --stderr "failsafe mode"
    return
}

###############
# ENVIRONMENT

$env.USERNAME = (whoami | str trim)
$env.HOSTNAME = (try { hostname -f | str trim } catch { hostname | str trim })
$env.UID = (id -u | str trim | into int)
# Computed rather than inherited, deliberately: TTY differs per terminal, and
# nushell, zsh, env.mesh and rc.elv all export theirs, so an inherited one names
# whichever terminal a daemon was started from -- under shpool, never this
# session's pty. Don't add a "keep what's already set" guard here to save the
# fork; that is the bug shrc, env.mesh and rc.elv had.
$env.TTY = (try { tty | str trim } catch { "" })

$env.HISTORY_FILE = ([$env.HOME ".history"] | path join)

#######
# PATH FUNCTIONS
# Functions used to modify $PATH.
# Nushell treats $env.PATH as a list, so these operate on that list.

# add $dir to the start of $env.PATH (if it exists and is not already there)
#
# `uniq` keeps the first occurrence, so the copy just prepended survives and an
# entry further down still moves to the front -- the same one-statement shape
# env.mesh gets from `:prepend($dir):dedup`, and it collapses whatever
# duplicates the inherited PATH arrived carrying too.
def --env prepend-path [dir: string] {
    if not ($dir | path exists) { return }
    $env.PATH = ($env.PATH | prepend $dir | uniq)
}

# add $dir to the end of $env.PATH (if it exists and is not already there)
def --env append-path [dir: string] {
    if not ($dir | path exists) { return }
    $env.PATH = ($env.PATH | where {|it| $it != $dir } | append $dir)
}

# remove $dir from $env.PATH
def --env delete-path [dir: string] {
    $env.PATH = ($env.PATH | where {|it| $it != $dir })
}

# return true if $dir is already in $env.PATH
def inpath [dir: string] {
    $env.PATH | any {|it| $it == $dir }
}

# add $dir to $env.PATH at the given position (start, end, or default = append
# only if missing)
def --env add-path [dir: string, where?: string] {
    if not ($dir | path exists) { return }
    match $where {
        "start" => { prepend-path $dir }
        "end"   => { append-path $dir }
        _       => { if not (inpath $dir) { append-path $dir } }
    }
}

#################
# BASIC HELPERS

# print an error message to stderr
def error [...args: string] {
    print --stderr ($args | str join " ")
}

# print an important message that's not quite an error
def warn [...args: string] {
    print --stderr ($args | str join " ")
}

# print a line to stdout
def puts [...args: string] {
    print ($args | str join " ")
}

# run a command with output silenced
def quiet [...args] {
    try { ^($args | first) ...($args | skip 1) out+err> /dev/null } catch { return }
}

# log the running of a command to $env.HISTORY_FILE, no-op if unset
def log-history [...args: string] {
    let file = ($env.HISTORY_FILE? | default "")
    if ($file | is-empty) { return }
    let ts = (^date "+%Y%m%d %H%M%S %z" | str trim)
    let tty = ($env.TTY? | default "")
    let msg = ($args | str join " ")
    $"($ts) ($tty) ($msg)(char newline)" | save --append $file
}

# return true if the named env var is set to a non-empty value
def is-env-set [name: string] {
    ($name in $env) and (($env | get $name | into string) | is-not-empty)
}

# prompt the user for a yes/no answer; default yes on empty reply, and decline
# when there is nothing to read at all -- a caller with no one at the keyboard
# (`confirm x < /dev/null`, a cron job) must not have the prompt answered yes on
# its behalf. shrc, config.fish, rc.mesh and rc.elv answer the same way.
#
# The read is taken as bytes because nu strips a trailing newline from external
# output, which collapses an empty line and end of input into the same `""`.
# The byte count is what separates them: zero only at end of input, one (the
# newline alone) for the bare-Enter case that still means yes.
def confirm [prompt: string] {
    print --stderr -n $"($prompt)? [Y/n] "
    let line = (^head -n 1 | into binary)
    if ($line | length) == 0 { return false }
    let reply = ($line | decode utf-8 | str downcase | str trim)
    ($reply == "") or ($reply | str starts-with "y")
}

# hook for authenticating (e.g. to ssh-agent). Overridable: set
# $env.auth = {|| ... } in an autoload file for site-specific flows.
# Other config.nu callers (the startup `if (need-auth) { auth }` block,
# the `a` alias) dispatch through $env so the override takes effect.
# See the comment at the bottom of this file for why a plain `def` in an
# autoload file cannot override commands defined here.
$env.auth = {|| ^ssh-add }
def auth [] { do $env.auth }

# short alias for auth
def a [] { auth }

# run a predicate under a wall-clock limit, returning null if it hits the limit.
#
# A predicate, not a general wrapper: only the closure's return value survives.
# It runs in a spawned job, so anything it changes about this shell's state is
# lost, and its stdout goes nowhere the caller can see.
#
# nu says this in one builtin: `job recv --timeout` is a receive with a
# deadline, so there is no watchdog job, no signal handling and no polling.
# shrc has to build the same guard out of a background job and a second job
# that sleeps and kills. mesh says it in one builtin too -- `timeout 2s cmd`,
# which kills the command rather than only giving up on it -- so
# config/mesh/rc.mesh needs no helper here at all. config/fish/config.fish and
# config/elvish/rc.elv are the two that cannot express it, each with a TODO
# saying why.
# The tag keeps this receive from reading mail that is not its own, and it has
# to be per-call rather than a fixed constant. Two different messages could
# otherwise be mistaken for this call's answer: one the user's own
# `job spawn { ... | job send 0 }` posted, and -- the harder one -- a *previous*
# prompt's worker that finished in the window between its recv giving up and its
# kill landing, leaving a stale answer queued for the next call to read
# instantly. The worker's own job id is unique per invocation and nu hands out
# ids in increasing order without reusing them, so it needs no counter of its
# own; `job spawn` returns the same id the job sees from `job id`.
def with-timeout [limit: duration, predicate: closure] {
    let parent = (job id)
    let worker = (job spawn {|| (do $predicate) | job send --tag (job id) $parent })
    let answer = (try { job recv --tag $worker --timeout $limit } catch { null })
    # Stops a predicate that outlived the limit. A job that already answered has
    # left the table, and `job kill` raises on an id that is gone, so the failure
    # this ignores is the ordinary case rather than a swallowed error.
    try { job kill $worker }
    $answer
}

# return true if an SSH key is loaded into the agent.
#
# A hook: reassign $env.auth-info, or redefine this in an autoload file, for a
# site-specific notion of "authenticated". It is deliberately unbounded --
# $env.auth-info is what puts it under a time limit, so an override inherits
# that guard instead of having to reimplement it.
def is-ssh-valid [] {
    let r = (try { ^ssh-add -L | complete } catch { {exit_code: 1} })
    $r.exit_code == 0
}

# print a space-separated, yellow-colored list of auth problems, or ""
# if everything is fine. Mirrors shrc's auth_info. Called by prompt-line.
# Overridable: set $env.auth-info = {|| ... } in an autoload file to
# report additional auth problems (Kerberos, AWS SSO, ...); need-auth
# dispatches through $env so the override propagates.
$env.auth-info = {||
    # Bounded because this renders every prompt and the check can block
    # indefinitely: a stale $SSH_AUTH_SOCK -- typically a forwarded agent whose
    # ssh connection has gone away -- leaves `ssh-add -L` waiting on a socket
    # nobody answers, and an unguarded call there wedges every new prompt. The
    # limit lives here rather than in is-ssh-valid so an override of that hook
    # is guarded too. A check that cannot answer in time counts as a problem,
    # so the prompt says SSH rather than quietly claiming all is well.
    # $SSH_VALID_TIMEOUT is a plain number of seconds -- `2`, `0.5` -- not a nu
    # duration. One environment variable is read by shrc as well, where it goes
    # to sleep(1), and `2sec` is a sleep error there; a spelling that only works
    # in one of the two shells is worse than the one both agree on.
    let limit = (auth-limit)
    # `default false` is what makes a check that ran out of time a problem:
    # with-timeout reports null there, and null is not a boolean.
    let ok = (with-timeout $limit {|| is-ssh-valid } | default false)
    let problems = (if $ok { [] } else { ["SSH"] })
    if ($problems | is-empty) { "" } else { yellow ($problems | str join " ") }
}

# how long an auth check may take, as a duration. $SSH_VALID_TIMEOUT is a plain
# number of seconds -- `2`, `0.5` -- not a nu duration: one environment variable
# is read by shrc as well, where it goes to sleep(1), and `2sec` is a sleep error
# there. A spelling that only works in one of the two shells is worse than the
# one both agree on.
def auth-limit [] {
    try { ($env.SSH_VALID_TIMEOUT | into float) * 1sec } catch { 2sec }
}

# $env.auth-info is a documented override point, so it gets the same guard the
# hook inside it does -- an override that checks Kerberos or AWS SSO and blocks
# would otherwise hang every prompt, which is the whole bug this file is fixing.
#
# Both layers are bounded rather than just this one, so the ordinary case keeps
# its precise answer: the default closure bounds is-ssh-valid itself and says
# `SSH`, where this outer backstop only knows that *something* took too long.
# $AUTH_TIMEOUT is the longer of the two by default, which is what leaves the
# inner limit to fire first, so the prompt's usual output is unchanged and
# `auth` appears only for an override. Both knobs are plain seconds, same as
# shrc reads them.
def auth-info [] {
    let limit = (try { $env.AUTH_TIMEOUT | into float | $in * 1sec } catch { 5sec })
    with-timeout $limit {|| do $env.auth-info } | default (yellow "auth")
}

# return true if auth-info reports any problems.
def need-auth [] {
    (auth-info | is-not-empty)
}

# return true if the argument exists as an external command on $PATH,
# bypassing aliases and builtins. A plain `path exists` check isn't
# enough: a non-executable file in a PATH directory with the same name
# would pass it, but shrc's `have_command` (built on `test -x`) would
# correctly reject it. We shell out to /usr/bin/test here because nu
# has no builtin access() check; the absolute path avoids depending on
# the caller's $PATH (tests often scrub it). `any` short-circuits so
# cost is bounded to the first match (or PATH length for true negatives).
def have-command [name: string] {
    $env.PATH | any {|dir|
        let p = ([$dir $name] | path join)
        if not ($p | path exists) { return false }
        (try { ^/usr/bin/test -x $p | complete } catch { {exit_code: 1} }).exit_code == 0
    }
}

# return true if the argument is an alias, builtin, command, or function
def is-runnable [name: string] {
    (which $name | is-not-empty) or (have-command $name)
}

# return true if we're running interactively
def is-interactive [] {
    (is-terminal --stdin) and (is-terminal --stdout)
}

# return true if connected via SSH
def connected-via-ssh [] {
    is-env-set "SSH_CONNECTION"
}

# return true if this session is on a remote machine
def connected-remotely [] {
    connected-via-ssh
}

# print the connecting SSH client's hostname (best effort), or an empty string
# if this isn't an SSH session. Tries, in order:
#   1. LC_CLIENT_HOST, smuggled through by ssh_to in the bash/zsh/fish configs
#      (servers commonly AcceptEnv LC_*, so it usually survives without
#      server-side config)
#   2. reverse DNS of the client IP from SSH_CONNECTION
#   3. the raw client IP
def ssh-client-host [] {
    let smuggled = ($env.LC_CLIENT_HOST? | default "")
    if ($smuggled | is-not-empty) {
        return $smuggled
    }
    if not (connected-via-ssh) {
        return ""
    }
    let ip = ($env.SSH_CONNECTION | split row " " | first)
    mut name = ""
    if (which getent | is-not-empty) {
        $name = (try { ^getent hosts $ip | split row --regex '\s+' | get 1 } catch { "" })
    }
    if ($name | is-empty) and (which dig | is-not-empty) {
        $name = (try { ^dig +short -x $ip | lines | first | str trim --right --char '.' } catch { "" })
    }
    if ($name | is-empty) {
        $ip
    } else {
        $name | split row "." | first
    }
}

# return true if the current shell is attached to shpool
def in-shpool [] {
    is-env-set "SHPOOL_SESSION_NAME"
}

# return true if this is inside a VCS workspace/source root
def inside-project [] {
    ((projectroot) | is-not-empty)
}

# return true if stdin is connected to a tty. Uses nu's built-in
# `is-terminal --stdin`, which is portable across platforms (GNU
# `tty --silent` does not exist on macOS/BSD).
#
# Overridable: set $env.stdin-is-tty = {|| ... } to plug in a custom
# probe (the test suite uses this to avoid rigging up a real pty).
$env.stdin-is-tty = {|| is-terminal --stdin }
def stdin-is-tty [] { do $env.stdin-is-tty }

# return true if we should auto-start shpool in this session. We require the
# autoshpool helper too, not just shpool, mirroring want-tmux's autotmux gate:
# a machine that has shpool but hasn't picked up the scripts repo yet must
# fall through to the tmux path rather than erroring on a missing autoshpool
# at every shell start.
def want-shpool [] {
    if (($env.WANT_SHPOOL? | default "1") == "0") { return false }
    if (not (stdin-is-tty)) { return false }
    if (in-shpool) { return false }
    if (inside-tmux) { return false }
    if (not (have-command "shpool")) { return false }
    if (not (have-command "autoshpool")) { return false }
    (connected-remotely) or (inside-project)
}

# Wrap the external autoshpool binary. shpool opens each session's shell in the
# right directory itself (autoshpool passes `shpool attach -d`), so there's
# nothing to stamp here. Mirrors config.fish/shrc, which call the binary directly.
def --wrapped autoshpool [...args] {
    ^autoshpool ...$args
}

# start the preferred session manager if this session warrants it, then exit
# the current shell. shpool is the default; tmux is the fallback when
# want-shpool is false (or $SESSION_BACKEND=tmux flips the preference).
# Mirrors shrc's maybe_start_session_and_exit.
# Transitional fallback: the updated scripts-repo helpers open the session in
# the right directory via `shpool attach -d`, leaving SHPOOL_INITIAL_PWD unset
# (this a no-op). Until that ships everywhere (mikelward/scripts#107), the
# older helpers still stamp SHPOOL_INITIAL_PWD (forwarded via the shpool
# config's forward_env), so cd there on entry. Remove this command, its call
# site and the forward_env entry once the scripts update is deployed.
# Mirrors shrc/fish/mesh.
#
# The cd is guarded and the stamp dropped only once it worked. `cd` raises on
# a missing directory, and an uncaught raise at the call site is worse here
# than in the other shells: it would abandon the rest of config.nu, so a
# session stamped with a directory that has since been removed would come up
# with no prompt, no hooks and no aliases. Dropping the stamp regardless would
# also throw away the one record of where the session was meant to open.
# `try` still lets the cd's own env change through, so a successful cd sticks.
def --env apply-shpool-initial-pwd [] {
    if not (in-shpool) { return }
    let initial = ($env.SHPOOL_INITIAL_PWD? | default "")
    if ($initial | is-empty) { return }
    try {
        cd $initial
        hide-env SHPOOL_INITIAL_PWD
    } catch {|e|
        warn $"couldn't enter the session's initial directory: ($e.msg)"
    }
}

# Print the shell the user explicitly started, for autoshpool to run in the
# sessions it creates (shpool attach --cmd). An inherited value wins (so
# SESSION_SHELL=... overrides); otherwise empty -- and the daemon's default
# shell applies -- unless SHLVL shows a parent shell: nu increments SHLVL
# before running config, so 1 is the terminal's or login's own first shell,
# the default rather than an explicit choice. $nu.current-exe is the running
# binary's full path, which matters because the shpool daemon's PATH may not
# include where nu is installed. -l so the session's shell starts as a login
# shell, matching the shpool daemon's default spawn. Returned rather than
# exported so a shell that never hands off (or whose handoff fails) leaves
# nothing for later nested shells to inherit -- the value is scoped to the
# launcher invocation via with-env. Mirrors shrc's session_shell; kept in
# parity across bash/zsh/fish/nushell/mesh.
def session-shell [] {
    if (is-env-set "SESSION_SHELL") { return $env.SESSION_SHELL }
    let level = ($env.SHLVL? | default "0" | into string)
    if not ($level =~ '^[0-9]+$') { return "" }
    if (($level | into int) < 2) { return "" }
    $"($nu.current-exe) -l"
}

# tide for macOS's current workspace on macOS, or "", for a shell that wasn't given
# TIDE_WORKSPACE (tidemo SPEC.md §6.3). `open` is a builtin, so no fork; the
# path stands in for an OS test, as in the other shells. Mirrors shrc's
# tide_workspace.
def tide-workspace [] {
    let new = ($env.HOME | path join "Library" "Caches" "tide" "workspace")
    # Where tide for macOS kept it as tilemo, until it moves the folder.
    let file = if ($new | path exists) { $new } else {
        $env.HOME | path join "Library" "Caches" "tilemo" "workspace"
    }
    if not ($file | path exists) { return "" }
    let raw = try { open --raw $file | into binary } catch {
        warn $"tide: can't read the workspace from ($file)"
        return ""
    }
    # decode is lossy, so bytes that aren't UTF-8 fail the check below.
    let ws = ($raw | decode utf-8 | lines | get 0? | default "")
    if $ws == "" { return "" }
    # Unicode's letters and digits, in any script, whatever the locale.
    if not ($ws =~ '^[\p{L}\p{N}]+$') {
        warn $"tide: ignoring the workspace in ($file), which isn't just letters and digits"
        return ""
    }
    $ws
}

# The session-name prefix for a backend (shpool or tmux), from the tide
# workspace the terminal was opened on (tide SPEC.md §6.5), or with
# TIDE_WORKSPACE unset, tide for macOS's file. Mirrors shrc's session_prefix.
def session-prefix [backend: string] {
    let own = if $backend == "shpool" { $env.SHPOOL_PREFIX? | default "" } else { $env.TMUX_PREFIX? | default "" }
    if $own != "" { return $own }
    let ws = if "TIDE_WORKSPACE" in $env { $env.TIDE_WORKSPACE } else { tide-workspace }
    if $ws == "" { return "" }
    let tmux_sep = ($env.TMUX_SEP? | default "")
    let sep = if $backend == "shpool" { ":" } else if $tmux_sep != "" { $tmux_sep } else { "/" }
    $"($ws)($sep)"
}

def maybe-start-session-and-exit [] {
    match (session-backend) {
        "shpool" => {
            if (want-shpool) {
                let ok = (try { with-env {SESSION_SHELL: (session-shell), SHPOOL_PREFIX: (session-prefix shpool)} { autoshpool }; true } catch { false })
                if $ok { exit }
            }
        }
        "tmux" => {
            if (want-tmux) {
                let ok = (try { with-env {SESSION_SHELL: (session-shell), TMUX_PREFIX: (session-prefix tmux)} { autotmux }; true } catch { false })
                if $ok { exit }
            }
        }
        _ => { }
    }
}

# return true if inside tmux
def inside-tmux [] {
    is-env-set "TMUX"
}

# return true if we should auto-start tmux in this session. shpool is the
# default session manager; tmux is the fallback when shpool isn't installed
# or WANT_SHPOOL=0. The gating mirrors want-shpool. We require the autotmux
# helper too, not just tmux, so a machine that has tmux but hasn't picked up
# autotmux yet falls through to the shpool path.
def want-tmux [] {
    if (($env.WANT_TMUX? | default "1") == "0") { return false }
    if (not (stdin-is-tty)) { return false }
    if (inside-tmux) { return false }
    if (in-shpool) { return false }
    if (not (have-command "tmux")) { return false }
    if (not (have-command "autotmux")) { return false }
    (connected-remotely) or (inside-project)
}

# Wrap the external autotmux binary (a plain pass-through, like autoshpool).
def --wrapped autotmux [...args] {
    ^autotmux ...$args
}

# Name of the preferred session manager: "shpool" (the default when both are
# available), "tmux" (the fallback), or "" when neither is enabled/installed.
# $SESSION_BACKEND flips the preference: set it to "tmux" to prefer tmux with
# shpool as the fallback, or "shpool" (the default when unset) to prefer shpool
# with tmux as the fallback. The WANT_TMUX=0 / WANT_SHPOOL=0 opt-outs still
# disable each backend regardless of the preference.
def session-backend [] {
    let pref = ($env.SESSION_BACKEND? | default "shpool")
    if $pref == "tmux" {
        if (($env.WANT_TMUX? | default "1") != "0") and (have-command "tmux") and (have-command "autotmux") {
            "tmux"
        } else if (($env.WANT_SHPOOL? | default "1") != "0") and (have-command "shpool") and (have-command "autoshpool") {
            "shpool"
        } else {
            ""
        }
    } else {
        if (($env.WANT_SHPOOL? | default "1") != "0") and (have-command "shpool") and (have-command "autoshpool") {
            "shpool"
        } else if (($env.WANT_TMUX? | default "1") != "0") and (have-command "tmux") and (have-command "autotmux") {
            "tmux"
        } else {
            ""
        }
    }
}

# Attach to (or create) this project's session using the preferred backend.
def --wrapped autosession [...args] {
    match (session-backend) {
        "tmux" => { autotmux ...$args }
        "shpool" => { autoshpool ...$args }
        _ => { }
    }
}

# Switch to a session using the preferred backend. tmux switches in place
# (autotmux switch); shpool requests a switch and exits the current shell.
def --wrapped switchsession [...args] {
    match (session-backend) {
        "tmux" => { autotmux switch ...$args }
        "shpool" => {
            let ok = (try { autoshpool switch ...$args; true } catch { false })
            if $ok { exit }
        }
        _ => { }
    }
}

# Attach to a (named) session using the preferred backend.
def --wrapped sessionattach [...args] {
    match (session-backend) {
        "tmux" => { ^tmux attach ...$args }
        "shpool" => { ^shpool attach ...$args }
        _ => { }
    }
}

# Detaching and making named sessions live in the scripts repo as the
# detachsession/detachtmux/detachshpool and makesession/maketmux/makeshpool
# commands (dispatchers + per-backend twins, alongside autosession and
# changesession). The ds*/ms* aliases below call those scripts.

# List sessions using the preferred backend (tmuxlist / shpoollist).
def --wrapped sessionlist [...args] {
    match (session-backend) {
        "tmux" => { ^tmuxlist ...$args }
        "shpool" => { ^shpoollist ...$args }
        _ => { }
    }
}

# return true if the current user is root
def i-am-root [] {
    ($env.UID? | default 1000) == 0
}

# print the contents of ~/.workstation (cached in $env.WORKSTATION)
def --env workstation [] {
    if not ("WORKSTATION" in $env) {
        let f = ([$env.HOME ".workstation"] | path join)
        $env.WORKSTATION = (if ($f | path exists) {
            open --raw $f | str trim
        } else {
            ""
        })
    }
    $env.WORKSTATION
}

# print the contents of ~/.vm (cached in $env.VM); empty when there is none
def --env vm [] {
    if not ("VM" in $env) {
        let f = ([$env.HOME ".vm"] | path join)
        $env.VM = (if ($f | path exists) {
            open --raw $f | str trim
        } else {
            ""
        })
    }
    $env.VM
}

# return true if this machine is my workstation
def --env on-my-workstation [] {
    let host = ($env.HOSTNAME? | default "")
    let ws = (workstation)
    if ($ws | is-not-empty) and ($host == $ws) { return true }
    if ($host | str contains "laptop") { return false }
    let user = ($env.USERNAME? | default "")
    if ($user | is-not-empty) and ($host | str starts-with ($user + "-")) { return true }
    false
}

# return true if this machine is my laptop
def on-my-laptop [] {
    let f = ([$env.HOME ".laptop"] | path join)
    if ($f | path exists) { return true }
    (($env.HOSTNAME? | default "") | str contains "laptop")
}

# return true if this is a non-production machine I use to get work done
def --env on-my-machine [] {
    (on-my-workstation) or (on-my-laptop)
}

# return true if this is a test host
def on-test-host [] {
    (($env.HOSTNAME? | default "") | str contains "test")
}

# return true if this is a dev host
def on-dev-host [] {
    (($env.HOSTNAME? | default "") | str contains "dev")
}

# return true if this is a production machine. Overridable: set
# $env.on-production-host = {|| ... } in an autoload file if the default
# (not-my-machine and not-test and not-dev) doesn't match your fleet.
# host-info consults this to decide whether to paint the hostname red in
# the prompt, so overriding is the only way to change that from user
# config.
$env.on-production-host = {||
    (not (on-my-machine)) and (not (on-test-host)) and (not (on-dev-host))
}
def --env on-production-host [] { do --env $env.on-production-host }

# return true if it's already obvious which host I'm on
def show-hostname-in-title [] {
    not (inside-tmux)
}

###################
# GENERAL FUNCTIONS

# print the age of a file in seconds
def age [file: path] {
    ((date now) - (ls -l $file | get 0.modified)) / 1sec
}

# look up a hostname in DNS, output A and AAAA records
def addr [host: string] {
    ^dig +noall +answer +search $host a $host aaaa | get-address-records
}

def ptr [ip: string] {
    ^dig +noall +answer -x $ip ptr | get-ptr-records
}

# read BIND-style DNS entries, print the A and AAAA records
def get-address-records [] {
    ^awk '$3 == "IN" && $4 ~ /^A/ { print $5 }'
}

# read BIND-style DNS entries, print the PTR records
def get-ptr-records [] {
    ^awk '$3 == "IN" && $4 == "PTR" { print $5 }'
}

# list this machine's IP addresses
def ips [] {
    ^ip -o a sh up primary scope global
    | lines
    | each {|line|
        let parts = ($line | split row -r '\s+')
        if ($parts | length) < 4 { return null }
        {iface: $parts.1, addr: $parts.3}
    }
    | compact
}
def addrs [] { ips }

# make a backup (file.bak) of each argument
def bak [...files: path] {
    for f in $files {
        let s = ($f | into string)
        ^mv -i -- $s ($s + ".bak")
    }
}

# restore a .bak file (or back the restore direction)
def unbak [...files: path] {
    for f in $files {
        let s = ($f | into string)
        if ($s | str ends-with ".bak") {
            let dest = ($s | str substring 0..<(-4))
            if ($s | path exists) { ^mv -i -- $s $dest }
        } else {
            let src = ($s + ".bak")
            if ($src | path exists) { ^mv -i -- $src $s }
        }
    }
}

# ring the terminal's bell
def bell [] {
    print -n (char bel)
}

# print the path from buildroot to PWD
def builddir [] {
    let root = (buildroot)
    if ($env.PWD == $root) {
        "."
    } else {
        $env.PWD | str replace ($root + "/") ""
    }
}

# print the directory that builds are relative to
def buildroot [] {
    projectroot
}

# print the name of the current project
def projectname [] {
    let root = (projectroot)
    if ($root | is-empty) { "" } else { ($root | path basename) }
}

# Walk parent directories from $env.PWD looking for any of the given
# marker names; return the absolute path of the first directory that
# contains one, or "" if nothing is found before reaching "/". Used by
# the projectroot fallback, and factored out so the closure body stays
# a plain expression (no reliance on `return` inside a closure).
def find-project-root [markers: list<string>] {
    mut d = $env.PWD
    loop {
        for m in $markers {
            if (([$d $m] | path join) | path exists) { return $d }
        }
        if $d == "/" { return "" }
        $d = ($d | path dirname)
    }
}

# print the root directory of the current project. The default dispatches
# to `^vcs rootdir` when the helper binary is on PATH, since it knows
# about all the backends (jj, git, hg, citc, p4) and keeps its own
# cache. When the binary is missing, fall back to walking parents for the
# common VCS markers. That parent walk is a nushell-specific exception to
# the "vcs owns VCS status" rule (see AGENTS.md): shrc.vcs has no shell-side
# walk to mirror -- its rootdir/projectroot just delegate to `command vcs
# rootdir` and return empty when vcs is absent -- but nu needs a working
# project root for inside-project / session startup even without it. The
# walk keeps no cache of its own: it's fast enough in nu and sidesteps
# cache-invalidation bugs.
#
# Overridable: set $env.projectroot = {|| ... } in an autoload file to
# plug in custom detection (workspace markers, monorepo layouts, ...).
# Other config.nu callers (inside-project, buildroot, projectname,
# want-shpool, maybe-start-session-and-exit, ...) dispatch through $env
# so the override propagates through the whole chain.
$env.projectroot = {||
    # Try `vcs rootdir` directly: it's the common case (vcs ships with
    # this repo and users normally have it installed) and skipping a
    # have-command pre-check halves the cost — one fork+exec instead
    # of two. When vcs isn't on PATH `^vcs` raises command-not-found
    # which the try catches; `null` is used as the sentinel because
    # `complete` always returns a record on success.
    let r = (try { ^vcs rootdir | complete } catch { null })
    if $r == null {
        find-project-root [".jj" ".hg" ".git" ".citc" ".p4config"]
    } else if $r.exit_code == 0 {
        $r.stdout | str trim
    } else {
        ""
    }
}
def projectroot [] { do $env.projectroot }

# cd to the real directory that the specified file is in, resolving symlinks
def --env cdfile [file: path] {
    cd (realdir $file)
}

# print the absolute path of the directory containing the specified file
def realdir [file: path] {
    ^readlink -f $file | str trim | path dirname
}

# make a directory and cd to it
def --env mcd [dir: string] {
    if ($dir | path exists) {
        print $"($dir) already exists"
    } else {
        mkdir $dir
        cd $dir
    }
}

# make a temporary directory and cd to it
def --env mtd [] {
    cd (^mktemp -d | str trim)
}

# search for a file in parent directories, print the first one found
def find-up [file: string] {
    mut dir = $env.PWD
    loop {
        let candidate = ([$dir $file] | path join)
        if ($candidate | path exists) { return $candidate }
        if $dir == "/" { return "" }
        $dir = ($dir | path dirname)
    }
}

# forward the first --lines lines of stdin unchanged, then run the given
# command on the remaining body. e.g. `ps | body grep ps` or
# `netstat -tn | body --lines 2 grep ':22\>'`. The default header count is
# 1. Nushell's parser reserves bare `-N` flags for commands that declare
# them, so shrc/fish's `body -2 grep ssh` shorthand is spelled
# `body --lines=2 grep ssh` here.
def body [--lines (-l): int = 1, ...args: string] {
    let all = ($in | lines)
    let headers = ($all | first $lines)
    let body_lines = ($all | skip $lines)
    for h in $headers { print $h }
    $body_lines | str join (char newline) | ^($args | first) ...($args | skip 1)
}

# delete a specific line number from a file in place
def delline [line: int, file: path] {
    # -i with an attached suffix is the one spelling GNU and BSD sed share
    ^sed -i.delline -e $"($line)d" $file
    rm -f $"($file).delline"
}

# see what changes a command would make to a file
# e.g. `trydiff mdformat README.md`
def trydiff [cmd: string, file: path] {
    let temp = ($"($file).trydiff.($nu.pid)")
    ^$cmd $file | save --force $temp
    # diff exits 1 when files differ, which is the common case here; don't
    # let nushell surface that as a command error.
    try { ^diff $file $temp }
    ^rm $temp
}

# replace a file with a sorted version of itself
def isort [file: path] {
    let tmp = (($file | into string) + ".bak")
    open --raw $file | lines | sort | str join (char newline) | $in + (char newline) | save --force $tmp
    ^mv $tmp $file
}

# print the full path to an executable, ignoring aliases and functions.
# The explicit is-empty check avoids `get 0.path?` crashing on an empty
# list; `?` only makes the column optional, not the row index.
def which-path [name: string] {
    let matches = (which $name | where type == "external")
    if ($matches | is-empty) {
        error $"($name) not found"
    } else {
        print ($matches | first | get path)
    }
}

# show the most recently changed files
def recent [count?: int, ...args: string] {
    let n = ($count | default 10)
    ^ls -t -1 ...$args | lines | first $n
}

# keep trying a command until it works
def retry [--sleep (-s): duration = 10sec, ...cmd: string] {
    loop {
        let ok = (try { ^($cmd | first) ...($cmd | skip 1); true } catch { false })
        if $ok { bell; break }
        sleep $sleep
    }
}

# remove the ssh known host from the specified line number
def rmkey [line: int] {
    let known = ([$env.HOME ".ssh" "known_hosts"] | path join)
    delline $line $known
}

# run a command with the first argument moved to the end
# e.g. first-arg-last grep ~/.history <args> runs grep <args> ~/.history
# With 1 arg it runs the command as-is (nothing to rearrange). 0 args
# is a usage error and surfaces as such rather than silently doing
# nothing, which would hide bugs in callers. Nushell's `get 1` errors
# on short lists, so the length guard avoids a confusing
# `access_beyond_end` crash.
def first-arg-last [...args: string] {
    match ($args | length) {
        0 => {
            error make {msg: "first-arg-last: usage: first-arg-last <command> [arg] [...]"}
        }
        1 => { ^($args | first) }
        _ => {
            let cmd = ($args | first)
            let first = ($args | get 1)
            let rest = ($args | skip 2)
            ^$cmd ...$rest $first
        }
    }
}

# pass leading -x options of a command to a different first positional arg.
# shift-options <command> <target> [-x ...] [args...]
# runs `<command> [-x ...] <target> [args...]`. Stops collecting options at
# the first non-option, at `-`, or at `--`.
def shift-options [command: string, target: string, ...args: string] {
    mut options = []
    mut rest = $args
    while ($rest | is-not-empty) {
        let head = ($rest | first)
        if ($head == "-") or ($head == "--") { break }
        if ($head | str starts-with "-") {
            $options = ($options | append $head)
            $rest = ($rest | skip 1)
        } else {
            break
        }
    }
    ^$command ...$options $target ...$rest
}

# convert a time from one timezone to another
def tz2tz [from: string, to: string, ...spec: string] {
    with-env { TZ: $to } { ^date -d $'TZ="($from)" ($spec | str join " ")' }
}

# convert from Unix timestamp in micros to a human-readable datetime
def udate [ts: int, ...fmt: string] {
    let secs = ($ts // 1000000)
    ^date -d $"@($secs)" ...$fmt
}

# convert from UTC to local time
def utc2 [spec: string] {
    ^date -d $'TZ="UTC" ($spec)'
}

# run a command under a custom ssh-agent. Overridable: set
# $env.with-agent = {|...cmd| ... } in an autoload file to wrap calls in
# `ssh-agent sh -c`, source a pinned $SSH_AUTH_SOCK, or whatever your
# flow needs. Callers (wcp, wsh) dispatch through $env so the override
# takes effect.
$env.with-agent = {|...cmd|
    ^($cmd | first) ...($cmd | skip 1)
}
def with-agent [...cmd] { do $env.with-agent ...$cmd }

# print the definition of the given command, alias, or function.
# Mirrors shrc's `what` (`whence -f` / `typeset -f`) and fish's `type`:
# for custom defs and aliases, print the source; for externals, print
# the absolute path; for nu built-ins and keywords, print the `which`
# row so the caller still gets something useful. The explicit `print`
# around `view source` is load-bearing: a bare `view source` at the
# end of a function returns a string, and intermediate return values
# get discarded when `what` is called from a longer pipeline/script.
def what [name: string] {
    let matches = (which $name)
    if ($matches | is-empty) {
        error $"($name) not found"
        return
    }
    let info = ($matches | first)
    match $info.type {
        "custom" | "alias" => { print (view source $name) }
        "external" => { print $info.path }
        _ => { print $info }
    }
}

# get a short version of the hostname for use in the prompt or window title
def short-hostname [] {
    let h = (($env.HOSTNAME? | default "") | split row "." | first)
    let user = ($env.USERNAME? | default "")
    if ($user | is-not-empty) {
        $h | str replace --regex $"^($user)-" ""
    } else {
        $h
    }
}

# print a short version of $PWD for the title: project name or basename
def short-pwd [] {
    let p = (projectname)
    if ($p | is-not-empty) { $p } else { $env.PWD | path basename }
}

# print project name, else basename of PWD
def project-or-pwd [] {
    let p = (projectname)
    if ($p | is-not-empty) { $p } else { $env.PWD | path basename }
}

# print the current session name (shpool or tmux), with trailing space
def session-name [] {
    if (in-shpool) {
        $"($env.SHPOOL_SESSION_NAME) "
    } else if (inside-tmux) {
        let s = (^tmux display-message -p '#S' | str trim)
        $"($s) "
    } else {
        ""
    }
}

# Resolve the session name for the current prompt. render-prompt warms
# $env._SESSION_NAME once per render so host-info and title reuse it instead
# of each forking `tmux display-message`. Falls back to session-name for
# direct callers (e.g. tests).
def prompt-session-name [] {
    if ($env._SESSION_NAME? != null) {
        $env._SESSION_NAME
    } else {
        session-name
    }
}

# Resolve the per-shell file publish-jobs writes a short summary of
# the current shell's job table to so a status-bar consumer (tmux,
# screen, ...) can display it without having to query a foreign
# shell's job table. Keyed by $TTY (the pty path) rather than the
# multiplexer's pane id so the same scheme works in any multiplexer,
# and outside of one. Returns "" (and publishing is silently disabled)
# when $TTY isn't a /dev/... path or when $XDG_RUNTIME_DIR isn't set
# -- a /tmp fallback would be a predictable, per-uid path that a
# local attacker could pre-create as a symlink for the prompt to
# truncate. $XDG_RUNTIME_DIR is per-user mode 0700 on modern Linux.
#
# Nushell has no exit hook, so unlike shrc/fish we can't reliably
# remove the file on shell exit. The file is rewritten every prompt
# while the shell is alive, so the worst case is a stale value until
# the next shell on the same pty publishes its own count.
def publish-jobs-file [] {
    let tty = ($env.TTY? | default "")
    if not ($tty | str starts-with "/dev/") { return "" }
    let xdg = ($env.XDG_RUNTIME_DIR? | default "")
    if ($xdg | is-empty) { return "" }
    $"($xdg)/shell-jobs($tty)"
}

# Write a single-line "%N command %M command ..." summary of the
# current shell's job table to publish-jobs-file (e.g. "%1 vi %2
# tail"). Called from render-prompt so the value refreshes on every
# prompt redraw. An empty file means "no jobs", so the consumer can
# just `cat` the file without further parsing. No-op when the publish
# file can't be resolved (no tty).
#
# Wrapped in try so a stale-but-set $XDG_RUNTIME_DIR (e.g. a long-
# lived tmux session whose /run/user/$UID was cleaned up) silently
# disables publishing for this prompt instead of surfacing the
# mkdir/save error and breaking render-prompt.
def publish-jobs [] {
    let file = (publish-jobs-file)
    if ($file | is-empty) { return }
    try {
        mkdir ($file | path dirname)
        let summary = (
            job list
            | each {|j|
                # `job spawn -d` lands in the `description` column on
                # 0.112.1+, in `tag` on earlier nushells; fall through
                # to `type` (always present) so the status bar shows
                # something useful (e.g. "thread") when neither is set.
                let label = (
                    $j.description?
                    | default $j.tag?
                    | default $j.type?
                    | default "job"
                )
                $"%($j.id) ($label)"
            }
            | str join " "
        )
        let content = if ($summary | is-empty) { "" } else { $summary + " " }
        $content | save --force --raw $file
    }
}

##################################
# ENVIRONMENT SETUP
# Set $PATH and other variables.

$env.CDPATH = [
    "."
    $env.HOME
]
# keep an inherited GOPATH (e.g. from ~/.env.local) instead of clobbering
# it. --empty so a set-but-empty GOPATH still gets the default, matching
# shrc's ${GOPATH:-$HOME}.
$env.GOPATH = ($env.GOPATH? | default --empty $env.HOME)

add-path "/usr/local/bin" "start"
add-path ([$env.HOME "android-sdk-linux" "platform-tools"] | path join) "start"
add-path ([$env.HOME "android-studio" "bin"] | path join) "start"
add-path ([$env.HOME "Android" "Sdk" "platform-tools"] | path join) "start"
add-path ([$env.HOME "depot_tools"] | path join) "start"
add-path ([$env.HOME "google-cloud-sdk" "bin"] | path join) "start"
add-path ([$env.HOME ".local" "bin"] | path join) "start"
add-path ([$env.HOME ".cargo" "bin"] | path join) "start"
add-path ([$env.HOME "bin"] | path join) "start"
add-path ([$env.GOPATH "bin"] | path join) "start"
add-path ([$env.HOME "scripts"] | path join) "start"

# scripts.home, scripts.work, etc. override scripts
let _scripts_dirs = (try { glob ($env.HOME + "/scripts.*") } catch { [] })
for dir in $_scripts_dirs {
    add-path ($dir | into string) "start"
}
let _opt_bins = (try { glob "/opt/*/bin" } catch { [] })
for dir in $_opt_bins {
    add-path ($dir | into string) "end"
}
add-path "/sbin" "end"
add-path "/usr/sbin" "end"

# fnm (Fast Node Manager): put its dir on PATH, then load its shell
# environment. FNM_PATH honours an existing override, else defaults to
# fnm's XDG install location. fnm speaks bash/zsh/fish but not nushell,
# so pull its vars via `--json` and add the node shims dir ourselves.
# Mirrors setup_fnm in shrc and config/fish/config.fish.
def --env setup-fnm [] {
    # Pick the default install dir the same way fnm's own installer does:
    # legacy ~/.fnm if present, else $XDG_DATA_HOME/fnm, else the macOS
    # Application Support dir, else ~/.local/share/fnm. FNM_PATH overrides.
    let fnm_path = (
        if ($env.FNM_PATH? | is-not-empty) {
            $env.FNM_PATH
        } else if ([$env.HOME ".fnm"] | path join | path exists) {
            [$env.HOME ".fnm"] | path join
        } else if ($env.XDG_DATA_HOME? | is-not-empty) {
            [$env.XDG_DATA_HOME "fnm"] | path join
        } else if ($nu.os-info.name == "macos") {
            [$env.HOME "Library" "Application Support" "fnm"] | path join
        } else {
            [$env.HOME ".local" "share" "fnm"] | path join
        }
    )
    # The standalone installer lives in that dir; add it when present. A
    # Homebrew/Cargo/release install puts fnm elsewhere on PATH and only
    # uses this as the data dir (created by fnm on demand), so don't gate
    # the env load on the dir existing.
    if ($fnm_path | path exists) { add-path $fnm_path "start" }
    if not (have-command fnm) { return }
    ^fnm env --json | from json | load-env
    # fnm links the node shims into $FNM_MULTISHELL_PATH/bin lazily (on the
    # first default/`fnm use`), so that dir may not exist yet at startup.
    # bash/zsh/fish get it unconditionally from `fnm env`; match that here
    # rather than using add-path, which would drop the not-yet-created dir
    # and leave node/npm off PATH until the next reload.
    let shim = ([$env.FNM_MULTISHELL_PATH "bin"] | path join)
    $env.PATH = ([$shim] ++ ($env.PATH | where {|p| $p != $shim }))
}

# brew is often off-PATH (Linuxbrew's prefix isn't on the default PATH), so
# fall back to known locations; $BREW overrides the search (tests).
def --env setup-brew [] {
    let brew = (
        if (have-command brew) {
            (which brew | get 0.path?)
        } else {
            [
                ($env.BREW? | default "")
                "/opt/homebrew/bin/brew"
                "/usr/local/bin/brew"
                "/home/linuxbrew/.linuxbrew/bin/brew"
                ([$env.HOME ".linuxbrew" "bin" "brew"] | path join)
            ] | where {|p| ($p | is-not-empty) and ($p | path exists) } | get 0?
        }
    )
    if ($brew | is-empty) { return }
    let prefix = ($brew | path dirname | path dirname)
    # nu can't run `brew shellenv`, so set by hand what it would export.
    $env.HOMEBREW_PREFIX = $prefix
    $env.HOMEBREW_CELLAR = ([$prefix "Cellar"] | path join)
    # The Homebrew git repo is at $prefix/Homebrew (Linuxbrew, Intel macOS) or
    # the prefix itself (Apple silicon); pick whichever exists.
    let repo = ([$prefix "Homebrew"] | path join)
    $env.HOMEBREW_REPOSITORY = (if ($repo | path exists) { $repo } else { $prefix })
    add-path ([$prefix "bin"] | path join) "start"
    add-path ([$prefix "sbin"] | path join) "start"
    let man = ([$prefix "share" "man"] | path join)
    $env.MANPATH = (if ($env.MANPATH? | is-not-empty) { $"($man):($env.MANPATH):" } else { $"($man):" })
    let info = ([$prefix "share" "info"] | path join)
    $env.INFOPATH = (if ($env.INFOPATH? | is-not-empty) { $"($info):($env.INFOPATH)" } else { $"($info):" })
}

# Before fnm: a Homebrew-installed fnm is only reachable once brew's prefix is
# on PATH.
setup-brew
setup-fnm

$env.LESS = "-R"
let _lessopen_script = ([$env.HOME "scripts" "lessopen"] | path join)
if ($_lessopen_script | path exists) {
    $env.LESSOPEN = $"|($_lessopen_script) %s"
}

let _inputrc = ([$env.HOME ".inputrc"] | path join)
if ($_inputrc | path exists) { $env.INPUTRC = $_inputrc }
let _editrc = ([$env.HOME ".editrc"] | path join)
if ($_editrc | path exists) { $env.EDITRC = $_editrc }

# default programs
if (is-runnable "vi")       { $env.EDITOR = "vi" }
if (is-runnable "vim")      { $env.EDITOR = "vim" }
if (is-runnable "editline") { $env.EDITOR = "editline" }
if (is-runnable "more")     { $env.PAGER  = "more" }
if (is-runnable "less")     { $env.PAGER  = "less" }
if (is-runnable "meld") and (is-env-set "DISPLAY") {
    $env.DIFF = "meld"
}

# program defaults
$env.BLOCKSIZE = "1024"
$env.CLICOLOR = "true"
$env.GREP_COLOR = "4"
$env.GREP_COLORS = "mt=4"

# colors for ls
let _term = ($env.TERM? | default "")
if ($_term in ["linux" "putty" "vt220"]) {
    # colors for white on black
    $env.LSCOLORS = "ExFxxxxxCxxxxx"
    $env.LS_COLORS = "no=00:fi=00:di=01;34:ln=01;35:so=00;00:bd=00;00:cd=00;00:or=01;31:pi=00;00:ex=01;32"
} else {
    # colors for black on white
    $env.LSCOLORS = "exfxxxxxcxxxxx"
    $env.LS_COLORS = "no=00:fi=00:di=00;34:ln=00;35:so=00;00:bd=00;00:cd=00;00:or=00;31:pi=00;00:ex=00;32"
}

##############################
# PROMPT / TERMINAL FUNCTIONS
# A first line showing host/dir/auth, a separator bar, and a simple prompt
# character. VCS info is delegated to `vcs prompt-info` when the helper
# binary is available; the rest is composed in nu from host-info,
# dir-info, and auth-info.

# Print the argument wrapped in ANSI color escapes. Nushell prints the ANSI
# sequences unconditionally; callers that don't want color should set
# $env.NO_COLOR and strip them. `red` shadows the /bin/red binary.
def blue   [...args: string] { $"(ansi blue)($args | str join ' ')(ansi reset)" }
def green  [...args: string] { $"(ansi green)($args | str join ' ')(ansi reset)" }
def red    [...args: string] { $"(ansi red)($args | str join ' ')(ansi reset)" }
def yellow [...args: string] { $"(ansi yellow)($args | str join ' ')(ansi reset)" }

# The terminal's width, or 80 when there isn't a terminal.
#
# `term size` reports 0 columns when stdout is not a terminal -- a redirected
# prompt, a test harness, a CI runner -- and 0 is not a width. The `try` around
# it catches an *error*; a successful 0 sails through, and every caller then
# renders nothing. Matches config/mesh/rc.mesh's `terminal-width`.
def terminal-width [] {
    let cols = (try { term size | get columns } catch { 80 })
    if $cols <= 0 { 80 } else { $cols }
}

# print a bar of length $n
def bar [n: int] {
    if $n <= 0 { "" } else {
        1..$n | each {|_| "―" } | str join
    }
}

# print a leading space before $args if $args is non-empty
def maybe-space [...args: string] {
    let s = ($args | str join " ")
    if ($s | is-not-empty) { $" ($s)" } else { "" }
}

# format a duration (given as nanoseconds or a duration) as h/m/s
def format-duration [d: duration] {
    let total = ($d / 1sec | into int)
    let hours = ($total // 3600)
    let minutes = (($total - ($hours * 3600)) // 60)
    let seconds = ($total - ($hours * 3600) - ($minutes * 60))
    if $hours > 0 {
        $"($hours) hours ($minutes) minutes ($seconds) seconds"
    } else if $minutes > 0 {
        $"($minutes) minutes ($seconds) seconds"
    } else if $seconds > 1 {
        $"($seconds) seconds"
    } else {
        ""
    }
}

# print error status and/or "took <duration>" for the previous command.
# Mirrors shrc's last_job_info: red error on non-zero exit, yellow
# duration when above format-duration's display threshold. Both parts
# appear on one line (space-separated) followed by a newline, matching
# the bash/fish format. Returns "" when no command just finished.
def last-job-info [] {
    let exit_code = ($env.CMD_EXIT_CODE? | default 0)
    let dur = ($env.CMD_DURATION? | default 0sec)
    let error_part = if $exit_code == 130 {
        (red "interrupted")
    } else if $exit_code != 0 and $exit_code != 148 {
        (red $"status ($exit_code)")
    } else {
        ""
    }
    let duration_str = (format-duration $dur)
    let duration_part = if ($duration_str | is-empty) { "" } else {
        (yellow $"took ($duration_str)")
    }
    if ($error_part | is-empty) and ($duration_part | is-empty) {
        ""
    } else if ($error_part | is-empty) {
        $duration_part + (char newline)
    } else if ($duration_part | is-empty) {
        $error_part + (char newline)
    } else {
        $error_part + " " + $duration_part + (char newline)
    }
}

# wrapper around `vcs prompt-info` so dir-info (and anything else that
# wants VCS prompt data) has a single override point. Overridable: set
# $env.prompt-info = {|flags| ... } in an autoload file.
$env.prompt-info = {|flags: list<string>|
    try { ^vcs prompt-info ...$flags | str trim } catch { "" }
}
def prompt-info [...flags: string] { do $env.prompt-info $flags }

# wrapper around `vcs unmerged` so render-prompt has a single override
# point and tests can stub it cheaply. Overridable: set $env.unmerged =
# { ... } in an autoload file.
$env.unmerged = { try { ^vcs unmerged | str trim } catch { "" } }
def unmerged [] { do $env.unmerged }

# print the hostname and session tag for the preprompt line.
# Hostname is red on production hosts. The session tag is a green session
# name when attached to a shpool or tmux session, or a yellow warning naming
# the backend that would start when not: $SESSION_BACKEND if set, else the
# session-backend the gating would pick (shpool by default), falling back to
# shpool.
def host-info [] {
    let h = (short-hostname)
    let host = if (on-production-host) { red $h } else { $h }
    let root_info = if (i-am-root) { $"[(red 'root')] " } else { "" }
    let session = (prompt-session-name | str trim)
    let tag = if ($session | is-not-empty) {
        $" (green $session)"
    } else {
        let want = ($env.SESSION_BACKEND? | default "")
        let want = if ($want | is-empty) { (session-backend) } else { $want }
        let backend = if ($want | is-empty) { "shpool" } else { $want }
        $" (yellow $backend)"
    }
    $root_info + $host + $tag
}

# replace a leading $HOME in $PWD with "~"
def tilde-pwd [] {
    let home = ($env.HOME? | default "")
    let pwd = $env.PWD
    if ($home | is-empty) { return $pwd }
    if $pwd == $home {
        "~"
    } else if ($pwd | str starts-with $"($home)/") {
        $"~($pwd | str substring ($home | str length)..)"
    } else {
        $pwd
    }
}

# print the directory info for the preprompt line. Try `vcs prompt-info`
# (one fork); outside a repo the binary prints nothing, so we fall back
# to a tilde-expanded $PWD. The whole thing is wrapped in blue.
def dir-info [] {
    let color_flag = if (($env.NO_COLOR? | default "") | is-empty) { "--color=always" } else { "--color=never" }
    let info = (prompt-info $color_flag)
    let text = if ($info | is-empty) { (tilde-pwd) } else { $info }
    blue $text
}

# print the first line of the preprompt: host + dir + auth.
# Composed in nu from host-info, dir-info, and auth-info. The VCS part
# is delegated to `vcs prompt-info`; the rest is pure nu. auth-info is
# captured once so ssh-add -L runs a single time per prompt (need-auth
# would double that).
def --env prompt-line [] {
    let authpart = (auth-info)
    let base = $"(host-info) (dir-info)"
    if ($authpart | is-empty) { $base } else { $"($base) ($authpart)" }
}

# print the string that should be used as the xterm title.
# Format: "<hostname> <session> <project-or-pwd>", matching the session tag
# used in host-info. Each leading part is omitted when empty.
def title [] {
    let session = (prompt-session-name | str trim)
    let tag = if ($session | is-not-empty) { $"($session) " } else { "" }
    let parts = if (show-hostname-in-title) {
        [(short-hostname) " " $tag (project-or-pwd)]
    } else {
        [$tag (project-or-pwd)]
    }
    $parts | str join
}

# return the OSC escape sequence to set the terminal window title, or
# "" for terminals that don't understand xterm-style titles. Mirrors
# the common cases from shrc's init_title_sequences.
def title-escape [t: string] {
    let term = ($env.TERM? | default "")
    let supported = (
        ($term == "xterm") or ($term | str starts-with "xterm-") or
        ($term == "rxvt")  or ($term | str starts-with "rxvt-")  or
        ($term == "aixterm") or ($term == "dtterm") or
        ($term == "putty")   or ($term | str starts-with "putty-") or
        ($term == "kitty")
    )
    if $supported {
        $"(char -u "1b")]0;($t)(char bel)"
    } else {
        ""
    }
}

# Print a character that should be the last part of the prompt.
# `>` is nushell's native convention, deliberately different from
# bash/zsh's `$`: seeing `>` at the prompt is a hint that this is
# nushell, i.e. which syntax is live. Each shell uses its own native
# glyph so the prompt doubles as a which-shell-am-I-in cue. When
# root, the glyph is the same (`>`) but coloured red; host-info also
# prepends a red [root] tag so the "you are root" cue is visible
# even without colour.
def ps1-character [] {
    if (i-am-root) { red ">" } else { ">" }
}

# return the bell character for xterm-family terminals so the caller
# can inline it into the prompt; returns "" otherwise. Silent in other
# terminals since the BEL byte would print literally.
def flash-terminal [] {
    let t = ($env.TERM? | default "")
    if ($t == "xterm") or ($t | str starts-with "xterm-") {
        (char bel)
    } else {
        ""
    }
}

# the main Nushell PROMPT_COMMAND callback.
# Outputs (optional) last-job-info line, sets the xterm title, optionally
# rings the bell, then prints newline + separator bar + CR + prompt-line.
# The CR overwrites the start of the bar, leaving the trailing bar chars
# visible after the prompt line.
#
# The leading (ansi reset) is the documented workaround for reedline's
# hardcoded DEFAULT_PROMPT_COLOR (green): anything in PROMPT_COMMAND
# output without its own SGR code gets wrapped in green. Without the
# reset, the uncolored hostname and separator bar would render green.
# See https://www.nushell.sh/book/coloring_and_theming.html
def --env render-prompt [] {
    let info = (last-job-info)
    # Warm the session name once so host-info and title reuse it instead of
    # each forking `tmux display-message`. Cleared at the end so the cache is
    # scoped to this render and direct callers stay fresh.
    $env._SESSION_NAME = (session-name)
    let sep = (bar (terminal-width))
    let line = (prompt-line)
    let nl = (char newline)
    let cr = (char cr)
    let title_seq = (title-escape (title))
    let bell = (flash-terminal)
    let unmerged_out = (unmerged)
    let unmerged_segment = if ($unmerged_out | is-empty) { "" } else { $"($unmerged_out)($nl)" }
    publish-jobs
    hide-env --ignore-errors _SESSION_NAME
    $"(ansi reset)($bell)($info)($title_seq)($nl)($sep)($cr)($line) ($nl)($unmerged_segment)((ps1-character)) "
}

def render-right-prompt [] { "" }

# used by Nushell's transient prompt (shown for previous prompts) so the
# separator bar and VCS line aren't repeated in scrollback.
def render-transient-prompt [] {
    $"(ansi reset)((ps1-character)) "
}

#########################
# INTERACTIVE: ALIASES AND COMMANDS
# Short command wrappers for everyday use. Defined with `def` (rather than
# `alias`) so they can accept arguments consistently and still work when
# shadowing Nushell builtins.

def c  [...args] { ^less --quit-if-one-screen --no-init ...$args }
def --env cdf [file: path] { cdfile $file }

# search code files: rg restricted to source-code globs (parity with
# shrc/fish cg). --wrapped so rg flags (cg -i PATTERN) pass through
# instead of being parsed as flags of this command.
def --wrapped cg [...args: string] {
    ^rg --follow --line-number --glob '{*.c,*.h,*.cc,*.cpp,*.hh,*.coffee,*.go,*.hs,*.java,*.js,*.pl,*.py,*.sh,*.rb,*.swig,*.ts}' ...$args
}
def ct [...args]  { ^ctags -R ...$args }
def cx [...args]  { ^chmod +x ...$args }
def diga [...args] { ^dig +noall +answer +search ...$args }
def digs [...args] { ^dig +short +search ...$args }
def --env download [...args] {
    cd ([$env.HOME "Downloads"] | path join)
    ^wget ...$args
}
def e [...args] { ^($env.EDITOR? | default "vim") ...$args }
def eg [...args] { ^grep --binary-files=without-match --line-number -E ...$args }
def f [id?: int] {
    if $id == null { job unfreeze } else { job unfreeze $id }
}
def g [...args] { ^grep --binary-files=without-match --line-number ...$args }

def gh-search [...args] {
    # Note that grep options must go after ~/.history.
    ^grep -a ...$args ([$env.HOME ".history"] | path join)
}
def gitdir [...args] { ^git rev-parse --git-dir ...$args }
def github [...args] { ^gh ...$args }
def --env gl [] { cd "/var/log" }
def h [...args] { ^head ...$args }
def headers [...args] { ^curl --location --include --silent --show-error --output /dev/null --dump-header - ...$args }
def hms [...args] { ^date '+%H:%M:%S' ...$args }
def hmsns [...args] { ^date '+%H:%M:%S.%N' ...$args }
def hosts [...args] { ^getent hosts ...$args }
def ipy  [...args] { ^ipython ...$args }
def ipy3 [...args] { ^ipython3 ...$args }
def killcode [...args] { ^pkill -f /usr/share/code/code ...$args }
def kssh [...args] { ^ssh -o PreferredAuthentications=publickey ...$args }

# ls wrappers: prefer the `l` tool if installed, else GNU coreutils `ls`.
# Defined as custom commands (not alias) so they always take a path arg.
def l [...args: string] {
    if (have-command "l") {
        ^l -K -v -e -x ...$args
    } else {
        ^ls --color=auto -v -b -x ...$args
    }
}
def ll [...args: string] {
    if (have-command "l") {
        ^l -K -v -e -x -p -T -B -V -h --time-style=relative ...$args
    } else {
        ^ls --color=auto -v -b -x -l ...$args
    }
}
def lt [...args: string] {
    if (have-command "l") {
        ^l -K -v -e -x -T -t ...$args
    } else {
        ^ls --color=auto -v -b -x -l -t ...$args
    }
}
def l1 [...args: string] { l "-1" ...$args }
def la [...args: string] { l "-a" ...$args }
def lc [...args: string] { l "-C" ...$args }
def latest [...args: string] { recent 1 ...$args }

def lssock [...args] { ^lsof -a -n -P -i ...$args }
def lss [...args] { lssock ...$args }

def j [] { job list }

# Clone/cd into a repo, then start a session (shpool by default, tmux when
# WANT_SHPOOL=0 or shpool is missing) matching the new vcs rootdir.
# autosession only runs if the
# underlying command succeeds (a non-zero external exit throws, which the
# try/catch turns into $ok = false), so a failed clone/cd doesn't spawn a
# stray session. `--wrapped` so flags pass through to the underlying command
# instead of nushell's parser catching them on the wrapper.
def --wrapped jd  [...args] { if (try { ^jjd  ...$args;    true } catch { false }) { autosession } }
def --wrapped hd  [...args] { if (try { ^hgd  ...$args;    true } catch { false }) { autosession } }
def --wrapped gd  [...args] { if (try { ^gitd ...$args;    true } catch { false }) { autosession } }
def --wrapped mjd [...args] { if (try { ^jjd  -f ...$args; true } catch { false }) { autosession } }
def --wrapped mhd [...args] { if (try { ^hgd  -f ...$args; true } catch { false }) { autosession } }
def --wrapped mgd [...args] { if (try { ^gitd -f ...$args; true } catch { false }) { autosession } }

def m [...args] { ^make -f .Makefile ...$args }
def ml [] { m lint }
def mt [] { m test }

def n [] { ^date '+%Y%m%d%H%M%S' }
def now [] { ^date '+%Y-%m-%dT%H:%M:%S' }
def nowns [] { ^date '+%Y-%m-%dT%H:%M:%S.%N' }
def nv [...args] { ^nvim ...$args }

def p [...args] { ^($env.PAGER? | default "less") ...$args }
def phup [...args] { ^pkill -HUP ...$args }
def psg [...args] { psgrep ...$args }
def psu [...args] { ^ps -o user,pid,start,time,pcpu,stat,cmd ...$args }
def pr [] { projectroot }
def py  [...args] { ^python ...$args }
def py2 [...args] { ^python2 ...$args }
def py3 [...args] { ^python3 ...$args }
def --env rd [] {
    let root = (projectroot)
    if ($root | is-not-empty) { cd $root }
}
def rg [...args] { ^rg --follow --line-number ...$args }
def rh [...args] { gh-search ...$args | last 20 }
def s [...args] { ^subl ...$args }
def spell [...args] { ^aspell -a ...$args }
def sr [...args] { ^ssh -l root ...$args }
def symlink [...args] { ^ln --symbolic --relative ...$args }
def t  [...args] { ^tail ...$args }
def tf [...args] { t "-f" ...$args }
def tl [] { t "-f" "/var/log/syslog" }
def today [] { ^date '+%Y-%m-%d' }
def userctl [...args] { ^systemctl --user ...$args }
def userjournal [...args] { ^journalctl --user ...$args }
def userjnl [...args] { userjournal ...$args }
def view [...args] { ^vim -R -c ':set mouse=' ...$args }
def v    [...args] { view ...$args }
def vl [] { view /var/log/syslog }
def wcp [...args] { with-agent "scp" ...$args }
def wsh [...args] { with-agent "ssh" ...$args }
def x  [code: int = 0] { xa $code }
def xa [code: int = 0] { exit $code }
def xevkey [...args] { ^xev -event keyboard ...$args }
def xr [...args] { with-env { DISPLAY: ":0.0" } { ^xrandr ...$args } }

# ps with useful default options
def psc [...args] {
    ^ps -w -o user,pid,ppid,pgid,start_time,pcpu,rss,comm=EXE ...$args -o args=ARGS
}

# pgrep with default ps options
# psgrep [<ps options>] <pattern>
def psgrep [...args: string] {
    let pattern = ($args | last)
    let ps_args = ($args | drop 1)
    let pids = (^pgrep -d , -f $pattern | str trim)
    if ($pids | is-empty) {
        error $"No processes matching ($pattern)"
    } else {
        psc "-p" $pids ...$ps_args
    }
}

# list processes in the specified process group
def pgroup [...args] { ^pgrep -g ...$args }

# grep for a pattern in environments of matching processes
def pegrep [env_pattern: string, proc_pattern: string] {
    let pids = (^pgrep -f $"^($proc_pattern)" | lines)
    for pid in $pids {
        let head = (^ps -o pid= -o args= -p $pid | str trim)
        let envgrep = (envgrep $env_pattern $pid | str trim)
        print $"($head) ($envgrep)"
    }
}
def peg [env_pattern: string, proc_pattern: string] { pegrep $env_pattern $proc_pattern }

# grep for a pattern in the env of the given pids
def envgrep [pattern: string, ...pids: string] {
    for pid in $pids {
        ^grep -z $pattern $"/proc/($pid)/environ"
    }
}

# jc/sc/uc: journalctl/systemctl wrappers
def jc [...args] { ^journalctl --no-hostname ...$args }
def sc [...args] { ^systemctl ...$args }
def uc [...args] { ^systemctl --user ...$args }

# reload this config (exec a new shell — Nushell's `source` requires a
# constant path, so a genuine in-place reload is not supported)
def rerc [] {
    exec nu
}

###############################
# PACKAGE MANAGER ABSTRACTIONS
# Thin aliases over the `package` helper script, which dispatches to
# dnf, yum, or apt-get depending on what's available.  Aliases rather
# than `def` wrappers so flags pass through without nushell's parser
# catching them (same rationale as the VCS aliases below).

alias update     = ^package update
alias search     = ^package search
alias install    = ^package install
alias installed  = ^package installed
alias uninstall  = ^package uninstall
alias reinstall  = ^package reinstall
alias autoremove = ^package autoremove
alias upgrade    = ^package upgrade
alias versions   = ^package versions
alias info       = ^package info
alias files      = ^package files
alias listfiles  = ^package listfiles
alias depends    = ^package depends
alias rdepends   = ^package rdepends

#######################
# VCS ALIASES
# Thin aliases over the `vcs` helper binary. These are aliases rather
# than `def` wrappers for two reasons:
#
#   1. `alias X = ^vcs X` is a parse-time substitution, so flags pass
#      through to ^vcs without nushell's flag parser catching them on
#      the wrapper. With `def X [...args] { ^vcs X ...$args }` typing
#      `ci -m "msg"` errors with `unknown flag -m` because the custom
#      command's signature doesn't declare it. `def --wrapped` works
#      too, but alias is shorter and expresses the intent better.
#
#   2. If `vcs` isn't on PATH, calling one of these surfaces a clear
#      "command not found" error instead of silently doing nothing as
#      the previous `if (have-command "vcs") { ... }` dispatcher did.
#
# TODO: this list is hand-maintained and drifts from shrc.vcs / the
# `vcs` binary's actual command set. The `vcs` binary supports
# `--list-commands` which prints every subcommand; we should generate
# this file from that output. shrc.vcs and config/mesh/rc.mesh both do
# so already, which leaves this file and config/elvish/rc.elv as the
# two that still restate the list. nu cannot follow directly: `def`
# takes a literal name and is resolved at parse time, and there is no
# `eval`, so a computed name has to reach nu through a generated file
# it `source`s -- which is what the options below are about.
# Options under consideration:
#   (a) A nu generator script invoked from vcs/Makefile's install
#       target, writing $nu.default-config-dir/vcs-aliases.nu, which
#       config.nu then `source`s with a const path.
#   (b) Run the generator from profile/xsession on login so machines
#       that never `make install` still get the aliases in sync.
# Whatever shape this takes, the canonical list should be the binary
# itself, not a file in this repo. The list below is missing roughly
# half of what the binary ships (blame, drop, evolve, rebase, resolve,
# restore, squash, status, track, uncommit, undo, etc.).

alias add         = ^vcs add
alias amend       = ^vcs amend
alias annotate    = ^vcs annotate
alias base        = ^vcs base
alias branch      = ^vcs branch
alias branches    = ^vcs branches
alias changed     = ^vcs changed
alias changelog   = ^vcs changelog
alias changes     = ^vcs changes
alias checkout    = ^vcs checkout
alias commit      = ^vcs commit
alias commitforce = ^vcs commitforce
alias diffs       = ^vcs diffs
alias fix         = ^vcs fix
alias graph       = ^vcs graph
alias incoming    = ^vcs incoming
alias lint        = ^vcs lint
alias map         = ^vcs map
alias outgoing    = ^vcs outgoing
alias pending     = ^vcs pending
alias precommit   = ^vcs precommit
alias presubmit   = ^vcs presubmit
alias pull        = ^vcs pull
alias push        = ^vcs push
alias recommit    = ^vcs recommit
alias revert      = ^vcs revert
alias review      = ^vcs review
alias reword      = ^vcs reword
alias submit      = ^vcs submit
alias submitforce = ^vcs submitforce
alias unknown     = ^vcs unknown
alias upload      = ^vcs upload
alias uploadchain = ^vcs uploadchain

# short aliases — hand-picked, not generated
alias am = ^vcs amend
alias ci = ^vcs commit
alias di = ^vcs diffs
alias gr = ^vcs graph
alias lg = ^vcs graph
alias ma = ^vcs review
alias st = ^vcs status

# clone a version control system repo based on the URL
def clone [url: string, ...args: string] {
    if ($url | str ends-with ".git") {
        if (have-command "jj") {
            ^jj git clone $url ...$args
        } else if (confirm "jj is not installed. Clone using git") {
            ^git clone $url ...$args
        }
    } else if ($url | str contains "/hg") {
        ^hg clone $url ...$args
    }
}

#######################
# SESSION ALIASES
# Session-manager verbs, named {verb}{backend}: verb is a(uto), c(hange),
# d(etach), or m(ake); backend is s (session: pick tmux/shpool via
# session-backend), sp (shpool), or tm (tmux). The *s spellings follow the
# active backend; *sp/*tm force one. auto* attach-or-create at startup,
# change* are the fzf switchers, detach*/make* detach or create named
# sessions. All but auto* live in the scripts repo (so the *sp/*tm aliases call
# those externals); auto* stay nu defs that pass through to the autoshpool/
# autotmux binaries. Mirrors shrc/fish.
#
# cs/ds/ms are defs, not aliases, so they can pass session-backend (which
# honours WANT_SHPOOL/WANT_TMUX and the $SESSION_BACKEND preference) as
# SESSION_BACKEND: the *s scripts dispatch on
# $TMUX/$SHPOOL_SESSION_NAME/$SESSION_BACKEND then fall back to whichever
# backend is installed (shpool first), so an opted-in tmux user
# (WANT_SHPOOL=0) outside a session would otherwise get the scripts' default
# -- the scripts can't see the WANT_* opt-outs.
# When session-backend is empty and we aren't in a session, they no-op rather
# than trigger that fallback (see skip-session-script).
# cs additionally exits the shell after a shpool switch (the script detaches us
# and the outer autoshpool loop attaches the target, like switchsession); tmux
# switches in place, so only exit when in a shpool session. A cancelled (ESC) or
# failed picker propagates its non-zero status (aborting cs before the exit
# guard), matching shrc/fish, so we stay put and $? reflects the picker.

alias as  = autosession
alias asp = autoshpool
alias atm = autotmux
# skip-session-script is true when no backend is wanted/available and we aren't
# already in a session, so cs/ds/ms do nothing instead of letting the script
# fall back to tmux for a WANT_TMUX=0 user (matches autosession/switchsession).
def skip-session-script [backend: string] {
    ($backend | is-empty) and (($env.TMUX? | default "") | is-empty) and (($env.SHPOOL_SESSION_NAME? | default "") | is-empty)
}
def --wrapped cs [...args] {
    let backend = (session-backend)
    if (skip-session-script $backend) { return }
    # Run the picker directly (no try/catch that would swallow its status, same
    # as ms/msp): a cancelled (ESC) or failed picker aborts cs and propagates the
    # non-zero status, so `cs and ...` and $? see the failure instead of a fake
    # success; a successful switch falls through to the exit guard and returns 0.
    with-env { SESSION_BACKEND: $backend } { ^changesession ...$args }
    # Only the no-arg picker path switches (--list/--preview/--help just print),
    # so gate the exit on empty args. And changesession dispatches on $TMUX
    # before $SHPOOL_SESSION_NAME, so a tmux session nested in shpool switches in
    # place and must stay: only exit when shpool was picked (in shpool, not tmux).
    if ($args | is-empty) and (($env.TMUX? | default "") | is-empty) and (($env.SHPOOL_SESSION_NAME? | default "") | is-not-empty) { exit }
}
def --wrapped csp [...args] {
    ^changeshpool ...$args
    if ($args | is-empty) and (($env.SHPOOL_SESSION_NAME? | default "") | is-not-empty) { exit }
}
alias ctm = ^changetmux
def --wrapped ds [...args] {
    let backend = (session-backend)
    if (skip-session-script $backend) { return }
    with-env { SESSION_BACKEND: $backend } { ^detachsession ...$args }
}
alias dsp = ^detachshpool
alias dtm = ^detachtmux
# make* mirror change*'s exit handling: inside a shpool session makeshpool hands
# the new session to autoshpool's loop via request_switch (detaching us), so the
# parked shell must exit. make always targets a named session (no no-arg picker
# path), so there's no empty-args gate; exit when shpool was the backend that ran
# (in shpool, not tmux). msp forces shpool. Run the make directly (no try/catch
# that would swallow its status): a failed make aborts and the error propagates,
# while a success falls through to the exit guard and returns cleanly.
def --wrapped ms [...args] {
    let backend = (session-backend)
    if (skip-session-script $backend) { return }
    with-env { SESSION_BACKEND: $backend } { ^makesession ...$args }
    if (($env.TMUX? | default "") | is-empty) and (($env.SHPOOL_SESSION_NAME? | default "") | is-not-empty) { exit }
}
def --wrapped msp [...args] {
    ^makeshpool ...$args
    if (($env.SHPOOL_SESSION_NAME? | default "") | is-not-empty) { exit }
}
alias mtm = ^maketmux

######################
# INTERACTIVE: PROMPT / HOOKS
# Install the prompt closures on the first interactive run. Nushell reads
# config.nu for interactive sessions by default, so this section always
# runs in the interactive case.

$env.PROMPT_COMMAND = {|| render-prompt }
$env.PROMPT_COMMAND_RIGHT = {|| render-right-prompt }
$env.PROMPT_INDICATOR = ""
$env.PROMPT_INDICATOR_VI_INSERT = ""
$env.PROMPT_INDICATOR_VI_NORMAL = ""
$env.PROMPT_MULTILINE_INDICATOR = "_ "
$env.TRANSIENT_PROMPT_COMMAND = {|| render-transient-prompt }
$env.TRANSIENT_PROMPT_INDICATOR = ""
$env.TRANSIENT_PROMPT_INDICATOR_VI_INSERT = ""
$env.TRANSIENT_PROMPT_INDICATOR_VI_NORMAL = ""
$env.TRANSIENT_PROMPT_MULTILINE_INDICATOR = ""

# Nushell config tweaks: edit mode, history, etc.
$env.config = ($env.config | upsert edit_mode "emacs")
$env.config = ($env.config | upsert show_banner false)
$env.config = ($env.config | upsert history.file_format "plaintext")
$env.config = ($env.config | upsert history.max_size 100000)

# Word keys, as shrc sets them for bash and zsh: Ctrl-Left/Right move a
# word, Ctrl-Backspace (^H, which is Ctrl-H without the kitty keyboard
# protocol) and Alt-Backspace cut the word before the cursor, Ctrl-Delete
# the one after. Reedline has no quote-aware word, so these are its big
# (whitespace-separated) words, the nearest to a shell word: a quoted
# string with a space in it takes two cuts, where bash, zsh and fish take
# one. Nushell's defaults use its small words, which stop at punctuation.
# The backward cuts stay out of vi normal mode, where the cursor sits on
# the last character rather than after it.
$env.config = ($env.config | upsert keybindings (
    $env.config.keybindings? | default [] | append [
        {name: word_left, modifier: control, keycode: left, mode: [emacs vi_insert vi_normal],
         event: {edit: movebigwordleft}}
        {name: word_right, modifier: control, keycode: right, mode: [emacs vi_insert vi_normal],
         event: {until: [{send: historyhintwordcomplete} {edit: movebigwordrightstart}]}}
        {name: cut_word_left, modifier: control, keycode: backspace, mode: [emacs vi_insert],
         event: {edit: cutbigwordleft}}
        {name: cut_word_left_ctrl_h, modifier: control, keycode: char_h, mode: [emacs vi_insert],
         event: {edit: cutbigwordleft}}
        {name: cut_word_left_alt, modifier: alt, keycode: backspace, mode: [emacs vi_insert],
         event: {edit: cutbigwordleft}}
        {name: cut_word_right, modifier: control, keycode: delete, mode: [emacs vi_insert vi_normal],
         event: {edit: cutbigwordright}}
    ]
))

# Tab matches a subsequence, so `mp<TAB>` offers "My Pictures". Parity
# with the `r:|?=**` fallback in shrc's zsh matcher-list and with fish's
# pager, which drops from prefix to substring to subsequence on its own.
# Nushell defaults to prefix-only; bash's readline has no equivalent.
$env.config = ($env.config | upsert completions.algorithm "fuzzy")

# --- Typed input stands out from output ---
# Parity with zsh's `zle_highlight=(default:bold)`, fish's
# `fish_color_command --bold` and the bold PS1 tail in shrc. Reedline
# colours input per syntax shape rather than as one block, so there's no
# single switch: every shape is listed here.
#
# Monochrome, with attributes doing the work: the shapes keep the
# terminal's own foreground and differ only in weight. The exception is
# shape_garbage -- unparseable input is the one thing worth a colour --
# which is red on the terminal's own background. Nushell's default puts
# it white-on-red, which fights whatever theme the terminal has; setting
# no bg at all is the only way to be right on both light and dark.
const INPUT_SHAPES = [
    shape_and shape_binary shape_block shape_bool shape_closure
    shape_custom shape_datetime shape_directory shape_external
    shape_external_resolved shape_externalarg shape_filepath shape_flag
    shape_float shape_glob_interpolation shape_globpattern shape_int
    shape_internalcall shape_keyword shape_list shape_literal
    shape_match_pattern shape_matching_brackets shape_nothing
    shape_operator shape_or shape_pipe shape_range shape_record
    shape_redirection shape_signature shape_string
    shape_string_interpolation shape_table shape_variable shape_vardecl
]

$env.config = ($env.config | upsert color_config (
    $INPUT_SHAPES
    | reduce --fold $env.config.color_config {|shape, acc| $acc | upsert $shape {attr: "b"} }
    | upsert shape_garbage {fg: "red", attr: "b"}
))

# --- Interactive tool integrations ---
# zoxide (frecency-ranked directory jumps), atuin (SQLite-backed history
# search) and carapace (multi-shell completions), in parity with shrc and
# config/fish/config.fish. Nushell differs in two ways:
#
#   * `source` needs a path known at parse time, so zoxide's and atuin's
#     generated init can't be evaluated inline. It's written into the
#     autoload directory instead, where nushell picks it up on the next
#     startup -- so a freshly installed tool is live one shell later.
#   * fzf ships no nushell key bindings, so only its binary is used here
#     (the session pickers in the scripts repo call it directly).

# Where generated tool init lands: the autoload directory nushell
# already sources for local overrides.
# First line of every file sync-tool-init writes, and the proof of
# ownership that lets it overwrite or remove one later.
const GENERATED_MARKER = "# generated by config.nu -- edits will be overwritten"

def tool-autoload-dir []: nothing -> string {
    let dirs = $nu.user-autoload-dirs
    if ($dirs | is-empty) {
        # Older nushell without $nu.user-autoload-dirs: the documented
        # location, same one the local-override notes at the end use.
        [$nu.home-dir ".config" "nushell" "autoload"] | path join
    } else {
        $dirs | first
    }
}

# Write <tool>.nu into the autoload directory, regenerating when the
# binary is newer than what was generated from it. When the tool isn't
# installed, a previously generated file is removed so uninstalling it
# actually takes effect rather than leaving dead bindings behind.
def sync-tool-init [tool: string, args: list<string>] {
    let file = $"generated-($tool).nu"
    let target = ((tool-autoload-dir) | path join $file)
    let existing = (if ($target | path exists) { open --raw $target } else { null })
    # Only ever touch a file this function wrote. The autoload directory
    # is the user's own -- a hand-written zoxide.nu belongs to them, and
    # deleting or overwriting it would silently destroy their config --
    # so generated files carry both a distinct name and a marker line,
    # and anything without the marker is left alone. The warning names
    # the file, not the path: $nu.home-dir can carry a real name.
    if $existing != null and (not ($existing | str starts-with $GENERATED_MARKER)) {
        warn $"($file) in the autoload directory wasn't generated by config.nu; leaving it alone"
        return
    }
    let found = (which $tool | where type == "external")
    if ($found | is-empty) {
        if $existing != null { rm --force $target }
        return
    }
    # Regenerate every startup and compare, which is what bash, zsh and
    # fish do by running the generator each time. Deciding from the
    # binary's path and mtime instead was cheaper but wrong whenever
    # neither changes: an in-place upgrade with a normalised timestamp
    # (reproducible builds, Nix) kept the old init indefinitely.
    let result = (do { ^$tool ...$args } | complete)
    if $result.exit_code != 0 {
        warn $"($tool): shell integration skipped, `($tool) ($args | str join ' ')` failed"
        return
    }
    let content = $"($GENERATED_MARKER)\n($result.stdout)"
    if $existing == $content {
        return
    }

    # Validate before installing. A malformed file in the autoload
    # directory breaks every future shell -- and breaks the very code
    # that would replace it. Stage it, check it, and only then let it
    # become the real one.
    #
    # The staging file lives in the autoload directory so the install is
    # a rename (atomic, same filesystem): writing $target directly could
    # leave a half-written file behind if the disk fills mid-write. Its
    # name deliberately doesn't end in .nu, so nushell won't source the
    # staged copy if a shell starts while it exists, and carries the pid
    # so two shells starting at once don't validate or rename each
    # other's file.
    mkdir (tool-autoload-dir)
    let staged = ((tool-autoload-dir) | path join $".($file).($nu.pid).tmp")
    $content | save --force $staged
    let check = (do { ^$nu.current-exe --no-config-file --ide-check 10 $staged } | complete)
    # A failed check means the same thing as a failed parse here: nothing
    # vouched for this file. `--ide-check` reports diagnostics on stdout
    # and exits 0 either way, so a non-zero status means the validator
    # itself couldn't run -- an older nushell without the flag, a killed
    # process -- and installing unvalidated would risk breaking every
    # future shell. The message stays generic: the staged path sits under
    # $nu.home-dir, which can carry a real name.
    if $check.exit_code != 0 {
        rm --force $staged
        warn $"($tool): couldn't validate its generated init; keeping the previous one"
        return
    }
    if ($check.stdout | str contains '"severity":"Error"') {
        rm --force $staged
        warn $"($tool): its generated init doesn't parse; keeping the previous one"
        return
    }
    mv --force $staged $target
}

# atuin takes Ctrl-R only -- not Up, which stays reedline's own inline
# prefix walk (it recalls the newest entry starting with what is typed,
# skipping the rest). atuin's pane draws below the prompt (inline_height,
# config/atuin/config.toml) and Up is the key that rewrites the line in
# place; --disable-up-arrow is what keeps atuin off it. Same split zsh
# takes in shrc.
#
# Down stays reedline's too, so it walks back through the matches Up
# found. zsh additionally opens atuin's pane on Down *from a fresh
# prompt*, which reedline cannot express: its keybinding events are
# declarative, and `until` stops at the first one that handles the key --
# `Down` always does, so no atuin fallback after it ever fires.
sync-tool-init zoxide [init nushell]
sync-tool-init atuin [init nu --disable-up-arrow]

# carapace's completions. CARAPACE_BRIDGES is the fallback for commands
# it has no spec of its own for: bash-completion (which scrapes
# `cmd --help`), fish's man-page-derived completions, and the CLI
# frameworks' own completers.
if (have-command carapace) {
    $env.CARAPACE_BRIDGES = ($env.CARAPACE_BRIDGES? | default "bash,fish,inshellisense")
    $env.config = ($env.config | upsert completions.external {
        enable: true
        completer: {|spans|
            # A completer runs on every Tab, so a carapace failure returns
            # no candidates rather than warning -- a warning here would
            # scribble over the prompt on every keystroke. Nushell falls
            # back to its own file completions.
            let completed = (do { ^carapace $spans.0 nushell ...$spans } | complete)
            if $completed.exit_code != 0 or ($completed.stdout | is-empty) {
                null
            } else {
                # Exit 0 doesn't guarantee JSON -- a mismatched carapace
                # version or a stray diagnostic on stdout would otherwise
                # raise on every Tab.
                try { $completed.stdout | from json } catch { null }
            }
        }
    })
}

# Capture command timing so render-prompt can show the previous command's
# duration via last-job-info. pre_execution fires just before the user's
# command runs; pre_prompt fires just before the next prompt is drawn.
#
# Appended rather than assigned: atuin's generated init adds its own
# hooks to these same lists (that's how it opens and closes history
# entries), and a plain assignment would drop whichever side ran first.
# The line as nu will run it, for tide-grant, which parses shell syntax
# and runs outside nu, where an alias is a name it can't resolve: an
# external call, from nu's own parse, as its program and arguments, so
# aliases expand as nu binds them when it parses them (a redefinition
# later doesn't change what an earlier alias runs), and nu's ^ goes. A
# literal argument is its value, quoted for a shell where it needs it;
# any other is its nu source, quoted. Anything else, or a line nu can't
# parse, is the line as typed.
def tide-line-as-run [line: string] {
    let parsed = (try { ast --json $line | get block | from json } catch { null })
    let call = ($parsed | get -o pipelines.0.elements.0.expr.expr.ExternalCall)
    if $call == null { return $line }
    [$call.0] | append ($call.1 | each {|arg| $arg | values | first }) | each {|word|
        let literal = ($word.expr | transpose kind value | get -o 0)
        let text = if ($literal != null and $literal.kind in [GlobPattern String RawString]) {
            if ($literal.value | describe | str starts-with "list") { $literal.value.0 } else { $literal.value }
        } else {
            $word.span.span_source? | default ""
        }
        if ($text =~ '^[A-Za-z0-9_@%+=:,./-]+$') { $text } else { $"'($text | str replace --all "'" "'\\''")'" }
    } | str join " "
}

# In a tide session, records a focus grant for the command line with
# tide's focus guard (tide SPEC.md §14.3), so the first window it
# opens may take focus. tide-grant names this shell's pid, for a window
# from any of its descendants, and the app of the line's first command,
# as nu will run it. Outside tide this costs one string check.
def tide-grant-line [line: string] {
    if not ($":($env.XDG_CURRENT_DESKTOP? | default ''):" | str contains ":tide:") {
        return
    }
    if (which tide-grant | is-empty) {
        print --stderr "tide: no tide-grant, so this command gets no focus grant; run make install-session in the tide checkout"
        return
    }
    # tide-grant reports its own failures on stderr; the catch keeps
    # its exit status from also failing the hook.
    try { ^tide-grant --pid $nu.pid -- (tide-line-as-run $line) } catch { }
}

$env.config = ($env.config | upsert hooks.pre_execution (
    $env.config.hooks? | get pre_execution? | default [] | append {||
    $env.CMD_START_TIME = (date now)
    tide-grant-line (commandline)
}))
$env.config = ($env.config | upsert hooks.pre_prompt (
    $env.config.hooks? | get pre_prompt? | default [] | append {||
    let start = ($env.CMD_START_TIME? | default null)
    if $start != null {
        $env.CMD_DURATION = ((date now) - $start)
        $env.CMD_EXIT_CODE = ($env.LAST_EXIT_CODE? | default 0)
    } else {
        $env.CMD_DURATION = 0sec
        $env.CMD_EXIT_CODE = 0
    }
    $env.CMD_START_TIME = null
}))

# Spawn a detached background fetch via the vcs binary. Overridable so
# tests can intercept the call without invoking the real binary. The
# default swallows errors (including missing-binary) so a vcs not on
# PATH doesn't surface at every prompt.
$env.vcs-auto-fetch = {||
    try { ^vcs auto-fetch out+err> /dev/null }
}

# Spawn a detached background fetch via the vcs binary, which knows the
# right fetch command per VCS (git/hg/jj), the per-VCS marker file to
# mtime-gate against, and how to detach the spawned process. Wired into
# hooks.env_change.PWD below so it only fires on real cd events; this
# function only owns the auth gate (skip when auth-info reports problems
# so the prompt's {behind} indicator still nags).
def maybe-background-fetch [] {
    if ((auth-info) | is-not-empty) { return }
    do $env.vcs-auto-fetch
}

# Fire maybe-background-fetch after every cd. The hook receives
# (before, after); we use $env.PWD inside the function so the args
# aren't needed here.
$env.config = ($env.config | upsert hooks.env_change.PWD (
    $env.config.hooks? | get env_change? | default {} | get PWD? | default [] | append {|before, after|
    maybe-background-fetch
}))

# Maybe attach to a session manager (shpool by default, tmux fallback)
# instead of running a bare nu interactively. Skipped in non-interactive
# mode so the test suite stays quiet. Mirrors shrc's
# `maybe_start_session_and_exit` call on startup.
#
# Parity note: "run interactive setup once" across the login -> session-manager
# transition is handled the same way in every shell -- by the handoff below
# (maybe-start-session-and-exit), which exits the launcher before the heavy
# setup, so only the kept shell does it. Re-sourcing within a process is left to
# re-run fully (it's how you reload after editing), so there's no once-guard to
# mirror here.
#
# The transitional cd into SHPOOL_INITIAL_PWD lives in
# apply-shpool-initial-pwd, defined with the other session commands above.
if (is-interactive) {
    apply-shpool-initial-pwd
    maybe-start-session-and-exit
}

# Log session start to $env.HISTORY_FILE, matching shrc/fish.
if (is-interactive) {
    log-history $"New session as ($env.USERNAME? | default ''): nu"
}

# authenticate on startup if needed, mirroring shrc's startup check.
# Skipped when attached to a shpool session (credentials come from the
# parent) and when non-interactive (so the nushell test suite is quiet).
# `try` matches shrc semantics: a failing `ssh-add` (e.g. because it
# isn't installed, or the agent is down) should not abort shell startup.
if (is-interactive) and (not (in-shpool)) {
    try { if (need-auth) { auth } }
}

# Local overrides (work vs home, per-host tweaks, etc.) go in the user
# autoload directory: ~/.config/nushell/autoload/*.nu. Nushell auto-sources
# every *.nu file there at startup and silently skips the directory if it
# doesn't exist, so no conditional `source` line is needed here. (Requires
# nushell 0.101+.)
#
# Two kinds of override are possible in an autoload file:
#
#   1. Add a brand-new command, or `def` a command that you'll call from
#      the REPL. These work because the REPL is parsed after the autoload
#      file, so the new definition is what the parser sees.
#
#   2. Change what an existing config.nu hook returns: set one of the
#      $env.* closures below. The helpers in this file dispatch through
#      those closures with `do`, which is looked up at runtime, so the
#      override propagates into every caller.
#
# You CANNOT redefine an arbitrary config.nu command (e.g. `short-pwd`,
# `l`, `psgrep`) with a plain `def` in an autoload file and expect other
# config.nu helpers to see the change. Nushell resolves `def`-to-`def`
# calls at parse time, and config.nu is fully parsed before the autoload
# file runs, so the internal callers stay frozen to the original
# definitions. Direct REPL calls to the redefined name will pick up the
# override, but code inside this file will not.
#
# The intentional hook points, which all use the $env.* pattern, are:
#
#   $env.projectroot         {|| ... } -> string
#   $env.auth                {|| ... }
#   $env.with-agent          {|...cmd| ... }
#   $env.on-production-host  {|| ... } -> bool
#
# Example autoload file — override $env.projectroot to recognise a
# custom workspace marker in addition to the default .git/.jj/.hg walk:
#
#   # ~/.config/nushell/autoload/local.nu
#   $env.projectroot = {||
#       mut d = $env.PWD
#       loop {
#           if (([$d "WORKSPACE"] | path join) | path exists) { return $d }
#           if $d == "/" { return "" }
#           $d = ($d | path dirname)
#       }
#   }
