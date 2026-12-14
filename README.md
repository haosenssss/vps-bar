# VPS Bar

Your servers in the macOS menu bar. Hover over the icon to see CPU, memory, disk and traffic of every host, click a host for its history, and get alerts on Telegram.

<img src="docs/panel.png" width="348" alt="The panel with two hosts, one of them opened to show its history">

VPS Bar installs and uses [Beszel](https://github.com/henrygd/beszel). One of your servers becomes the hub, which stores the history and sends the alerts. Every server runs a small agent. You add, move and remove everything from the app.

## Requirements

- macOS 14 or later, with the Swift 6 tools (`xcode-select --install`)
- Servers with Linux, systemd and SSH access as root, on x86_64 or arm64

## Install

```sh
./build.sh
open "/Applications/VPS Bar.app"
```

Then choose **Add host**. Type a name, the IP address and the root password. If `ssh <name>` already works on your Mac, the name is enough. The first server becomes the hub, so use one that is always on. You can move the hub later in **Settings**.

## What it changes

On your Mac:

- With a password, it creates `~/.ssh/<name>_ed25519` and adds the host to `~/.ssh/config`. The password is used once and not saved.
- The hub password is in the keychain.
- A daily copy of the hub is in `~/Library/Application Support/VPS Bar/Backups`. **It contains the hub's keys and your Telegram token, so do not share it.**

On your servers:

- Beszel 0.21.2, checked against a fixed SHA-256, as the systemd services `beszel-hub`, `beszel-agent` and `beszel-tunnel`.
- System accounts without a password: `beszel-agent` on every server, `beszel` and `beszel-tunnel` on the hub.
- On the hub, one file in `/etc/ssh/sshd_config.d/` that limits the `beszel-tunnel` account.
- With a password, the new public key in `/root/.ssh/authorized_keys`.

Nothing new is open to the internet. The hub listens on `127.0.0.1` only. Your Mac and the other servers reach it through SSH, and the key each server uses can open that one port and nothing else.

## Good to know

- Nobody tells you when the hub's own server goes down. You only see it in the menu bar. You can then restore the hub on another host from the last backup, in **Settings**.
- **Remove** uninstalls the agent. To uninstall the hub, run `(cat Scripts/remote.sh; echo remove_hub) | ssh <name> bash -s`. Its data stays on the server under `/var/lib/beszel.removed-<date>`.

## Tests

```sh
swift test
# The whole life of a hub on throwaway servers, needs Docker
SERVERS=$(Tests/servers/up.sh) swift test --filter ServerTests; Tests/servers/down.sh
```

## License

[MIT](LICENSE). It builds on [Beszel](https://github.com/henrygd/beszel) by henrygd, also MIT, and includes the font [Poppins](https://github.com/itfoundry/Poppins) by Indian Type Foundry, [SIL Open Font License](Fonts/OFL.txt).
