# How it works

Two programs, one direction of trust. The Mac app shows, stores and schedules. The engine, one Python file and its texts, without dependencies, talks to GitHub and to the coding agent. The agent only reads.

```mermaid
flowchart LR
  subgraph Mac
    App["SwiftUI app<br/>queue, drafts, records"]
    Engine["engine/review.py<br/>one process per task"]
    Agent["Claude Code or Codex<br/>read-only, no GitHub token"]
    Clone[("clone and<br/>git worktrees")]
    Disk[("records<br/>one JSON file each")]
  end
  GitHub[("GitHub")]
  App -- "arguments, stdin" --> Engine
  Engine -- "one JSON event per line" --> App
  App --> Disk
  Engine -- "prompt" --> Agent
  Agent -- "findings" --> Engine
  Agent -. "reads" .-> Clone
  Engine -- "fetch" --> Clone
  Engine -- "gh: read, post, resolve, approve" --> GitHub
```

## A review, step by step

1. **Fetch.** The engine keeps one full clone per repository in `~/Library/Caches` and checks out the PR's head.
2. **Pick the range.** It looks for its last review on the PR and decides what is new (below).
3. **Review.** The number of changed lines sets the effort. Lockfiles, snapshots and generated files do not count.
4. **Digest.** The same agent session returns the findings as JSON that must match a schema. It also judges every open thread of earlier reviews: fixed, still open or disputed.
5. **Place.** Each finding is matched to a line GitHub accepts a comment on.
6. **Draft.** `run` ends here and has posted nothing. The app posts the draft, or shows it first if you asked for that.
7. **Post.** `post` sends one review, replies to the earlier threads and resolves the fixed ones.

Splitting `run` from `post` is what makes stopping safe: until the last step there is nothing on GitHub to undo.

## Decisions worth explaining

### Only what changed since the last review

Each posted review carries the commit it covered in a hidden HTML comment. GitHub itself is the memory, so it works from another Mac and survives a lost database.

The simple case is `last..head`. It breaks when the author merges `main` into the branch, because everybody else's work would show up as theirs. The engine then builds the tree "last review plus that `main`" with `git merge-tree`, wraps it in a commit that is never pushed, and compares against that. If the history was rewritten, it reviews the whole PR again and says so.

Tests: `Range` in [`test_review.py`](../engine/test_review.py).

### The quoted line wins over the line number

The line number an agent reports can be off by a few. Every finding must include the exact text of the line. The engine searches for that text, takes the match nearest to the reported number, and only falls back to the number when there is none. Findings in lines GitHub does not accept comments on go to the nearest line that it does, or to the body of the review.

### The agent cannot write

A pull request is untrusted input, and it may contain text addressed to the agent.

- Claude Code runs with `--restricted` and four tools: Read, Grep, Glob and Bash. Bash is there for `git log` and the like; a command that writes, uses the network or leaves the checkout needs an approval, and nobody is there to give it.
- Codex runs in its read-only sandbox.
- The agent's environment is built from scratch and never contains the GitHub token.
- Repositories are cloned with `core.symlinks=false`, so a PR cannot plant a link that leads out of the checkout.
- What the agent returns is data. Every write to GitHub is made by the engine, and `@names` are defused so that a review does not notify strangers.

This lowers the risk but does not remove it: a review can still be wrong, or be talked into missing something.

### Several reviews at once

Two reviews of one repository cannot share a checkout. The first one uses the clone, the others get a `git worktree` next to it. A folder belongs to whoever holds its file lock, and the system releases the lock when that process ends, even if it crashes. Nothing has to be cleaned up.

### It posts as the account you chose

`gh` has one active account at a time, and switching it in a terminal must not change who a review comes from. The engine asks `gh` for the token of the chosen account and passes it to its own calls only.

### Records behind three functions

Everything the app keeps goes through `Storage` in [`Store.swift`](../app/Store.swift): `all`, `put` and `remove`, one JSON document per id. Today that is a folder, on this Mac or in iCloud Drive. A database would replace one type.

CloudKit needs a paid developer account, so iCloud is used as what it also is: a folder that syncs. Moving there copies everything first and only then puts the old folder in the Trash. Moving back leaves the copy in iCloud, because another Mac may be using it. If a record exists on both sides, the newer one stays.

### Six languages, checked by the build

Korean is the source language and the key. [`strings.py`](../scripts/strings.py) asks the Swift compiler for every text the app looks up, and the build fails if one is missing in any language, if a translation is unused, or if placeholders differ. The engine's messages and the few words it adds to a review are in [`texts.json`](../engine/texts.json), and its tests check the same.

## The engine's protocol

The app starts the engine once per task and reads JSON events from its output. A failure ends with an `error` event whose text is meant for the user.

| Command | What it does | Main events |
|---|---|---|
| `run <repo> <pr>` | write a draft, post nothing | `stage`, `files`, `look`, `draft` |
| `post` | post the draft given on stdin | `review` |
| `approve <repo> <pr> <sha>` | approve if `<sha>` is still the head | |
| `inbox`, `repos` | review requests, repositories | `inbox`, `repos` |
| `ask`, `note` | talk about a finding, turn the talk into a note | `text`, `answer`, `note` |
| `check`, `test`, `limits` | installed tools, a test question, plan usage | `check`, `limits` |
| `logout <gh\|claude\|codex> [account]` | sign out of a tool on this Mac | |
| `update`, `install` | find and install a newer release | `update` |

You can use it without the app. This prints a draft and posts nothing:

```sh
python3 engine/review.py run owner/repo 123
```
