#!/usr/bin/env bash
# Link the configuration in this repo into $HOME.
#
# Idempotent: a rerun leaves correct links alone and repoints wrong ones.
#
# Explicit `link` calls handle one-off paths. `link_dir` covers every top-level
# entry of a repo directory, so a new file in ai/claude/, ai/omp/, or
# config/herdr/ gets linked on the next run. Use `link_dir` when the
# destination directory also holds runtime state that must not enter the repo.
#
# Behavior per link path:
#   symlink pointing at the right target  -> left alone
#   symlink pointing elsewhere            -> repointed
#   regular file or directory             -> replaced with a symlink
#   missing                               -> created
#
# link_dir and prune remove links whose target in the repo was deleted.
#
# The systemd group is Linux only, and you must opt in to it with --systemd.
# It links the supernote timer and has Rex start its server at boot. Both suit
# a desktop that runs all the time, not a laptop.
#
# --desktop-env sets up the whole desktop on Fedora KDE Plasma:
#   fedora/kde/install.sh   packages, flatpaks, fonts, ghostty, shell, AI tools,
#                           rex
#   (the links below)
#   fedora/kde/plasma.sh    Caps Lock as Meta, virtual desktops, shortcuts
#
# --sync-wallpaper IMAGE updates the Plasma desktop, lock screen, and Plasma
# Login wallpaper. On its own it runs only this operation.
#
# These files are in the repo but are not linked:
#   config/bspwm              legacy bspwm desktop, superseded by KDE Plasma
#   config/polybar            legacy bspwm desktop
#   config/picom.conf         legacy bspwm desktop
#   bg.jpg                    config/bspwm/reloadablerc reads it by absolute path
#   keychron/*.json           imported through the VIA web app
#   fedora/dnf.conf           the fedora install scripts copy it with sudo
#   fedora/kde/zen.desktop    fedora/kde/install.sh copies it with sudo
#   fedora/kde/1password-allowed-browsers   same
#   fedora/bspwm/*            legacy bspwm desktop, see fedora/bspwm/install.sh
#   supernote/*.py            the systemd units run it by absolute path
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

DRY_RUN=0
WANT_SYSTEMD=0
WANT_DESKTOP=0
WANT_WALLPAPER=0
WALLPAPER_IMAGE=""
PERSONAL=0

usage() {
  cat <<'USAGE'
Usage: install.sh [--dry-run] [--systemd] [--desktop-env [--personal]]
                  [--sync-wallpaper IMAGE]

  --dry-run           Report the changes, write nothing.
  --systemd           Also link the systemd user units and start the Rex server
                      at boot. Linux only. Use this on a desktop that runs all
                      the time, not on a laptop.
  --desktop-env       Also install the programs and apply the desktop settings.
                      Fedora KDE Plasma only.
  --personal          With --desktop-env, also install Discord and Steam.
  --sync-wallpaper    Set the Plasma desktop, lock screen, and Plasma Login
                      wallpaper from IMAGE. On its own, runs only this action.
                      Fedora KDE Plasma only; requires administrator access.
                      IMAGE must be an absolute path to an image file.
USAGE
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    --systemd) WANT_SYSTEMD=1 ;;
    --desktop-env) WANT_DESKTOP=1 ;;
    --sync-wallpaper)
      if [ "$WANT_WALLPAPER" -eq 1 ] || [ $# -lt 2 ] || [ -z "$2" ]; then
        echo "--sync-wallpaper requires exactly one image path" >&2
        usage >&2
        exit 2
      fi
      WANT_WALLPAPER=1
      WALLPAPER_IMAGE="$2"
      shift 2
      continue
      ;;
    --personal) PERSONAL=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

case "$(uname -s)" in
  Darwin) PLATFORM=mac ;;
  Linux)  PLATFORM=linux ;;
  *)      PLATFORM=other ;;
esac

created=0
fixed=0
ok=0
removed=0
replaced=0
skipped=0

# Paths that link handled in this run, one per line. prune skips them, because a
# dry run does not repoint a link.
linked=$'\n'

# Run a command, unless this is a dry run.
run() {
  if [ "$DRY_RUN" -eq 1 ]; then
    return 0
  fi
  "$@"
}

say() {
  local prefix=""
  if [ "$DRY_RUN" -eq 1 ]; then
    prefix="WOULD "
  fi
  echo "$prefix$1"
}

skip() {
  echo "SKIP     $1  ($2)"
  skipped=$((skipped + 1))
}

# If the directory that holds the new link is itself a symlink into this repo,
# replace it with a real directory. Without this the new link lands inside the
# repo. fedora/install.sh links whole config/* directories in that way.
unnest_parent() {
  local dir="$1" resolved

  [ -L "$dir" ] || return 0

  resolved="$(cd "$dir" 2>/dev/null && pwd -P)" || return 0
  case "$resolved" in
    "$REPO"|"$REPO"/*) ;;
    *) return 0 ;;
  esac

  run rm -f "$dir"
  run mkdir -p "$dir"
  say "UNNESTED $dir  (was a symlink into the repo)"
}

link() {
  local link="$1" target="$2"

  if [ ! -e "$target" ]; then
    skip "$link" "target missing: $target"
    return
  fi

  linked="$linked$link"$'\n'

  unnest_parent "$(dirname "$link")"
  run mkdir -p "$(dirname "$link")"

  if [ -L "$link" ]; then
    if [ "$(readlink "$link")" = "$target" ]; then
      echo "OK       $link"
      ok=$((ok + 1))
      return
    fi
    run ln -sfn "$target" "$link"
    say "FIXED    $link -> $target"
    fixed=$((fixed + 1))
    return
  fi

  if [ -e "$link" ]; then
    run rm -rf "$link"
    run ln -s "$target" "$link"
    say "REPLACED $link -> $target"
    replaced=$((replaced + 1))
    return
  fi

  run ln -s "$target" "$link"
  say "CREATED  $link -> $target"
  created=$((created + 1))
}

# Link every top-level entry (file or directory) of src into dest.
link_dir() {
  local src="$1" dest="$2" entry name

  [ -d "$src" ] || { skip "$src" "not a directory"; return; }

  for entry in "$src"/*; do
    [ -e "$entry" ] || continue

    # Ignored entries hold machine-local data, not config.
    if git -C "$REPO" check-ignore -q "$entry"; then
      continue
    fi

    name="$(basename "$entry")"
    link "$dest/$name" "$entry"
  done

  prune "$dest"
}

# Remove links in dest whose target was deleted, so a file deleted from the repo
# also leaves dest on the next run. Only links into the repo, or into the extra
# roots given after dest, are removed.
prune() {
  local dest="$1" entry target root match
  shift

  for entry in "$dest"/* "$dest"/.[!.]*; do
    [ -L "$entry" ] && [ ! -e "$entry" ] || continue
    case "$linked" in
      *$'\n'"$entry"$'\n'*) continue ;;
    esac

    target="$(readlink "$entry")"
    match=0
    for root in "$REPO" "$@"; do
      case "$target" in
        "$root"/*) match=1 ;;
      esac
    done
    [ "$match" -eq 1 ] || continue

    run rm -f "$entry"
    say "REMOVED  $entry  (repo target deleted)"
    removed=$((removed + 1))
  done
}

group() {
  echo
  echo "--- $1 ---"
}

echo "repo=$REPO platform=$PLATFORM"

# --- desktop environment: packages ----------------------------------------
# Runs before the links so that oh-my-zsh exists when the theme is linked.
desktop_supported() {
  [ "$PLATFORM" = linux ] || return 1
  [ -f /etc/fedora-release ] || return 1
  case "${XDG_CURRENT_DESKTOP:-}" in
    *KDE*) return 0 ;;
    *) return 1 ;;
  esac
}

if [ "$WANT_WALLPAPER" -eq 1 ] && [ "$WANT_DESKTOP" -eq 0 ] && [ "$WANT_SYSTEMD" -eq 0 ]; then
  if ! desktop_supported; then
    echo "wallpaper sync requires a Fedora KDE Plasma session" >&2
    exit 1
  fi

  if [ "$DRY_RUN" -eq 1 ]; then
    say "RUN      fedora/kde/wallpaper.sh $WALLPAPER_IMAGE"
  else
    "$REPO/fedora/kde/wallpaper.sh" "$WALLPAPER_IMAGE"
  fi

  exit 0
fi


if [ "$WANT_DESKTOP" -eq 1 ]; then
  group "desktop environment: packages"

  if ! desktop_supported; then
    skip "fedora/kde/install.sh" "not a Fedora KDE Plasma session"
  elif [ "$DRY_RUN" -eq 1 ]; then
    say "RUN      fedora/kde/install.sh"
  else
    personal_flag=()
    [ "$PERSONAL" -eq 1 ] && personal_flag=(--personal)
    "$REPO/fedora/kde/install.sh" "${personal_flag[@]}"
  fi
fi

# --- shell ----------------------------------------------------------------
group "shell"
link "$HOME/.zshrc" "$REPO/zshrc"

# oh-my-zsh owns the themes directory. Link the theme only when it is present,
# so the script does not create a stray directory on a machine without it.
if [ -d "$HOME/.oh-my-zsh" ]; then
  link "$HOME/.oh-my-zsh/themes/jlucier.zsh-theme" "$REPO/jlucier.zsh-theme"
else
  skip "$HOME/.oh-my-zsh/themes/jlucier.zsh-theme" "oh-my-zsh is not installed"
fi

# --- ssh ------------------------------------------------------------------
# ~/.ssh/config only includes config.d/*. The personal hosts and keys come from
# ~/ssh_sync and the work hosts and keys from ~/work_sync/ssh (Syncthing
# folders), and each is linked when its folder is present. The synced configs
# refer to keys as ~/.ssh/personal/<name> and ~/.ssh/perch/<name>. Syncthing
# does not keep file modes, so the private keys get chmod 600 on every run.
group "ssh"
run mkdir -p -m 700 "$HOME/.ssh/config.d"
link "$HOME/.ssh/config" "$REPO/ssh/config"

if [ -d "$HOME/ssh_sync" ]; then
  link "$HOME/.ssh/config.d/personal" "$HOME/ssh_sync/config"
  link "$HOME/.ssh/personal"          "$HOME/ssh_sync/keys"
  if [ -d "$HOME/ssh_sync/keys" ]; then
    run find "$HOME/ssh_sync/keys" -type f ! -name '*.pub' -exec chmod 600 {} +
  fi
else
  skip "$HOME/.ssh/config.d/personal, $HOME/.ssh/personal" "no ~/ssh_sync"
fi

if [ -d "$HOME/work_sync/ssh" ]; then
  link "$HOME/.ssh/config.d/work" "$HOME/work_sync/ssh/config"
  link "$HOME/.ssh/perch"         "$HOME/work_sync/ssh/keys"
  if [ -d "$HOME/work_sync/ssh/keys" ]; then
    run find "$HOME/work_sync/ssh/keys" -type f ! -name '*.pub' -exec chmod 600 {} +
  fi
else
  skip "$HOME/.ssh/config.d/work, $HOME/.ssh/perch" "no ~/work_sync/ssh"
fi

# --- terminals and editor -------------------------------------------------
group "terminals and editor"
link "$HOME/.config/ghostty"   "$REPO/config/ghostty"
link "$HOME/.config/nvim"      "$REPO/config/nvim"
link "$HOME/.config/tmux"      "$REPO/config/tmux"

# --- herdr ----------------------------------------------------------------
group "herdr"
# ~/.config/herdr also holds runtime state (sockets, logs, session.json), so
# link the config file into the directory instead of linking the directory.
link_dir "$REPO/config/herdr" "$HOME/.config/herdr"

# --- rex ------------------------------------------------------------------
group "rex"
# Link the files, not the directory, so anything Rex writes into ~/.config/rex
# stays out of the repo. init.lua loads ~/work_sync/dev/rex/local.lua itself
# when it exists, so that file needs no link.
link_dir "$REPO/config/rex" "$HOME/.config/rex"

# --- AI harnesses ---------------------------------------------------------
group "AI harnesses"
link_dir "$REPO/ai/claude"   "$HOME/.claude"
link_dir "$REPO/ai/omp"      "$HOME/.omp/agent"

# OMP and Codex share the Claude instructions without copying them.
link "$HOME/.omp/agent/AGENTS.md" "$REPO/ai/claude/CLAUDE.md"
link "$HOME/.codex/AGENTS.md"     "$REPO/ai/claude/CLAUDE.md"

# Claude and Codex get one link per skill. The directories cannot be links,
# because Claude syncs claude.ai skills into ~/.claude/skills/synced and Codex
# keeps its bundled skills in ~/.codex/skills/.system. OMP reads both
# directories itself.
#
# Work skills are not in this public repo. They are in skills/ of a Syncthing
# folder, the same as the omp model roles below.
skill_syncs=("$HOME/sync/dev/skills" "$HOME/work_sync/dev/skills")

for root in "$REPO/ai/skills" "${skill_syncs[@]}"; do
  for skill in "$root"/*/SKILL.md; do
    [ -e "$skill" ] || continue
    dir="$(dirname "$skill")"
    name="$(basename "$dir")"
    link "$HOME/.claude/skills/$name" "$dir"
    link "$HOME/.codex/skills/$name"  "$dir"
  done
done

prune "$HOME/.claude/skills" "${skill_syncs[@]}"
prune "$HOME/.codex/skills"  "${skill_syncs[@]}"

# The model roles differ between personal and work machines, so they are in a
# Syncthing folder and not in the repo: ~/sync/dev on personal machines and
# ~/work_sync/dev on work machines. zshrc loads the link as a PI_CONFIG_FILES
# overlay when its target exists. The overlay shadows /model role changes that
# omp writes to config.yml, so edit the synced file by hand.
omp_roles=""
for dir in "$HOME/sync/dev" "$HOME/work_sync/dev"; do
  if [ -f "$dir/omp-model-roles.yml" ]; then
    omp_roles="$dir/omp-model-roles.yml"
    break
  fi
done

if [ -n "$omp_roles" ]; then
  link "$HOME/.omp/agent/model-roles.yml" "$omp_roles"
else
  skip "$HOME/.omp/agent/model-roles.yml" "no omp-model-roles.yml in ~/sync/dev or ~/work_sync/dev"
fi

# --- systemd user units (Linux only, opt in) ------------------------------
group "systemd user units"
if [ "$PLATFORM" != linux ]; then
  skip "supernote-export units" "systemd, Linux only"
elif [ "$WANT_SYSTEMD" -eq 0 ]; then
  skip "supernote-export units" "opt in with --systemd"
else
  units="$HOME/.config/systemd/user"

  link "$units/supernote-export.service"  "$REPO/supernote/supernote-export.service"
  link "$units/supernote-export.timer"    "$REPO/supernote/supernote-export.timer"

  # rex server install writes Rex's own rex.service and rex.socket into $units,
  # enables rex.socket, and turns on lingering. Rex documents reruns as safe.
  # Enabling rex.service as well starts the server at boot, not at the first
  # rex command. The socket stays enabled, so `rex server stop` lasts only until
  # the next rex command.
  if ! command -v rex >/dev/null 2>&1; then
    skip "rex server" "rex is not installed; install.sh --desktop-env installs it"
  elif [ "$DRY_RUN" -eq 1 ]; then
    say "RUN      rex server install"
    say "RUN      systemctl --user enable --now rex.service"
  else
    rex server install
    systemctl --user enable --now rex.service
  fi
fi

# --- desktop environment: settings ----------------------------------------
if [ "$WANT_DESKTOP" -eq 1 ]; then
  group "desktop environment: settings"

  if ! desktop_supported; then
    skip "fedora/kde/plasma.sh" "not a Fedora KDE Plasma session"
  elif [ "$DRY_RUN" -eq 1 ]; then
    say "RUN      fedora/kde/plasma.sh"
  else
    "$REPO/fedora/kde/plasma.sh"
  fi
fi

if [ "$WANT_WALLPAPER" -eq 1 ]; then
  group "desktop environment: wallpaper"

  if ! desktop_supported; then
    skip "fedora/kde/wallpaper.sh" "not a Fedora KDE Plasma session"
  elif [ "$DRY_RUN" -eq 1 ]; then
    say "RUN      fedora/kde/wallpaper.sh $WALLPAPER_IMAGE"
  else
    "$REPO/fedora/kde/wallpaper.sh" "$WALLPAPER_IMAGE"
  fi
fi


echo
echo "created=$created fixed=$fixed ok=$ok removed=$removed replaced=$replaced skipped=$skipped"

if [ "$PLATFORM" = linux ] && [ "$WANT_SYSTEMD" -eq 1 ]; then
  cat <<'HINT'

This script links the supernote units but does not enable them. To activate
the timer, run:
  systemctl --user daemon-reload
  systemctl --user enable --now supernote-export.timer
HINT
fi
