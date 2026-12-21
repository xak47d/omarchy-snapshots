# Snapshots

Snapper snapshots in the Omarchy bar — and an answer to the question the
snapshot list itself never answers: **can this machine actually be rolled back
right now?**

Omarchy installs snapper and `limine-snapper-sync` on every machine, then never
mentions them again. Snapshots accumulate quietly, the boot menu quietly stops
being updated, and you find out which of those is true on the morning you needed
a rollback. This widget puts that state in the bar.

> A fork of [ianswope/omarchy-snapshots](https://github.com/ianswope/omarchy-snapshots).
> Upstream reports the state and hands every privileged action to a terminal you
> can watch. This fork does the work in the panel instead — see
> [Why this fork](#why-this-fork).

## What it tells you

- **Per config** — `root` and `home` each get their own section: how many
  snapshots exist, how old the newest one is, the retention policy actually in
  force (`hourly · keeps 24h / 14d`, or `manual snapshots only`), and filesystem
  usage.
- **Recent snapshots** — number, timestamp, relative age, and what made it, so
  an Omarchy update snapshot (`4.0.0-1 · number`) is distinguishable from an
  hourly one (`timeline · timeline`) at a glance.
- **Whether recovery is reachable** — the bar turns urgent when
  `limine-snapper-sync` has stopped (new snapshots will not reach the boot menu,
  which is where a rollback is chosen), or when `snapper-timeline.timer` has
  stopped taking them in the first place.
- **systemd-boot too** — on machines Omarchy boots with systemd-boot, the newest
  root snapshot is checked against the published boot entries, and the bar turns
  urgent if it has none. The fix row runs `omarchy-boot-sync` again.
- **Quieter problems** — cleanup timer stopped, a timeline config that has
  recorded nothing for hours, or a filesystem past the usage ceiling at which
  `limine-snapper-sync` stops adding boot entries.

The bar only changes colour for a real failure. An unread config or a stale
timer is reported inside the panel, because a widget that ships permanently
yellow is a widget people learn to ignore.

## Why this fork

Upstream's position is that a privileged command belongs in a visible terminal,
where the sudo prompt and the output are yours to see. It is a defensible
position, and on a machine with no authentication agent it is the only one.

The cost is that the panel stops at the diagnosis. It tells you
`limine-snapper-sync is not running` and leaves you to open a terminal, remember
the unit name, and type it — for the one failure the widget exists to catch. A
snapshot is taken in a window that flashes past. A refusal scrolls away in a
terminal you have already closed.

So this fork moves the work into the panel:

- **Every fault the panel reports as fixable is a row you can press.** A stopped
  timer offers `systemctl enable --now`; a filesystem past the boot-entry ceiling
  offers that config's cleanup. Each row names the command it will run.
- **Creating a snapshot asks for a description first**, and reports per-config
  progress in the panel. Upstream, and `omarchy-snapshot create`, always label a
  snapshot with the Omarchy version — which is right for an update snapshot and
  useless for the one you took by hand before doing something risky.
- **Output comes back where you asked for it**, in a console inside the panel,
  and stays there after the command exits, so snapper's refusals can be read
  rather than glimpsed.
- **Granting read access appends** to a config's `ALLOW_USERS` instead of
  replacing it, so it no longer needs a warning about revoking other users.
- **Kernel restore** is offered on any snapshot: the one part of the limine
  restore tool that is not interactive.

None of that removes the terminal. It is still the fallback whenever `pkexec` is
unavailable, still one press away when an authorisation is declined, and still
the only way the limine restore tool runs.

## How a privileged action runs

Every action needing root goes through `pkexec` to one helper,
`bin/omarchy-snapshots-admin`, which is the only file in this plugin that ever
runs as root:

```
pkexec bin/omarchy-snapshots-admin create "before an experiment"
```

- **The authentication is the desktop's own.** omarchy-shell registers a polkit
  agent, so this is the same prompt — password or fingerprint — that authorises
  anything else on the system. The plugin never sees a credential and never
  handles one.
- **One authorisation per action, not per command.** A snapshot across three
  configs is six snapper commands and one prompt, which is the reason the helper
  exists rather than the panel calling snapper directly.
- **Nothing is spliced into a shell.** The panel passes an argument vector.
  Config names, snapshot numbers, unit names and usernames are each validated in
  the helper before they reach snapper or systemctl, and the units it will touch
  are a fixed list of four.
- **The panel checks the helper before running it.** pkexec runs a file out of
  your home directory as root, so the status helper reports that file's mode and
  owner, and the panel disables every privileged action — falling back to the
  terminal, and saying why — if it is writable by anyone but you.

When `pkexec` is missing, the panel builds the same command as
`sudo bin/omarchy-snapshots-admin …` and hands it to a terminal, exactly as
upstream does.

## Recovering one file

The common case is not rolling back a machine — it is wanting one file back the
way it was two hours ago. Every snapshot row is a real read-only directory, so
**enter** opens the selected snapshot in your file manager and **y** copies its
path for the terminal. No privilege, no restore, nothing rewritten: just the old
tree, sitting there to be copied out of.

## Restoring

**shift+R** opens Omarchy's restore tool in a terminal, and this is the one
action that stays there. `limine-snapper-restore` is an interactive picker that
chooses which snapshot the machine boots into and ends by offering to reboot;
driving it from a panel would mean reimplementing its prompts against a stripped
binary, and getting that wrong is not a class of bug worth introducing.

**shift+K** on a selected snapshot restores that snapshot's kernel and
initramfs into `/boot` and nothing else. It is not a rollback and it reboots
nothing, which is why it can live in the panel — it is the fix for a machine
running one kernel with another one's modules.

## Read access, and why a config might be missing

snapper shows a config only to users listed in that config's `ALLOW_USERS`. On a
stock Omarchy install that list is empty, so a user session sees "No
permissions." for `root` — this is snapper working as configured, not a fault.

When the panel finds a config it cannot read, it says so on that config's own
row and offers the fix: your user is **added** to that config's `ALLOW_USERS`,
and `SYNC_ACL=yes` puts an ACL on its `.snapshots` directory, after which this
widget reads it with no privilege at all. Any user already on the list stays on
it.

To undo it later:

```bash
sudo snapper -c root set-config ALLOW_USERS="" SYNC_ACL=no
```

## Deleting a snapshot

`x` on a selected snapshot deletes it, after a confirmation naming the snapshot
and its config.

snapper lets the users in a config's `ALLOW_USERS` create *and* delete its
snapshots, so for those configs this runs in place with no privilege and no
authorisation at all — the panel reports the result, including snapper's own
refusal when you aim at the active or default snapshot. For a config you are not
on, it asks for authorisation and runs through the helper.

## What it never does

- No privileged command runs unannounced. Every one of them is a button you
  pressed, behind an authorisation prompt naming the command, with its output
  shown in the panel.
- Restoring and deleting ask first, and every dialog opens with **Cancel**
  selected — Enter is never the fast path to destroying a snapshot or to
  rewriting what the machine boots into.
- `/boot` is mode `700` on Omarchy, so boot entries can never be verified from a
  user session. The panel reports the sync service's state and says nothing
  about entries it cannot see.
- Nothing snapper reports is treated as trusted text. Snapshot descriptions are
  chosen by whoever created the snapshot, so every string is stripped of markup
  and length-clamped as it enters the model, and every `Text` item is pinned to
  `Text.PlainText`. QML's default `AutoText` would treat a description like
  `<img src="http://host/x">` as rich text and make the shell fetch it. Command
  output shown in the console goes through the same clamp, line by line.

## Keyboard

Inside the panel:

| Key | Action |
|---|---|
| `j` / `k` or arrows | move the cursor |
| `enter` | browse the selected snapshot, or run the selected repair |
| `y` | copy the selected snapshot's path |
| `x` | delete the selected snapshot (asks first) |
| `c` | create a snapshot |
| `shift+K` | restore kernels from the selected snapshot (asks first) |
| `shift+R` | open the restore tool in a terminal (asks first) |
| `o` | reopen the last action's output |
| `r` | refresh |
| `esc` | close |

In a confirmation dialog, `left`/`right`/`tab` pick a button, `enter` activates
it, and `esc` cancels. Every dialog opens with **Cancel** selected. In the create
form, `enter` creates and `esc` cancels.

On the bar icon: left click opens the panel, right click refreshes.

## Install

```bash
omarchy plugin add https://github.com/xak47d/omarchy-snapshots.git --enable
```

To choose where it sits:

```bash
omarchy bar move xak47d.snapshots --section right
```

## Remove

```bash
omarchy plugin remove xak47d.snapshots
```

That disables the widget, drops it from the bar layout, and deletes
`~/.config/omarchy/plugins/xak47d.snapshots`. The plugin stores no state of its
own and changes nothing outside that directory, so nothing is left behind — with
the exception of anything you asked it to change on the system: a snapper config
you granted access to, and a unit you enabled, both stay as you set them.

## Settings

All three are editable from the widget's settings in the bar, or in
`~/.config/omarchy/shell.json`:

| Setting | Default | Meaning |
|---|---|---|
| `refreshIntervalSec` | `120` | how often to re-read snapshot state |
| `snapshotsPerConfig` | `5` | snapshots listed per config before "+ N older" |
| `showCount` | `true` | show the total snapshot count beside the bar icon |

## Requirements

| Dependency | Needed for |
|---|---|
| Omarchy Quattro (`omarchy-shell`) | the plugin host, and the polkit agent |
| `snapper` | everything |
| `jq` | both helpers |
| `bash`, `coreutils`, `systemd` | `date`, `df`, `awk`, `systemctl` |
| `polkit` (`pkexec`) | privileged actions in the panel; without it they open a terminal |
| `limine-snapper-sync` | boot-menu health; absent is fine and never warned about |
| `limine-snapper-restore` | restoring, and kernel restore |
| `xdg-open` | browsing a snapshot (**enter**) |
| `wl-clipboard` | copying a path (**y**) |
| `omarchy-snapshot` | the restore tool |

Everything except `snapper` and `jq` degrades quietly when missing.

## How it reads state

All collection lives in one script that prints a single JSON document, so what
the panel believes can be checked directly:

```bash
~/.config/omarchy/plugins/xak47d.snapshots/bin/omarchy-snapshots-status | jq
```

It is a reporter: it creates, deletes and restores nothing, and every command it
runs is unprivileged (`snapper list`, `snapper get-config`, `systemctl show`,
`df`, `stat`). Health is judged separately in `Model.js`, so the script stays
useful on its own for working out why the widget is showing what it shows.

Everything that is not a read lives in the other script, which does nothing else:

```bash
sudo ~/.config/omarchy/plugins/xak47d.snapshots/bin/omarchy-snapshots-admin
```

## License

MIT — see [LICENSE](LICENSE). Original work copyright Ian Swope.

## Tests

    node tests/model.test.js
    tests/admin.test.sh   # stub commands only; touches nothing
