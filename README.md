# GatherWindows

**Pull your windows back onto the built-in display after you unplug an external monitor.**

This fixes one of the oldest unfixed papercuts in macOS. When you disconnect a
display, macOS is supposed to move that screen's windows back onto a remaining
display, but it has never done so reliably: windows get left at coordinates that
no longer map to any visible screen, so they vanish off the edge instead of
coming home. Users have been reporting it on Apple's forums and bug tracker for
roughly 15 years (since the early 2010s, across every macOS version and both
Intel and Apple Silicon), and it still isn't reliably fixed. GatherWindows is a
tiny workaround for it.

You know the glitch: you're docked to a big external screen, you yank the USB-C
cable (or your Mac wakes with the monitor already gone), and half your windows
are now stranded in dead space off the edge of the laptop screen. You can't
click them, you can't see them, and dragging them back one by one is miserable.

GatherWindows fixes that in one keystroke. It walks every visible app window
and, for any window sitting (even partly) off the built-in display, shrinks it
to fit and nudges it fully back on-screen.

- One command, no dragging.
- Works reliably from an Apple Shortcut or a hotkey (most "just run osascript"
  approaches silently fail here, see [Why an app](#why-an-app-and-not-just-a-script)).
- Can fire **automatically** the moment a monitor disconnects.
- ~120 lines of AppleScript you can read. No daemon, no menu-bar app, no telemetry.

macOS only. Tested on macOS Sequoia (15) and Tahoe (26) on Apple Silicon.

---

## Quick start

```sh
git clone https://github.com/baptiste-bonnaudet/macos-gather-windows.git
cd macos-gather-windows
./install.sh
```

Then, one time:

1. **Grant Accessibility.** Open `System Settings > Privacy & Security >
   Accessibility`, click **+**, and add `~/Applications/GatherWindows.app`.
   (Moving windows owned by other apps requires this; there's no way around it.)

   > **Can't see the app in the file picker?** The **+** dialog opens to
   > `/Applications`, and your user `~/Applications` folder is often hidden
   > there. In the picker, press `⇧⌘G` (Go to Folder), paste
   > `~/Applications/GatherWindows.app`, and hit Return; it selects the app
   > directly. (If you installed with `./install.sh --system`, the app is in
   > `/Applications` and shows up normally.)
2. **Test it.** Drag a window mostly off-screen, then run:
   ```sh
   open -a GatherWindows
   tail -n1 ~/Library/Logs/gather-windows.log   # should show axEnabled=true
   ```
   The window snaps back. That's the whole tool.

   > **If the grant doesn't stick** (the log keeps showing `axEnabled=false`, or
   > the app keeps asking for Accessibility even after you've granted it),
   > reinstall with `./install.sh --system`. That trusts the signing certificate
   > in the System keychain, which macOS honors most reliably. It needs sudo and
   > installs the app to `/Applications`.

Now wire it to a trigger you like (next section).

---

## Trigger it: hotkey, menu, or automatically on disconnect

### Install the Apple Shortcut

Double-click **`shortcut/Gather Windows.shortcut`** (or `open "shortcut/Gather
Windows.shortcut"`). It's a signed shortcut, so it installs without enabling
"Allow Untrusted Shortcuts". It contains one action, a *Run Shell Script* that
runs `open -a "GatherWindows"`.

Once it's in your Shortcuts app you can:

- **Assign a keyboard shortcut**: in the Shortcuts app, select *Gather Windows*,
  open the details pane, and set a hotkey (e.g. `⌃⌥⌘G`).
- **Pin it to the menu bar** or run it from Spotlight.

### Fire it automatically when a display disconnects

macOS Shortcuts has no built-in "display disconnected" trigger, but
[**Shortery**](https://apps.apple.com/app/shortery/id1594183810) adds one:

1. In Shortery, add a trigger of type **Monitors -> Disconnected**.
2. Assign it the **Gather Windows** shortcut.

Now every time you undock, your windows come home on their own.

---

## Why an app, and not just a script?

This is the part everyone gets wrong, so here's the short version.

Moving other apps' windows needs the **Accessibility** permission, which macOS
(TCC) grants to a *specific, stable process identity*. Two things bite you:

1. **A bare `osascript` has no stable identity.** Grant it Accessibility and it
   often still works from Terminal but fails from the Shortcuts/automation
   background runner with `-25211 osascript is not allowed assistive access`.
   The permission simply can't be pinned to the shared `osascript` binary in
   that context.
2. **An ad-hoc-signed app doesn't stick either.** You can add it to the
   Accessibility list, tick the box, and recent macOS *silently ignores it*, so
   the app keeps hitting `-25211` anyway.

The fix that actually holds: compile the AppleScript into a real `.app` and sign
it with a **trusted (self-signed is fine) code-signing certificate**. That gives
the app a stable "designated requirement", so:

- you grant Accessibility to **"GatherWindows"** exactly once, and it persists;
- the grant survives rebuilds and upgrades.

`install.sh` does all of this for you: it creates a local self-signed
code-signing certificate, trusts it for code signing, compiles the applet with
`osacompile`, and signs it. Nothing is uploaded and no Apple Developer account
is needed.

---

## How it decides what to move

The logic lives in [`src/gather-windows.applescript`](src/gather-windows.applescript)
and it's deliberately small:

- It reads the **main display's** frame straight from AppKit
  (`NSScreen mainScreen`), which is always the built-in screen at origin
  `{0,0}`. It intentionally does *not* use Finder's desktop bounds, because that
  returns the *union* of all connected displays, which would make every window
  look "on-screen" while the external is still logically attached.
- For each regular app window that falls partly outside that frame, it shrinks
  the window if it's bigger than the built-in screen, then clamps its top-left
  corner so the whole window lands on-screen, clear of the menu bar.
- Windows already fully on-screen are left untouched.

Every run appends a diagnostic line to `~/Library/Logs/gather-windows.log`:

```
2026-07-12 11:16:03 axEnabled=true screen=1710x1112 moved=4 skipped=22 errors=0 firstErr=[]
```

That one line tells you everything: `axEnabled=false` means the Accessibility
grant isn't active; `moved=0` with `axEnabled=true` means there was simply
nothing off-screen.

---

## Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| Log shows `axEnabled=false` | Accessibility not granted (or granted to the wrong entry) | Add `~/Applications/GatherWindows.app` under Privacy & Security > Accessibility and toggle it on. |
| Grant is on but still `axEnabled=false` / `-25211` | The signing trust didn't take for your user | Re-run `./install.sh --system` (System-keychain trust, needs sudo). |
| Nothing happens, `moved=0` | No windows were actually off-screen | That's a success, not a bug. |
| Shortcut won't install | Older macOS | Update to macOS 12+, or rebuild the shortcut with `shortcut/build-shortcut.sh`. |

---

## Multiple user accounts

`./install.sh --system` installs the app to `/Applications` and trusts the
certificate in the **System keychain**, so every local account shares one binary
(needs sudo). Accessibility is still per-user, so **each account grants
"GatherWindows" once**. That single toggle is the only per-account step.

---

## Uninstall

```sh
./uninstall.sh            # remove the user install
./uninstall.sh --system   # also remove a system-wide install (sudo)
```

Then remove the *Gather Windows* shortcut from the Shortcuts app and the
Accessibility entry under System Settings if you like.

---

## Repo layout

```
install.sh                          build + sign + install the applet (deploy script)
uninstall.sh                        remove the applet and its certificate
src/gather-windows.applescript      the window-repatriation logic
shortcut/
  Gather Windows.shortcut           signed, double-click-installable Apple Shortcut
  gather-windows.shortcut.plist     the shortcut's source
  build-shortcut.sh                 re-sign the source into an installable shortcut
```

## Security notes

- The self-signed certificate created by `install.sh` is a *local* code-signing
  identity used only to sign this one app on your machine. Its private key never
  leaves your Mac. Remove it any time with `uninstall.sh`.
- The bundled shortcut runs exactly one command, `open -a "GatherWindows"`. You
  can inspect the source in `shortcut/gather-windows.shortcut.plist` and rebuild
  it yourself with `shortcut/build-shortcut.sh`.
- Accessibility is a powerful permission. Grant it only to apps you trust, and
  read [`src/gather-windows.applescript`](src/gather-windows.applescript) first,
  it's short.

## License

[MIT](LICENSE).
