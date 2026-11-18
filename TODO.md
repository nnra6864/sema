# TODO

## Extract sema-guard into its own tool

sema is signals: one-way, "something happened, tell me". sema-guard is access control: it sits in
the SSH login path (PAM), holds logins, and bans IPs in nftables. Different job and different risk.
A bug in a notifier means a missed message; a bug in the guard means a lockout or an open door.
It should be released, tested and reasoned about on its own.

- Name: something meaning doorkeeper, e.g. thyroros (θυρωρός)
- Keep using sema for delivery: import `sema-matrix` as a library, the same way `matrix-receiver`
  does. One bot, one token, one config for the room. Only the guard settings move.
- Move the `GUARD_*` settings to the new tool's own config, read the old ones once to migrate.
- Migrate state from `/var/lib/sema/guard` and the nftables table `inet sema_guard` without
  dropping active bans.
- PAM: `/etc/pam.d/sshd` calls `/usr/local/bin/sema-guard`. Keep that path working (symlink) until
  the owner changes the line, as install.sh already does for the older `ssh-guard` name. Removing
  it blocks every SSH login.
- Remove the `guard` module from sema's install.sh only after the new tool is installed, and keep
  the "PAM still uses it, so it stays installed" safety check.
- Move the guard sections of README.md to the new repo, leave a pointer.
