#!/bin/sh
# Install the public-leak-guard pre-push hook.
#
#   install-leak-guard.sh            install into the current repo
#   install-leak-guard.sh --check    exit 1 if the current repo lacks the hook
#   install-leak-guard.sh --all DIR  install into every GitHub clone under DIR
#
# The hook runs public-leak-guard.py --pre-push, which blocks a push to a PUBLIC
# GitHub repo when added lines or commit messages match a pattern in
# ~/.config/dok3/public-leak-patterns.txt. Patterns never live in a repository.
# An existing pre-push hook that is not ours is left alone (exit 1).
set -eu

guard="$(cd "$(dirname "$0")" && pwd)/public-leak-guard.py"
marker='# dok3-public-leak-guard'

install_one() {
  hooks=$(git -C "$1" rev-parse --path-format=absolute --git-path hooks)
  hook="$hooks/pre-push"
  if [ -e "$hook" ] && ! grep -q "$marker" "$hook"; then
    echo "skip: $hook exists and is not ours; merge it by hand" >&2
    return 1
  fi
  mkdir -p "$hooks"
  cat > "$hook" <<HOOK
#!/bin/sh
$marker
exec python3 "$guard" --pre-push "\$@"
HOOK
  chmod 755 "$hook"
  echo "installed: $hook"
}

case "${1:-}" in
  --check)
    hook="$(git rev-parse --path-format=absolute --git-path hooks)/pre-push"
    if grep -q "$marker" "$hook" 2>/dev/null; then echo "pre-push leak guard OK"; exit 0; fi
    echo "pre-push leak guard not installed: $hook"; exit 1 ;;
  --all)
    root="${2:?usage: install-leak-guard.sh --all DIR}"
    installer="$(dirname "$guard")/$(basename "$0")"
    find "$root" -maxdepth 4 -name .git \( -type d -o -type f \) -exec sh -c '
      installer=$1
      shift
      rc=0
      for gitdir do
        repo=$(dirname "$gitdir")
        case "$(git -C "$repo" remote get-url origin 2>/dev/null || true)" in
          *github.com[:/]*) (cd "$repo" && sh "$installer") || rc=1 ;;
        esac
      done
      exit "$rc"
    ' sh "$installer" {} + ;;
  "")
    install_one "$(git rev-parse --show-toplevel)" ;;
  *)
    echo "usage: install-leak-guard.sh [--check | --all DIR]" >&2; exit 2 ;;
esac
