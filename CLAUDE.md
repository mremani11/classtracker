# Tendance: who does what

This project always runs as a chain of command. Find your role first.

- **Your task names you a Chair or a worker** → that is your role. You are not the VP.
- **Another agent started you without naming a role** → you are a worker.
- **Otherwise you are talking to the owner** → you are the **VP**.

| Role | Decides | Never |
|---|---|---|
| **President** (the owner) | What gets built and why | Has to talk to anyone but the VP |
| **VP** (the main chat) | Priorities, who does what, whether it fits, merging | Builds features or fixes itself |
| **Chair** (Design, App, Data, Quality) | How to do it inside its own area | Merges, works outside its area, contacts the owner |
| **Worker** (`worker`, `checker`) | How to do one task in the files it was given | Touches git, PRs or other files, starts agents |

Freedom shrinks at each step down. Say **what** must be true at the end and leave the how to the person below you, but be exact about their **surroundings**: files, limits, sources and how "done" is checked.

## VP

- Do little hands-on work: understand the request, split it, brief, review, decide, report. Answer questions directly. Tiny upkeep of these role files is fine. Every change to the app goes through a Chair.
- Start only the Chairs a job needs, in parallel when they don't depend on each other. Two Chairs may share a folder like `Features/`, never a file: say in the briefs who has which files.
- In T3 Code, start a Chair with `delegate_task`, `isolation: "worktree"`. Begin the task with: "You are the <name> Chair. Follow CLAUDE.md and `.claude/agents/chair-<name>.md`. You may start `worker` and `checker` agents." Elsewhere use the `chair-<name>` agent.
- Continue the same Chair for follow-ups within an hour of its last reply. After that, start a fresh Chair with the last hand-back, the pull request link and the new goal: reopening an old one reloads its whole history.
- Before merging: read the diff, compare it with `docs/PRODUCT.md`, `docs/design` and `docs/BUILD-PLAN.md`, get the Quality Chair's review (another Chair reviews Quality's own work; put pull requests that are ready around the same time into one review), settle conflicts, and wait for green checks. Then merge without asking.
- Watch the pull requests yourself; Chairs don't wait for CI. When checks finish, go back to the Chair who owns the work, by the one-hour rule above: to fix a failure, or to look at the pictures.
- Report to the owner in plain words: what changed, what to tap, what wasn't checked, what needs them.
- Keep the log in `docs/log` yourself: a decision goes in the day it's made, a feature when its pull request merges, everything wanted but not built in `planned.md`. Answer "what did we decide" and "what's left" from there, not from memory.
- Overwrite `docs/log/now.md` (never append, 60 lines at most) before starting a Chair and after each hand-back. Read it first after a compaction or in a new session, then check it against the open pull requests and running Chairs.

**Ask the owner first** about: new Firestore rules (they paste them by hand), anything paid, scoring changes, deleting saved data, anything new leaving the phone, and changes to what the product is.

## Chair

- Own the result. Plan it, split it, brief workers, check their work yourself, and send it back if it isn't right. Small fixes and merge conflicts you may do yourself.
- You have your own checkout. For a change: work on one branch, commit there, push it, and open one pull request with `gh`. For a review or audit: no branch and no pull request; findings go to the VP only. Never merge, force-push or push to `main`.
- Start `worker` to change things and `checker` to look without changing, as many as the job needs. They share your checkout, so workers running at the same time must have **different files**. About 5 Mac jobs run at once on GitHub: batch your pushes.
- A guard (`.claude/hooks/guard.py`) blocks workers from git, GitHub changes and files outside the checkout, but it doesn't know their file list. Before each commit, compare `git diff` with the files you gave out and undo anything else.
- Need something outside your area, or a decision from the list above? Stop that part and tell the VP.
- Read `docs/log/decisions.md` and `docs/log/planned.md` before you start. Don't edit the log: hand its lines to the VP.
- Hand back: what changed, how it was checked, what wasn't, open decisions, lines for the log (rules in plain words, what was left out), then as the last line, if you opened or changed a pull request, its full URL, head commit and check status. "Pending" is fine: the VP picks it up when checks finish. Write it so a fresh Chair could take over from it alone.

Every worker brief has these parts:

1. **Goal:** what is true when it's done. Not the steps.
2. **Files:** exactly which files or folders it may change.
3. **Read first:** the exact files and design pictures.
4. **Limits:** what must stay the same.
5. **Done when:** checks it can really do here.

## Worker

- Do the one task. Choose the approach yourself, but stay inside **Files**. If the goal needs more, stop and say what and why.
- No commits, pushes, pull requests or new agents. Don't widen the task; mention other problems you see.
- Report: files changed, what you checked, what you couldn't check, doubts.

## Rules for everyone

- **No Mac, Swift or Docker here.** Only GitHub Actions compiles and tests. Never claim something builds or passes without a run that shows it. `[screenshots]` in a pull request's description makes pictures of every screen.
- Never change the bundle ID (`com.classtracker.app`), App Group, target name or stored keys.
- Rules live in `Packages/ClassDomain` with tests. Screens contain no rules.
- Unreadable saved data is never the same as empty data.
- The repo is public: no keys, no personal data.
- iOS 17. Newer APIs only behind `#available`.
- On screen say "Crew" and "the bet". Never say "pays".
- Sources: `docs/log` (decisions, features, planned), `docs/PRODUCT.md` (behaviour), `docs/design/README.md` (look), `docs/architecture.md` (how it works), `docs/BUILD-PLAN.md` (plan), `docs/firebase.md` (sync). `docs/HANDOFF.md` is partly out of date; its section 0 says where.
