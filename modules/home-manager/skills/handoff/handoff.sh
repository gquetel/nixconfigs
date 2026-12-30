#!/usr/bin/env bash
# Move a Claude Code session to strix and continue it there in tmux.
set -euo pipefail

host=strix
id=${1:-}
[[ $id =~ ^[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}$ ]] || { echo "bad session id: '$id'" >&2; exit 1; }

file=$(echo "$HOME"/.claude/projects/*/"$id".jsonl)
[[ -f $file ]] || { echo "no session file for $id" >&2; exit 1; }
proj=$(dirname "$file")
# The session must start again in the folder where it started here.
cwd=$(grep -o '"cwd":"[^"]*"' "$file" | head -1 | cut -d'"' -f4)
repo=$(git -C "$cwd" rev-parse --show-toplevel)

# We never overwrite a session or uncommitted work that is already on strix.
ssh "$host" "test ! -e '$file' && { test ! -d '$repo' || test -z \"\$(git -C '$repo' status --porcelain)\"; }" \
  || { echo "stop: the session is already on $host, or $repo on $host has changes" >&2; exit 1; }

untracked=$(git -C "$repo" ls-files -o --exclude-standard)
[[ -z $untracked ]] || printf 'Untracked files we also copy:\n%s\n' "$untracked"

cd "$repo"
{ git ls-files -co --exclude-standard -z; printf '.git\0'; } \
  | rsync -ar --mkpath --from0 --files-from=- --ignore-missing-args ./ "$host:$repo/"
rsync -a --mkpath --ignore-missing-args "$file" "$proj/$id" "$host:$proj/"

tmux_name="handoff-${id:0:8}"
# We trust the folder on strix, because Remote Control cannot answer the trust prompt.
ssh "$host" "jq --arg p '$cwd' '.projects[\$p].hasTrustDialogAccepted = true' ~/.claude.json > ~/.claude.json.tmp && chmod 600 ~/.claude.json.tmp && mv ~/.claude.json.tmp ~/.claude.json"
ssh "$host" "cd '$cwd' && tmux new-session -d -s '$tmux_name' claude --remote-control --resume '$id' 'We moved this session to $host. Continue the task from before the handoff.'"
echo "Session runs on $host in tmux session '$tmux_name'."
