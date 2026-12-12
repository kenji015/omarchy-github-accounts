# GitHub Accounts for Omarchy

A bar widget for the Omarchy shell that shows which GitHub account the GitHub CLI (`gh`) is signed in with, and switches between your signed-in accounts in one click. When you switch, it also sets the global git commit identity (`user.name` and `user.email`) that belongs to that account and, if you saved one, the SSH key git pushes with.

- The bar shows the GitHub icon and the active login. It turns to the theme's alert color when git would commit under an identity that doesn't belong to the active account.
- Clicking it opens a card that lists every signed-in account (grouped by host for GitHub Enterprise), the current git identity, **Full view…**, **Add account…** and **Edit identities…**.
- Clicking another account runs `gh auth switch`, then `git config --global user.name`, `user.email` and, with a saved key, `core.sshCommand`. Clicking the active account puts its identity back if it was changed elsewhere.

English and German are included. Other languages show English.

## Full view

**Full view…** in the card opens a window with the active account's GitHub profile:

- **Account:** the avatar, a dropdown to switch accounts (the same switch as in the card, git identity and SSH key included) and **+** to sign in with another account.
- **Activity:** the contribution calendar of the last year, colored with your theme's accent. Point at a day to see its count.
- Below it, a sidebar switches between **Recent commits** and **Repositories**, so neither is a long scroll away.
- **Recent commits:** the account's latest thirty commits across the repositories it can read. Clicking one opens it on GitHub.
- **Repositories:** every repository the account owns, private ones included, with a filter. Clicking a repository shows its latest hundred commits on the default branch, with their authors; **Back** or Esc returns to the list. **Clone** asks for a folder and runs `gh repo clone` into a new subfolder named after the repository. Git has no default folder for clones, so the field starts empty; after that it suggests the folder you used last, which is kept in `~/.local/state/omarchy/github-accounts.json`.

Esc or a click outside the window closes it.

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
  "alice": { "name": "Alice Example", "email": "alice@example.com", "sshKey": "~/.ssh/id_ed25519_alice" },
  "alice-work": { "name": "Alice Example", "email": "alice@company.com", "sshKey": "~/.ssh/id_ed25519_work" }
}
```

**Edit identities…** creates this file the first time you click it, with every signed-in account listed and the active one filled with your current git identity, then opens it in your editor. The widget never creates or overwrites it on its own. An account with no entry only switches `gh` and leaves git as it is.

`sshKey` is optional, see below.

### SSH keys (optional)

If you push over SSH, give each account its own key in `sshKey`. GitHub doesn't let two accounts share one key, so create one per account and add it under that account's Settings → SSH and GPG keys:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519_work -C "alice@company.com"
```

On a switch the widget sets `core.sshCommand` to `ssh -i '<key>' -o IdentitiesOnly=yes`, so git uses exactly that key. Switching to an account without `sshKey` removes that setting again, but only if the widget set it: a `core.sshCommand` you wrote yourself is never replaced or removed. The path may start with `~/` and can contain letters, digits and `. _ - + @ /`, but no spaces or quotes, because git runs this command through a shell. It applies to git only; a plain `ssh git@github.com` still uses your default key.

The card always shows which key git pushes with. Without a `core.sshCommand` that's the key ssh picks by itself, found locally with `ssh -G`. When an ssh-agent holds keys (`$SSH_AUTH_SOCK`, or an `IdentityAgent` such as 1Password's), ssh offers those first, so the card says the key comes from your agent instead of naming a file. If that default key is saved as another account's `sshKey`, the card warns that pushes over SSH run as that account. That happens when you have one key, say for `alice`, and switch to `alice-work`, which has none.

### Private email

To keep your email private, use your GitHub noreply address (`ID+login@users.noreply.github.com`, under GitHub's Settings → Emails).

## What it changes, and what it doesn't

- **Changes:** the active `gh` account (`~/.config/gh/hosts.yml`, through `gh auth switch`) and in your global git config `user.name`, `user.email` and, for accounts with an `sshKey`, `core.sshCommand`, through `git config --global`. Git for HTTPS remotes signs in through `gh` when you've run `gh auth setup-git`, so pushes follow the active account too.
- **Doesn't change:** your SSH keys or `~/.ssh/config`. Without an `sshKey`, `git push` over SSH uses your usual key, whichever account is active. Settings inside a single repository (`git config user.email` or `core.sshCommand` there) win over the global ones.
- **Network:** the bar widget and its card make no network requests. They read `gh`'s local config file instead of running `gh auth status`, which would query GitHub. The full view talks to GitHub only while it's open: when it opens, when you switch accounts in it, and on Refresh. It asks for the profile, the contribution calendar (GraphQL), a commit search and the repository list, and a repository's commits when you open it, all through `gh` as the active account, and loads the avatar image. Clone runs `gh repo clone`. Nothing runs in the background, and the widget never reads your tokens; `gh` uses them itself.

## Limitations

- **Host aliases in `~/.ssh/config`.** If you separate accounts with aliases such as `Host github-work` and remotes like `git@github-work:…`, the widget only looks at `github.com` and doesn't see those keys. Leave `sshKey` empty in that setup: a key set through `core.sshCommand` applies to every host and would get in the way of your aliases.
- **ssh-agent.** With an agent the card says the key comes from it, but not which one, because ssh lets the agent choose. The agent is found through the shell's environment and `IdentityAgent`; an agent started only inside one terminal isn't seen.
- **Unusual key paths.** Paths with spaces, quotes or variables are skipped, both in `sshKey` and in `IdentityFile`, because git runs `core.sshCommand` through a shell.
- **Which account a key belongs to** comes from `github-accounts.json`, not from GitHub. The widget makes no network requests.

## Removal

```bash
omarchy plugin remove io.github.kenji015.github-accounts
rm -f ~/.config/omarchy/github-accounts.json   # optional: your saved identities
```

Removing the widget leaves your `gh` accounts and git config as they are.

## Development

The parsing and command building live in `Model.js` (accounts, identities, SSH) and `GitHub.js` (the full view's data and cloning), with tests:

```bash
node tests/test_model.cjs
node tests/test_github.cjs
omarchy plugin validate .
omarchy agent look plugin .
```

## License

MIT, see [LICENSE](LICENSE).
