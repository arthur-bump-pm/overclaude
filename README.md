# overclaude

[![PyPI version](https://img.shields.io/pypi/v/overclaude)](https://pypi.org/project/overclaude/)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
![Platform: macOS](https://img.shields.io/badge/platform-macOS-lightgrey)

**Claude Code, overclocked.** Hot-swap between Claude accounts without leaving your session, hand off to a fresh session before context fills up, and watch every usage meter live:

```text
🧠 Fable 5 (hi) | 📁 myproject (master*) | 💬 3 | 👤 work [1/2] ↻ Thu Oct 9 23:59 (1d 6h)
└ model+effort     └ folder+branch*         └ live └ account     └ when its weekly limit resets

ctx [████░░░░░░] 42% | 5h [███████░░░] 71% | week [██░░░░░░░░] 18% | Fable [███████░░░] 73%
└ context window       └ 5-hour limit         └ weekly limit           └ model-scoped bucket

↳ personal [2] 5h 10% · week 85% · Fable 100% ↻ Thu Oct 9 17:59 (1d 1h)
└ every OTHER account: its limits + weekly reset, so you know where to swap next

bars and percentages turn yellow at 50% · red at 80%
```

## Versions

| Version | Status | Highlights |
|---|---|---|
| **1.21.0** | ✅ 2026-12-30 | Restart another Mac from Huddle, and Codex by exact model. **Restart…** on a Mac's session card (or `swap-guard fleet restart <mac>`) checks the Mac, checks its password, restarts it (with FileVault on: `fdesetup authrestart`, so the disk unlocks itself for that one start), waits up to 10 minutes for a new start, checks Claude's login, opens Screen Sharing for the login on its screen and says what is back and what isn't. The password is typed once and not saved, or kept on this Mac sealed by a Secure Enclave key that only Touch ID opens; it is never an argument, in a log or in a plain file. If the Mac doesn't come back, it gives the way in through another Mac on the same network. `fleet restart-ask` sets something to confirm first. New: tested against stand-in Macs, so try it next to the Mac first. `overclaude doctor` tells a locked keychain from a dead login and gives the unlock command instead of a new login. Codex: gpt-6.3-astra has its price (nearly all Codex use showed as $0 without it), a **Codex by model** table on History and Burn shows new input, cached, output, sessions and value per model, the charts name the models, and Burn no longer drops a session when Codex logged a reading without limits. Accounts a new Mac logged before they had an alias no longer show up as extra empty accounts in History. |
| **1.20.4** | ✅ 2026-12-27 | Codex usage is right on every Mac, and a shorter menu bar panel. Codex limits were only read again by a terminal statusline or by Huddle's History page, so the panel could show readings many hours old (22 h on one Mac): every `fleet status` now refreshes them, on each Mac. They came from this Mac alone, matched by folder name; now each Mac sends its own reading, the same login is one account whatever its folder is called, the freshest reading wins, and an account only another Mac has shows too. One failed read no longer blanks an account (the last good reading stays, with its age), an account Codex says is at its limit shows as used up, and a week whose reset has passed reads 0%. A busy Mac no longer drops out as "not answering": looking up session names in very long logs (4 of 0.6 to 1 GB on one Mac) took about 50 s every 10 minutes against the 15 s limit, and now takes about 0.3 s per GB. Huddle's panel is a table now: a line per Mac (its Claude account, its Codex account, sessions busy) and a line per account of every company (used, resets, the thin bar is Fable or the 5-hour window); a click opens the plan, both limits, the Macs on it and its reset coupons. Past 8 accounts the used-up ones fold into one line, and the panel never grows past 620 points: the lists scroll |
| **1.20.3** | ✅ 2026-12-22 | Reset coupons count in every quota calculation. A coupon empties a Claude week before its date and keeps that date, so the kit read it as if the use before it had never happened. Now the forecast and the fleet pace count that use, the even pace starts over at the coupon, what 1% of a week is worth is no longer measured across one, and instant swap goes back to a capped account once a coupon has emptied it. Huddle shows when a coupon was used, what it gave back, how much of that was used and what that work was worth: on the account cards, in the menu bar panel, and in History (a finding, the Accounts table, and the Weeks card, where a week with a coupon is two rounds). A Fable reset, which takes off only the Fable part of the week, is told apart and no longer counted twice in the running total. Codex: early resets are found too (a coupon, or a reset given to everyone: the readings can't tell), and the coupons still unused show with their expiry date. Claude doesn't say how many coupons are left. |
| **1.20.2** | ✅ 2026-12-22 | Burn counts right when sessions were forked. A forked session's log starts with a copy of the whole session before it, and Burn added up what those copies held: compactions, tool failures, long outputs, images and repeated reads (on one busy Mac 94% of its logs were copies, and 950 compactions showed as 43,600). Each tool use and compaction now counts once, on the session that made it, and only from the days asked for. Costs were already counted once, but calls in logs deleted since are no longer lost (16% of that Mac's calls), in Burn and in History. What a session starts with is measured from the first call of sessions that are not forks, with subagents shown apart. Copied lines are passed over instead of read, so a new fork of a long session costs next to nothing to read, and adding up a busy Mac takes half the time. The first read after the update goes through every log once |
| **1.20.1** | ✅ 2026-12-22 | No handoff offers unless you ask for them: the last one, at 85% of the auto-compact window, is off by default, since a session compacts and goes on (`swap-guard handoff-offer on` brings it back on a Mac; `/handoff` itself is unchanged). Lighter hooks and a faster price step. What the hooks on every tool call and prompt use now stands at the top of `swap-guard`, and a hook call ends there, so bash no longer reads the other 80% of the file (about 20 ms a call). They also start far fewer programs: the checkpoint and route checks keep what they worked out until the usage or the active account changes. With no account near its limit, `checkpoint` went from about 105 ms to 30 ms a tool call, `burn-guard` from 109 to 69 ms, `budget` from 144 to 59 ms a prompt and the agent gate from 40 to 16 ms, with the same notes. `insights` prices its rows in perl instead of awk (same prices table, same rows): on a Mac with 229,000 rows in 30 days, 2.8 s to 1.1 s |
| **1.20.0** | ✅ 2026-12-21 | Far fewer handoff nudges: one offer per session, at 85% of the auto-compact window (`ctx-watch`; it was 60, 75 and 85%). The burn guard no longer sends context notes at 250k and 400k tokens, its cost note (past $100 and each doubling) is a plain note with no handoff offer, and the `context N% — /handoff available` banner is gone (`SWAP_CTX_WARN` is no more). Faster forced History reads on a Mac with many forked or resumed sessions, whose logs repeat the calls before them (one call can sit in hundreds of logs): `insights` reads the per-log summaries in up to 8 parts at once (`SWAP_LOGS_JOBS`) and picks each call once from what the parts kept, the same rows as one pass. On a Mac with 3,200 logs and 11 M rows that step went from 13.5 s to 2.2 s, and a forced 30-day fleet read from about 20 s to about 14 s |
| **1.19.0** | ✅ 2026-12-21 | Faster History and Burn reads, and Huddle shows something at once. `swap-guard insights` no longer sends every Codex quota reading (Codex logs one each turn, tens of thousands a week, nearly all repeats): only the first and last of each flat stretch, which is all the chart draws, plus one per login so its name stays. The history dates are read once instead of in jq, and the wait for the Macs checks every 0.1 s instead of every second. On the fleet, a 14-day History read went from 5.2 s to 2.4 s and from 9.7 MB to under 1 MB; 30 days from 7 s to about 3 s. `insights` and `burn` take `--stream`: when a read takes over 1.5 s, a snapshot comes as each Mac answers, with the Macs still reading shown with their last numbers and marked `pending`; then the whole answer. Huddle uses it, so a slow Mac no longer holds up the others ("still reading" in the toolbar), and opens with the last saved fleet status instead of an empty panel. The release gate gets a speed test (`tests/test_insights_fast.sh`): same answer as before, flat stretches cut to their ends, at least twice as fast as jq alone on the same rows |
| **1.18.0** | ✅ 2026-12-21 | Huddle's History gets a **Weeks** card: each Claude account's week from reset to reset, the clock hours of use it took to get full (sessions running at the same time count once), when it got full and how long it stayed full before it reset. It has three views: a timeline lane per account (one tick per hour of work, and hatching for the time it sat full), the hours-to-full trend and the days-full trend, plus a table. Weeks the logs only partly cover are faded, marked "?" and left out of the trends. Faster log reads: `swap-guard burn` and `insights` keep a summary of each Claude Code log and re-read only the logs that changed (on a warm read a changed log costs about 70 ms instead of a full re-read), and `insights`, like `burn`, answers from each Mac's last read while it is under 10 minutes old, which the background tick keeps fresh while Huddle uses it. Nothing is written to that store when the disk has under 2 GB free (`SWAP_LOGS_MIN_FREE_MB`) |
| **1.17.1** | ✅ 2026-12-20 | The installer also accepts kit hooks wrapped to skip named T3 Code threads (`case "${T3CODE_THREAD_ID:-}" in import:claudeAgent:<id>|…) : ;; *) <kit command> ;; esac`), so a Mac that keeps the kit out of particular threads updates instead of rolling back; only that exact shape with T3 thread IDs counts |
| **1.17.0** | ✅ 2026-12-20 | Huddle's usage charts, after T3 Code's usage page: Burn gets **API value over time** and **Tokens over time** (smooth lines per model or provider, a day each or the last 24 hours by hour) and **What the API value is made of** (cache hit, what the cache took off, $ per 1M tokens, fast-mode extra, value and tokens by type, each model compared; `swap-guard burn` sends the split as `byType`). History's model mix switches between $ per day, each day's share and the last 24 hours, and the quota chart has three views: a lane per account (nothing hides anything), every account on one chart (a reset is a faded drop) and a running total that never resets (the slope is the pace). The installer accepts a StopFailure hook wrapped to skip sessions T3 Code runs |
| **1.16.1** | ✅ 2026-12-15 | Better "who runs out when": the run-out time now comes from the whole fleet's pace over the last 3 days, simulating the next week the way instant swap moves (on to the account with the most room), instead of one account's straight line (replaying 19 days of real history through a prototype of it: right about 74% of the time instead of 59%, a median 14 h off instead of 24 h, and the label changes about 3 times a day instead of 9; the bigger jumps when you switch remain). Each account shows the hours of use it has left, the headline says when all accounts are used up and which comes back first, and estimates read "tomorrow morning" rather than a minute-exact time. `fleet status` carries it as `outlook` (cswap's own projection is kept as `linearExhaustionAt`); under 12 h of history it falls back to cswap's. Move suggestions changed with it: only off a used-up account, or onto one that resets sooner and has room that would go unused (with instant swap off, still off an account that will run out) |
| **1.16.0** | ✅ 2026-12-15 | Renew another Mac's login from this one: Huddle's renew card gets **Sign in from this Mac** (and the terminal `swap-guard login <alias> --host <mac>`) for a login on another Mac that isn't the account it's on. That Mac's new login agent starts the sign-in in its own session and saves the link; this Mac forwards the sign-in's port over SSH and opens the link in the account's Chrome profile here. The login is made on that Mac, in its own keychain: no credentials travel between Macs. It gives up after 10 minutes, and Cancel (or Ctrl-C) stops it there and cleans up. Macs on an older overclaude get "run overclaude update there". `overclaude doctor` now reports a Mac's older overclaude even when it also has a dead login |
| **1.15.0** | ✅ 2026-12-07 | Faster Burn and statusline, a round of bug fixes and a UX pass: Huddle confirms a switch right in the menu panel and follows dark mode; one switching command (`swap-guard switch <account>`, used by `/swap`, `/handoff`, the `swap` alias and Huddle, with the same checks and the same log and last-switch record everywhere; auto and instant swap record theirs the same way and step off a dead or ending login), one notice per turn (`overclaude (<topic>):`, most urgent first), the handoff relaunch keeps and shows your `claude` flags, the 97% nudge offers `/swap` unless auto-swap is on, the `/login` fix for the account in use, `swap-guard help`, clearer errors, and `/swap burn [fix]` |
| **1.14.2** | ✅ 2026-12-04 | A `/login` in Claude Code is saved into cswap by itself: the memory watcher runs `cswap add` once the same account's newer login has been seen on two ticks (tried once per login, with a notification either way), so renewing the account in use needs no Terminal step |
| **1.14.1** | ✅ 2026-12-04 | Other Macs' accounts in Huddle stay current: a re-login an SSH read can't see no longer shows as dead, every Mac refreshes its own report every 5 min (not only with auto-swap), a re-login refreshes reports at once, offline Macs keep their last read time; Huddle ages data between reads and treats a failed read as an error |
| **1.14.0** | ✅ 2026-12-03 | Huddle dashboard moves to a Mac sidebar (Now, History, Burn, Accounts, Settings; ⌘1–⌘5) with Settings as a page. New Accounts page with actions: switch this Mac or move another Mac to an account through one confirm card (with Undo), used-up accounts shown as "Available after reset", a renew card naming the Mac with the steps to copy, and auto-swap, instant swap, checkpoint and burn guard switches. The menu panel is restyled as cards on a grey background (the headline on which account to stay on, the next login that ends with a Renew button, This Mac, then one card per company: Claude, Codex, Grok); a notification's Move opens the confirm card. History filters move to a bar of dropdowns (dates, accounts with All Claude / All Codex groups, Macs, time). Burn gains a Cost view (Claude and Codex API value against your plans, Grok Premium at $30) and findings ordered by what could be avoided. New: what 1% of a week costs, per model (`swap-guard burn` fits the week % readings against each hour's usage on every Mac: API value, tokens and output tokens per 1% for Opus and Fable, and per 1% of the Fable limit), measured week by week with a verdict on whether 1% still buys the same; Burn shows it in a card with a weekly chart ($ or tokens) and puts "≈ N% of a week" beside dollar figures; `burn --days` goes up to 90. The menu bar setting is now "Week left / Week used". Fixed: History, `spend` and the artifact backfill credited work to the wrong account once the switch log had rotated (they now read every rotated log); Fable 5.2 was priced as Fable 5 (it is $8/$40 per million tokens, cache reads $0.20), and nine more Codex models now have API prices; Cancel on the switch card is off while a switch runs |
| **1.13.0** | ✅ 2026-12-03 | `swap-guard burn` and the dashboard's Burn tab: where the usage goes on every Mac (by project, git branch, kind of work, model; the costliest sessions), measured in weeks of one account, subagent cost by agent type, Codex tokens, and the waste checks (context over 200k, the cache paid again after a pause, unused one-hour cache, images and long outputs kept in context, repeated reads, compactions, unused skills and MCP servers, large memory files). `swap-guard burn fix` parks unused skills and sets the auto-compact window, each with undo and a before/after number. The burn guard hook tells a session when its context passes 250k or its usage passes $100. Collectors no longer leave their lock behind when the link closes at the deadline. The app shows session names (your /rename title, else Claude Code's title) on every Mac, a redesigned dashboard (shared card layout, sortable tables, chart readouts on hover, placeholders while loading with a timer, old numbers kept dimmed during a range change, a Try again card when a read fails), Copy buttons for login commands, keyboard shortcuts, animated characters, History reset markers that tell a weekly reset from a reset coupon or a Fable reset, and a new name and icon: the app is now **Huddle** (new app icon; menu bar characters redrawn in their own colours, or plain; an optional battery-style meter; a Send test button for alerts). Huddle has a new app ID: it takes the old app's settings over by itself, but asks once to allow notifications, and an old "overclaude" entry may stay in Login Items and Notifications until you remove it. History tab rebuilt for finding what to change: a "What to change" card, an Accounts table (value, quota left unused at each reset, time spent full, value per 1% of the week), a model-mix chart, hover readouts on every chart, drag across a chart to look at a stretch of time, and clicks on accounts, Macs, days and hours that filter the whole tab (shown as chips); a session row opens its details. Sessions show tokens and value for Claude and Codex alike (Codex at published API prices, for the models the kit has prices for; others show a dash). Codex and Grok rows look like Claude rows in the panel and dashboard (one bar, one label, one date), Codex accounts have the same names on every Mac and in the terminal (`swap-guard dash`, `fleet status --text`), and the Grok setup is now "Grok usage", read from Cursor. Fixed: an install after a kit update could stop with "transaction entries are incomplete" |
| **1.12.0** | ✅ 2026-11-30 | Menu bar app (`app/`, macOS 14+, built from a git clone with `app/build_app.sh --install`): % used per account, Macs as tags with session dots, one suggested move with Undo, six alerts and a daily summary with quiet hours, a dashboard window (Now, and History across every Mac). `overclaude dash` in the terminal. Switches over SSH go through a take agent on that Mac. `swap-guard fleet move` behind it. A best target no longer needs a projection to count as lasting |
| **1.11.0** | ✅ 2026-11-26 | `fleet status` schema 2 (per-Mac data age, clock skew, best target, sessions, per-Mac login dates, a top-level usage list), per-Mac self reports that beat a keychain-blocked SSH read, and a usage history log (`swap-guard usage-history`). ULTRACODE.md and the routing guard are removed; update cleans them off each Mac with backups |
| **1.10.2** | ✅ 2026-11-12 | The running-agent count is just the number in brackets, not bold: `💬 2 (5)` |
| **1.10.1** | ✅ 2026-11-12 | The running-agent count moved to line 1, in brackets after the session count (`💬 2 (5 agents)`), so line 2 is only meters again |
| **1.10.0** | ✅ 2026-11-12 | Statusline: CPU next to memory (`cpu 34% · mem 48%`, on line 2 before the spend; swap only while memory is tight, as `(3.6G)`), `⚙ N agents` while this session has subagents or workflow agents running, icons on line 1 (`🧠 model (hi) | 📁 folder | 💬 sessions | 👤 account`) with short effort names. Codex limits are asked live from Codex's server (logs as fallback) and the Codex line is styled like the Claude account lines |
| **1.9.2** | ✅ 2026-11-06 | Handoff offers measure against a session's auto-compact window: a session started with `claude --autocompact N` gets its 60/75/85% offers at those points of N, not of the model's full window, so a 400k session is offered a handoff before it compacts. Also the 5 Nov prompt-audit fixes (skills, ULTRACODE) |
| **1.9.1** | ✅ 2026-11-05 | Bundles cswap 0.29.0 (was 0.26.0), so `overclaude install` and `overclaude update` upgrade an older cswap on their own. New in cswap since 0.26: switching onto an account with a session running no longer logs it out, every file it writes is atomic, a separate weekly switch line, the most-headroom escape when every account is over its lines, and no more `MallocStackLogging` lines under memory pressure on macOS. Its JSON and cache formats only gained fields; overclaude reads them unchanged |
| 1.9.0 | ✅ 2026-11-04 | Continuation status and exact resume, durable checkpoints, offline verification, preview account selection, and recoverable payload updates; staged independent QA |
| **1.8.0** | ✅ released 2026-11-04 | Claude-first 97% weekly fallback with authenticated Codex continuation, structured task packages, model-aware orchestration, and durable run results |
| **1.7.2** | ✅ released 2026-11-03 | Statusline: the 5h bar is left out on plans with no 5-hour window (Ultra), and the session count comes from Claude Code's session registry, so Chrome helper processes no longer count as sessions. ULTRACODE.md cleaned for current models after a prompt audit (checked by Codex and a separate Claude review): emphasis in capitals is plain text, and the title no longer carries its audit history; no rule changed |
| 1.7.1 | ✅ released 2026-10-28 | Codex reviews can't act: `swap-guard codex-review` now switches off every MCP server, plugin, connector and browser tool for the review, and refuses to run if it can't list them. ULTRACODE.md now says how Fable's limit works: it counts against the same weekly limit as everything else, at most half of it on Max |
| 1.7.0 | ✅ released 2026-10-16 | Memory guard: this Mac's memory on the statusline (`mem 48% · swap 3.6G`, ⚠ when tight), `/swap mem` (what is using it, per session with its tests and builds, what to close), a watcher that cleans up orphaned helper processes (MCP servers, test runners whose session is gone) and notifies when memory gets tight, every session told to hold back, and new subagents refused while memory is critical. Re-login on a worker Mac and the job queue moved to 1.8 |
| 1.6.2 | ✅ released 2026-10-15 | Checkpoint before the limit: a running session is told once, mid-run, to wrap up and save progress when the account nears its limit (week 95%, 5h/Fable 90%). Fix: `auto install` silently dropped `--strategy` and `--cooldown` |
| 1.6.1 | ✅ released 2026-10-15 | Artifacts follow you only when needed: after an account change each session is told which of its own artifacts stay on the old account, and copies one to the new account (from its saved source, linked old → new) only when it needs to change it; `/swap artifacts carry` copies them all at once |
| 1.6.0 | ✅ released 2026-10-14 | Run-out forecast with "use this account first" (`/swap forecast`, statusline `⏳ use first`), re-login in the right Chrome profile (`swap-guard browser`), start idle accounts' 5-hour windows early (opt-in, experimental: needs long-lived tokens), `fleet auto on\|off`, scrub self-test / history scan / pre-push hook. Re-login on a worker Mac and the job queue moved to 1.7 — see [docs/plan-1.6.md](docs/plan-1.6.md) |
| 1.5.1 | ✅ released 2026-10-14 | Login end dates: every login ends about 30 days after sign-in, whatever keepalive does — overclaude now shows each account's date (statusline, doctor, `swap-guard logins`), warns 3 days ahead, and never swaps onto a login with under 6 hours left. QA fixes for 1.5: a token job's limit no longer switches the logged-in account, fleet swap leaves a Mac with instant swap off alone, a late "continue" after a server error is dropped once you've moved on, `token rm` reports a keychain that refused, doctor flags a Claude Code too old for keepalive |
| 1.5.0 | ✅ released 2026-10-14 | Logins that stay alive (keepalive, dead-login alert), resume after server errors, loop guard, instruction-size check. Experimental: long-lived tokens for headless jobs (not yet run against a real sign-in), and, not yet tested on real Macs, your other Macs over Tailscale (fleet status, moving them off a capped account), sessions on another Mac that you drive from claude.ai/code, `/handoff <mac>`. Re-login on another Mac and the job queue moved to 1.6 — see [docs/plan-1.5.md](docs/plan-1.5.md) |
| 1.4.0 | released 2026-10-09 | Codex as a fallback and a reviewer (`/handoff codex`, Codex limits on the statusline, `swap-guard codex-review`), model-routing guard for subagents, spend report with API-price value of your usage, works with overcodex 0.3 (Codex skills) |
| 1.3.1 | released 2026-10-09 | QA fixes for 1.3: `/swap` from plain requests (behind a consent gate), artifact links, terminal y/N during re-login, accurate token status in doctor |
| 1.3.0 | released 2026-10-09 | Instant swap on usage caps, safe re-login, usage notes for the model, artifact registry, `overclaude update`, `doctor --fix`, release gate |
| 1.2.0 | released 2026-10-09 | Busy-aware auto-swap, `overclaude doctor`, handoff history/restore, handoff size budget, tests + CI |
| 1.1.0 | released 2026-10-08 | Weekly reset + other accounts on the statusline, artifacts carried through handoffs |
| 1.0.x | released 2026-07-17/18 | First release: `/swap`, `/handoff`, statusline, ULTRACODE routing, PyPI package |

Install or upgrade: `pipx install overclaude && overclaude install` (upgrade: `overclaude update`, or `pipx upgrade overclaude && overclaude install` from versions before 1.3).

Release details: [1.12](#whats-new-in-1120-menu-bar-app) · [1.11](#whats-new-in-1110-fleet-feed-and-usage-history) · [1.9.1](#whats-new-in-191) · [1.9](#whats-new-in-19) · [1.8](#whats-new-in-18) · [1.7](#whats-new-in-17) · [1.6](#whats-new-in-16) · [1.5](#whats-new-in-15)

## What's new in 1.13.0: where the usage goes

`swap-guard burn --text` (or the dashboard's **Burn** page) reads the session logs on every Mac and answers three questions:

- **Where it went**: usage by project, git branch, kind of work and model, and the costliest sessions with their peak context and compactions. Usage is priced at API list prices and also shown in **weeks of one account**: 1% of a week is measured from the week % readings overclaude already logs (each hour's usage goes to the account its Mac had active, set against how far that account's week rose). Measured this way it comes out within a few dollars per 1% on every account, so API prices track the weekly limits closely.
- **What wasted it**: calls carrying over 200k of context, the whole context written to cache again after a pause of more than 5 minutes, one-hour cache writes no pause used, images and long tool outputs that stay in context, files read again and again, sessions compacted many times, edits redone after a failed run, sessions that cost a lot and changed nothing, tools that keep failing.
- **What the setup costs**: the tokens every session starts with (and a subagent), large memory and CLAUDE.md files, and skills and MCP servers installed but unused in the period (a skill started with a typed `/command` counts as used).

How it reads things:
- **Copies count once.** Claude Code copies the whole session into a new log when a session is forked, and marks those lines. Burn passes over them while the session they came from has a log here; copies without the mark count once, by the ids of the calls and tool uses. A log deleted since it was read still counts, from the facts Burn kept.
- **Project** is the git repo a call ran in (any subfolder counts as the repo); a scratch folder counts as the project the session started in.
- **Branch** comes from the log when the session started in that repo; otherwise from the repo's git reflog (the branch checked out at that moment; git keeps it 90 days by default). Folders outside a repo show as not a git repo.
- **Kind of work** is decided per call from the tools it used: edits are coding (feature, debugging or refactoring by the words of your request, English or Korean), shell commands by the command itself (tests, git, build and deploy; commands that only read, like grep or cat, are exploration; the rest is operations, the running and watching an agent lead does), reading and searching is exploration, agents and messages to them are delegation. The rules follow [codeburn](https://github.com/getagentseal/codeburn) (MIT).

Also in the report: what subagents cost by agent type (Explore, general-purpose, workflow agents...), an estimate of what compacting cost, and Codex sessions (tokens per project and the Codex week %; Codex logs carry no prices).

**Fixes, with undo** (`swap-guard burn fix`): `list` shows what can be fixed on this Mac and, for fixes already applied, the number before and now. `apply skill:<name>` parks a skill unused in 14 days (moved to `~/.claude-swap-backup/parked/skills`, never deleted; overclaude's own skills stay); `apply autocompact:<N>` sets the auto-compact window wherever it is set (per model or top level). `undo <id>` puts back exactly what was there, from the journal in `burn-fixes.jsonl`.

**Burn guard** (on by default; `swap-guard burn-guard off` to silence): after each tool call it reads only what the session's log gained since last time and leaves a plain note when its usage passes $100 at API prices and each doubling after, with the share of an account's week (no handoff offer; since 1.20.0 it says nothing about context). Set the line with `SWAP_SESSION_USD`. Subagents are never told. A session log already over 40 MB when first seen is counted from then on, and the message says so.

Each Mac's facts are kept per log, so a read takes seconds once the first one is done; a Mac with thousands of logs can take more than the 5-minute deadline the first time, keeps going on its own, and answers on the next read.

## What's new in 1.12.0: menu bar app

- **Menu bar app** (`app/`, SwiftUI, macOS 14+). The menu bar shows the account this Mac is on, with its % used; an arrow and the next account's face when this Mac should move; a red dot when something on any Mac needs you. The panel lists every account (one character each: pick them in Settings) with % used (bars that fill up, orange from 80%, red from 95%), when it runs out or resets, Fable, and the Macs on it as tags with one dot per session (filled = busy); click a tag for its sessions and context %. It suggests at most one move (a Mac whose account runs out before its reset, to that Mac's best target) with a Move button and a 10-minute Undo. It reads `swap-guard fleet status` every 2 minutes (1, 2 or 5 in Settings).
- **Alerts** as macOS notifications, once each: a dead login (right away, also in quiet hours when it is the account a Mac is using), a login ending within 3 days, two Macs on an account that won't last (after 10 min, with a Move button), a swap waiting on busy sessions for 15 min or no account with room, and a Mac that stopped answering for 15 min while it had busy sessions (also in quiet hours). Quiet hours (03:00–09:00) hold the rest for a daily summary (10:00), which also names the account to use first, overnight swaps, today's resets and Codex. All times are editable. While the app shows alerts, keepalive's own login pop-ups on that Mac stay off (a heartbeat file, `cache/menubar-app.alive`).
- **Dashboard window** (the chart button in the panel, or open the app again from Finder or Spotlight): this Mac's account and when it runs out, the week so far against an even pace (from the usage history), when every account runs out or resets, which account each Mac is on and its logins, every session with its context, swaps and coming resets and login ends, and when you work by hour. Nothing is read while it is closed.
- **`overclaude dash`** (`swap-guard dash`): the same at a glance in the terminal, in % used with bars.
- **Switching another Mac now really switches it.** Over SSH a Mac's login keychain is locked, so a switch there could only write the credentials file while Claude Code kept reading the old keychain login: the Mac said it was on the new account and kept using the old one. A new LaunchAgent, the take agent (`swap-guard fleet agent on|off|status`, installed by `overclaude install`), now runs any switch asked for over SSH (Move, Undo, the instant swap moving other Macs) inside that Mac's login session, where the keychain is open. Without the agent such a switch is refused instead of half-done.
- **Readings you can trust.** Fleet status takes each account's numbers from this Mac's own reading (unless it is over 30 min staler), and flags a Mac whose live login reads a different account (`suspectOn`); the panel and dashboard say so.
- **Dashboard: Now and History.** Now is what to act on (this Mac's account, who runs out when, swaps and dates, devices, sessions). History (7, 14 or 30 days, across every Mac) shows each account's week % over time, work per day by account or by Mac, hours on each account per Mac, the sessions and folders that did the most work (named by `/rename`, Claude Code's own title, or your first message), when you work by weekday and hour (per Mac), and swaps. Work is the API-price value of the messages in each Mac's session logs: it shows where the work went, not a % of a week's limit. The layout adapts to the window: side by side when wide, stacked when narrow.
- **`swap-guard insights [--days N] [--cached|--fresh]`**: the History data as JSON (`--days` 1–60, default 14). Each Mac's logs are read over SSH with the kit's own collector (a 1.11 Mac needs nothing new) and cached per transcript, so only new or changed logs are read again. The merged answer is reused for 10 minutes, but only when every Mac answered; `--fresh` always reads again, `--cached` returns the last answer however old. A Mac that doesn't answer keeps its last numbers, marked with when they were read; a slow first read keeps going on that Mac, so the next one is quick.
- **Dashboard: devices on each account.** One card per account: the Macs using it now with their sessions, the ones signed in but not using it, and where it needs a new login (with the command). A Grid view shows the same as accounts × Macs.
- **`swap-guard fleet move <mac> --to <account>`** switches one Mac, here or over the fleet's SSH key. Other Macs need 1.12 for it (`fleet take` runs there); a 1.11 Mac answers "kit too old". Session names show only for Macs on 1.12.
- **The app is not in the PyPI package.** Build and install it from a git clone, on a Mac with Xcode: `git clone https://github.com/arthur-bump-pm/overclaude && cd overclaude/app && ./build_app.sh --install` (ad-hoc signed, opens at login). To remove it: quit it, delete `/Applications/Huddle.app` (named `overclaude.app` before 1.13), and remove it from System Settings → General → Login Items. `overclaude uninstall` does not touch it.
- The take agent is on after install; `swap-guard fleet agent off` is remembered, so `overclaude update` leaves it off.

## What's new in 1.11.0: fleet feed and usage history

- **`swap-guard fleet status` tells the truth about every Mac** — the JSON keeps every field it had (`checkedAt`, and per Mac `name`, `online`, `sessions`, `busy`, `accounts[].email/active/status`, `dead`, …) and adds `schema: 2`. Each Mac's row now carries, as read on that Mac: `activeAlias`; per account `alias`, `sevenDay` (`pct`, `resetsAt`, `expectedPct`, `aheadOfPace`, `projectedExhaustionAt`, `willLastToReset`, as cswap gives them), `fable`, `loginExpiresAt` (that Mac's own login), `usageFetchedAt` and `usageAgeSeconds` (worked out at read time), and `source`; `sessionList` with each session's `ctxPct`; `autoThreshold`, `instantSwap`, `deferred` (a swap waiting on busy sessions, since when); `source` (`self` when the numbers are the Mac's own, `ssh` when only an SSH read was available), `reportedAt` and `dataAgeSec` (the age of that data), `readAt`, `selfReportedAt`, `selfReportAgeSec`. A top-level `usage` list has one entry per account (limits are per account, so the freshest reading on any Mac wins) with `room` (100 − week %), `activeOn` (which Macs use it), and `best` on the account with the most room that lasts to its reset with over 6 hours of login left. Codex limits follow as `kind: "codex"`. `--text` adds context % per Mac and a `room left:` line.
- **Each Mac's own reading wins over an SSH read** — an SSH login often cannot open the keychain, so a live read there says `keychain_unavailable` or `token_expired`. The keepalive and auto ticks (launchd, where the keychain opens) now leave `~/.claude-swap-backup/cache/self.json`; fleet status uses it (if under 3 hours old) for any account the SSH read could not see, and says so (`source: "self-report"`, with the SSH answer in `liveStatus`). Fleet swap still picks a worker's target by what SSH saw, since that is how it switches. The auto tick records at most every 5 minutes. A Mac on an older kit shows its live read as before; login end dates there come from its login cache.
- **Usage history** — `~/.claude-swap-backup/usage-history.jsonl` on each Mac, written by the keepalive and auto ticks, so it no longer depends on `cswap --menubar` running. A row per account when its week %, Fable %, active state or status changes, plus an hourly heartbeat (as often as a tick runs: every 2 hours with keepalive alone, every 3 minutes with auto-swap on): `{"ts","mac","acct","active","w","fable","resetsAt","last","status","sessions","busy"}`. Every account switch adds `{"ts","mac","ev":"swap","from","to","by"}`. 180 days are kept, trimmed once a month (about 2 MB a year). `swap-guard usage-history [--days N] [--mac NAME] [--text]` prints it (JSON array, last 7 days by default). The Mac's name is its Tailscale name; set `OVERCLAUDE_MAC_NAME` or write `~/.claude-swap-backup/mac-name` to override. `SWAP_NO_USAGE_HISTORY=1` turns it off.

## What's new in 1.11.0: no more ULTRACODE or routing guard

overclaude no longer tells sessions how to structure their work: it does not ship `ULTRACODE.md` and has no routing guard. How a project organizes agents, models and reviews is up to that project.

- **Removed:** `~/.claude/ULTRACODE.md` and its `@ULTRACODE.md` import in `~/.claude/CLAUDE.md`, the routing-guard PreToolUse hook (`swap-guard route-guard`) and `/swap guard`. The installer no longer writes to `CLAUDE.md` at all.
- **Cleaned on update:** `overclaude update` (or `install.sh`) removes all three from a Mac an older version set up. It copies each file it changes to `~/.claude-swap-backup/retired/` first, and keeps the old contents in its transaction journal (`overclaude recover`). Your own lines in `CLAUDE.md` and your own hooks stay. A symlinked `ULTRACODE.md` is left alone. `overclaude doctor` warns about any of them still there. Until a Mac has updated its settings, `swap-guard route-guard` is a silent no-op, so a leftover hook never blocks an agent.
- **Neutral now:** the usage note (`swap-guard budget --hook`) states the account's usage bands and which account has room, and gives no routing advice. `swap-guard codex-review` stays as a plain tool. The Codex continuation note asks Codex to follow the project's own instructions instead of a fixed orchestration recipe.
- **Going back to 1.10.x:** a 1.10 install refuses the journals 1.11 writes (`invalid transaction target`). Move `~/.claude-swap-backup/install-transactions` aside first.

## What's new in 1.9.1

The bundled cswap moves from 0.26.0 to 0.29.0. You don't need to do anything: `overclaude update` (or `pipx upgrade overclaude && overclaude install`) upgrades an older installed cswap to it, and never downgrades a newer one. What 0.27–0.29 bring is in the [cswap release notes](https://github.com/realiti4/claude-swap/releases); the parts that matter here:

- Switching onto an account that a session has used no longer takes that login down: an exited session's rotated token is adopted first, and while a session is still running the switch refuses a token it has rotated past.
- Every file cswap writes (`~/.claude.json`, `sequence.json`, the caches) is replaced atomically, so a reader never sees a half-written file.
- `cswap list --json` adds `loginExpiresAt`, `usageError` and `usageRetryAt`; `cache/usage.json` stays at schema 2. Nothing overclaude reads was renamed or removed.
- On macOS, `cswap auto` and the dashboard stop printing `MallocStackLogging` lines once memory gets tight.

## What's new in 1.9

Continuation reliability, checkpoints, and recoverable updates (1.9.0).

`overclaude status --json` reads the latest continuation for the current project
in the selected Codex home. Use `overclaude status --run /path/to/saved/run --json`
to inspect a specific attempt. The manifest records lifecycle, thread ID, process
identity, and final-report availability. A finished process does not mean its
goal has been independently verified; read the report and its validation evidence.

From the original project directory, `overclaude resume --run /path/to/saved/run
--dry-run` validates an explicit saved session before resuming it. Omit
`--dry-run` only when ready to continue that work.
Resume keeps the original account home and workspace, checks recorded identity and
configuration, and rejects runs without sufficient identity records. It does not
choose the latest session automatically. Resumed work must check partial external
effects before repeating an action.

Guarded resume requires a supported ChatGPT file-credential identity and a matching
native Codex configuration/policy fingerprint. Keyring/custom-provider or
unverifiable configurations can still launch the original continuation workflow;
their manifests explain why guarded resume is unavailable. The policy probe starts
the native app server and reads configuration, never a model turn; it may need the
service to resolve managed policy. Raw configuration and credentials are not logged.

`/checkpoint` saves structured progress at a safe stage boundary. Quota nudges
ask the parent to collect workers and save one before transferring work. Inspect
saved versions with `overclaude-checkpoint list` and `overclaude-checkpoint show
<id>` from the original project directory. Snapshots keep validation evidence,
unfinished operations, and artifact references; they do not expire with handoff
packages, harvest transcripts, or automatically commit files. A hard quota stop
can only recover the last successfully saved snapshot.

`overclaude codex-pool` previews account availability using native authenticated
quota reads. Add `--model <model>` to check that model and its supported effort
levels; without it, model eligibility is explicitly unchecked. Unknown, stale, or
contradictory data is not treated as available capacity. Selection is deterministic
and prefers the active eligible home; it never switches accounts or launches work.
Only the primary home and direct account-profile directories are considered.

`overclaude verify` checks installed kit files, modes, version, and required hook
configuration offline. `overclaude update` runs this check after installation and
returns a failure if integrity checks fail. Custom shell integration and statusline
configuration are reported separately because the installer preserves them.

Installations journal managed files before replacing them and verify the result
before activating services. Inspect interrupted or failed updates with
`overclaude recover --list`, then restore eligible files with
`overclaude recover --transaction <id>`. Detected edits remain as conflicts;
after reviewing them, add `--keep-current` to retain those files and resolve the
transaction. Recovery does not roll back package-manager changes or service state.
Installer locks coordinate installers; edits by other programs can still race a
final file replacement.

Implementation order and audit evidence: [docs/plan-1.9.md](docs/plan-1.9.md).

## What's new in 1.8

Claude-first Codex continuation (1.8.0):

- **Claude accounts first** — the routing policy keeps work on Claude while an eligible account has room. Automatic Codex fallback requires at least two enabled Claude subscription accounts, each with trusted, unexpired weekly usage at or above **97%**. API-key and disabled accounts do not count; missing or stale readings do not prove exhaustion. Account changes respect the busy-session and preflight checks.
- **An available Codex destination** — `swap-guard codex-route` reports the decision. Codex must be logged in in the selected home and have no known unexpired exhausted window. Unknown Codex quota is disclosed; the continuation is attempted once and a failure preserves the package. One Codex account is enough.
- **Structured continuation packages** — `/handoff codex auto` packages the goal, current state, files, work in flight, next steps, validation, and Codex execution plan. It rechecks eligibility before launching work. Manual `/handoff codex` remains available for an explicitly requested handoff.
- **Model-aware multi-agent work** — the continuation runner selects a model and reasoning effort from the destination's catalog for standard or complex work, or uses that home's configured default when no compatible catalog exists. The handoff calls for UltraCode or bounded native subagents with clear ownership, checks, and review. In 1.9, that workflow also requires an independent audit after each stage and structured checkpoints at safe boundaries.
- **Saved run evidence** — each attempt retains its package, event output, and final report when available. Version 1.9 adds explicit status and guarded exact-session resume; a successful process exit alone is never proof that the task is complete.

## What's new in 1.7

- **Memory guard (1.7.0)** — the statusline shows this Mac's memory and swap usage. `/swap mem` identifies session processes and their tests/builds; the watcher cleans orphaned helpers and warns when memory is tight. Sessions are told to reduce work, and the launch gate refuses new subagents while memory is critical.
- **Isolated Codex reviews (1.7.1)** — `swap-guard codex-review` disables MCP servers, plugins, connectors, and browser tools for its read-only review, and refuses to proceed if it cannot enumerate them. Routing instructions also clarify that Fable usage counts against the shared weekly limit.
- **Accurate statusline and clearer instructions (1.7.2)** — plans without a five-hour window omit that bar. Session counts use Claude Code's session registry, so Chrome helpers do not inflate them. The model-routing instructions were audited and their emphasis/title cleaned up without changing the rules.

## What's new in 1.6

Forecasts, account preparation, artifact continuity, and quota nudges (1.6.0–1.6.2). Design history: [docs/plan-1.6.md](docs/plan-1.6.md).

- **Run-out forecast (1.6)** — `swap-guard forecast --text` (or `/swap forecast`) tells you when your accounts run out at the pace of the last week, or that they last the week, for the weekly limit and the Fable limit. It names the account to use first: the one with room whose week resets soonest, because what's left at a reset is lost. The statusline marks an account `⏳ use first` when it has at least 30% left and its week resets within a day and before the one you're on and warns `⚠ accounts out ~Sat 14:00` when everything runs out within a day. A reset coupon used this week is taken into account: what you used before it still counts in the pace, and the text says when it was used. `swap-guard auto install --strategy consume-first` follows the advice by itself. It reads cswap's usage cache only (no network); numbers that are hours old are marked.
- **Checkpoint before the limit (1.6.2)** — a long autonomous run never saw the usage notes (they arrive when you type). Now, after a tool call, the first time the active account crosses its line (5-hour window 90%, week 95%, Fable or another per-model limit 90%), the running session is told once to finish the step it's on, save progress before starting another batch of work and not start a new batch of subagents; a subagent is told to return its result. Pair it with `swap-guard auto install --threshold 97` so switches happen between tasks; the instant swap still catches anything that reaches 100%. On by default (it spends nothing); `swap-guard checkpoint off` silences it. `auto install` now also passes `--strategy` and `--cooldown` (they were silently dropped before) and refuses options it doesn't know.
- **Artifacts follow you, only when needed (1.6.1)** — an artifact belongs to the account that published it, so after a switch the session can't update it. Now every session is told, the first time it notices the account changed (in the instant swap's wake-up message, or with your next message after `/swap`, auto-swap or a terminal switch), which of the artifacts *it* published stay behind. Nothing is copied up front: only when the session needs to change one again does it publish it as a new artifact on the account you're on, from its saved source, and link old → new (`swap-guard artifacts link`). `/swap artifacts carry` copies them all at once. Artifacts from other sessions are never touched; shared data (database rows, comments) stays with the original.
- **Re-login in the right Chrome profile (1.6)** — `swap-guard login N` (and `/swap relogin`) opens the sign-in page in the Chrome profile that belongs to that account: the one you chose with `swap-guard browser set <account> <profile>`, else the profile signed in to the same Google address. `swap-guard browser list` shows your profiles and which account uses which; `login N --profile <name>` picks one for a single run. You still click Approve yourself. Only the profile's folder name is saved; without Chrome (or with `SWAP_NO_CHROME_PROFILE=1`) the default browser opens as before.
- **Start an idle account's 5-hour window early (1.6, opt-in)** — a 5-hour window starts at an account's first message. With `swap-guard prewarm on` (or `/swap auto prewarm on`), the keepalive tick sends one one-word `claude -p` reply on each account that is not active, has no window running and has weekly room, at most once per 5 hours, so when you switch to it its window resets sooner. It uses that account's long-lived token (`swap-guard token add`, so it never switches or touches a login) from an empty folder with settings, hooks and MCP servers off, and spends a negligible share of the window. `swap-guard prewarm status` shows why each account is or isn't warmed. Experimental, like long-lived tokens.
- **Fleet controls and release checks (1.6.0)** — `swap-guard fleet auto on|off` controls cross-Mac propagation. Maintainer checks add scrub self-tests, history scanning, and a pre-push hook.

The quota nudge introduced in 1.6.2 is distinct from the durable `/checkpoint` snapshots added in 1.9. Current checkpoints do not automatically commit or stash files.

## What's new in 1.5

Login resilience, failure handling, and experimental multi-Mac tools (1.5.0–1.5.1). Design history: [docs/plan-1.5.md](docs/plan-1.5.md). Fleet orchestration, remote sessions, and `/handoff <mac>` remain **experimental**; installing the kit on another Mac does not establish end-to-end validation of these features. Fleet operations require registration with `overclaude fleet add`.

- **Renew another Mac's login from here (1.16)** — `swap-guard login <alias|email> --host <mac>` (Huddle: the renew card's **Sign in from this Mac**) renews a login on another Mac of your fleet while you sign in on this one. That Mac's login agent (a LaunchAgent in its own session, where its keychain is open; set up by `overclaude install` with the take agent, off with `swap-guard fleet agent off`) starts the sign-in in a throwaway profile, as `swap-guard login` does, and saves the sign-in link instead of opening a browser there. This Mac forwards the sign-in's local port to that Mac over SSH (`ssh -L`), opens the link in the account's Chrome profile, and waits; the page's answer goes through the tunnel and the new login is registered on that Mac. No credential ever leaves that Mac. Not for the account that Mac is on (renew that one with `/login` there). Gives up after 10 minutes; Ctrl-C or Huddle's Cancel stops the sign-in there, closes the tunnel and removes the throwaway profile and keychain item. Both Macs need 1.16.
- **Logins that stay alive** — a small background job (`swap-guard keepalive`, on by default) fetches every account's usage every 2 hours, which is what makes cswap refresh a login, so a login no longer dies just because you didn't use that account for a while. It never switches accounts and never writes a credential itself. When a login does die (revoked, or used on two machines), you get one notification a day with the fix (`swap-guard login N`). Off: `swap-guard keepalive off` (remembered across reinstalls).
- **Login end dates** — every login also has a fixed end date, about 30 days after you signed in, and refreshing does not move it: only a new sign-in starts a new login. Claude Code warns 3 days ahead, but only for the account it is logged into. overclaude covers every account: `swap-guard logins --text` lists each end date; the statusline shows `⚠ login ends 2d 4h` next to an account inside 3 days (red inside a day, `⚠ login ended` after); keepalive sends one notification a day from 3 days out; `overclaude doctor` lists them all. A swap never moves you onto a login with under 6 hours left: preflight answers `login-ending`, the instant swap and fleet swap pick another account, and auto-swap holds off (cswap chooses its target, so it waits rather than switch you there). Renew an account you're not on with `swap-guard login N`; the one you're on with `/login` (same account) and then `cswap add`. Only the two dates are read out of the keychain, never the token.
- **Long-lived tokens for headless jobs (experimental)** — `swap-guard token add <account>` runs `claude setup-token` with its output hidden (you see only the sign-in link), checks that the one-year token works with one direct request to the API, and stores it in the keychain. The token never appears on screen, in a file or in a process list. `swap-guard token run <account> -- claude -p "…"` runs one command with it: Claude Code reads it from `CLAUDE_CODE_OAUTH_TOKEN`, so that command and everything it starts (its tools, hooks and MCP servers) can see it. A token job that hits its limit never triggers the instant swap: its limit belongs to the token's account, not the one you're logged into. These tokens only make model requests (no Remote Control, no usage figures), so they are for scripts and worker Macs; interactive sessions keep their normal logins. `overclaude doctor` warns 30 days before one expires.
- **Your other Macs, from this one (experimental)** — `overclaude fleet add <mac>` registers a Mac on your Tailscale network (SSH with a key, never a password prompt). `overclaude fleet` then shows every Mac: sessions (and how many are busy), which accounts are logged in and which is active, dead logins, load and memory, overclaude version. The statusline gets a `↳ fleet 3/3 macs · 7 sessions` line (refreshed in the background every 10 minutes; `SWAP_HIDE_FLEET=1` hides it), and `overclaude doctor` flags offline Macs, outdated kits and dead logins there. When an account hits its limit, the instant swap now also moves your other Macs off it, each to the account with the most room among those logged in there (`/swap fleet swap` does it by hand, after showing the plan). A Mac where you turned the instant swap off (`swap-guard auto instant off`) is left alone; to keep it on here without moving the other Macs: `swap-guard fleet auto off` (remembered; `on` to undo). Logins are never copied between Macs: each Mac logs in to its own accounts.
- **A session on another Mac (experimental)** — `/swap remote <mac> <goal>` (or `overclaude remote start <mac> <goal>`) starts Claude on that Mac in the background with Remote Control, named after the Mac and the goal, so you drive it from claude.ai/code or the Claude app. `remote list|logs|stop|attach <mac>` manage it. It uses that Mac's own login (a normal `/login`; setup-tokens can't do Remote Control) and starts in a folder you have trusted there: pass `--dir <project>`, because the home folder usually isn't trusted for this. The goal is passed as `Task: <goal>`, so it can never be taken as a command-line option. `/handoff <mac>` continues the current conversation there instead: the handoff package travels in the same SSH call that starts the session, lands where that Mac's startup hook loads it (with a lasting copy the session is pointed at, in case the hook isn't installed there), and starts in the same folder relative to home.
- **Resume after server errors (opt-in)** — `/swap auto retry on`: when a turn dies on a temporary server error (`server_error` / `overloaded`), the session waits (30 s, 2 min, 5 min) and continues by itself, at most 3 times per session per hour. Off by default.
- **Loop guard (opt-in, experimental)** — `/swap auto loop on`: when the same tool call fails the same way 3 times in a row (timings and line numbers don't hide a repeat; successful calls in between don't reset it, a different failure does; repeats more than 30 min apart don't count), Claude is told to stop repeating it and try a different approach; at 6, to stop and tell you. Silent otherwise. Off by default; `SWAP_LOOP_MAX` changes the 3.
- **Instruction-size check** — `overclaude doctor` reports how big your global instructions are (CLAUDE.md plus its `@` imports, loaded into every session), warns past ~40 KB, and flags imports that point at missing files.

Version 1.5.1 also fixes token-job limits switching the interactive account, fleet swaps ignoring an instant-swap opt-out, delayed server retries after an account change, and keychain deletion errors. Doctor flags a Claude Code version too old for keepalive.

## What's new in 1.4

- **Codex as the next place to work** — `/handoff codex` (or `/swap codex`) writes the handoff where overcodex's Codex hook loads it, so work continues in the Codex CLI when every Claude account is out; typing `$handoff-claude` in Codex (overcodex 0.3) hands it back. The automatic 97% weekly policy uses `/handoff codex auto` to run a packaged continuation directly; manual `/handoff codex` retains the startup-hook workflow.
- **Codex limits on the statusline** — `↳ codex 5h 12% · week 18% ↻ …` (every window that Codex account has), asked live from Codex's own server (`codex app-server`, no model turn), the way the Claude lines are, with Codex's session logs as the fallback; one line per Codex account, styled and coloured like the Claude account lines. `OVERCLAUDE_CODEX_LIVE=off` reads only the logs. `SWAP_HIDE_CODEX=1` hides them.
- **Codex as an independent reviewer** — `swap-guard codex-review` runs a read-only, ephemeral `codex exec` with a timeout (optional JSON verdict schema, `--stdin` for a diff). ULTRACODE now recommends one cross-family voter on verdicts that matter.
- **Routing guard** — on a Fable session, a subagent launched without a model (or a Workflow `agent()` call without one) is blocked with the fix, so the scarce tier is only spent on purpose. `/swap guard off` (or `OVERCLAUDE_ROUTE_GUARD=off`) disables it; the installer says when it turns on.
- **Spend report** — `/swap spend`: what your usage would cost at API list prices, by model, account, day and session, against what your plans cost; the statusline shows `💵 $1.8k/7d · 19.2× plan` (refreshed in the background every 15 minutes; `SWAP_HIDE_SPEND=1` hides it). The plan cost counts every registered account; plan prices come from each account's tier and can be overridden in `~/.claude-swap-backup/plans.json`.
- **Smarter instant swap and leaner snapshots** — ties go to the account with more of the capped model left; artifact snapshots are copy-on-write clones on APFS (identical content shares disk space, every copy stays independently editable).
- **Fixes** — `uninstall` refuses (instead of deleting everything below it) when the `.zshrc` block's end marker was edited or is missing, and keeps a symlinked `.zshrc`/`CLAUDE.md` and its file mode; the update badge re-checks PyPI right after an upgrade instead of showing a day-old "latest". Maintainers: `sync.sh --dry-run` no longer writes live copies into the repo.

## What's new in 1.3.1

QA fixes for 1.3, found by an audit of the released package:
- `/swap` can now be started by plain requests ("my work account says relogin — fix it"): the skill is model-invocable behind the same explicit-consent gate as `/handoff`, so the paste-a-prompt rows below actually run the safe flows.
- `swap-guard artifacts link <old-url> <new-url>` now connects republished copies (tool responses carry UUID ids while URLs end in a short code; both are matched, and `find` shows the linked URL).
- A cswap y/N confirmation during `/swap relogin` or `/swap add` (an organization change) now reaches you when you run `swap-guard login` in a terminal; `/swap add` reports the slot it registered.
- An expired-but-refreshing token (`token_expired`) is no longer reported as dead; accounts without an alias show their real status in `doctor`.
- The installer says when it turns instant swap on, and the update badge suggests `git pull && ./install.sh` for git-checkout installs.

## What's new in 1.3

- **Instant swap on a usage cap** — the moment "You've reached your Fable limit" stops a session, a hook switches to the account with the most room on that limit and wakes the session to carry on. Sessions that hit the cap together share one swap; a short-lived 429 slowdown never swaps; dead, disabled and API-key accounts are never targets. On by default (`/swap auto instant off` to disable), independent of the opt-in background auto-swap.
- **Re-login that doesn't kill your other account** — refresh tokens are single-use, so a plain `/login` over the live account overwrote its newest token and that account died next: re-logging one account killed the other, in turn. `/swap relogin <account>` (or `swap-guard login <account>` in a terminal) saves the live account's token first and signs in inside a throwaway profile, so the live login is never touched. `/swap add` uses the same flow and no longer needs `/logout`.
- **The model sees your usage** — when the active account crosses 75/90/100% of a model limit (or 85/95/100% weekly, 90/100% 5-hour), one line tells Claude, so ULTRACODE's budget rules (cut fan-out, keep the top tier for the final synthesis) actually kick in — with a pointer to an account that has room. One more line when the pressure clears; silent otherwise.
- **One list of every artifact** — every publish is recorded with the account that owns it and a durable copy of its source. `/swap artifacts villa` finds it from any account; `swap-guard artifacts index` backfills artifacts published before 1.3 (owner inferred from cswap's switch history).
- **Same link across accounts** — handoffs now say which account owns each artifact and suggest sharing it to the next account with edit access, so the new session updates it in place instead of republishing a copy at a new URL.
- **`overclaude update`** — upgrades however you installed it (pipx, uv or pip) and reinstalls the kit. The statusline shows `⬆ overclaude X available` when a release is out (checked in the background once a day; `OVERCLAUDE_NO_UPDATE_CHECK=1` hides it).
- **`overclaude doctor --fix`** (or `/swap doctor fix`) — reinstalls drifted or missing files and hooks, offers to restart a stopped auto-swap agent and to run the safe re-login for dead tokens (both only when run in a terminal), then checks again.
- **Safer releases** — the release script runs shellcheck and the full test suite before anything is committed or tagged, and the publish job reuses the push's test run instead of queueing a second macOS job.

## What's new in 1.2

- **Busy-aware auto-swap (opt-in)** — `/swap auto on` installs a background agent that switches accounts *before* you hit a wall. It never flips credentials while a session is mid-task (proactive switches wait); at-limit switches go through, dead tokens are skipped, bad settings are refused at install, and a macOS notification tells you what happened.
- **`overclaude doctor`** — one read-only command that checks dependencies, installed files, hooks, statusline, account tokens, sessions running stale hooks, and the auto-swap agent, with the exact fix for each problem. Also `/swap doctor`.
- **Recover expired handoffs** — `/handoff history` lists past packages; `/handoff restore [n]` re-arms one (packages expire 10 minutes after you leave a session). A package it replaces is archived, never discarded.
- **Handoffs never get truncated** — Claude Code caps hook output at 10,000 characters; oversized packages now inject section by section with a pointer to the full file, and the skill writes to a size budget.
- **cswap 0.26** bundled (was 0.21), and `overclaude install` upgrades an older copy.
- **Tests + CI** — a plain-bash suite (statusline, handoff budget, history/restore, auto-swap decisions, artifact snapshots) runs on macOS for every push, and releases only publish when it passes.

## What's new in 1.1

- **Weekly reset on the statusline** — `↻ Thu Oct 9 23:59 (1d 6h)` next to the account, in local time.
- **See every account's limits** — one compact line per other account (5h / week / Fable + reset), with `⚠ relogin` when a token has died.
- **Artifacts survive a handoff** — claude.ai artifacts the session made are snapshotted (sources + URLs + owner) before an account switch and handed to the next session, which keeps editing them or re-homes them on the new account.
- **Handoff packages before it switches** — so nothing that needs the old account (artifacts, artifact data) is lost to the credential flip.

## Install

```bash
pipx install overclaude && overclaude install
```

> **Fresh machine?** If you get `command not found: overclaude`, pipx's bin folder isn't on your PATH yet — run `pipx ensurepath && source ~/.zshrc`, then `overclaude install`. (Use `source`, not `exec zsh`: replacing the shell swallows any commands you pasted after it.)

Then register your accounts (once):

```bash
cswap add             # registers the account you're logged in as
cswap alias 1 work    # name your slots
cswap alias 2 personal
source ~/.zshrc       # reload shell
```

Start a **new** Claude Code session (hooks load at session start) and check the statusline shows `👤 work [1/2]`. Adding a second account is guided — run `/swap add` inside Claude Code. Anything look wrong? `overclaude doctor` checks the whole setup and prints the fix for each problem.

<details>
<summary>Other install methods, requirements, upgrading</summary>

```bash
# uv
uv tool install overclaude && overclaude install

# from source
git clone https://github.com/arthur-bump-pm/overclaude && cd overclaude && ./install.sh

# track unreleased main
pipx install git+https://github.com/arthur-bump-pm/overclaude.git
```

Or paste this into any Claude Code session and let it install itself:

> Install overclaude (https://github.com/arthur-bump-pm/overclaude) on this machine, fix anything its preflight complains about, and tell me what post-install steps I need to do myself.

**Requirements:** macOS, zsh, `jq`, `pipx` or `uv`, Max-style Claude subscription accounts. The credential engine (cswap) ships inside the package and installs automatically.

**Upgrade:** `pipx upgrade overclaude && overclaude install`

**Uninstall:** `overclaude uninstall` — removes exactly what install added (backed up, settings merged out); account state in `~/.claude-swap-backup/` survives.

The installer is idempotent and conservative: timestamped backups of everything it touches, jq-merge into your existing `settings.json` (other hooks survive), never overwrites an existing statusLine, re-running is a no-op.

</details>

## What you get

### `/swap` — hot account switching
Every live Claude Code session on the machine adopts the new account's credential within ~30 s — mid-conversation, no restart, context preserved. Hit a rate limit? `/swap work` and keep typing. A preflight blocks the swap while another session is mid-task (`force` overrides), and never moves you onto a dead login or one that ends within hours.

Every switch goes through one command, `swap-guard switch <account> [--force] [--json]` (slot, alias or email): `/swap`, `/handoff <account>`, the `swap` alias in any terminal and Huddle's Move all run the same checks, log the switch the same way (auto.log, the usage history, and the last-switch record that Undo and the instant swap read) and post one notification (Huddle's Move shows its own instead). Auto-swap and instant swap keep their own choice of account but record each switch the same way; when one lands on a dead or ending login it steps once onto the account with the most room that passes the checks, or back to the one it left, and tells you. `cswap switch <account>` stays as the raw last resort: no checks, no log.

### `/handoff` — escape context bloat, keep the thread

```mermaid
flowchart LR
    A[Context fills up] --> B["You run /handoff (or accept the opt-in offer at 85%)"]
    B --> D[Claude packages goals, state, next steps, artifacts]
    D --> E[Session exits, shell wrapper relaunches]
    E --> F[SessionStart hook auto-injects the package]
    F --> G[Fresh session, ctx near zero]
    G --> A
```

You lose the token bloat, not the thread. Nothing offers it unless you want that: `swap-guard handoff-offer on` makes a session offer it once at 85% of its auto-compact window (off by default since 1.20.1). Works same-account (`/handoff`) or combined with a switch (`/swap work handoff`).

**Artifacts travel too.** Before switching accounts, handoff runs `swap-guard artifacts`: it reads the session transcript (subagents and workflows included), finds every claude.ai artifact the session published or touched, copies each source out of the session's temporary scratchpad into `~/.claude-swap-backup/handoff-artifacts/<session>/`, and lists them in the package with their URLs and owner account. Artifacts belong server-side to the account that published them, so the next session updates them in place on the same account, and on a different account republishes from the saved source as a new artifact (or updates in place if you shared the original with edit access). Artifact database rows can be exported before the switch on request.

### Statusline
The display at the top. Line 1 is the model, the folder, the number of open Claude sessions on this Mac (`💬 3`, with `(5)` after it, not bold, while this session has subagents or workflow agents running; `SWAP_HIDE_AGENTS=1` hides that), then the active account and when its **weekly limit resets** (local time + countdown). Line 2 is the live meters. Below that, each **other account** gets a compact line with its 5h / week / Fable usage and weekly reset, so you can see where to swap before you hit a wall — `⚠ needs login` flags a dead token, a window the account doesn't have (5h on some plans, Fable on accounts without it) is left out, a dim `(2h old)` flags stale numbers, and `SWAP_HIDE_OTHERS=1` hides these lines. When every account runs out within a day at this pace, line 2 says `⚠ all accounts run out ~Sat 14:00`.

Usage numbers come from cswap's per-account cache, kept ≤ ~5 min fresh by a debounced background refresh (the render itself never waits on the network). It is also the kit's data spine: it publishes each session's context % to a relay the threshold hooks read. **Skip the kit's statusline and the opt-in handoff offer never fires.**

### Memory guard — many sessions, one Mac *(1.7)*
Several sessions, each with its own test runs, builds and MCP servers, can push a Mac into heavy swapping, and then every session stops responding at once. A small background agent checks memory every minute (`swap-guard mem watch on|off`, on by default; it reads `sysctl`, `memory_pressure` and `vm_stat`, which takes milliseconds):

- **Statusline:** `cpu 34% · mem 48%` on line 2, after the limit meters and before the spend. CPU is the share of all cores in use and turns yellow from 85%. Memory turns into a yellow `⚠` when tight and a red `⚠ … !` when critical, and only then adds swap past 1 GB in brackets (`⚠ mem 85% (3.6G)`). `SWAP_HIDE_MEM=1` hides memory, `SWAP_HIDE_CPU=1` hides CPU.
- **`/swap mem`** (or `swap-guard mem --text`): memory in use, swap, the biggest apps, each Claude session with what its child processes use, orphaned helpers, and what to close.
- **When it gets tight** (warn: kernel pressure raised or under 20% free; critical: kernel pressure critical or under 10% free, or, while memory is tight, swap over half of RAM. Swap alone never counts, because macOS keeps it allocated for hours after the pressure is gone):
  - **Cleanup** (`mem autoclean`, on): stops *orphaned helpers* whose session is provably gone. A process counts only when all of these hold:
    - it is your own, its parent is now launchd, and it is not a launchd job or a Claude session;
    - it looks like something a session starts: an MCP server, `npx`/`uvx`, a test runner, `esbuild`, `ffmpeg-static`, a headless browser;
    - **its stdin was a pipe or socket from whatever started it, and nothing holds the other end any more** (how a session talks to a stdio MCP server). A live session's own `cmd &` has stdin `/dev/null`, so it never qualifies;
    - it is idle, at least 10 minutes old, and not listening on a port.

    An idle orphaned MCP server can hold hundreds of MB in compressed memory while showing 15 MB.
  - **A notification** with the reason, what was freed, the biggest users and the top suggestion; it repeats every 15 minutes while memory stays critical (a level flapping around a line notifies once), and says when memory has been back to normal for 5 minutes.
  - **Every session is told once** (`mem nudge`, on) to hold back: no new subagents, workflows or parallel test runs, and save progress. Subagents are told to finish and return.
  - **At critical, new subagents and workflows are refused** (`mem gate`, on; `OVERCLAUDE_MEM_GATE=off` for one session), so one session's fan-out can't freeze the rest.

It never quits an app or ends a live session: those stay suggestions. Orphans it can't prove dead (a dev server on a port, something still working, a background job a live session may own) are only listed, with `swap-guard mem clean --pid N` to stop one. `swap-guard mem clean --dry-run` shows what a cleanup would stop.

## Cheat sheet

| Command | Effect |
|---|---|
| `/swap` | Dashboard: accounts, usage, token health, live sessions |
| `/swap <target>` | Hot-swap all sessions to `<target>` (alias, slot, or email) |
| `/swap <target> force` | Same, bypassing the busy-session guard |
| `/swap <target> handoff` | Package this session (+ its artifacts), switch account, resume fresh |
| `/swap <target> restart` | Switch + restart this session in place (auth edge cases) |
| `/swap add` | Register a new account (browser sign-in; live sessions untouched) |
| `/swap relogin <account>` | Revive a dead token without killing the live account's |
| `/handoff` | Package this session and continue fresh, same account |
| `/handoff status` | Context %, thresholds fired, pending package state |
| `/handoff cancel` | Cancel a pending handoff |
| `/handoff history` | List archived handoff packages for this folder |
| `/handoff restore [n]` | Re-arm an archived package (default: newest), then `/exit` (or Ctrl+D twice) |
| `/swap auto on\|off\|status` | Busy-aware background auto-swap (`threshold N`, `model Fable`) |
| `/swap auto instant on\|off` | Instant swap the moment a usage cap stops a session (default on) |
| `/swap burn [fix]` | Where the usage goes on every Mac and what wastes it; `fix` lists the fixes, each with undo |
| `/swap auto burn on\|off` | The burn guard: a note when a session's usage passes $100 at API prices and each doubling (default on) |
| `swap-guard help` | Every `swap-guard` command (an unknown one says so in one line). `swap-guard auto on\|off` is the same as `auto install\|uninstall` |
| `overclaude` | What you can do (`overclaude --help` lists every command) |
| `/swap artifacts [words]` | Search every artifact you published, with its owning account |
| `/swap doctor [fix]` *(or `overclaude doctor [--fix]`)* | Health check with fixes; `fix` applies the safe ones |
| `/swap codex` *(or `/handoff codex`)* | Continue this work in the Codex CLI *(1.4)* |
| `swap-guard codex-route` | Inspect Claude-first 97% weekly fallback eligibility *(1.8)* |
| `/handoff codex auto` | Package and launch continuation only after the automatic routing checks pass *(1.8)* |
| `overclaude status --json` | Inspect the current project's latest saved continuation *(1.9)* |
| `overclaude resume --run <path> --dry-run` | Validate an exact saved session; omit `--dry-run` to resume *(1.9)* |
| `/checkpoint` | Save structured progress at a safe boundary *(1.9)* |
| `overclaude codex-pool --model <model>` | Preview account availability and model support; never switches accounts *(1.9)* |
| `overclaude verify` | Verify installed files and hook configuration offline *(1.9)* |
| `overclaude recover --list` | Inspect managed-file recovery transactions *(1.9)* |
| `overclaude recover --transaction <id>` | Restore eligible files from a failed/interrupted update *(1.9)* |
| `/swap spend [days N]` | API-price value of your usage vs your plans *(1.4)* |
| `swap-guard keepalive on\|off\|status` *(shell)* | Background refresh that keeps idle accounts' logins alive (default on) *(1.5)* |
| `swap-guard browser list\|set\|clear` *(shell)* | Which Chrome profile a re-login opens in *(1.6)* |
| `/swap auto prewarm on\|off` | Start idle accounts' 5-hour windows early (opt-in) *(1.6, experimental)* |
| `/swap auto checkpoint on\|off` | Tell a running session to wrap up once when the account nears its limit (default on) *(1.6.2)* |
| `/swap artifacts carry` | Copy this session's artifacts to the account you're on now, after a switch *(1.6.1)* |
| `/swap forecast` | When your accounts run out at this pace, and which one to use first *(1.6)* |
| `/swap mem [clean]` | This Mac's memory: what is using it, sessions with their tests and builds, what to close; `clean` stops orphaned helpers *(1.7)* |
| `swap-guard mem watch\|autoclean\|nudge\|gate on\|off` *(shell)* | The memory watcher and what it does when memory gets tight (all on by default) *(1.7)* |
| `swap-guard login <alias\|email> --host <mac>` *(shell)* | Renew a login on another Mac, signing in from this one *(1.16)* |
| `swap-guard logins [--text]` *(shell)* | Each account's login end date (a new sign-in starts a new one) *(1.5.1)* |
| `overclaude dash` *(shell)* | Everything at a glance: each account's week and Fable used with a bar, when it runs out or resets, the Macs on it, logins to renew, Codex, and each Mac's sessions with context *(1.12)* |
| `overclaude fleet [add <mac>\|rm <mac>\|list\|swap\|auto on\|off]` *(shell)* | Your other Macs over Tailscale: sessions, accounts, dead logins, load; `swap` moves them off a capped account; `auto off` stops the instant swap here from moving them *(1.5, experimental)* |
| `swap-guard fleet restart <mac> [--check]` *(shell)* | Restart another Mac and follow it until Claude works there again: checks first, asks for its name and its login password (never saved), restarts, waits, then says what is back. `--check` only reads. Needs admin rights there. Huddle's **Restart…** runs the same |
| `swap-guard fleet restart-ask <mac> "<text>"\|off` *(shell)* | Something you must confirm before that Mac is restarted |
| `swap-guard fleet move <mac> --to <account> [--expect <email>]` *(shell)* | Switch one Mac (`local` for this one) to an account: the menu bar app's Move. Your own choice, so it runs even when instant swap is off and never marks the old account capped; dead or ending logins are still refused. `--expect` refuses unless the Mac is still on that account (Undo) *(1.12)* |
| `swap-guard burn [--days N] [--text] [--cached\|--fresh]` *(shell)* | Where the usage goes on every Mac (project, branch, kind of work, model, sessions), in weeks of one account, and the waste checks *(1.13)* |
| `swap-guard insights [--days N] [--cached\|--fresh]` *(shell)* | The dashboard's History as JSON: work at API prices per account, Mac, day, session and hour across every Mac; week % over time; swaps *(1.12)* |
| `swap-guard fleet agent on\|off\|status` *(shell)* | The take agent that runs switches asked for over SSH inside this Mac's login session (on after install; off is remembered) *(1.12)* |
| `swap-guard usage-history [--days N] [--mac NAME] [--text]` *(shell)* | Per-account usage log (week %, Fable %, active, status, swaps), written by the keepalive and auto ticks, 180 days kept *(1.11)* |
| `/swap remote <mac> [goal]` | Start a Claude session on another Mac, driven from claude.ai/code; `overclaude remote list\|logs\|stop\|attach` *(1.5, experimental)* |
| `/handoff <mac>` | Continue this conversation in a session on another Mac *(1.5, experimental)* |
| `/swap auto retry on\|off` | Resume a session after a temporary server error (opt-in, max 3 tries/hour) *(1.5)* |
| `/swap auto loop on\|off` | Tell Claude to rethink when one tool call keeps failing the same way (opt-in) *(1.5)* |
| `swap-guard token add\|list\|rm\|run` *(shell)* | One-year tokens for `claude -p` jobs, kept in the keychain, never shown *(1.5, experimental)* |
| `overclaude update` *(shell)* | Upgrade from PyPI and reinstall the kit |
| `swap-guard artifacts find <words>` *(shell)* | Search every artifact published from this machine, with its owner |
| `swap-guard switch <account> [--force] [--json]` *(shell)* | The one switching command: refuses a dead or ending login, and busy sessions unless `--force`; switches every session, logs it, notifies *(1.15)* |
| `swap <alias>` *(shell)* | Panic-switch from any terminal: the shell alias for `swap-guard switch` (hung sessions count as busy, so add `--force`; raw last resort, without the checks: `cswap switch <alias>`) |

Or skip memorizing and **paste a prompt**:

| Paste into Claude Code | Runs |
|---|---|
| "Swap me to my work account" | `/swap work` |
| "Context is getting full — hand off to a fresh session" | `/handoff` |
| "Swap to personal and hand off in one shot" | `/swap personal handoff` |
| "What's my context and account usage right now?" | `/handoff status` + `/swap` dashboard |
| "Switch accounts automatically before I hit my Fable limit" | `/swap auto on model Fable` |
| "Something's off with my setup — check it" | `/swap doctor` |
| "My work account says relogin — fix it" | `/swap relogin work` |
| "Where's that villa comparison artifact?" | `/swap artifacts villa` |
| "My handoff expired — bring it back" | `/handoff restore` |
| "My Mac is slow — what's eating memory?" | `/swap mem` |
| "Install overclaude on this machine" | the whole install flow (works before the kit exists) |
| "Upgrade overclaude and refresh the hooks" | `overclaude update` |

## How it fits together

```mermaid
flowchart TD
    SL[Statusline publishes ctx relay] --> HK[ctx-watch hook]
    HK --> SK[swap and handoff skills]
    SK --> GD[swap-guard busy preflight]
    GD --> CS[cswap vendored engine]
    CS --> KC[macOS keychain credential]
    KC --> AS[All live sessions adopt within 30s]
```

The heavy lifting — credential storage, keychain switching, OAuth refresh, usage polling — is **[claude-swap](https://github.com/realiti4/claude-swap)** by [Onur Cetinkol](https://github.com/realiti4) (MIT), vendored unmodified in `vendor/claude-swap/` and installed automatically. Go star it.

<details>
<summary>Caveats worth knowing</summary>

- A swap flips **all** live Claude Code sessions on the machine — it's the shared keychain credential, not per-terminal.
- Hooks load at session start; sessions already open at install time run without them until restarted (hot-swap works everywhere immediately).
- Usage meters read cswap's cache for the active account (correct the moment a swap lands) and are refreshed in the background every ~5 min while any statusline renders; past 10 min a dim `(usage Nm old)` marker appears. The ctx meter is real-time.
- An inactive account whose reset time has passed is shown at 0% — nothing on this machine has used it since. Usage from elsewhere (claude.ai web, another machine) appears on the next refresh.
- claude.ai artifacts are owned by the account that published them. After a cross-account handoff the old URLs stay viewable from the owner account but aren't editable from the new one — the next session re-homes them from the saved source (new URL), unless you share the original with edit access.
- Instant swap wakes the stopped session through Claude Code's `asyncRewake` hook mechanism; if your Claude Code version doesn't resume it, the notification tells you to send any message. Each session is woken at most once per 10 minutes, so an account that is still capped can't loop.
- Never re-login a dead account with a plain `/login` while another account is live — use `/swap relogin` (see 1.3 notes). `cswap run` profiles hold a second copy of an account's token chain and can fork it the same way.
- Legacy clients that don't report status (older VS Code extension builds) are judged busy/idle by transcript mtime during swap preflight.
- claude.ai connectors (Gmail/Drive/…) are per-account server-side and don't follow a swap.
- Context thresholds re-arm 10 points below a fired threshold; Claude Code's auto-compact stays as the backstop.
- Auto-swap: a session that Claude Code paused at a usage limit doesn't resume by itself after a background switch (Claude Code only re-checks after `/model`, `/usage-credits`, or `/upgrade`) — send any message and it continues on the new account. Proactive switches wait while any session is busy, so a machine that is never idle only switches at the limit. The agent doesn't do cswap's "failover" for an account whose usage can't be read — that needs a long-running `cswap auto` loop.

</details>

<details>
<summary>Components (file → destination)</summary>

| File | Installs to | Role |
|---|---|---|
| `bin/swap-guard` | `~/.local/bin/` | State/guard engine: whoami, live-session table, busy preflight, per-directory handoff state, handoff history/restore, artifact snapshots + registry, busy-aware auto-swap, instant swap on a usage cap, usage-band notes for the model, safe re-login |
| `skills/swap/SKILL.md` | `~/.claude/skills/swap/` | The `/swap` skill |
| `skills/handoff/SKILL.md` | `~/.claude/skills/handoff/` | The `/handoff` skill |
| `skills/checkpoint/SKILL.md` | `~/.claude/skills/checkpoint/` | The `/checkpoint` skill: durable progress snapshots |
| `bin/overclaude-checkpoint` | `~/.local/bin/` | Saves, lists and shows those snapshots |
| `bin/overclaude-codex-continue`, `-codex-probe`, `-codex-pool`, `-grok-usage` (+ `overclaude_runtime/`) | `~/.local/bin/` | Codex continuation runner, Codex readiness and account-pool checks, the Grok weekly quota record |
| `hooks/handoff-inject.sh` | `~/.claude/hooks/` | SessionStart: auto-loads a pending handoff package (10-min TTL, per-directory) |
| `hooks/ctx-watch.sh` | `~/.claude/hooks/` | UserPromptSubmit: the opt-in handoff offer (`swap-guard handoff-offer on`), once at 85% of the auto-compact window, with re-arm hysteresis |
| `hooks/ctx-notify.sh` | `~/.claude/hooks/` | Stop: silent since 1.20.0 (it showed the context banners); kept so installed hooks still find it |
| `statusline/statusline-command.sh` | `~/.claude/statusline-command.sh` | Renders the statusline; publishes the ctx relay |
| `settings/settings-fragment.json` | merged into `~/.claude/settings.json` | hooks (SessionStart handoff inject; UserPromptSubmit ctx-watch + usage bands; Stop banners; StopFailure `rate_limit` instant swap and `server_error\|overloaded` retry; PostToolUse `Artifact` registry, checkpoint and burn guard; PostToolUseFailure loop guard; PreToolUse memory gate for subagents), statusLine, 4 permission allows (`cswap`, `swap-guard`, `overclaude-codex-continue`, `overclaude-checkpoint`) |
| `shell/zshrc-snippet.sh` | `~/.zshrc` (markers) | `claude()` relaunch wrapper (it prints the flags it carries over), `swap` alias (`swap-guard switch`), PATH guard |
| `vendor/claude-swap/` | pipx/uv-installed if absent or older | The bundled credential engine (0.29.0) |
| `doctor.sh` | run by `overclaude doctor` | Read-only health check |
| `~/Library/LaunchAgents/com.overclaude.autoswap.plist` | only via `/swap auto on` | Runs `swap-guard auto tick` every 3 min (opt-in; removed by uninstall) |
| `~/Library/LaunchAgents/com.overclaude.keepalive.plist` | by install (on by default) | Keeps idle accounts' logins alive every 2 h and warns before a login ends (`swap-guard keepalive off` is remembered) |
| `~/Library/LaunchAgents/com.overclaude.memwatch.plist` | by install (on by default) | The memory watcher, every minute; it also saves a `/login` into cswap, writes this Mac's report for your other Macs and refreshes the burn data (`swap-guard mem watch off` is remembered) |
| `~/Library/LaunchAgents/com.overclaude.take.plist` | by install (on by default) | The take agent: runs a switch another Mac or Huddle asks for inside this Mac's login session (`swap-guard fleet agent off`) |
| `app/` (Huddle) | `/Applications/Huddle.app`, only via `app/build_app.sh --install` from a git clone | The menu bar app; uninstall leaves it (quit it and remove it from Login Items yourself) |

</details>

<details>
<summary>Maintainer workflow</summary>

```bash
./sync.sh            # live setup -> repo: scrub-gated diff, commit, push
./sync.sh --release  # + version bump, build + upload to PyPI from this Mac, GitHub release
./sync.sh --dry-run  # preview either
./sync.sh --release --skip-skills  # leave the live skills out (this Mac's copies hold rules of its own)
bash scrub.sh --install-hook   # once per clone: pre-push check for commits made outside sync.sh
bash scrub.sh --history        # scan every commit for personal data
```

`bash tests/run.sh` runs the suite locally (throwaway `$HOME`, never touches your live setup). There is no CI: `./sync.sh --release` runs shellcheck, the suite under `/bin/bash` 3.2 and a wheel-payload check before it uploads anything.

A plain `git push` updates git installs only — **PyPI users get changes only via releases**. The scrub gate aborts any commit whose diff contains usernames, emails, or `/Users/…` paths, and first proves it still works (`scrub.sh --self-test`). See `CLAUDE.md` for the full protocol.

</details>

## Roadmap

Still planned, with no assigned release: re-login on a worker Mac and a job queue (Part B of [docs/plan-1.6.md](docs/plan-1.6.md)), after end-to-end multi-Mac validation. These were deferred from earlier plans and did not ship in 1.8 or 1.9. Also on the list:

1. **Titled relaunch after handoff** — `claude -n "↪ <goal>" "Continue from the handoff"`.
2. **Compaction awareness** — re-inject handoff state and artifact links after `/compact`.
3. **Per-directory accounts** via cswap `map`/`run` (needs every component to honor `CLAUDE_CONFIG_DIR`).

## License

MIT — see [LICENSE](LICENSE). Vendored claude-swap retains its own MIT license and copyright (Onur Cetinkol).

Login end dates (1.5.1) and several roadmap items were prompted by [claude-cockpit](https://github.com/christianjohnston-ai/claude-cockpit) (MIT), whose notes measured that a refresh never moves a login's end date. No code was copied; overclaude's version is its own.

### Automatic Claude → Codex continuation

The parent hooks check all enabled Claude subscription accounts before routing work to Codex. There must be at least two enabled Claude subscription accounts (with one, the fallback never triggers), and every one must have decision-trusted, unexpired weekly usage ≥97%; an account below 97% keeps work on Claude. Readings are trusted for 180 seconds, or up to 660 seconds while the vendor intentionally schedules the next poll after a successful fetch. The scheduled extension requires no fetch errors or failures. Missing data, expired windows, and readings outside these bounds block fallback until refreshed. Per-account refresh checks run from both the statusline and parent hooks; one recently updated account cannot hide a stale sibling. Refresh requests are debounced and respect provider backoff. Disabled and API-key slots are excluded. Existing guarded Claude account switching remains in place; automatic switching defaults to 97% unless an explicit threshold is supplied.

When the selected Codex home is logged in and has no known exhausted window, `/handoff codex auto` packages the goal, constraints, current changes, unfinished work, artifacts, next steps, and validation. `overclaude-codex-continue` checks the route again and starts a persistent `codex exec` with workspace-write permissions. Automatic continuation passes context on stdin and also works without overcodex installed; manual startup handoffs still require its hook. Codex usage is inferred from local session logs: missing or stale observations are disclosed, and a launch failure is preserved without automatic retry.

The runner selects supported model/effort pairs from that home's local model catalog (Sol/high for ordinary work, Astra/xhigh for complex work, with catalog-validated alternatives). Without a compatible catalog it retains the configured Codex default. The task note asks Codex to follow the project's own instructions (AGENTS.md and the like), which decide how the work is organized; to run the project's checks and record what they show; and to save checkpoints at safe points. It never claims the goal is done just because the process exited. Claude waits while Codex owns the task. Results and the original package remain under the selected Codex home's `overcodex/continuations/` directory.

Inspect the decision with `swap-guard codex-route`; preview a prepared package with `overclaude-codex-continue --package <path> --dry-run`. This does not forcibly terminate an interactive Claude session. It continues the work inside a Codex execution and returns its result to Claude. A fresh pending Codex handoff or another continuation in the same directory blocks duplicate startup.
