# sema

> [!WARNING]
> This was made with Claude Opus 5.5.<br>
> It's made for personal use only, so don't expect any kind of support.

*σῆμα*, Greek for *signal*.<br>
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

## Usage

- Send a message
```sh
matrix-notify -s "Title" "message"
```

- Send from stdin
```sh
some-command | matrix-notify -s "Title"
```

- Send and ping (rings the phone)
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

## What sends what

| Source             | When                                                     | Pings                     |
|--------------------|----------------------------------------------------------|---------------------------|
| ZFS (ZED)          | Disk faulted, pool degraded, data errors, scrub results  | Unless it's a clean scrub |
| smartd             | A drive reports it's failing, self-test failures         | Always                    |
| systemd            | Any system service fails                                 | No                        |
| ssh-guard          | SSH login waiting for approval, IP banned                | Always                    |

Slow problems like disks filling up are handled by Prometheus and Alertmanager in `../Monitor`, which reuse `matrix-notify` through `matrix-receiver`.<br>
`smart-textfile` feeds them the drive health numbers.

## ssh-guard

Every SSH login, password or key, is held before a shell starts until someone answers in Matrix.<br>
The bot offers ✅ and ❌, just tap one.<br>
✅ lets it in and trusts that user and IP for 12h, ❌ or no answer within 90s bans the IP.<br>
Tap ✅ on the ban message to lift it.<br>
If Matrix is down, logins are allowed and you're told afterwards, so it can never lock you out.<br>
Console logins never go through it.<br>

- Enable it, keeping a root shell open while testing, by adding this after `account include system-remote-login` in `/etc/pam.d/sshd`
```
account   required  pam_exec.so stdout quiet /usr/local/bin/ssh-guard pam
```

- Disable it by removing that line.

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
