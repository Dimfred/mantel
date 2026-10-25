---
name: permission-model
description: How Claude edit/bash permissions work (global edit-guard hook + project deny list, no allow list in auto mode)
metadata:
  type: reference
---

Edits gated by global PreToolUse hook `~/.config/adot/dotfiles/claude/hooks/edit-guard.sh`: Edit/Write inside dirs in `~/.config/adot/dotfiles/claude/trusted-edit-dirs` run without prompt; `.claude/`, `.git/`, `.mcp.json` still ask.
rm/rmdir/unlink/git rm/git clean always ask.
Sessions run in auto mode (classifier approves calls), so project `.claude/settings.json` has no allow list, only deny: git push, sudo, `security`, `secret-tool`, make install/uninstall/release/version-patch.
Don't add allow rules (2026-10-25: user dropped them, auto mode makes them redundant); the deny list is the hard guard.

**How to apply:** never widen these without the user asking; file changes only via Edit/Write, never Bash.
If the repo dir isn't in trusted-edit-dirs, ask the user to add it (don't edit it yourself).
