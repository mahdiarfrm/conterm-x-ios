<img src="docs/assets/banner.png" alt="Conterm X for iPhone and iPad">

Opens the terminals of your computers on an iPhone or iPad. The shells and
agents run on a Mac or Linux machine with
[Conterm X](https://github.com/mahdiarfrm/conterm-x) and keep running when you
leave the app. It is derived from
[conterm-ios](https://github.com/mahdiarfrm/conterm-ios) and draws with
[libghostty](https://ghostty.org), the core of Ghostty.

It isn't in the App Store: [sideload the IPA](#install) or [build it](#build)
from source. Requires iOS or iPadOS 26 or later.

| | | | | |
|---|---|---|---|---|
| <img src="docs/assets/iphone-welcome.png" alt="Welcome"> | <img src="docs/assets/iphone-home.png" alt="Sessions"> | <img src="docs/assets/iphone-palette.png" alt="The palette"> | <img src="docs/assets/iphone-terminal.png" alt="A terminal"> | <img src="docs/assets/iphone-panel.png" alt="The session's terminals and actions"> |

## Features

- **Sessions.** Those of all your machines in one list, named after what their
  agent's chat is about, in your tab groups and with the ungrouped ones last.
  What waits for you is marked, in its row, its group's heading and on the
  terminal itself, and comes first in its group. Switch
  machines at the top, and tap the chosen one to add or change them; a session
  with several terminals opens at the one you tap. Each has the number it has on
  its machine, which the Mac app shows as well.
- **Terminals.** One pane at a time on iPhone, with a swipe to the next; splits
  side by side on iPad. Open, split, rename and close from the pill at the top.
  On iPhone a session's terminals are also in a menu beside the keys, with a new
  tab and **All Terminals**, which shows what is on each; tapped, one grows out of
  its picture.
- **Blocks.** A pane that is no terminal, such as the files of a folder, is
  drawn with the list and menus of the phone. A touch looks into a file on its
  machine, and from there it can be downloaded. The title leads to the folders
  around it or to a path you type; **Select** in the menu is for several files at
  once, which are then selected on the Mac too. **Show Files Beside** in the
  palette opens one. A block can also show images, meters, fields and web pages,
  those of a server on its own machine included.
- **Review.** **Review Changes** in the menu of a session, or in the palette, shows
  what an agent changed in a git repository. Touch a file to read its changes, a
  line to write a comment below it, and **Seen** to go on to the next file. The
  button at the bottom of the list sends all comments to the agent, each with its
  file and line.
- **To Do.** The list of a folder, which its agents work through: write something
  down, touch the circle when it is done, answer what an agent asks, and give the
  list to one with **Give to Claude**. A question is also a notification while the
  app is open or was a moment ago.
- **Checks.** The commands that show whether what is in a folder works. They run when
  an agent ends its turn, and what fails is listed; touch it to see the reason below
  its line, and **Give to Claude** hands it back. A failure is a notification as well.
- **Panes of other machines.** A session can have panes that run on another
  machine than the rest of it. They are reached there directly, and one on a
  machine that isn't added yet offers to add it.
- **Search or run.** A palette like the Mac app's finds terminals, commands,
  agents and machines by name, and opens files and transfers; before you type it lists the terminals that wait
  for you and the ones used last. It opens from the search button on the home
  screen, from a terminal's title and with ⌘K.
- **Groups and folders.** Terminals are in the order and the tab groups they have
  in the Mac app, each with the folder it is in. Hold a terminal in the
  title's panel or in All Terminals to move it to a group or a new one, and a
  group's name to rename it or to ungroup its tabs. The names of groups need
  Conterm X 0.9 or later on the Mac, and changing groups needs 0.14.1 or later.
- **Touch.** Drag to scroll, also in full-screen programs that use the mouse.
  Tap in a shell's command line or an agent's input to put the cursor there, or
  hold the space bar and slide. Press and hold to select a word, and drag the handles to change what is selected.
- **Keys.** A row of three pills: the session's terminals and a new message; escape,
  control, tab, shift, command, option and more, which scroll; and the four arrows as one key to push in
  a direction, beside the keyboard's own. Command works as on a Mac: ⌘C, ⌘V, ⌘T, ⌘D, ⌘W, and ⌘K for the palette. Hardware keyboards work too.
- **Messages.** Write a longer text with autocorrection and dictation, and send
  it to the terminal in one piece.
- **Photos and files.** They are copied to `~/.cache/conterm-x/uploads` on the
  machine, and their paths are typed for you.
- **Browse files.** From the palette, a terminal's title, or by holding a session,
  look through the folders of its machine. A tap downloads a file and shows it, to be saved to
  Photos or Files; hold one to type its path in the terminal or to copy it.
- **Files for you.** Ask an agent to send you a file, or run `cx open report.pdf`:
  the device you typed on last offers it. It is downloaded when you tap, and can
  then be opened, shared or saved to Files. The app has to be open. Web addresses
  open in the browser.
- **Transfers.** Downloads and uploads with their history, from the palette,
  the home screen, Settings or a terminal's title. They can be paused, resumed, stopped and done
  again. A download goes on where it stopped if the file has not changed.
- **Agents at work.** A sphere turns in the title of a terminal while its agent works.
- **Notifications and a Live Activity** when an agent is done or waits for you,
  on the Lock Screen and in the Dynamic Island. iOS stops the app about half a
  minute after you leave it and later lets it look only now and then; the Live
  Activity then says when it last did. Both can be turned off in Settings.
- **Light and dark**, with the text size of your choice.

A pane has one size on all devices that show it: as high as on the one in use,
and as wide as on the narrowest. Typing in it on the computer, or leaving it on
the phone, gives it back its height there.

<img src="docs/assets/ipad-terminal.png" alt="Sessions beside a terminal on iPad">

## Install

Each [release](https://github.com/mahdiarfrm/conterm-x-ios/releases) has an
unsigned `ContermX-unsigned.ipa`. To sideload it, sign it with your own Apple
account in a tool such as [Sideloadly](https://sideloadly.io) or
[AltStore](https://altstore.io). Keep its app extension when the tool asks:
without it there is no Live Activity. Apps signed with a free account stop
opening after seven days and have to be signed again.

## Connect a computer

Conterm X has to be installed on it.

**Tailscale** is built in. Choose **Sign in with Tailscale**; the Tailscale app
isn't needed, and no VPN is set up. On the computer, turn on **Open to my devices
over Tailscale** in Settings → Machines, or run `cx tailscale on`. Your open
computers then show up in the app, and **Add My Machines** under Machines adds
them by itself. If the Tailscale app is already connected on
the device, a machine can also be added by its name.

`cx tailscale qr` on the computer shows a code; **Scan a Code**, at the
first launch or under Machines, adds the machine from it. The code holds a name and an address, no password.

**Pairing** needs no Tailscale. Run `cx pair` in a terminal on the computer,
scan its code the same way, and compare the six digits both then show. It works
on the same network, or at an address given with `cx pair --host`. The device's
key stays in its Keychain, and `cx devices` on the computer lists or removes it.

**SSH** takes a host, a user, and a password or key, which stay in the Keychain.
It can go through the built-in Tailscale as well.

## Build

Needs an Apple silicon Mac with Xcode 26 or later, and
[conterm-x](https://github.com/mahdiarfrm/conterm-x) in a folder next to this
one, or named by `CONTERM_X`. The scripts fetch the Zig and Go they need into
the project folders.

```sh
scripts/build-ghostty.sh
scripts/build-libssh2.sh
scripts/build-tailnet.sh
open ContermX.xcodeproj
```

`scripts/ipa.sh` packages an unsigned app into `dist/`, to be signed with an
account of your own.

## Test

```sh
scripts/test.sh           # against a private cxd and sshd
scripts/test-tailnet.sh   # the Tailscale node on a private network; needs Docker
```

`scripts/test.sh` needs `cx` and `cxd` from conterm-x (`CX_HELPERS`) but no
simulator: it builds for Mac Catalyst, as `scripts/catalyst.sh app` does for the
app itself.

## Layout

| Path | Holds |
|---|---|
| `Sources/CxCore` | The protocol, copied from conterm-x, and the layout |
| `Sources/Link` | A connection over TCP, SSH, Tailscale or a pairing, and the framed channel on it |
| `Sources/Model` | Machines, sessions and panes |
| `Sources/Terminal` | Ghostty |
| `Sources/SSH` | libssh2 |
| `Sources/UI` | The screens |

## License

MIT, see [LICENSE](LICENSE). Third-party notices are in [NOTICE.md](NOTICE.md).
