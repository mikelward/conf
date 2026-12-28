# Karabiner-Elements

Complex-modification rules for a PC keyboard, in six files:

- `assets/complex_modifications/pc-alt-tab.json` puts the next tab back on
  physical Ctrl+Tab, and the next and previous tab on Ctrl+Page Down and
  Up; physical Alt+Tab is tide for macOS's.
- `assets/complex_modifications/pc-arrows.json` makes physical Ctrl+Left/Right,
  left or right Ctrl, move by word, Win+Left/Right switch Spaces and
  Win+Shift+Left/Right move the window a Space; see
  [Arrow keys](#arrow-keys).
- `assets/complex_modifications/pc-terminal.json` gives every terminal its
  Ctrl and Alt back, as Control and Meta, and the interrupt on Ctrl+Shift+C:
  kitty and Ghostty, and Terminal and iTerm2 but for copy and paste; see
  [Terminals](#terminals).
- `assets/complex_modifications/pc-lock.json` makes Ctrl+U clear the
  password at the lock screen, as on Linux; see [Lock screen](#lock-screen).
- `assets/complex_modifications/pc-nav.json` makes Caps Lock held, or a
  MacBook's Fn, with the arrows Home, End, Page Up and Page Down, and with
  Ctrl too Ctrl+Home and Ctrl+End; see [Caps Lock and Fn](#caps-lock-and-fn).
- `assets/complex_modifications/pc-apps.json` gives apps their PC keys:
  Ctrl+Alt+key as Google Docs uses it, Ctrl+Backspace and Ctrl+Delete
  deleting a word, Ctrl+Y redo, Chrome's Ctrl+J and Ctrl+H, and Finder's
  F2; see [Apps](#apps).

Only the asset file is kept here. Karabiner rewrites
`~/.config/karabiner/karabiner.json` itself on every UI change, so that file is
deliberately left out of the repo — `confinst` creates
`~/.config/karabiner/assets/complex_modifications/` as a real directory and
symlinks only the rules into it, which Karabiner reads but never rewrites.

## Why the rule exists

`setup-macos` rotates the modifiers with `hidutil` so Linux muscle memory
survives:

| Physical key | Sends |
| --- | --- |
| Ctrl (pinky) | Command |
| Win / Super | Option |
| Alt (by space) | Control |

That works because macOS uses Command wherever Linux uses Control —
`Ctrl+C`, `Ctrl+V`, `Ctrl+T`, `Ctrl+W` all stay under the same physical key.

Tab is the one exception. macOS switches applications with `Cmd+Tab`, so the
rotation lands app switching on physical Ctrl+Tab, where Linux has the next
tab. This rule puts the next tab back there.

| Physical keys | Without this rule | With it |
| --- | --- | --- |
| Ctrl+Tab | switch applications | **next tab** |
| Shift+Ctrl+Tab | switch applications, backwards | **previous tab** |
| Ctrl+Page Down, either Ctrl | nothing (Command+Page Down) | **next tab** |
| Ctrl+Page Up, either Ctrl | nothing (Command+Page Up) | **previous tab** |

Ctrl+Page Down and Up are sent as Ctrl+Tab and Ctrl+Shift+Tab, a Mac's next
and previous tab, which Chrome, Safari, Firefox and Finder all take; a Mac
app has no Control+Page Down of its own to rely on. Not in kitty, Ghostty,
Terminal or iTerm2, whose own rule sends them on as Control+Page Down and
Up.

**Physical Alt+Tab is tide for macOS's**, swap with the master, in tide for macOS's rule
below (tidemo SPEC.md §7.2). This rule used to swap the two both ways, making
Alt+Tab switch applications; it gave that up when tide for macOS took the key.
**Without tide for macOS's rule**, physical Alt+Tab is left to the rotation, as
Ctrl+Tab, the next tab too.

What still switches applications:

- **Physical right Ctrl+Tab,** on a keyboard that has a right Ctrl. The
  rotation makes it Cmd+Tab, and this rule only takes left Ctrl (see
  [Scope](#scope)).
- **tide for macOS's switcher,** with tide for macOS: its Windows tab stands in for the
  application switcher.
- **Not a Mac keyboard's Cmd+Tab.** `setup-macos` applies the rotation to
  every keyboard, the built-in one included, so its Command key sends Option.

## Why the rule outputs left_option

The rule maps `left_control`+Tab to **`left_option`**+Tab, which looks wrong
until you account for the layering: Karabiner grabs the keyboard and sees the
*physical* key, and its virtual keyboard's output then passes through the
`hidutil` rotation. So the output has to name the key that the rotation turns
into Control, and that's left Option.

Chain: physical Ctrl → Karabiner sees `left_control` → emits `left_option` →
`hidutil` maps Alt to Control → `Ctrl+Tab`.

### If the layering is the other way round

On a macOS version where Karabiner sees the *rotated* key rather than the
physical one, physical Ctrl arrives as `left_command`, matches nothing, and
keeps switching applications. **Ctrl+Tab still switching applications is the
symptom.**

To correct it, shift every modifier name one step along the rotation —
`left_option` becomes `left_control`, and `left_control` becomes `left_command`.
Do it as one substitution rather than in sequence, or the first rename feeds
the second. The two manipulators become:

| # | `from` | `to` |
| --- | --- | --- |
| 1 | `left_command` + `shift` | `left_control` + `shift` |
| 2 | `left_command` | `left_control` |

If you would rather back the whole thing out, disabling the rule in Karabiner
restores the rotation's own behavior: application switching on physical
Ctrl+Tab.

## Arrow keys

The rotation puts Command under the physical Ctrl key, and `Cmd+Left`/`Right`
jump to the start or end of the line. macOS moves by word with
`Option+Left`/`Right`, which lands on the physical Win key — where Linux
switches desktops instead. This rule puts both back where KDE has them:

| Physical keys | Emits | macOS sees | Does |
| --- | --- | --- | --- |
| Ctrl+Left/Right | `left_command`+arrow | `Option+arrow` | move by word |
| Ctrl+Shift+Left/Right | `left_command`+`shift`+arrow | `Option+Shift+arrow` | select by word |
| Alt+Left/Right, in a browser or Finder | `left_control`+`[`, `]` | `Command+[`, `]` | Back, Forward |
| Alt+Left/Right, elsewhere | `left_command`+arrow | `Option+arrow` | move by word |
| Alt+Shift+Left/Right | `left_command`+`shift`+arrow | `Option+Shift+arrow` | select by word |
| Win+Left/Right | `left_option`+`left_command`+arrow | `Control+Option+arrow` | switch Spaces |
| Win+Shift+Left/Right | `left_option`+`left_command`+`shift`+arrow | `Control+Option+Shift+arrow` | move the window a Space |

The outputs name the keys the rotation turns into what macOS should see, by
the same layering as above: `left_command` becomes Option and `left_option`
becomes Control.

**Alt+Left/Right are Back and Forward in a browser or Finder,** as on
Linux: Chrome and its apps, Brave, Edge, Safari, Firefox and Arc. They send
`Command+[` and `]`, which code editors take to outdent and indent, so they're
only that where there's a Back. Alt+Shift+arrow still selects by word there.

**Elsewhere, Alt+arrow moves by word too,** where a Mac keyboard's Option sits. Left to
the rotation, Alt is Control, and Control+Left/Right jump to the line ends.

**Space switching can't live on `Option+arrow`.** Symbolic hotkeys see the
event after Karabiner and can't tell a synthesized `Option+Left` from a
physical one, so if Spaces were bound there, Ctrl+Left would switch Spaces
rather than move by word. `setup-macos` binds "Move left/right a space" to
`Control+Option+arrow` instead, and only Win+arrow produces that.

**Moving a window a Space is Amethyst's**, as `throw-space-left`/`right` on
`mod3` in `amethyst.yml` — macOS has no shortcut of its own for it. It gets its
own chord for the same reason: left to the rotation, Win+Shift+arrow would be
`Option+Shift+arrow`, which is select-by-word. Without this
rule, Win+arrow is plain `Option+arrow` again — the stock word movement — and
Ctrl+arrow jumps to the line ends.

If Karabiner sees the rotated key rather than the physical one, the fix is the
same one-step shift as above, applied as one substitution: `left_control` →
`left_command`, `left_command` → `left_option`, `left_option` →
`left_control`.

**Either Ctrl moves by word,** as on Linux: right Ctrl+arrow has its own
manipulators, the same as left Ctrl's. Left to the rotation, right Ctrl is
Command too, and Cmd+arrow jumps to the line ends. In kitty and Ghostty,
where the terminal rule below takes only left Ctrl, right Ctrl+arrow reaches
the shell as Alt+arrow, which conf's `zshrc` and `inputrc` bind to the same
word moves. Only left Win and left Alt are mapped.

### Home and End

On a Mac, Home and End scroll to the top and bottom of the document and leave
the cursor where it is. A PC's go to the line's start and end in a text
field, and that's Command+Left and Right on a Mac; but in a browser, with no
text field focused, Command+Left and Right are Back and Forward. Karabiner
can't see what has focus, so plain Home and End are left to
[tide for macOS](https://github.com/mikelward/tidemo), which looks first
(its SPEC.md §10). Without it, they scroll, as a Mac's do.

Ctrl+Home and End are never Back, so a second rule in this file makes them
the document's start and end, everywhere but the terminals, which take them
themselves (kitty, Ghostty, Terminal and iTerm2):

| Physical keys | Emits | macOS sees | Does |
| --- | --- | --- | --- |
| Ctrl+Home, End, either Ctrl | `left_control`+Up, Down | Command+Up, Down | the document's start, end |
| Ctrl+Shift+Home, End | the same, plus `shift` | Command+Shift+Up, Down | select to there |

It's its own rule, "Ctrl+Home/End go to the document's start and end",
enabled on its own.

## Terminals

The rotation's trade, Ctrl for Command, is wrong in a terminal: Ctrl+U,
Ctrl+K, Ctrl+R and the rest arrive as Cmd+U and so on, which the terminal
takes as its own shortcuts, and never reach the shell. Alt arrives as
Control, so Alt+B and Alt+F don't move by word either. In kitty and Ghostty,
this rule gives both keys back, as on Linux:

| Physical keys | Emits | The terminal sees | Does |
| --- | --- | --- | --- |
| Ctrl+key, Ctrl+Shift+key | `left_option`+key | Control+key | the shell's Ctrl+U, Ctrl+K, …; kitty's Ctrl+Shift shortcuts |
| Ctrl+C, Ctrl+V | `left_option`+C, V | Control+C, V | the terminal's config: copy (or interrupt, with nothing selected) and paste |
| Alt+key, Alt+Shift+key | `left_command`+key | Option+key | Meta, through kitty's `macos_option_as_alt left` or Ghostty's `macos-option-as-alt = left` |

The outputs name the keys the rotation turns into Control and Option, by the
same layering as above. Copy and paste are the terminal's, from conf's
`config/kitty/kitty.conf` or `config/ghostty/config`, the same files Linux
uses, so Ctrl+C there copies a selection and otherwise sends the interrupt
(in Ghostty, a `performable:` binding, from Ghostty 1.1).

- **Left to the rotation:** Tab, which the Ctrl+Tab rule and tide for macOS's take;
  Alt+Space, which tide for macOS sends to Spotlight; and Ctrl+Up and Down, which
  are Mission Control. Ctrl+Space reaches the terminal as Control+Space (`^@`,
  tmux's prefix), paired with tide for macOS turning off macOS's previous-input-source
  hotkey (60) and keeping Spotlight off Control+Space. Right Ctrl and right Alt are
  left alone, so right Ctrl still reaches the terminal's Command shortcuts (Cmd+Q,
  Cmd+,), but for right Ctrl+arrow, which the arrow rule makes a word move.
- **Enable it after the arrow rule,** so it sits above it: both match
  Ctrl+Left/Right, and in kitty this one should win, as Control+arrow, which
  the shell takes as a word move and Ctrl+Shift+Left/Right as kitty's previous
  and next tab. Otherwise Ctrl+Left/Right still moves by word, as Option+arrow,
  but Ctrl+Shift+Left/Right reaches the shell as Alt+Shift+arrow instead of
  switching tabs.
- **kitty and Ghostty only.** Each manipulator names both bundle IDs
  (`net.kovidgoyal.kitty`, `com.mitchellh.ghostty`). Another terminal needs
  its own copy and paste on Ctrl+C and Ctrl+V, and Option as Alt, before it
  can join.

### Terminal and iTerm2

They work as kitty and Ghostty do, where their own settings allow, in two
rules of the same file, each on its own (`com.apple.Terminal`,
`com.googlecode.iterm2`):

| Physical keys | Emits | The terminal sees | Does |
| --- | --- | --- | --- |
| Ctrl+key, Ctrl+Shift+key, but C and V | `left_option`+key | Control+key | the shell's Ctrl+U, Ctrl+K, Ctrl+W, … |
| Ctrl+C, Ctrl+V | (left to the rotation) | Command+C, V | copy and paste |
| Ctrl+Shift+C | `left_option`+C | Control+C | interrupt (`^C`) |
| Ctrl+Shift+V | `left_option`+V | Control+V | the next key as it is |
| Alt+letter, digit or punctuation | Escape, then the key | Escape, the key | Meta, as the shell reads it |

- **Copy and paste stay on Command,** where both terminals have them; they
  can't copy a selection or else interrupt on one key, as kitty's
  `copy_or_interrupt` and Ghostty's `performable:` do. So in every terminal
  Ctrl+Shift+C interrupts: kitty's and Ghostty's configs send `^C` there
  too, and `^V` on Ctrl+Shift+V.
- **Alt is Escape then the key,** the bytes Meta sends, so it needs neither
  terminal's "Use Option as Meta" setting. Alt with the arrows and the
  editing keys is left to the arrow rule. Held, it doesn't repeat:
  Karabiner repeats only a sequence's last event, so a held Alt+B would
  move a word and then type b.
- **Layout-aware for C and V.** Copy, paste, Ctrl+Shift+C and Ctrl+Shift+V
  follow the input source as the [Apps](#apps) rules do: in QWERTY physical
  `c` and `v` stay copy and paste while `Ctrl+Shift+C`/`V` emit Control+C/V;
  in Dvorak physical `i` and `.` stay copy and paste, `Ctrl+Shift+I`/`.` emit
  Control+C/V, and physical `c` and `v` (Dvorak's J and K) reach the terminal
  as Control.
- The interrupt is its own rule, "Ctrl+Shift+C interrupts in Terminal and
  iTerm2", which `setup-macos` names; the rest is "Ctrl is Control and Alt
  is Meta in Terminal and iTerm2", which tide for macOS places beside the
  kitty rule, above the arrow rule.

## Caps Lock and Fn

A MacBook has no Home, End, Page Up or Page Down keys; Fn with the arrows
stands in for them. This rule gives a PC keyboard the same with Caps Lock
held, and makes both match Linux, where `setup` gives Caps Lock the same
layer with keyd:

| Physical keys | Emits | Does |
| --- | --- | --- |
| Caps Lock or Fn + Left, Right | Home, End | as the keys do (see [Home and End](#home-and-end)) |
| Caps Lock or Fn + Up, Down | Page Up, Page Down | a page up or down |
| Caps Lock or Fn + Ctrl + Left, Right | as Ctrl+Home, End | the document's start, end |
| Caps Lock or Fn + Ctrl + Up, Down | as Ctrl+Page Up, Down | the previous, next tab |

Shift with any of them selects to there. They're the keys themselves, in
every app, so they do whatever Home, End, Page Up and Page Down do there.
Home and End then go on to tide for macOS, which makes them the line's ends
in a text field. Karabiner doesn't run its own output through its rules
again, so Ctrl's are written out as the Ctrl+Home and Ctrl+Page Down rules
write them: outside terminals `left_control`+Up and Down, which the
rotation makes Command+Up and Down, and `left_option`+Tab, with Shift for
the previous tab, which it makes Control+Tab; in kitty, Ghostty, Terminal
and iTerm2 `left_option`+Home, End, Page Up and Page Down, which it makes
Control with each.

- **A Caps Lock tap is still Caps Lock,** which tide for macOS's mapping
  makes F18, its Compose key. It's sent as the key comes up, and only when no
  other key went down meanwhile: Compose's next key has to wait for Caps Lock
  to come up. Without tide for macOS it's plain Caps Lock, held 200 ms, as
  macOS ignores a Caps Lock press with no time held.
- **F18 too:** the rule takes held F18 the same way, in case Karabiner sees
  the mapped key rather than the physical one.
- **Fn is matched as Fn+arrow,** and should Karabiner see a MacBook's
  Fn+arrow as Home and End instead, they pass through as those keys, and
  Fn+Ctrl+arrow meets the Ctrl+Home rule. Not tried on a Mac yet.
- **Either Ctrl,** as Ctrl+Home takes.
- **No Alt.** It used to be the document's ends, as Alt+Home was; on a PC
  Alt+Home is a browser's home page, and Ctrl+Home does the job.
- **Above the arrow rule,** whose Ctrl+Left/Right word move would otherwise
  match first while Caps Lock is held. Enabled after it, it's above it;
  tide for macOS puts a rule it doesn't know at the top.

## Apps

Some apps' PC keys land on the wrong Mac shortcut under the rotation. This
file puts them back, in four rules, each on its own:

| Physical keys | Emits | macOS sees | Does |
| --- | --- | --- | --- |
| Ctrl+Alt+letter, digit or punctuation | `left_control`+`left_command`+key | Command+Option+key | the app's Ctrl+Alt shortcut, such as Google Docs' |
| Ctrl+Alt+Shift+the same | the same, plus `shift` | Command+Option+Shift+key | the same, with Shift |
| Ctrl+Backspace, either Ctrl | `left_command`+Backspace | Option+Backspace | delete the word before |
| Ctrl+Delete, either Ctrl | `left_command`+Forward Delete | Option+Forward Delete | delete the word after |
| Ctrl+Y, in QWERTY or Dvorak | `left_control`+`shift`+Z | Command+Shift+Z | redo |
| Ctrl+J, in Chrome and Brave, in QWERTY or Dvorak | `left_control`+`shift`+J | Command+Shift+J | Downloads |
| Ctrl+H, in Chrome and Brave, in QWERTY or Dvorak | `left_control`+Y | Command+Y | History |
| F2, in Finder | Return | Return | rename |

The outputs name the keys the rotation turns into what macOS should see,
by the same layering as above: `left_control` becomes Command and
`left_command` becomes Option. Left to the rotation, each key above means
something else: Ctrl+Alt is Command+Control, Ctrl+Backspace
(Command+Backspace) deletes to the line's start, Ctrl+Y (Command+Y) is
Chrome's History, and Ctrl+H (Command+H) hides Chrome.

- **Ctrl+Alt is for Google Docs, Sheets and Slides,** whose PC shortcuts
  are Command+Option on a Mac *(unverified)*: Ctrl+Alt+M adds a comment,
  Ctrl+Alt+1 to 6 set headings, Ctrl+Alt+C and V copy and paste
  formatting, and in Sheets Ctrl+Alt+= and - insert and delete cells. It
  takes the letters, digits and punctuation, but no arrows, editing keys,
  Space, Escape or F keys: Command+Option with those is something else on
  a Mac, such as Chrome's next tab or Force Quit, and Ctrl+Alt+F1 to F12
  are Linux's text consoles. The rotation's own Command+Control shortcuts
  are gone from physical Ctrl+Alt, Lock Screen's Command+Control+Q among
  them; tide for macOS locks on Super+L. Only left Ctrl and left Alt.
- **Ctrl+H is sent as Command+Y,** Chrome's History, and Ctrl+J as
  Command+Shift+J, its Downloads *(unverified)*. In Google Docs, Sheets
  and Slides, where Ctrl+H is find and replace, tide for macOS is to
  make Command+Y that (a tidemo change still to come). Chrome and Brave
  are the bundle IDs the arrow rule names, Chrome's apps included. Left
  Ctrl only.
- **Ctrl+Y, Ctrl+J and Ctrl+H depend on the layout.** Karabiner's key
  codes are physical keys, named for their QWERTY letters, and macOS
  reads the letter through the input source. So these three have a copy
  for each layout they know, chosen by `input_source_if`:

  | Input source | Ctrl+Y | Ctrl+J | Ctrl+H |
  | --- | --- | --- | --- |
  | QWERTY: U.S., ABC, U.S. Extended, British, British – PC, Australian, Canadian | `y` → `shift`+`z` | `j` → `shift`+`j` | `h` → `y` |
  | Dvorak | `t` → `shift`+`slash` | `c` → `shift`+`c` | `j` → `t` |

  The keys are physical, each with `left_control`: in Dvorak, Y, Z, J
  and H sit on QWERTY's T, /, C and J. Any other layout gets none of
  them, Dvorak – QWERTY ⌘ included: under the rotation every output holds
  Command, which that layout turns back into QWERTY, while the keys you
  press without it are Dvorak's, so neither table fits. Ctrl+Alt,
  Backspace, Delete and F2 keep their key, so they follow the layout as
  the rotation's own shortcuts do.
- **The lock screen's Ctrl+U follows the same two layouts:** physical `u`
  in QWERTY and physical `f` in Dvorak, both sending `left_control`+`a`
  (A is physical `a` in both) then Backspace.
- **Redo is Command+Shift+Z,** a Mac's redo in nearly every app; Command+Y
  is History in Chrome. Left Ctrl only, as Ctrl+Tab.
- **F2 is Return in Finder,** which renames the selected file. Only from a
  PC keyboard: a Mac keyboard's F2 is brightness. Delete, which moves a
  file to the Trash on a PC, is left alone: sent as Command+Backspace,
  pressed while renaming, it would move the file you're renaming to the
  Trash.
- **Not in terminals** (kitty, Ghostty, Terminal and iTerm2), which take
  Ctrl and Alt themselves; see [Terminals](#terminals). F2, Ctrl+J and
  Ctrl+H are only their own apps'.
- **Home and End stay tide for macOS's,** which makes them the line's ends
  in a text field and leaves them scrolling elsewhere, as on a page; see
  [Home and End](#home-and-end). A rule here could only choose by app, so
  a native app's Home would stop scrolling, and a browser's text fields
  would get none. Caps Lock or Fn with Left and
  Right send Home and End, so they agree.
- **Left out: Ctrl+Space,** Sheets' select column. Under the rotation it's
  Spotlight (Command+Space), and Sheets' own key on a Mac, Control+Space
  *(unverified)*, is macOS's input source switch.
- The Mac shortcuts the rules send are the apps' own, and none could be
  checked against Google's or Apple's pages *(unverified)*. Nor has
  Karabiner been run with them on a Mac.
- **It's a new file:** run `confinst` once after pulling conf, to link it
  into Karabiner's folder. tide for macOS then turns its rules on by
  itself, at the top; without tide for macOS, enable them as in
  [Enabling it](#enabling-it). They share no keys with the other rules, so
  their place doesn't matter.

## Lock screen

On Linux, Ctrl+U clears a password field, tide's lock among them. The
rotation makes physical Ctrl+U Cmd+U, which does nothing in the lock
screen's password field. This rule makes it select the password and delete
it:

| Physical keys | Emits | macOS sees | Does |
| --- | --- | --- | --- |
| Ctrl+U, either Ctrl | `left_control`+A, then Backspace | Command+A, Backspace | clears the password |
| Command+U, a Mac keyboard's | the same | the same | the same |

- **Only at the lock screen.** Each manipulator's condition is the
  frontmost application being `com.apple.loginwindow`, which draws the lock
  screen; Karabiner's own Escape-at-the-login-window workaround keys on the
  same name. Everywhere else Ctrl+U is left to the other rules.
- **A Mac keyboard's Command+U,** for the habit of a Mac's own Command key:
  to Karabiner it's `left_command`, the PC's Win key, so Win+U clears the
  password too. tide for macOS's rule takes Win+U elsewhere, as Super+U; there's
  nothing of tide for macOS's at the lock screen.
- **Not the login window after a restart.** Before you log in, Karabiner
  runs only what's copied to its system default configuration (Settings,
  Misc), and the rotation isn't set yet, so Command+A would arrive as
  Control+A. The rule is for unlocking.
- **It's a new file:** run `confinst` once after pulling conf, to link it
  into Karabiner's folder. tide for macOS then turns it on by itself, at the top;
  without tide for macOS, enable it as in [Enabling it](#enabling-it).

## tide for macOS

[tide for macOS](https://github.com/mikelward/tidemo)'s Super key is its
own rule now, in tidemo's `hammerspoon/tide/karabiner/`: its installer
copies it into Karabiner's folder, and `setup-macos` asks for the physical
Win key's (`--super win`), which turns the rotation's Option into
Ctrl+Option+Command. Tide Settings' Keyboard page switches it. `confinst`
doesn't prune, so an old `tide.json` link here dangles until the installer
replaces it with tide's file.

## Enabling it

Karabiner does not enable assets automatically. In Karabiner-Elements, click
Complex Modifications in the sidebar, then **Add predefined rule** (not "Add
your own rule", which opens an editor). Each file here is listed under its
`title`, with an Enable button beside each rule; the box at the top filters
the list. Enable, in this order:

1. under "PC keyboard Ctrl+Tab", "Ctrl+Tab goes to the next tab";
2. under "PC keyboard arrows", "Ctrl+Left/Right moves by word, …";
3. under "PC keyboard terminals", "Ctrl is Control and Alt is Meta in kitty
   and Ghostty", so it sits above the arrow rule;
4. with tide for macOS, its "tide:" rule, which its installer adds (tide
   turns it on itself), above them;
5. under "PC keyboard lock screen", "Ctrl+U clears the password at the lock
   screen", last, above tide for macOS's, which would otherwise take a Mac
   keyboard's Command+U there as Super+U;
6. under "PC keyboard navigation", "Caps Lock or Fn with the arrows is
   Home, End, …", after the arrow rule, so it sits above it: the arrow
   rule's Ctrl+Left/Right would otherwise take Caps Lock with Ctrl+Left and
   Right as a word move;
7. under "PC keyboard apps", each of its four rules, anywhere.

Karabiner puts each rule you enable at the top of the Complex Modifications
list, and uses the first that matches a key. `setup-macos` installs Karabiner
and lists these steps at the end of its run, but enabling is a GUI action that
can't be scripted.

Enabling a rule copies it into `karabiner.json`, and Karabiner runs that copy,
so a change to an asset doesn't reach a rule that's already enabled. After
pulling one, click the trash icon beside the rule under Complex Modifications,
then enable it again as above.

Karabiner also needs its driver extension, background services and input
capture allowed: its Setup page, in the sidebar, lists each with a button to
the System Settings page for it.

## Scope

Only left Ctrl, and in tide for macOS's Win rule left Alt, are mapped, but for the
arrow rule's Ctrl+arrow, Ctrl+Home/End and the navigation layer's Ctrl, the
lock screen's Ctrl+U, and the apps rule's Ctrl+Backspace and Ctrl+Delete,
which take right Ctrl too. Right Alt is left alone so it stays available as
a plain modifier, and the rotation still sends it to right Control.

## Modifier names

Karabiner's canonical name for the Alt modifier is `left_option`, not
`left_alt`, and that is what the rule uses throughout — `left_alt` is at best
an alias, and an unrecognized modifier name in a `mandatory` block is not an
error Karabiner reports. It simply never matches, which looks identical to the
rule not being enabled. The test asserts `left_option` in both the trigger
(tide for macOS's Alt+Tab) and output positions for that reason.
