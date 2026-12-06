# security

nxtch has no accounts and no auto-update, and it never goes online on its own. the one exception is the check for updates button in the about window: each press asks `api.github.com` for the latest version number, once, with no cookie or identifier. nothing is downloaded, installed or saved. its all in `Sources/Nxtch/Updates.swift`, and `build.sh` refuses networking code anywhere else. the readme's updates section has every detail. what it can reach: the audio of apps you play, your clipboard, files you drop on it, and ⌘V into the app you were in once you grant accessibility. the readme's security section says how each one is fenced in.

found a hole? report it privately on github: the security tab, then "report a vulnerability". please dont open a public issue for it.

theres no team, i read reports myself. fixes land on `main` and in the next tagged version. older versions dont get patches.
