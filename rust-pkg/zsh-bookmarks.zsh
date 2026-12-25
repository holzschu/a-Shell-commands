# Import names as data, never as shell assignments or commands.
() {
  zmodload zsh/parameter || return
  local line key dir
  for line in "${(@f)ASHELL_ZSH_BOOKMARKS}"; do
    [[ $line == '~'?*': /'* ]] || continue
    key=${line%%: /*}
    key=${key#\~}
    dir=${line#*: }
    [[ -n $key ]] || continue
    [[ $key == cloud && -n ${cloud+x} ]] && dir=$cloud
    [[ $dir == /* ]] && nameddirs[$key]=$dir
  done
}
unset ASHELL_ZSH_BOOKMARKS
jump() {
  emulate -L zsh
  if (( $# != 1 )) || [[ -z $1 ]]; then
    print -u2 'usage: jump bookmark'
    return 2
  fi
  local dest=${nameddirs[$1]}
  if [[ -z $dest ]]; then
    print -ru2 -- "jump: $1 not found"
    return 1
  fi
  builtin cd -- "$dest"
}
