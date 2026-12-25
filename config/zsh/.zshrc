########################################################
# ZINIT
########################################################

ZINIT_HOME="${XDG_DATA_HOME:-${HOME}/.local/share}/zinit/zinit.git"
# install zinit if not exist
if [[ ! -d "$ZINIT_HOME" ]]; then
    mkdir -p "$(dirname $ZINIT_HOME)"
    git clone https://github.com/zdharma-continuum/zinit.git "$ZINIT_HOME"
fi
source "${ZINIT_HOME}/zinit.zsh"

########################################################
# ALIAS
########################################################

alias sync-fork="~/Documents/workspace/sync-fork.sh"
alias nv='nvim'
mkfile() { mkdir -p "$(dirname "$1")" && touch "$1"; }
alias ll='eza --icons -al'
alias lg='lazygit'
# alias history='eval "$(fc -l -n 1  | fzf)"'
alias ncodex="nix run github:tttol/nix-codex --refresh"
alias wzr='wezurrection'

########################################################
# COMPLETION
########################################################

# zsh-completions setting
# Lazy load compinit with zinit
zinit ice wait lucid atload'
autoload -Uz compinit && compinit -C
if [ -e /usr/local/share/zsh-completions ]; then
    fpath=(/usr/local/share/zsh-completions $fpath)
fi
zstyle ":completion:*" matcher-list "m:{a-z}={A-Z}"
zstyle ":completion:*" ignore-parents parent pwd ..
zstyle ":completion:*:default" menu select=1
zstyle ":completion:*:cd:*" ignore-parents parent pwd
'
zinit light zdharma-continuum/null

. "$HOME/.local/bin/env"

# zsh-autosuggestions (lazy load after prompt)
zinit ice wait lucid atload'_zsh_autosuggest_start'
zinit light zsh-users/zsh-autosuggestions
########################################################
# FUZZY FIND
########################################################
# Select a directory under GHR_DIR (default: ~/Documents/workspace).
# Resolve the GitHub user from argument, GHR_USER, or tttol.
ghr() {
    local github_user="${1:-${GHR_USER:-tttol}}"
    local repo_dir="${GHR_DIR:-$HOME/Documents/workspace}"
    local -a repos
    local repo
    repos=("$repo_dir"/*(N/:t))
    (( ${#repos} )) || return 0

    repo=$(print -rl -- "${repos[@]}" | fzf --no-multi --prompt='GitHub repo> ') || return 0
    [[ -n "$repo" ]] || return 0
    open "https://github.com/${github_user}/${repo}"
}

unalias nvf 2>/dev/null
nvf() {
    local dir
    cd
    dir=$(fzf)
    [ -n "$dir" ] && nvim "$dir"
}

nvd() {
    local dir
    cd
    dir=$(fd | fzf \
        --preview 'eza --tree --level=2 --icons --git {} 2>/dev/null || tree -L 2 {} 2>/dev/null || ls -la {}' \
        --preview-window=right:60%)
    [ -n "$dir" ] && cd "$dir" && nvim .
}

########################################################
# NIX
########################################################
. /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
export NIXPKGS_ALLOW_UNFREE=1

########################################################
# GHOSTTY
########################################################

function set_ghostty_tab_title() {
  print -Pn "\e]0;${PWD:t}\a"
}

precmd_functions+=(set_ghostty_tab_title)
#
########################################################
# LOCAL SETTINGS
########################################################

[ -f "$HOME/.zshrc.local" ] && source "$HOME/.zshrc.local"


########################################################
# TOOL
########################################################

# starship
eval "$(starship init zsh)"

# bun completions
[ -s "/Users/tttol/.bun/_bun" ] && source "/Users/tttol/.bun/_bun"

# bun
export BUN_INSTALL="$HOME/.bun"
export PATH="$BUN_INSTALL/bin:$PATH"

# zoxide
eval "$(zoxide init zsh)"

# fzf
export FZF_DEFAULT_COMMAND="fd --type d --hidden --follow --exclude .git --exclude .claude --exclude .cache --exclude node_modules --exclude .venv --exclude .next --exclude .local/share --exclude .local/state --exclude Library --exclude .vscode --exclude .cursor --exclude $HOME/Movies"

# neovim
export PATH="$HOME/nvim-macos-arm64/bin:$PATH"

# devcontinaer
export PATH="$HOME/.devcontainers/bin:$PATH"
