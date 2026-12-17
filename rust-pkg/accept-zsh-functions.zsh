# Execute through the installed zsh launcher from an unrelated directory.
autoload -Uz compinit add-zsh-hook colors is-at-least vcs_info
compinit -D || exit 11
[[ ${_comps[git]} == _git ]] || exit 12
accept_hook() { :; }
add-zsh-hook precmd accept_hook || exit 13
[[ ${precmd_functions[(I)accept_hook]} -gt 0 ]] || exit 14
colors || exit 15
[[ -n ${fg[red]} ]] || exit 16
is-at-least 5.9 "$ZSH_VERSION" || exit 17
if is-at-least 99 "$ZSH_VERSION"; then exit 18; fi
vcs_info || exit 19
print -r -- zsh-functions-ok
