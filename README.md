# GitHub Accounts for Omarchy

A bar widget for the Omarchy shell that shows which GitHub account the GitHub CLI (`gh`) is signed in with, and switches between your signed-in accounts in one click. When you switch, it also sets the global git commit identity (`user.name` and `user.email`) that belongs to that account.

- The bar shows the GitHub icon and the active login. It turns to the theme's alert color when git would commit under an identity that doesn't belong to the active account.
- Clicking it opens a card that lists every signed-in account (grouped by host for GitHub Enterprise), the current git identity, **Add account…** and **Edit identities…**.
- Clicking another account runs `gh auth switch`, then `git config --global user.name` and `user.email`. Clicking the active account puts its identity back if it was changed elsewhere.

English and German are included. Other languages show English.

## Requirements

- Omarchy 4.5 or newer, with the Quickshell-based Omarchy shell
- [GitHub CLI](https://cli.github.com/) 2.40 or newer, for several accounts: `sudo pacman -S github-cli`
- git
- At least one account signed in with `gh auth login`

## Installation

```bash
omarchy plugin add https://github.com/kenji015/omarchy-github-accounts.git --enable
```

The widget goes into the right section of the bar. To move it, use `omarchy bar move io.github.kenji015.github-accounts --section left`, or the bar editor.

Sign in with each account you want to switch between, either with **Add account…** in the widget's card or in a terminal:

```bash
gh auth login
```

## Git identities

`gh` knows each account's login but not the name and email you commit with, so the widget reads them from `~/.config/omarchy/github-accounts.json` (or `$XDG_CONFIG_HOME/omarchy/github-accounts.json`):

```json
{
  "alice": { "name": "Alice Example", "email": "alice@example.com" },
  "alice-work": { "name": "Alice Example", "email": "alice@company.com" }
}
```

**Edit identities…** creates this file the first time you click it, with every signed-in account listed and the active one filled with your current git identity, then opens it in your editor. The widget never creates or overwrites it on its own. An account with no entry only switches `gh` and leaves git as it is.

To keep your email private, use your GitHub noreply address (`ID+login@users.noreply.github.com`, under GitHub's Settings → Emails).

## What it changes, and what it doesn't

- **Changes:** the active `gh` account (`~/.config/gh/hosts.yml`, through `gh auth switch`) and the global `user.name` and `user.email` in your git config, through `git config --global`. Git for HTTPS remotes signs in through `gh` when you've run `gh auth setup-git`, so pushes follow the active account too.
- **Doesn't change:** SSH keys. With SSH remotes, `git push` still uses your SSH key, whichever account is active. Repository-local identities (`git config user.email` inside a repo) also win over the global one.
- **Network:** none. The widget reads `gh`'s local config file instead of running `gh auth status`, which would query GitHub. Tokens are never read; they stay in your keyring or in `gh`'s config.

## Removal

```bash
omarchy plugin remove io.github.kenji015.github-accounts
rm -f ~/.config/omarchy/github-accounts.json   # optional: your saved identities
```

Removing the widget leaves your `gh` accounts and git config as they are.

## Development

The parsing and command building live in `Model.js`, with tests:

```bash
node tests/test_model.cjs
omarchy plugin validate .
omarchy agent look plugin .
```

## License

MIT, see [LICENSE](LICENSE).
