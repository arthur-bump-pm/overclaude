---
name: swap
description: "Claude account management: switch accounts (hot-swap all sessions), account/usage dashboard, revive a dead account token safely (relogin), add an account, auto/instant swap settings, artifact search, spend report, where the usage goes and how to waste less (burn, burn fix, the burn guard), run-out forecast (which account to use first), this Mac's memory (what is using it, cleaning up orphaned processes), kit health check, continue in the Codex CLI, your other Macs (fleet status, switch them off a capped account, start a session there). Use ONLY when the user explicitly asks for one of these in their own words (e.g. 'swap me to work', 'my work account says relogin', 'check my setup')."
argument-hint: "[account] [handoff|restart|force] | codex | add | relogin <account> | forecast | auto [on|off|status|instant|retry|loop|checkpoint|prewarm|burn on|off] [threshold N] [model X] | artifacts [words|carry] [account X] | spend [days N] | burn [fix] | mem [clean|watch|autoclean|nudge|gate on|off] | fleet [swap] | remote <mac> [goal] | doctor [fix]"
allowed-tools: Bash(cswap *), Bash(swap-guard *), Bash(overclaude doctor), Bash(overclaude doctor *), Bash(bash *doctor.sh*)
---

Consent gate. If this skill was invoked by you (the model) rather than typed by the user, first confirm the user explicitly asked, in their own words in this conversation, for this account action (switch, relogin, add, auto/instant settings, artifacts search, spend report, burn report or fixes, memory check/cleanup, continue in Codex, fleet, remote session, doctor). Don't invoke it on your own initiative — not after a usage-limit error (the instant-swap hook handles that) and not to "help" mid-task; without that request, stop and ask. Fix a dead account token with `swap-guard login <N>` (the relogin section), never a plain `/login`, which kills the live account's token.

# /swap — Claude account switcher

## Context (auto-collected)

- Accounts and token health: !`cswap list --json`
- Other live sessions: !`swap-guard sessions`

## Parsing $ARGUMENTS

<!-- SHARED:RESERVED-WORDS BEGIN -->
Treat `$ARGUMENTS` as a token SET, not positions. Reserved keywords — `add`, `handoff`, `restart`, `force`, `status`, `cancel`, `history`, `restore`, `auto`, `doctor`, `relogin`, `artifacts`, `codex`, `spend`, `burn`, `forecast`, `fleet`, `remote`, `mem` — are flags/subcommands wherever they appear; the first non-reserved token is the target account (slot number, email, or alias). An account aliased to a reserved word stays reachable via slot number or email — error messages must say so. Ignore redundant reserved tokens, with a brief note.
<!-- SHARED:RESERVED-WORDS END -->

Example: `/swap work handoff` ≡ `/swap handoff work`.

## Grammar

| Command | Effect | Guards |
|---|---|---|
| `/swap` | dashboard (accounts, usage, token health, live-session table); never switches | — |
| `/swap <target>` | hot-swap, session continues (default, ~90% of uses): `swap-guard switch` | preflight (inside the switch) |
| `/swap <target> force` | hot-swap bypassing busy guard | health gate only |
| `/swap <target> handoff [force]` | delegate to `/handoff <target>`: preflight → package (+ artifact snapshot) → switch → flag + exit instructions | preflight |
| `/swap <target> restart [force]` | `swap-guard switch` → flag `{mode:"restart", sessionId}` → exit → wrapper `--resume <id>` | preflight |
| `/swap add` | register a new account without touching the live login (`swap-guard login --new`) | — |
| `/swap relogin <target>` | revive a dead token without killing the live account's (`swap-guard login <target>`) | browser sign-in |
| `/swap auto [on\|off\|status] [threshold N] [model X]` | busy-aware auto-switching LaunchAgent (opt-in) | defers proactive switches while sessions are busy |
| `/swap auto retry [on\|off]` | resume a session automatically after a temporary server error (opt-in; at most 3 tries per session per hour) | auth/limit errors never retried |
| `/swap auto prewarm [on\|off]` | start an idle account's 5-hour window early with one tiny message, so it refills sooner (opt-in; uses long-lived tokens) | never the active account; once per 5 h |
| `/swap auto checkpoint [on\|off]` | tell a running session once to wrap up and save progress when the account nears its limit (default on) | once per agent per window |
| `/swap auto loop [on\|off]` | tell Claude to rethink when the same tool call fails the same way 3 times in a row (opt-in) | silent otherwise |
| `/swap auto instant [on\|off]` | instant swap the moment a usage cap stops a session (default on) | dead/disabled/API-key accounts never targeted |
| `/swap auto burn [on\|off]` | the burn guard: tell a session when its context passes 250k tokens or its usage passes $100 (and each doubling) (default on) | it offers /handoff or /compact, never does either |
| `/swap codex` | continue this work in the Codex CLI (delegates to `/handoff codex`) | Codex CLI + overcodex installed, Codex account has room |
| `/swap forecast` | when your accounts run out at this pace, and which account to use first so its week doesn't reset unused | — |
| `/swap mem [clean]` | this Mac's memory: in use, swap, the biggest apps, each session with its child processes, orphaned helpers, what to close; `clean` stops orphaned helpers | never closes an app or a live session |
| `/swap mem watch\|autoclean\|nudge\|gate [on\|off]` | the memory watcher (every minute) and what it does when memory gets tight: clean up orphans, tell every session to hold back, refuse new subagents at critical (all on by default) | — |
| `/swap spend [days N]` | what your usage would cost at API prices, by model / account / day, vs your plans | — |
| `/swap burn [fix]` | where the usage goes on every Mac (project, branch, kind of work, model, costliest sessions) and what wastes it; `fix` lists the fixes (park unused skills, a smaller auto-compact window), each with undo | a fix is applied only when the user picks it |
| `/swap fleet [swap\|auto on\|off]` | your other Macs: sessions, accounts, dead logins; `swap` moves Macs on a capped account to the one with the most room; `auto off` stops the instant swap here from moving them | Macs added with `overclaude fleet add` |
| `/swap remote <mac> [goal]` | start a Claude session on another Mac that you drive from claude.ai/code or the app; `remote list\|logs\|stop <mac>` | a /login login on that Mac |
| `/swap artifacts carry` | after an account change, copy this session's artifacts to the account you are on now (new links) | only this session's artifacts |
| `/swap artifacts [words] [account X]` | search every artifact you published, with its owning account | — |
| `/swap doctor [fix]` | health check of the whole kit, with fixes; `fix` applies the safe ones | — |
| `/handoff ...` | same-account handoff, `status`, `cancel`, `history`, `restore` — owned by the handoff skill, never duplicated here | — |

Edge rulings:
- `/swap handoff` (no target) → error: "did you mean /handoff? For an account aliased 'handoff' use slot number/email."
- `auto` present → the remaining tokens are auto arguments (`on`/`off`/`status`/`instant`/`retry`/`loop`/`prewarm`/`checkpoint`/`burn`, `threshold <50-99.9>`, `model <names>`), never a target.
- `burn` present (without `auto`) → `/swap burn [fix]`; the only other meaningful token is `fix`; it never has a target and never switches.
- `doctor` present → the only other meaningful token is `fix`; nothing after `doctor` is ever a target.
- `artifacts` present → the remaining tokens are search words (and `account <X>`), never a target; `artifacts carry` is the carry command, not a search.
- `relogin` takes the target account as its argument; it never switches.
- `fleet` takes an optional `swap`, or `auto on|off` (alone → status); it never has a target. `fleet auto off` → `swap-guard fleet auto off`: an instant swap here no longer moves the other Macs (remembered).
- `remote` is followed either by `list`/`logs`/`stop`/`attach` and then the Mac (and a session name), or by the Mac and then free goal text; it never has an account target. A goal whose first word is one of those four words still works when the Mac comes first (`/swap remote mini stop the flaky test`).
- `forecast` takes nothing else and never has a target; it never switches.
- `mem` takes an optional `clean`, or `watch`/`autoclean`/`nudge`/`gate` with `on`/`off` (alone → status); it never has a target and never switches.
- `spend` takes an optional `days N` (default 7); it has no target.
- `codex` present (e.g. `/swap codex`, `/swap codex handoff`) → invoke the handoff skill as `/handoff codex` (continue in the Codex CLI); `codex` is never a Claude account target. This takes precedence over the `/swap handoff` (no target) ruling. An account aliased `codex` stays reachable by slot number or email.
- Target is already the active account → `swap-guard switch` returns reason `already-active`; report the no-op, do nothing else.
- Flag mode vocabulary matches the command names exactly: `{"mode":"handoff"}` and `{"mode":"restart","sessionId":...}` — never "fresh"/"resume" or other synonyms.

## Preflight recipe (byte-identical copy lives in the handoff skill)

<!-- SHARED:PREFLIGHT-RECIPE BEGIN -->
1. Gate, checks only (the handoff skill runs it before packaging; `/swap` goes straight to step 3, which runs the same gate itself): run `swap-guard preflight <target>` and read `.verdict` from its JSON output.
2. If `unknown-target` → report `.detail` and stop. If `relogin-required` → refuse to switch (this includes a login past its end date); give the recovery recipe: `/swap relogin <N>` (runs `swap-guard login <N>`: saves the live account's token first, signs in inside a throwaway profile, registers slot N), then retry. Never suggest a plain `/login` + `cswap add`: signing in over the live account overwrites its newest token before cswap saved it, which kills the live account next. If `busy` and the `force` token was NOT given → stop and show the `.busy` table (pid, sessionId, cwd, kind, entrypoint, status; missing status means possibly-busy); tell the user to re-run with `force` to override. If `login-ending` → refuse to switch: the target's login ends within hours (`.detail` says when), so sessions moved there would stop then; relay `.detail` — renew first with `/swap relogin <N>`, then retry. `force` never overrides it.
3. Switch: run `swap-guard switch <target> --json`, adding `--force` only when the `force` token was given. It re-runs the gate, switches every session on this Mac, logs the switch and posts the notification (through the same checks as Huddle's Move). `.switched: true` → report every entry of `.warnings[]` to the user. `.reason: "already-active"` → report the no-op. Any other `.reason` is a refusal with the same names as `.verdict` (apply step 2; the busy table is in `.busy`) or `switch-failed` (relay `.detail`). The raw `cswap` command is only the panic recipe's last resort.
<!-- SHARED:PREFLIGHT-RECIPE END -->

## `/swap` — dashboard

Render from the auto-collected context above, then stop. Never switch from the dashboard. Also run `swap-guard logins --text` and show each account's login end date; flag any inside 3 days with its renew command (an inactive account: `/swap relogin <N>`; the active one: "In Claude Code, run /login and sign in as <email>. overclaude saves it within about 2 minutes (you'll get a notification). Only if it says it couldn't: `cswap add`." — the preflight rule against a plain `/login` is about signing in over the live login with a DIFFERENT account, which this is not).
- Accounts table: slot number, alias, email, active marker, usageStatus/token health.
- Live-session table: pid, sessionId (first 8 chars), cwd, kind, entrypoint, status (missing status → show "unknown (possibly busy)").

## `/swap <target>` — hot-swap (default)

Run recipe step 3 (`swap-guard switch`; it runs the gate itself, so skip steps 1–2 and apply step 2 to a refusal). On a successful switch, confirm in this shape, filled from the switch JSON (`.toLabel`, `.to`) and the sessions table:

> Switched to **<toLabel>** (<to>). All <count> Claude Code sessions on this Mac use it within ~30 s.

Add one more line only when the switch JSON has warnings: `Heads-up: <each entry of warnings[]>`. The session count (every live session, this one included) is required: the switch moves all of them.

## `/swap <target> handoff [force]`

1. Invoke the handoff skill with the target, passing `force` through (`/handoff <target> [force]`). It runs preflight steps 1–2, packages (including the artifact snapshot, which must happen while still on the owning account), THEN switches.
2. Do not run the preflight, switch, package, flag, or exit instructions yourself — that logic lives only in the handoff skill.

## `/swap <target> restart [force]`

1. Run recipe step 3 (`swap-guard switch`, as in the hot-swap; a refusal stops here).
2. After a successful switch, get your own sessionId: `swap-guard whoami` → `.sessionId`.
3. Run `swap-guard flag '{"mode":"restart","sessionId":"<sessionId>"}'` with the actual id substituted.
4. Tell the user: type /exit (or press Ctrl+D twice) — the shell wrapper relaunches `claude --resume <sessionId>` on the new account with full context and the same flags (honored only in the same directory, within 10 minutes).

## `/swap auto [on|off|status] [threshold N] [model X]`

Opt-in background auto-switching: a LaunchAgent runs `swap-guard auto tick` every 3 min. Each tick asks `cswap auto` for a dry-run decision; a PROACTIVE switch (nearing the threshold) is deferred while any live session is busy, an AT-LIMIT switch proceeds (the account is stalled anyway), dead-token targets are skipped, and cswap's cooldown applies. (cswap's "failover" for unreadable usage needs 3 consecutive failures inside one long-running process, so the per-tick agent does not fail over.) Install validates the arguments and runs a probe tick that never switches; a bad value is refused up front. A macOS notification announces each switch.
- `on` → confirm the blast radius first ("switches flip ALL live sessions"), then run `swap-guard auto install` (`swap-guard auto on` is the same) with `--threshold N` (if omitted, swap-guard passes 97) and `--model X` if given (suggest `--model Fable` when the scoped bucket is the usual wall). Report the JSON.
- `off` → `swap-guard auto uninstall` (same as `swap-guard auto off`).
- `status` (default) → `swap-guard auto status`; render loaded yes/no and the recent ticks (ts, action, reason) as a table.
Note: a session paused at a usage limit does not resume by itself after a background switch — the user sends any message and it goes through on the new account.

### Instant swap (`/swap auto instant [on|off]`)
Independent of the LaunchAgent and ON by default: a StopFailure hook (`swap-guard ratelimit`) fires the moment a usage CAP stops a session ("You've reached your Fable limit"), picks the other account with the most room on that window (dead, disabled and API-key accounts are never targets), switches, sends a notification, and wakes the stopped session to continue (asyncRewake; each session at most once per 10 min, so a still-capped account cannot loop). A transient 429 throttle never swaps. Sessions that hit the cap together share one swap.
- `instant on` / `instant off` → `swap-guard auto instant on|off`; `instant` alone → `swap-guard auto instant status`.
- Recent instant-swap events appear in `swap-guard auto status` (entries with `"source":"ratelimit"`).

### Server-error retry (`/swap auto retry [on|off]`)
Off by default. A StopFailure hook (`swap-guard server-retry --hook`, matcher `server_error|overloaded`) waits 30 s, then 2 min, then 5 min and wakes the stopped session to continue, at most 3 times per session per hour; after that it gives up and logs it. Rate limits (instant swap's job), auth and billing errors are never retried.
- `retry on` / `retry off` → `swap-guard server-retry on|off`; `retry` alone → `swap-guard server-retry status`.

### Checkpoint before the limit (`/swap auto checkpoint [on|off]`)
On by default. A PostToolUse hook (`swap-guard checkpoint --hook`) tells a running session once, mid-run, when the active account crosses its line (5-hour window 90%, week 95%, a per-model limit such as Fable 90%): finish the current step, save progress so the work can resume, and don't start a new batch of subagents; a subagent is told to return its result. Paired with the auto-swap at a 97% threshold (`swap-guard auto install --threshold 97`), switches land between tasks, and the instant swap still catches anything that reaches 100%.
- `checkpoint on` / `checkpoint off` → `swap-guard checkpoint on|off`; `checkpoint` alone → `swap-guard checkpoint status`.

### Loop guard (`/swap auto loop [on|off]`)
Off by default. A PostToolUseFailure hook (`swap-guard loop-guard --hook`, every tool) notices when the same tool call (same input, ignoring its description) fails with the same error (digits and spacing ignored) 3 times in a row, and tells Claude to stop repeating it and rethink; at 6 it says to stop and tell the user. Successful calls in between don't reset the count; a different failure does, and so does a gap of more than 30 min. Each subagent keeps its own count. `SWAP_LOOP_MAX` changes the 3.
- `loop on` / `loop off` → `swap-guard loop-guard on|off`; `loop` alone → `swap-guard loop-guard status`.

### Idle-window pre-warm (`/swap auto prewarm [on|off]`)
Off by default. Inside the keepalive tick (every 2 h), each account that is not active, has no 5-hour window running, has weekly room (< 90%) and a long-lived token gets one one-word `claude -p` reply on that token, at most once per 5 hours, so its window is already counting down when you switch to it. It spends a negligible amount of that account's usage.
- `prewarm on` / `prewarm off` → `swap-guard prewarm on|off` (relay each of `warnings`: keepalive off, or no tokens yet — `swap-guard token add <account>` must run in a terminal); `prewarm` alone → `swap-guard prewarm status` and show each account's `reason` (empty = will be warmed).

## `/swap doctor [fix]`

Run `overclaude doctor` (fallback: `bash "$(overclaude path)/doctor.sh"`). Relay the [FAIL]/[warn] lines with their fixes; offer to run any fix that is a plain command. With `fix`: run `overclaude doctor --fix` — it reinstalls drifted/missing kit files and hooks, reloads a stopped auto-swap agent, then re-checks. It cannot re-login dead tokens from here (that needs a browser): relay its `swap-guard login <N>` lines as `/swap relogin <N>` suggestions.

## `/swap relogin <target>` — revive a dead token safely

Why this exists: refresh tokens rotate and are single-use. A plain `/login` while another account is live overwrites that live account's newest token before cswap saved it, so the live account dies the next time it is polled — re-logging one account kills the other.

1. Tell the user a browser window will open and they must sign in as `<target>`'s email (from the accounts context). It opens in that account's Chrome profile when one is known (saved with `swap-guard browser set <account> <profile>`, or the profile signed in to the same Google address; the command's stderr names it); `swap-guard browser list` shows the choices. The user still clicks Approve themselves — never automate it.
2. Run `swap-guard login <target>` with a 10-minute Bash timeout. It saves the live account's token (`cswap add`), signs in inside a throwaway `CLAUDE_CONFIG_DIR` (the live login is never touched), checks the signed-in email, registers the slot, re-anchors cswap on the live account, and deletes the throwaway profile and its keychain item.
3. Report the JSON. Errors (nothing about the live account changed in any of them): `wrong-account` → the user signed in with a different email; `target-is-live` → the dead account IS the live one: "In Claude Code, run /login and sign in as <email>. overclaude saves it within about 2 minutes (you'll get a notification). Only if it says it couldn't: `cswap add`."; `cswap-add-cancelled` → cswap wanted a y/N confirmation (usually an organization change) that only a terminal can answer — relay `.detail`, which names the exact command to run in a terminal (there the prompt reaches the user); `cswap-list-failed` → relay the detail; `ambiguous-target` → ask for the slot number; `unknown-target` → show the accounts table; `capture-failed` → the LIVE account's own token could not be saved, so nothing else was attempted — run `cswap list` to see why (often the live account itself needs `/login` + `cswap add`); `login-failed` → the browser sign-in did not complete, retry; `cswap-add-failed` → relay `.detail`; `cswap-not-found` / `claude-not-found` → run `overclaude doctor`. On success with `reanchored: false`, relay `.detail` (cswap may show the wrong active account until `cswap add` runs). If the command cannot open a browser from here, tell the user to run `swap-guard login <target>` in any terminal.

## `/swap add` — register a new account

1. In the same message, tell the user a browser window will open for the NEW account's sign-in (no `/logout` needed, live sessions are unaffected) and ask what to call it ("What should I call it? e.g. work, personal"). Don't wait for the name before step 2.
2. Run `swap-guard login --new` with a 10-minute Bash timeout (same throwaway-profile flow as relogin; registers the next free slot and returns it as `.slot`). Errors as in relogin step 3.
3. Run `cswap alias <.slot> <name>` with the name they gave (ask again only if they gave none). Never a reserved word (any word in the reserved-keywords list above, e.g. `codex`, `spend`, `fleet`): suggest another.

## `/swap forecast`

Run `swap-guard forecast --text` and relay it: when the weekly (and Fable) limits run out at this pace, or that they last the week; the account to use first (room that resets soonest — what is left at its reset is lost); numbers marked hours old are estimates from old data. If the use-first account is not the active one, offer `/swap <it>` (the user decides; never switch from here) and mention `swap-guard auto install --strategy consume-first` makes it automatic. `no-data` → cswap hasn't fetched usage yet: `cswap list`.

## `/swap mem [clean]`

- `/swap mem` → run `swap-guard mem --text` and relay it: memory in use, swap and the level (OK / WARN / CRITICAL with the reasons), the biggest apps, each Claude session with what its child processes (tests, builds) use, orphaned helper processes, and the suggestions. Never quit apps or end sessions yourself: those are the user's to close.
- `/swap mem clean` → first `swap-guard mem clean --dry-run`, show what would be stopped (pid, memory, command), and ask; on yes run `swap-guard mem clean --pid <N> --pid <M> …` with exactly the pids you showed, so nothing else is stopped. Report `freedMB` and any `notStopped`. An orphan the report leaves alone (listening on a port, still busy, may belong to a live session) is stopped only when the user names it: `swap-guard mem clean --pid <N>`.
- `watch on|off` → `swap-guard mem watch on|off` (`watch` alone → `swap-guard mem watch status`). `autoclean`, `nudge`, `gate` + `on|off` → `swap-guard mem <that> on|off`; alone → `swap-guard mem <that> status`. What they do when memory gets tight: `autoclean` stops orphaned helpers, `nudge` tells every session once to hold back (no new subagents, workflows or parallel test runs), `gate` refuses new subagents and workflows while memory is critical.

## `/swap spend [days N]`

Run `swap-guard spend --days N` (default 7; the first run reads up to a week of session logs and can take ~30 s, later runs reuse a per-file cache). Render: total `usd` vs `planUsd` with `ratio` ("$1,774 of API-priced usage over 7 days — 19.2× what your plans cost for those days"), then `byModel` (model, $, share %), `byAccount` (label, $, plan $, ratio), `byDay`, and `topSessions` (first 8 chars of sessionId, $, fableShare %). Say once that it is an estimate at API list prices as of `pricesAsOf` (subscriptions are not billed per token), and list `unpricedModels` if any. Plan prices come from each account's tier; the user can override them in `~/.claude-swap-backup/plans.json` as `{"<slot>": <usd-per-month>}`.

## `/swap burn [fix]`

- `/swap burn` → run `swap-guard burn --text` (add `--days N` when the user gives a span; up to 90) and relay it: where the usage goes on every Mac (project, branch, kind of work, model, the costliest sessions), what wastes it, and what 1% of a week is per model.
- `/swap burn fix` → run `swap-guard burn fix list` and show each fix with its id and its before/after number. Apply one only when the user picks it: `swap-guard burn fix apply <id>`; each can be undone with `swap-guard burn fix undo <id>`.
- `/swap auto burn on|off` → `swap-guard burn-guard on|off`; `auto burn` alone → `swap-guard burn-guard status`. The burn guard tells a session when its context passes 250k tokens (again past 1.6×) or its usage passes $100 (and each doubling); it suggests /compact or offers /handoff, never does either.

## `/swap fleet [swap]`

Your other Macs over Tailscale SSH. No Macs registered (`swap-guard fleet list` is `[]`) → say how to add one: on that Mac turn on Remote Login, then here `ssh-copy-id <mac>` and `overclaude fleet add <mac>`; never run `fleet add` yourself without the user naming the Mac.
- `/swap fleet` → run `swap-guard fleet status --text` and show its lines (this Mac first). Point out offline Macs, `⚠ relogin` (fixed ON that Mac with `swap-guard login <slot>`), and Macs whose overclaude is behind this one. The last line, `room left:`, lists each account's room (week % left), marks the best one and names the Macs on it; a status in brackets (e.g. `(keychain_unavailable)`) is what an SSH read saw where that Mac has not yet left its own report.
- `/swap fleet swap` → first `swap-guard fleet swap --dry-run`, show each Mac's planned move (`from` → `to`, or why it is skipped), and ask before running `swap-guard fleet swap`. Report each result (`switched` / `failed` with detail). It moves only Macs whose active account is capped by this Mac's usage numbers; each Mac switches with its own cswap. Logins are never copied between Macs.

## `/swap remote <mac> [goal]`

A Claude session on another Mac (registered with `overclaude fleet add`), started in the background with Remote Control so the user drives it from claude.ai/code or the Claude app. It runs on that Mac's own active account and needs a `/login` login there (setup-tokens can't do Remote Control). Start one only when the user asks for it in their own words.
- `/swap remote <mac> <goal>` → `swap-guard remote start <mac> [--dir <folder>] -- '<goal>'`: put the goal in SINGLE quotes, writing each `'` inside it as `'\''`, so this shell never expands it. Add `--dir` only when the user names a folder on that Mac (relative paths are from its home). The session gets the goal as `Task: <goal>`. Report `name` and `next`. On an error relay `fix` (and `detail`): `untrusted` → the folder needs a one-time trust prompt on that Mac (or another `--dir`; the home folder often is untrusted); `failed` → usually no `/login` login there; `unreachable` → SSH (Remote Login, `ssh-copy-id`); `timeout` → it may have started anyway, so run `remote list` before retrying.
- `/swap remote <mac> handoff` (or `/handoff <mac>`) continues THIS conversation there: follow the handoff skill's "/handoff <mac>" section.
- `/swap remote list <mac>` → `swap-guard remote list <mac> --text`. `logs <name>` → `swap-guard remote logs <mac> <name>`. `stop <name>` → `swap-guard remote stop <mac> <name>` (Claude Code keeps the conversation; `ambiguous` → show the `ids` and ask which). `attach <name>` needs a terminal: give the user the `command` it prints, to run in their own terminal.

## `/swap artifacts carry`

After an account change, artifacts this session published still belong to the account it left; the new account cannot update them in place. Default is copy-when-needed (most are scratch work): when you next need to change one of them, run `swap-guard artifacts carry`, publish that artifact's `source` as a NEW artifact (no `url`), run `swap-guard artifacts link <old-url> <new-url>`, and give the user the new link. Never publish to the old URL. `/swap artifacts carry` does this for every listed artifact at once and reports old → new links. An entry with a `note` has no saved source: rebuild it from the conversation if the user wants it. Only the page source is saved; shared data (database rows, comments) and supporting files of multi-file artifacts don't come along — say so when one had them. Empty `artifacts` → nothing to carry.

## `/swap artifacts [words] [account X]`

Run `swap-guard artifacts find <words>` (add `--account X` when given). Render a table: title, owner (the account that created it; `lastPublishedBy` if different), updated, URL, saved source (yes/no), and `republishedAs` when set. It returns the newest 20 matches — if there are 20, say more may exist and suggest narrower words. Entries with `inferredOwner: true` were backfilled from old transcripts — say the owner is inferred. If the list is empty and the user expects older artifacts, offer `swap-guard artifacts index` (one-time backfill from past transcripts).

## VS Code sessions

If `swap-guard whoami` reports `.entrypoint == "claude-vscode"`:
- Hot-swap works normally — the only fully-working mode in VS Code.
- `handoff`/`restart` degrade: there is no shell wrapper, so have the handoff skill write the package but NO flag, then tell the user: "handoff written — reload the VS Code window manually; the new session loads it automatically." For verbatim context instead, the user can run `claude --resume <sessionId>` in a terminal.

## Panic recipes

- Active account hard-limited (this session cannot complete even the /swap turn): tell the user to run `swap <target>` (shell alias for `swap-guard switch`: the same checks, log and notification; add `--force` if it reports busy sessions) in ANY terminal; all live sessions adopt the new credential within ~30 s. Raw last resort, only if that command itself fails: `cswap switch <target>` (no checks, no log).
- Target token dead (preflight `relogin-required`): `/swap relogin <N>` (or `swap-guard login <N>` in a terminal), then retry the swap. Never a plain `/login`.

## Claude-first weekly fallback

The 97% weekly Claude-to-Codex fallback belongs to the handoff skill (`/handoff codex auto`, with its own route check and consent exception). This skill never switches accounts for it on the model's own initiative; the auto-swap LaunchAgent (`swap-guard auto install --threshold 97`), if installed, handles moving between Claude accounts.
