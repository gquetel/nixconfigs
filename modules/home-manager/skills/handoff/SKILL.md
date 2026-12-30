---
name: handoff
description: Move this Claude Code session to strix and continue it there, so the user can close this computer.
disable-model-invocation: true
---

Move this session to strix.

1. Stop the current work at a clean point. Do not start new work.
2. If this session read secrets (decrypted files, tokens, keys), tell the user that the transcript holds them and ask before you continue.
3. Run `bash ~/.claude/skills/handoff/handoff.sh ${CLAUDE_SESSION_ID}`.
4. If it succeeds, tell the user that the session continues on strix (Remote Control, or the tmux session it names) and that they can close this one. Do no more work here.
5. If it fails, show the error and continue here.
