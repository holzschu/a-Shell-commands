# Optional Zsh interactive kit

From a pkg catalog containing `zsh` and `zsh-kit`, install both from the a-Shell prompt:

```sh
dash "$APPDIR/bin/pkg" install zsh zsh-kit
```

`zsh-kit` installs data under `~/Documents/share/zsh-kit`. It does not modify `~/.zshrc`, install Oh My Zsh, or replace the Zsh launcher or its completion tree.

Add the following to `~/.zshrc` after any keymap or completion configuration. If you already run `compinit`, keep just that invocation. Load syntax highlighting before history substring search so the two plugins can share ZLE highlighting hooks.

```zsh
autoload -Uz compinit
compinit

kit=$HOME/Documents/share/zsh-kit
source "$kit/autosuggestions/zsh-autosuggestions.zsh"
# The default history strategy can run inline without forking on every edit.
unset ZSH_AUTOSUGGEST_USE_ASYNC

source "$kit/syntax-highlighting/zsh-syntax-highlighting.zsh"
source "$kit/history-substring-search/zsh-history-substring-search.zsh"
bindkey '^P' history-substring-search-up
bindkey '^N' history-substring-search-down
unset kit

PROMPT='%F{cyan}%~%f %# '
```

`Ctrl-P` and `Ctrl-N` cycle through history entries containing the typed substring. The kit leaves `cd` and the app's native `fzf` command unchanged. It does not bind fzf widgets.

To roll back, remove the added `~/.zshrc` lines, leave the current Zsh session, and run `dash "$APPDIR/bin/pkg" remove zsh-kit`. This leaves the Zsh launcher, its completion tree, and any existing dotfile intact.

## Catalog build

Run `bash rust-pkg/zsh-kit.sh CATALOG WORK` with absolute paths to append the package to a Zsh catalog. The recipe checks the upstream release hashes and uses the shared data-tree packer. It retains the autosuggestions `LICENSE`, syntax-highlighting `COPYING.md`, and history-substring-search's BSD terms in the sourced file. The catalog ships Zsh 5.9.2. On Zsh 5.9 and later the compatibility patch avoids a subshell in the highlighter's fallback command lookup. Older versions retain the workaround for [zsh-users/zsh-syntax-highlighting#606](https://github.com/zsh-users/zsh-syntax-highlighting/issues/606); upstream Zsh [workers/44132](https://www.zsh.org/cgi-bin/mla/redirect?WORKERNUMBER=44132) fixed the absolute-path command hashing bug. The generated `receipts/zsh-kit.json` records the release tags, archive hashes, patch digest, and installed data archive hash.
