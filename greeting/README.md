# Terminal greeting

`greeting.sh` prints one line in every new terminal, like
`laptop · Mon 28 Dec 12:45 · hub: 3 running, 1 needs you`. The hub gets it from
`nix/hosts/hub.nix`. A Mac installs it by hand:

```sh
mkdir -p ~/.local/bin
install -m 755 greeting/greeting.sh ~/.local/bin/greeting
install -m 755 greeting/hub-status-fetch.sh ~/.local/bin/hub-status-fetch
cp greeting/local.hub-status.plist ~/Library/LaunchAgents/
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.hub-status.plist
printf '\n# one status line in every new terminal\n[ -x ~/.local/bin/greeting ] && ~/.local/bin/greeting\n' >> ~/.zshrc
```

The fetch needs `ssh hub` to work without a password. It runs every minute.
