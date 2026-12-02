# Keep PATH entries unique (first occurrence wins). Without this, the bare
# `export PATH=$PATH:...` lines below re-append inherited entries on every nested
# interactive shell, so PATH grows duplicates.
typeset -U path PATH

# macOS: put Homebrew's bin ahead of the system paths so `python3` and friends
# resolve to the brew versions instead of Apple's /usr/bin (3.9.6). Prepends
# /opt/homebrew/{bin,sbin} and sets HOMEBREW_* / MANPATH.
if [[ "$OSTYPE" == darwin* ]] && [[ -x /opt/homebrew/bin/brew ]]; then
  eval "$(/opt/homebrew/bin/brew shellenv)"
fi

# Path to your oh-my-zsh installation.
export ZSH="$HOME/.oh-my-zsh"

ZSH_THEME="jlucier"
HYPHEN_INSENSITIVE="true"
COMPLETION_WAITING_DOTS="true"

plugins=(
  git
)

source $ZSH/oh-my-zsh.sh

unsetopt INC_APPEND_HISTORY
unsetopt SHARE_HISTORY
setopt APPEND_HISTORY

# If I type cd and then cd again, only save the last one
setopt HIST_IGNORE_DUPS

# Even if there are commands inbetween commands that are the same, still only save the last one
setopt HIST_IGNORE_ALL_DUPS

# Pretty    Obvious.  Right?
setopt HIST_REDUCE_BLANKS

# If a line starts with a space, don't save it.
setopt HIST_IGNORE_SPACE
setopt HIST_NO_STORE

# When using a hist thing, make a newline show the change before executing it.
setopt HIST_VERIFY

# Save the time and how long a command ran
setopt EXTENDED_HISTORY

setopt HIST_SAVE_NO_DUPS
setopt HIST_EXPIRE_DUPS_FIRST
setopt HIST_FIND_NO_DUPS

# Vim (rather, Neovim)

export VISUAL=nvim
export EDITOR=$VISUAL
alias vim='nvim'

# General
# Copy stdin to the system clipboard.
if [[ "$OSTYPE" == darwin* ]]; then
  alias clip="pbcopy"
else
  alias clip="wl-copy"
fi
alias grep="grep --color=auto -I --exclude-dir .pytest_cache --exclude-dir .git \
  --exclude-dir __pycache__ --exclude-dir build --exclude-dir '*.egg-info'"
alias rsync='rsync -azxvpe ssh --exclude=".git*" --exclude=".*.swp" --exclude="*.pyc" --exclude="*.md" \
    --exclude="*.o" --exclude="*.sqlite3" --exclude="app.db" --exclude="build" --exclude=node_modules \
    --exclude=__pycache__ --exclude=".pytest*" --exclude="*.cpython*.so" --exclude="*.egg" \
    --exclude="*.egg-info" --exclude="**/*.DS_Store"'
# helps when ssh'ing with alacritty
alias ssh='TERM=xterm-256color ssh'
alias tmux='TERM=xterm-256color tmux'
alias t='tmux'
alias tl='tmux list-s'
alias ta='tmux a'

# git
alias gs="gst"

grmb() {
  git fetch -a --prune
  git branch -D $(git branch -va | grep '\[gone\]' | awk '{ print $1 }' ORS=' '; echo)
}

export PATH="$HOME/.local/bin:$PATH:/usr/local/go/bin"
export NVM_DIR="$HOME/.nvm"

# Turns off T3 Code product usage events and relay traces for the CLI and the
# desktop app. The background service reads ~/.t3/service.env instead.
export T3CODE_TELEMETRY_ENABLED=false

litellm_keyfile=$HOME/sync/dev/litellm.key
if test -f $litellm_keyfile; then
  export OPENCODE_LITELLM_API_KEY=$(cat $litellm_keyfile)
fi

# omp loads the model roles for this machine from the Syncthing file that
# install.sh links. omp stops with an error when an overlay file is missing, so
# set the variable only when the link target exists.
omp_roles_file=$HOME/.omp/agent/model-roles.yml
if test -f $omp_roles_file; then
  export PI_CONFIG_FILES=$omp_roles_file
fi

# Lazy load nvm - only loads when you first use node/npm/nvm/npx/yarn
_nvm_lazy_load() {
  unset -f nvm node npm npx yarn 2>/dev/null
  [ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"
  [ -s "$NVM_DIR/bash_completion" ] && \. "$NVM_DIR/bash_completion"
}

nvm() { _nvm_lazy_load && nvm "$@"; }
node() { _nvm_lazy_load && node "$@"; }
npm() { _nvm_lazy_load && npm "$@"; }
npx() { _nvm_lazy_load && npx "$@"; }
yarn() { _nvm_lazy_load && yarn "$@"; }

extra_file=$HOME/.extra_zshrc
if test -f "$extra_file"; then
    source $extra_file
fi

# perch
if [ -f $HOME/.perchrc ]; then
    source $HOME/.perchrc
fi

wakedt() {
  reqstatus=$(curl -s -o /dev/null -w "%{http_code}" http://192.168.13.99/power)

  if [ $reqstatus -eq 200 ]; then
    echo "OK"
  else
    echo "Not OK (status: $reqstatus)"
  fi
}

# zoxide — must be initialized at the very end of this file so its hooks are
# registered last (otherwise `zoxide doctor` warns about config order).
eval "$(zoxide init zsh)"
# Only hijack `cd` in interactive shells. Non-interactive shells (scripts,
# tooling) get the real builtin `cd` so paths behave predictably.
if [[ -o interactive ]]; then
  alias cd="z"
fi
