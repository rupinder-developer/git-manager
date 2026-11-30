<p align="center">
  <img src="web/assets/icon-256.png" width="120" height="120" alt="Git Manager icon">
</p>

<h1 align="center">Git Manager</h1>

<p align="center">
  <b>Every Git identity. One Mac.</b><br>
  A free, open-source Mac app that gives each of your Git accounts its own SSH key and email.<br>
  GitHub · GitLab · Bitbucket · Gitea / Forgejo
</p>

<p align="center">
  <a href="https://github.com/rupinder-developer/git-manager/releases/latest/download/GitManager.dmg"><b>Download for Mac</b></a> ·
  <a href="https://rupinder-developer.github.io/git-manager/">Website</a> ·
  <a href="https://github.com/rupinder-developer/git-manager/releases">Releases</a>
</p>

<p align="center">
  <img src="web/assets/screens/main.png" width="820" alt="Git Manager: accounts in the sidebar, each with a colour dot, and the Work account open">
</p>

Personal on GitHub, work on GitLab, a client on Bitbucket. Juggling that by hand means `~/.ssh/config` aliases,
`includeIf` blocks and the odd commit pushed with the wrong email. Git Manager sets it up for you and keeps it right.

## Features

- **Your default, guarded.** The menu bar shows every account and which one Git uses by default. Changing it
  shows exactly what changes and needs you to type `confirm`.
- **One account per folder.** Give `~/work` to your work account and every repo inside commits and pushes as it.
- **The right key per service.** Accounts on another service own that server, so a GitLab repo never tries to push
  with your GitHub key.
- **Clone as the right you.** Pick an account, search its repos (organisations and groups included), and it clones
  with that account's key into that account's folder.
- **Wrong email check.** Finds repos committing with another of your emails and fixes them. It can also correct
  commits that are still only on your Mac. Pushed commits are never rewritten.
- **Uses your existing setup.** On first launch it checks each SSH key with GitHub, GitLab, Bitbucket, Codeberg and
  any self-hosted servers in `~/.ssh/config`. Nothing changes until you confirm.
- **SSH keys done for you.** Creates an ed25519 key, adds it to your account (when signed in) and checks it works.
- **Safe and private.** Every change is shown first, `~/.gitconfig` is backed up to `~/.config/git-manager/backups`
  before any edit, tokens live in your Keychain, and nothing is sent anywhere except the services you sign in to.

| Menu bar | Clone | Change default |
| --- | --- | --- |
| <img src="web/assets/screens/menu.png" width="240" alt="Menu bar"> | <img src="web/assets/screens/clone.png" width="300" alt="Clone window"> | <img src="web/assets/screens/confirm.png" width="260" alt="Change default account"> |

## Install

Download [GitManager.dmg](https://github.com/rupinder-developer/git-manager/releases/latest/download/GitManager.dmg),
open it and drag **Git Manager** into Applications. It's signed with a Developer ID and notarised by Apple, so it
opens without any warning.

- macOS 14 Sonoma or later, Apple Silicon or Intel.
- Git and SSH come from Apple's free Command Line Tools. If they're missing, the app says so and installs them with
  one click (Apple's own installer).
- No GitHub CLI or other tools needed.

## Supported services

| Service | Servers | Sign-in (optional) |
| --- | --- | --- |
| GitHub | github.com, GitHub Enterprise Server | Personal access token (permissions pre-selected), or reuse your GitHub CLI login |
| GitLab | gitlab.com, self-managed | Personal access token with `api` and `read_user` |
| Bitbucket | bitbucket.org | Atlassian email + API token with `read:user`, `read:repository`, `write:ssh-key` |
| Gitea / Forgejo | codeberg.org, self-hosted | Access token (read repositories, write user) |

You don't need to sign in to commit and push: SSH keys are enough. Signing in lets the app list your repos when
cloning and add new SSH keys to your account.

## How it works

Git Manager only writes standard Git settings you could write by hand:

| What | Where | Setting |
| --- | --- | --- |
| Default account | `~/.gitconfig` | `user.name`, `user.email`, `core.sshCommand` |
| Folder → account | `~/.gitconfig` | `[includeIf "gitdir:~/work/"] path = …` |
| Server → account | `~/.gitconfig` | `[includeIf "hasconfig:remote.*.url:git@gitlab.com:*/**"] path = …` (plus `ssh://` and `https://` forms) |
| Account identity | `~/.config/git-manager/<account>.gitconfig` (or your existing file) | `user.*`, `core.sshCommand` |
| Clone outside any folder | the repo's `.git/config` | `user.*`, `core.sshCommand` |

`core.sshCommand` is `ssh -i <key> -o IdentitiesOnly=yes`, so each account always pushes with its own key and plain
`git@github.com:` / `git@gitlab.com:` remotes just work. Existing `Host` aliases in `~/.ssh/config` keep working.

Which account wins: a **folder** rule beats a **server** rule, which beats the **default**. Server rules use Git's
`hasconfig` (Git 2.36+, included with Apple's Git) and are written above folder rules, because the last matching
include wins.

> **Note:** after you change the default, repos *outside* your account folders that use a custom SSH alias (for
> example `git@github-work:…`) push with the default key. Give that folder to the right account, or clone the repo
> again through the app.

Uninstalling is just dragging the app to the Trash. Your Git settings keep working without it.

## Building from source

```sh
cd app
swift test                 # unit and integration tests (they use a temporary HOME, never your own config)
./scripts/build.sh         # builds "dist/Git Manager.app" (universal, ad-hoc signed)
open "dist/Git Manager.app"
```

Open `app/Package.swift` in Xcode to work on the UI. Useful flags:

- `--demo`: sample accounts in memory; nothing on your Mac is read or changed. Add
  `--demo-screen menu|confirm|clone|fix|add|welcome|gitlab` to open a specific screen.
- `--scan-report`: prints what the importer finds on this Mac, read-only. Handy for bug reports.

```
app/     macOS app (SwiftUI, Swift Package Manager; no Xcode project needed)
web/     website, deployed to GitHub Pages
design/  design mockups (the app uses the "black mono" direction, the icon is "quiet branch")
```

### Releasing (maintainers)

```sh
./scripts/release.sh 1.0.1 --publish   # sign, notarise, staple, verify and upload to GitHub Releases
./scripts/screenshots.sh               # regenerate the website screenshots from demo mode
```

Releasing needs a *Developer ID Application* certificate and a `notarytool` keychain profile (see the top of the
script). The app icon is drawn in code by `scripts/make-icon.swift`.

## Contributing

Issues and pull requests are welcome. Please run `swift test` before opening a PR.

## License

[MIT](LICENSE) © 2026 Rupinder Singh
