#!/usr/bin/env bash
# ctx-notify.sh — Claude Code Stop hook, now silent.
# It showed a "context N% — /handoff available" banner at 60/75/85% of the
# auto-compact window. Dropped in 1.20.0 (owner, 2026-12-21: "fix overclaude
# constantly telling sessions to handoff"): ctx-watch's opt-in offer at 85% is the
# only handoff nudge. Kept as a file so installed hooks, doctor and verify still
# find it. Contract: always exit 0, prints nothing.
cat >/dev/null 2>&1
exit 0
