# Conterm X for iPhone and iPad

Opens the sessions your machines hold with Conterm X: the same shells and
agents, from the phone. Forked from
[conterm-ios](https://github.com/mahdiarfrm/conterm-ios) and made smaller. The
terminal is Ghostty's.

- Sessions of all your machines in one list, those that wait for you first.
  The list follows what happens, without asking.
- A session with its tabs and panes. One pane at a time on iPhone, swipe for
  the next; the splits side by side on iPad.
- New sessions, tabs and splits. Rename, close, end.
- A key row with ctrl, alt, esc, tab and arrows, and hardware keyboards.
- Photos and files: they go to `~/.cache/conterm-x/uploads` on the machine and
  their paths are typed for you.

A pane takes the size of its smallest viewer, so leaving one lets go of it.

## Reaching a machine

**Tailscale.** With the Tailscale app on, add the machine by its name. It has
to be open to your devices: Settings › Machines in Conterm X on a Mac, or
`cx tailscale on`. There is no key to set up. Once one is connected, your other
open machines are offered too.

**SSH.** Host, user, and a password or key, which stay in the Keychain. `cx`
has to be installed there.

## Building

Xcode 26 or later. `scripts/build-ghostty.sh` fetches the Zig it needs.

    scripts/build-ghostty.sh
    scripts/build-libssh2.sh
    open ContermX.xcodeproj

`scripts/test.sh` runs the tests against a private `cxd` and `sshd`. It needs
`cx` and `cxd` from conterm-x (`CX_HELPERS`) and no simulator: it builds for Mac
Catalyst, as `scripts/catalyst.sh app` does for the app itself.

## Layout

    Sources/CxCore     the protocol, copied from conterm-x, and the layout
    Sources/Link       a connection: TCP or ssh, and the framed channel on it
    Sources/Model      machines, sessions, panes
    Sources/Terminal   Ghostty
    Sources/SSH        libssh2
    Sources/UI         the screens
