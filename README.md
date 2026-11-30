<p align="center">
  <img src="web/assets/icon-256.png" width="128" height="128" alt="Git Manager icon">
</p>

<h1 align="center">Git Manager</h1>

<p align="center">
  <b>Every GitHub account, in its right place.</b><br>
  A free, open-source Mac app for people with more than one GitHub account.
</p>

<p align="center">
  <a href="https://github.com/rupinder-developer/git-manager/releases/latest/download/GitManager.dmg"><b>Download for Mac</b></a> ·
  <a href="https://rupinder-developer.github.io/git-manager/">Website</a> ·
  <a href="https://github.com/rupinder-developer/git-manager/releases">All releases</a>
</p>

<p align="center">
  <img src="web/assets/screens/main.png" width="820" alt="Git Manager main window">
</p>

---

Personal, work and open-source GitHub accounts on one Mac usually means hand-edited SSH configs, `includeIf`
blocks, and the occasional commit pushed with the wrong email. Git Manager does that setup for you and keeps it right.

## Features

- **Menu bar:** see your accounts and which one Git uses by default. Changing the default shows exactly what
  changes and needs you to type `confirm`, so it never happens by accident.
- **Works with your existing setup:** on first launch it checks your SSH keys with GitHub, reads `~/.ssh/config`
  and your Git folder rules, and imports what it finds. Nothing changes until you confirm.
- **One account per folder:** give an account folders like `~/work`, and every repo inside commits and pushes as
  that account.
- **Clone with the right account:** pick an account, search its repos (including organisations), and clone with
  that account's SSH key into the right folder.
- **Wrong email check:** finds repos committing with another of your emails and fixes them. It can also correct
  commits that exist only on your Mac. Commits already on GitHub are never rewritten.
- **Sets up SSH keys:** creates an ed25519 key, uploads it to GitHub (when signed in) and verifies it.
- **No GitHub CLI required:** talks to the GitHub API directly. If you do use `gh`, you can import its login in one
  click.
- **Safe:** every change shows the exact Git settings first, and `~/.gitconfig` is backed up to
  `~/.config/git-manager/backups` before any edit. Tokens are stored in your Keychain.

## Install

Download [GitManager.dmg](https://github.com/rupinder-developer/git-manager/releases/latest/download/GitManager.dmg),
open it, and drag **Git Manager** into Applications. It's signed with a Developer ID and notarised by Apple, so it
opens without warnings.

Requires macOS 14 Sonoma or later (Apple Silicon or Intel). Git comes from Apple's Command Line Tools; if they're
missing, the app offers to install them.

## How it works

Git Manager only writes standard Git settings that you could write by hand:

| What | Where | Setting |
| --- | --- | --- |
| Default account | `~/.gitconfig` | `user.name`, `user.email`, `core.sshCommand` |
| Folder → account | `~/.gitconfig` | `[includeIf "gitdir:~/work/"] path = …` |
| Account identity | `~/.config/git-manager/<account>.gitconfig` (or your existing file) | `user.*`, `core.sshCommand` |
| Clone outside any folder | the repo's `.git/config` | `user.*`, `core.sshCommand` |

`core.sshCommand` is `ssh -i <key> -o IdentitiesOnly=yes`, so each account always pushes with its own key and
plain `git@github.com:` remotes just work. Existing `Host` aliases in `~/.ssh/config` keep working too.

> **Note:** after you change the default from the app, repos *outside* your account folders that use a custom SSH
> alias (for example `git@github-work:…`) will push with the default key. Give those repos' folder to the right
> account, or clone them again through the app.

Uninstalling is just dragging the app to the Trash. Your Git settings keep working without it.

## Repository layout

```
app/   macOS app (SwiftUI, Swift Package Manager; no Xcode project needed)
web/   website, deployed to GitHub Pages
design/  HTML design mockups
```

## Building from source

```sh
cd app
swift test                 # unit and integration tests (they use a temporary HOME)
./scripts/build.sh         # builds "dist/Git Manager.app" (universal, ad-hoc signed)
open "dist/Git Manager.app"
```

Open `app/Package.swift` in Xcode to work on the UI. Useful flags:

- `--demo`: sample accounts in memory, nothing on your Mac is read or changed (add `--demo-screen
  menu|confirm|clone|fix|add|welcome` to open a specific screen).
- `--scan-report`: prints what the importer finds on this Mac, read-only.

### Releasing (maintainers)

```sh
./scripts/release.sh 1.0.1 --publish   # sign, notarise, staple, verify and upload to GitHub Releases
```

It needs a *Developer ID Application* certificate and a `notarytool` keychain profile (see the top of the script).
To enable **Sign in with browser**, register a GitHub OAuth App with Device Flow enabled and build with
`GITHUB_CLIENT_ID=<client id>`. Without it, users sign in with a token or their GitHub CLI login.

## Contributing

Issues and pull requests are welcome. Please run `swift test` before opening a PR.

## License

[MIT](LICENSE) © 2026 Rupinder Singh
