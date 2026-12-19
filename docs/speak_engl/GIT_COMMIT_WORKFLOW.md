# Git Workflow — Mandatory Commit Rules

**Purpose:** Prevent accumulated uncommitted changes that grow into an
unreviewable blob. Small, frequent commits are non-negotiable.

**Standing authorization:** This document is the project owner's explicit
standing request to create focused commits after each logical unit passes its
gates. Do not wait for a separate per-commit instruction. This authorizes local
commits only; `git push` still requires an explicit request for the current
work.

---

## Rule 1 — Commit immediately after each logical unit

A commit MUST be created as soon as one of these is complete:

| Trigger | Example |
|---------|---------|
| A single bug fix | "Stop kills children" — done, test green → commit |
| A single feature | "voice ready gate" — done, test green → commit |
| A refactoring of one module | "push translate_status to Gleam coach_ui" → commit |
| A dependency upgrade | "audio_splitter 2.0.2 ETF migration" → commit |

**Maximum uncommitted scope:** one commit's worth. If you can't describe
the commit message in one line, you've already accumulated too much.

---

## Rule 2 — Pre-commit checklist (non-negotiable)

Every commit must pass ALL of these before `git commit`:

```bash
# 1. Build clean (warnings-as-errors)
gleam build --warnings-as-errors

# 2. Tests pass
cd platforms/desktop   && PLUSHIE_TEST_TIMEOUT=30000 gleam test
cd platforms/coach_spike && gleam test

# 3. Format check (never skip)
gleam format --check

# 4. LSP diagnostics clean (GetDiagnostics returns empty or only Hint)
```

If any fail, fix it. Do NOT commit broken code "we'll fix later."

---

## Rule 3 — One theme per commit

Each commit handles exactly ONE of:
- `fix`: a single bug or tightly related bugs
- `feat`: a single feature
- `refactor`: restructuring without behavior change
- `docs`: documentation changes only
- `chore`: build/config/rules

**NEVER** mix themes. Example of a BAD commit:
> "fix voice ready gate, migrate audio_splitter ETF, add drill_running guard,
> update docs"

Four unrelated things. Split into four commits.

---

## Rule 4 — Commit message format

```
type(scope): concise one-line summary

Optional body explaining WHY and key design decisions.
```

Types: `fix | feat | refactor | docs | chore | test | build`
Scopes: `domain | desktop | mobile | be(am) | platform | rules`

Bad: `fix bugs`, `update things`, `wip`
Good: `fix(desktop): voice capture ready gate — wait_ready before Listening`

---

## Rule 5 — Reject these anti-patterns

| Anti-pattern | Why it's bad |
|--------------|-------------|
| "Let me just finish this other thing first" | The pile keeps growing |
| "I'll commit before we push" | Push is never today |
| "It's just a small change" | Small changes multiply into unreviewable blobs |
| "WIP commits I'll squash later" | Squash loses incremental reasoning |
| Commit after merging 3 themes | Impossible to bisect regressions |

---

## Rule 6 — When in doubt, commit

If you're hesitating about whether to commit now or wait — commit now.
You can always make another commit 10 minutes later. Two focused commits
are infinitely better than one blob.

---

## Rule 7 — Stop before data-loss-risk operations

A clean `git status` is **never** a reason to delete, reset, force-checkout,
or recursively clean files. Untracked and ignored local materials can be
irreplaceable even when they do not appear in Git history.

For every operation in the restricted list below, an AI agent or automation
MUST first explain in ordinary prose:

1. the exact working directory and resolved target paths;
2. whether each target is tracked, untracked, ignored, or a directory;
3. the expected file count/size and representative paths;
4. whether the operation is permanent, and whether a backup or rollback exists;
5. the specific command and its blast radius.

Then STOP and wait for the owner's explicit approval for that operation.
Approval is not a blanket authorization for similar commands or future runs.
Do not reduce a complex/dangerous decision to preset selectable options.

### 7.1 Restricted commands

| Command or operation | Danger and required restraint |
|---|---|
| `git clean -f`, `git clean -fd`, `git clean -fdx`, `git clean -fdX`, `git clean -ffd` and combinations | Recursively deletes untracked files. `-d` enters untracked directories; `-x` also deletes ignored files, including `assets/`; `-X` deletes ignored files only. NEVER use to make a branch or status look clean. Only a non-deleting dry run such as `git clean -nd <narrow-path>` may be used for inspection. |
| `git reset --hard <commit>` | Discards tracked working-tree changes, removes tracked files absent from the target, and may overwrite untracked files. NEVER use as routine cleanup or to escape a confusing diff. |
| `git checkout -f`, `git switch -f` | Forces a branch switch and can discard local changes. Do not use when a normal checkout reports conflicts; preserve and investigate those changes first. |
| `git checkout -- <paths>`, `git checkout <commit> -- .`, `git restore <paths>`, `git restore --worktree --source=<commit> <paths>` | Overwrites or removes uncommitted tracked work. Broad forms ending in `.` or targeting the repository root require explicit path review and approval. |
| `git stash push -u`, `git stash push -a`, `git stash save -u/-a` as automatic dirty-tree cleanup | `-u` can swallow formerly ignored/untracked assets when ignore rules differ; `-a` includes ignored files and may sweep the large local asset library. Do not use around `assets/` without reviewing the exact inclusion set and preserving a verifiable backup. |
| `git stash drop`, `git stash clear` | Destroys stash recovery points. Never run merely because a stash was applied or because a branch switch succeeded. |
| `git branch -D`, `git worktree remove --force` | Can discard commits or uncommitted work outside the current view. Use the safe delete form first and obtain approval for forced removal. |
| `git rm`, `rm -rf`, `find ... -delete`, `rsync --delete`, `File.rm_rf!`, `shutil.rmtree`, `fs.rm` and equivalent recursive deletes | Apply the same approval rule outside Git. A generated/cache path is not automatically safe to wipe until its resolved location, symlinks, and contents have been verified. |
| `git filter-branch`, `git filter-repo`, `git reflog expire`, `git prune`, `git gc --prune=now` | Rewrite history or remove recovery objects. Require an explicit recovery plan and owner approval; do not run them during routine cleanup. |
| `git push --force`, `--force-with-lease` on shared branches, or any history-rewriting push | Can discard other people's published work. No force push without explicit approval for the named remote/branch. |

Ordinary `git checkout <branch>` / `git switch <branch>` is not intrinsically
destructive to ignored files, but it can update tracked files and will normally
refuse to overwrite conflicting local changes. NEVER add `-f` just to bypass
that safety signal.

### 7.2 Large or unexpected change lists: stop-the-line

If a branch switch, merge, or tool output suddenly produces hundreds of
changes, missing files, or unfamiliar untracked directories:

1. STOP cleanup, reset, checkout, stash, sync, and deployment commands.
2. Record the current branch, working directory, status summary, and recent
   command/output in the task notes.
3. Inspect before changing anything:

   ```bash
   pwd
   git branch --show-current
   git status --short
   git diff --stat
   git diff -- .gitignore
   git log -5 --oneline --decorate
   git ls-files -- <suspected-path>
   git check-ignore -v -- <suspected-path>
   ```

   `git check-ignore` does not classify tracked files; use `git ls-files` for
   those. Avoid dumping the entire ignored asset tree into logs.
4. Determine whether `.gitignore`, the branch, the repository clone, or the
   working directory changed. Ignore-rule changes affect visibility and what
   `clean`/`stash -u` include; changing `.gitignore` alone does not delete
   files.
5. Preserve legitimate source changes with focused commits or a clearly named
   safety branch. If a stash is specifically approved, inspect and verify it
   before any drop/clear. Do not "resolve" the situation by deleting the
   unexpected files.

Stage explicit paths only. Do not use `git add -A`, `git add .`, or
`git add -f` to sweep up an unexplained change list. Never force-add `assets/`
without a separate owner decision.

### 7.2.1 Comparing branches without contaminating the worktree

"Compare branches" is a READ-ONLY investigation unless the owner separately
requests a merge, rebase, cherry-pick, or restore. Do not load another branch
into the current working tree merely to inspect it.

Preferred order:

1. **Compare Git objects directly from the current worktree:**

   ```bash
   git branch --show-current
   git rev-parse HEAD
   git status --short
   git merge-base <left-ref> <right-ref>
   git log --left-right --graph --oneline <left-ref>...<right-ref>
   git diff --stat <left-ref>...<right-ref>
   git diff <left-ref>...<right-ref> -- <explicit-paths>
   git show <ref>:<explicit-file>
   ```

   These commands inspect commits/blobs without replacing current files.
   Choose two-dot versus three-dot diff deliberately and record both exact refs.

2. **Use a separate temporary worktree when a full checkout, build, or run is
   necessary.** Create it at an approved temporary location, use `--detach`
   for read-only inspection, and keep its generated files and reports separate
   from the source tree. Verify that it is a distinct worktree before running
   any command. Do not "clean up" the worktree or delete its files without
   checking for uncommitted work and obtaining any required approval.

3. **Only switch the current branch when direct inspection and a separate
   worktree are unsuitable.** Before switching:

   - record the current branch name and exact `HEAD`;
   - commit each verified logical unit under Rule 1;
   - preserve unfinished/unverified work by an approved non-destructive
     backup or separate worktree, never by `git clean`;
   - inspect `git status --short` and account for tracked, untracked, and
     ignored local materials;
   - use a normal `git switch`/`git checkout`, never `-f` to bypass conflicts.

   While on the other branch, perform only the agreed read-only inspection.
   Record findings in an ignored temporary location or an owner-approved file
   outside the repository, not in `assets/` or across tracked source files.
   Return using the recorded branch name, then verify `HEAD` and status against
   the pre-switch record.

The following are NOT branch-comparison commands:

```bash
git checkout <other-branch> -- .
git checkout <other-branch> -- <broad-directory>
git restore --source=<other-branch> .
git reset --hard <other-branch>
git merge <other-branch>
git rebase <other-branch>
```

They update the index and/or working tree, discard local changes, or integrate
history. Even `git checkout <other-branch> -- <path>` for a single file is an
index/worktree mutation, not neutral viewing; it requires an explicit selective
restore intent and an exact path. Never use it just to see the old version; use
`git show <other-branch>:<path>` instead.

If branch confusion or a large unintended diff is discovered afterward, stop
under Rule 7.2. Preserve the reflog, current refs, and evidence. Do not rebase,
filter, reset, force-push, or otherwise rewrite history merely to make the two
lines look tidy; those actions can destroy the recovery trail.

### 7.3 Local asset library is not recoverable through Git

`assets/` and `assets-sample/` are local source materials and are ignored by
Git. `platforms/coach_spike/priv/assets/` is generated mobile input; it is not a
copy of the complete source library and must never be treated as a backup of
`assets/`.

Therefore:

- scripts MUST treat repository-root `assets/` as read-only input;
- never use `assets/split/` as an in-place batch output directory that deletes,
  recreates, cleans, or mirrors over existing lesson folders;
- do not recursively wipe `priv/assets/`, Mob staging, or caches merely to make
  a deploy deterministic; first validate the exact resolved path and use a
  staging directory plus a preserved, timestamped previous bundle;
- before any approved bulk audio operation, record source/destination counts
  and preserve a verified backup; generated output goes to a separate directory
  until the owner approves replacement.

### 7.4 December 2026 asset-loss evidence and unresolved hypothesis

On 2026-12-14, 152 directories under `assets/split/`, including `CAR0001`
through `CAR0005`, were empty. Their directory birth times remained
2026-11-18, while their modification times fell between
2026-12-02 21:09:29 and 21:10:26. Transcripts remained present, and
`assets/audio/` contained no files.

A 2026-12-06 work note attributed the loss to an earlier Git operation, but did
not identify a command. That attribution is not conclusive. All relevant
branches and inspected `.gitignore` history contain `assets/` since
`df97e36f` (2026-11-15), so the specific hypothesis that switching between the
current repository's ordinary branches removed that ignore rule is not
supported by the evidence gathered so far. A local uncommitted ignore change,
another clone/ref, `git clean -x`, forced reset/checkout, stash handling, or a
batch filesystem operation remains possible until direct evidence is found.

The missing MP3s were never tracked by Git; no `CAR0001` audio objects were
found in repository history. Do not claim that `git restore` can recover them.

### 7.5 Suspected data-loss response

After suspected deletion, STOP all further writes and cleanup in that area.
Do not rerun a splitter, deployment, sync, disk repair, or recovery installer
over the original path. Preserve timestamps, logs, and the list of affected
directories. Check backups, other clones, original downloads, and filesystem
snapshots. Any recovered material must first be restored to a separate recovery
directory and compared before it is copied near the originals.

Official references:

- <https://git-scm.com/docs/git-clean>
- <https://git-scm.com/docs/git-reset>
- <https://git-scm.com/docs/git-checkout>
- <https://git-scm.com/docs/git-stash>
