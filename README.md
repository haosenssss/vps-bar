<p align="center"><img src="docs/icon.png" width="128" alt=""></p>
<h1 align="center">VPS Bar</h1>
<p align="center"><b>All your servers, one glance away.</b></p>

VPS Bar lives in your Mac's menu bar. Hover, and every server is there, live: CPU, memory, disk and network. Click one for its delay and packet loss to the three networks in China, then click a gauge for its last hour, day or week. If something goes wrong while you are away, Telegram tells you.

<img src="docs/panel.png" width="880" alt="The panel under its menu bar icon, in light and dark, with three servers and one of them opened to show its curve, delay and packet loss">

- **Adding a server takes a name, an IP and the root password.** If SSH is not on port 22, change that too. VPS Bar does the rest over SSH and forgets the password.
- **Nothing new on the internet.** Everything travels through SSH, and the key each server gets can reach the hub and nothing else.
- **Your data stays with you.** History lives on your own server, with a daily backup on your Mac. Move it to another server whenever you like.
- **Looks at home.** Native Swift, light and dark, eight colors, English and 简体中文.

## Get started

1. Download `VPS-Bar.zip` from the [latest release](https://github.com/haosenssss/vps-bar/releases/latest), unzip it and move **VPS Bar** to Applications.
2. Open it. macOS stops it the first time, because the app is not notarized by Apple. Go to **System Settings → Privacy & Security** and choose **Open Anyway**.
3. Hover over the new icon in the menu bar and choose **Set up**.
4. For alerts, connect your Telegram bot in **Settings**.

Your first server also becomes the hub, which keeps the history and sends the alerts. Pick one that is always on.

You need macOS 14 or later, and servers with root access over SSH that run Linux with systemd, such as Debian or Ubuntu. Alpine works too, but not as the hub. To build it yourself, run `./build.sh`.

## What it touches

<details>
<summary>On your Mac</summary>

- A new key `~/.ssh/<name>_ed25519` and an entry in `~/.ssh/config`, when you add a server with a password. If `ssh <name>` already works, the name is enough and nothing is added.
- **Remove** takes that entry away again, the server's line in `~/.ssh/known_hosts` and the key on the server, so the server can be added again after a reinstall. If the server no longer accepts the root password, the key and the entry stay, or you would be locked out. Entries you wrote or changed yourself stay too, and the key file on your Mac.
- The hub password, in the keychain.
- Daily backups in `~/Library/Application Support/VPS Bar/Backups`. **They contain the hub's keys and your Telegram token, so do not share them.**

</details>

<details>
<summary>On your servers</summary>

- [Beszel](https://github.com/henrygd/beszel) 0.21.2, checked against a fixed SHA-256, as the services `beszel-hub`, `beszel-agent` and `beszel-tunnel`.
- System accounts without a password: `beszel-agent` on every server, `beszel` and `beszel-tunnel` on the hub.
- On the hub, one file in `/etc/ssh/sshd_config.d/` that limits the `beszel-tunnel` account to the hub's own port. The hub listens on `127.0.0.1` only.
- Your new public key in `/root/.ssh/authorized_keys`, when you added the server with a password.
- Every server pings three public test servers in Shanghai (`sh-ct-v4`, `sh-cu-v4` and `sh-cm-v4.ip.zstaticcdn.com`) twice a minute to measure the delay. For this the agent may send raw network packets (`CAP_NET_RAW`). The server also asks Cloudflare (`1.1.1.1/cdn-cgi/trace`) once which country it is in, for the flag.
- On Alpine, the packages `bash`, `curl`, `openssh-client` and `shadow`. They stay when you remove the server.

**Remove** in the app uninstalls the agent. To uninstall the hub, run `(cat Scripts/remote.sh; echo remove_hub) | ssh <name> bash -s`. Its data stays under `/var/lib/beszel.removed-<date>`.

</details>

**One blind spot:** if the hub's own server goes down, no alert is sent. The menu bar icon shows it, and **Settings** can restore the hub on another server from the last backup.

## Tests

```sh
swift test
# A hub's whole life on throwaway servers, needs Docker
SERVERS=$(Tests/servers/up.sh) swift test --filter ServerTests; Tests/servers/down.sh
```

## Thanks

VPS Bar stands on [Beszel](https://github.com/henrygd/beszel) by henrygd, which does the measuring, storing and alerting. The logos of the systems come from [Simple Icons](https://simpleicons.org) and belong to their projects. The font is [Poppins](https://github.com/itfoundry/Poppins) by Indian Type Foundry ([OFL](Fonts/OFL.txt)).

[MIT](LICENSE)
