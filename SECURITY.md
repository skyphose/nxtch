# security

nxtch has no accounts and no auto-update, and it doesnt go online unless you turn on the update check. that check is off by default. on, it asks `api.github.com` for the latest version number at most once a day, with no cookie or identifier, and never downloads or installs anything. its all in `Sources/Nxtch/Updates.swift`, and `build.sh` refuses networking code anywhere else. the readme's updates section has every detail. what it can reach: the audio of apps you play, your clipboard, files you drop on it, and ⌘V into the app you were in once you grant accessibility. the readme's security section says how each one is fenced in.

found a hole? report it privately on github: the security tab, then "report a vulnerability". please dont open a public issue for it.

theres no team, i read reports myself. fixes land on `main` and in the next tagged version. older versions dont get patches.
