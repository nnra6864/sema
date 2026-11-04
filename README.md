# sema

sema (σῆμα) - signal

> [!WARNING]
> This was made with Claude Opus 5.5.<br>
> It's made for personal use only, so don't expect any kind of support.

Host-side alerts to a Matrix room, for the things that must never be missed.<br>
ZFS faults, dying drives, failed services and SSH logins go straight to Matrix, no containers involved.<br>
Python 3.11+, standard library only.<br>

## Installation

- Install, safe to run again after every change
```sh
sudo sh install.sh
```

- Save the bot's access token
```sh
sudo install -m600 /dev/stdin /etc/matrix-notify/token
```

- Set the room
```sh
sudoedit /etc/matrix-notify/config
```

| What                        | Where                                                          |
|-----------------------------|----------------------------------------------------------------|
| Settings                    | `/etc/matrix-notify/config`                                    |
| Bot access token            | `/etc/matrix-notify/token` (root only)                         |
| Commands                    | `/usr/local/bin/{matrix-notify,ssh-guard,smart-textfile}`      |
| Failed service alerts       | `/etc/systemd/system/service.d/10-matrix-onfailure.conf`       |
| ZFS alerts                  | appended to `/etc/zfs/zed.d/zed.rc`                            |
| Drive alerts and self-tests | `DEVICESCAN` line in `/etc/smartd.conf`                        |
| SMART metrics               | `/var/lib/node_exporter/textfile/smart.prom`                   |
| SSH bans                    | nftables table `inet ssh_guard`, state in `/var/lib/ssh-guard` |

## Configuration

Everything lives in `/etc/matrix-notify/config`, edit it with `sudoedit`.<br>
After changing `MODULES`, run `sudo sh install.sh` again, removed modules are cleanly turned off.<br>

| Setting                 | Default                                            | What                                                      |
|-------------------------|----------------------------------------------------|-----------------------------------------------------------|
| `ROOM`                  |                                                    | Room ID (`!xxxx`) or alias (`#alerts:server`)             |
| `HOMESERVER`            | `http://127.0.0.1:8008`                            | Matrix homeserver                                         |
| `MENTION`               | `@room`                                            | Who urgent alerts ping: `@room`, a user ID, or `""`       |
| `MODULES`               | `zed smartd onfailure smart-textfile ssh-guard`    | Active modules                                            |
| `SSH_GUARD_TIMEOUT`     | `90`                                               | Seconds to answer an SSH login                            |
| `SSH_GUARD_TRUST_HOURS` | `12`                                               | Hours an approved user and IP skip approval, `-1` forever |
| `SSH_GUARD_BAN_HOURS`   | `-1`                                               | Hours a denied IP stays banned, `-1` until lifted         |

`@room` needs the bot to have the power level for room pings, which is 50 (Moderator) by default.

## Modules

| Module           | What                                                                  | Pings                     |
|------------------|-----------------------------------------------------------------------|---------------------------|
| `zed`            | ZFS: disk faulted, pool degraded, data errors, scrub results          | Unless it's a clean scrub |
| `smartd`         | A drive reports it's failing, failed self-tests, scheduled self-tests | Always                    |
| `onfailure`      | Any system service fails                                              | No                        |
| `smart-textfile` | Drive health numbers for Prometheus                                   | Sends nothing itself      |
| `ssh-guard`      | SSH login approval and IP bans                                        | Always                    |

Slow problems like disks filling up are handled by Prometheus and Alertmanager in a separate Monitor stack, which reuse `matrix-notify` through `matrix-receiver`.<br>

## Usage

- Send a message
```sh
matrix-notify -s "Title" "message"
```

- Send from stdin
```sh
some-command | matrix-notify -s "Title"
```

- Send and ping `MENTION`
```sh
matrix-notify -m -s "Title" "message"
```

- Show SSH bans and trusted logins
```sh
sudo ssh-guard list
```

- Lift a ban
```sh
sudo ssh-guard unban IP
```

## ssh-guard

Every SSH login, password or key, is held before a shell starts until someone answers in Matrix.<br>
The bot offers ✅ and ❌, just tap one.<br>
✅ lets it in and trusts that user and IP for 12h, ❌ or no answer within 90s bans the IP.<br>
Bans last until lifted, tap ✅ on the ban message to lift one.<br>
Both durations are configurable, `-1` meaning forever.<br>
If Matrix is down, logins are allowed and you're told afterwards, so it can never lock you out.<br>
Console logins never go through it.<br>

- Enable it, keeping a root shell open while testing
```sh
sudoedit /etc/pam.d/sshd
```

- Add this right after `account include system-remote-login`
```
account   required  pam_exec.so stdout quiet /usr/local/bin/ssh-guard pam
```

- Disable it by removing that line, and drop `ssh-guard` from `MODULES` to uninstall it.<br>
  The installer refuses to uninstall it while the PAM line is still there, since that would block every SSH login.

# ☦

```
   Ὤ
 Ὁ   Ν
Ι̅Ϲ̅ │ Χ̅Ϲ̅
───┼───
ΝΙ │ ΚΑ
   ☦
```

Εἰς δόξαν τοῦ Θεοῦ<br>
*To the glory of God*

Τῇ Ὑπεραγίᾳ Θεοτόκῳ δόξα<br>
*Glory to the Most Holy Theotokos*

Δόξα τῷ Θεῷ πάντων ἕνεκεν<br>
*Glory to God for all things*

ΑΜΗΝ

☦
