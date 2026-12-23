<div align="center">

<img src="docs/images/icon.png" width="112" alt="">

# PR Review

**A native Mac app that reviews GitHub pull requests with the coding agent you already pay for,<br>and helps you learn from what it finds.**

[![CI](https://github.com/kimhwanhoon/pr-review/actions/workflows/ci.yml/badge.svg)](https://github.com/kimhwanhoon/pr-review/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/kimhwanhoon/pr-review)](https://github.com/kimhwanhoon/pr-review/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
![macOS 26](https://img.shields.io/badge/macOS-26-black)
![SwiftUI](https://img.shields.io/badge/SwiftUI-native-orange)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/review-dark.png">
  <img src="docs/images/review.png" alt="A finished review: two important findings, each with the code it is about">
</picture>

</div>

## Why

Every time someone asked me for a review, I opened a terminal and ran the same command by hand. Doing that in CI would have meant paying for an API on top of the subscription I already had.

So this app does it on my Mac, with the Claude Code or Codex that is already signed in there. Enter a PR number, and a few minutes later the review is on GitHub under my name.

Handing reviews to an AI has a cost too: you stop reading the code. That is why every finding here can be questioned, and why a good answer can become a note that comes back until you know it.

## What it does

<img src="docs/images/demo.gif" alt="Starting a review from the list of requests, watching it run, and reading the result">

- **Reviews in one step.** Pick a request from the list, or enter a number, `owner/repo#12` or a link. The size of the change sets the effort. Several reviews run at once.
- **Follows up.** The next run reads only what changed since the last one, replies to its earlier comments and resolves those that were fixed.
- **Shows you first, if you like.** Reword or leave out anything before it is posted. It can also approve by itself, but only when there is nothing at all to say.
- **Runs beside your work.** ⌘K to go anywhere, a menu bar item, notifications, light and dark, and six languages: English, Korean, Japanese, French, German and Spanish.

<table>
<tr>
<td width="50%"><img src="docs/images/draft.png" alt="A draft with editable findings"><br><b>Before it is posted.</b> Every comment can be edited or left out.</td>
<td width="50%"><img src="docs/images/chat.png" alt="A conversation about one finding"><br><b>Ask about a finding.</b> The agent looks at the code before it answers.</td>
</tr>
<tr>
<td><img src="docs/images/note.png" alt="A study note with the code before and after"><br><b>Keep what you learned.</b> A talk becomes a note, and its question comes back after 1, 3, 7, 21 and 60 days.</td>
<td><img src="docs/images/statistics.png" alt="Reviews per week and averages by effort"><br><b>See what it costs.</b> Time, tokens and how much of your plan is left.</td>
</tr>
</table>

<sub>The pictures show a made-up project.</sub>

## Install

You need a Mac with Apple silicon and macOS 26, and:

| | |
|---|---|
| Apple's command line tools | `xcode-select --install` |
| [GitHub CLI](https://cli.github.com), signed in | `brew install gh && gh auth login` |
| [Claude Code](https://claude.com/claude-code) or [Codex](https://github.com/openai/codex) | signed in, or with an API key |

Then:

```sh
gh release download -R kimhwanhoon/pr-review -p PR-Review.zip -O /tmp/PR-Review.zip --clobber &&
  ditto -x -k /tmp/PR-Review.zip /Applications && open "/Applications/PR Review.app"
```

If something is still missing, the app shows the command for it. Newer versions are offered in the app.

> [!NOTE]
> The app is not notarized by Apple, so macOS may block a copy downloaded in a browser. The command above avoids that. You can also build it yourself.

## Safety

- **The agent only reads.** It runs in its own checkout, without your GitHub token. Only the app's engine writes to GitHub.
- **Reviews are posted as you.** Turn on *Settings > Review > Show me before posting* to see each one first.
- **Your code goes to the AI provider you chose**, under your plan or key. The app has no server and collects nothing. Records, talks and notes stay on your Mac unless you move them to your iCloud Drive in *Settings > Data*. They quote the code they are about.
- **It can be wrong.** Treat it as a first reader, not as the last one.

## Under the hood

A SwiftUI app of about 2,900 lines and a Python engine of about 900, neither with any package to install. The engine starts the agent and speaks JSON lines to the app.

Some problems that were interesting to solve:

- **Reviewing only what is new**, even after the author merged `main`: the engine compares against a synthetic commit, "last review plus that `main`", so nobody else's work shows up as the author's.
- **Putting a comment on the right line** when the agent miscounts: it must quote the line, and the quote wins over the number.
- **Several reviews of one repository at once**, each in its own `git worktree`, held by a file lock that disappears with the process.
- **Stopping at any time** without half a review on GitHub: writing and posting are two separate steps.

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) explains these and the other decisions.

## Build it yourself

```sh
git clone https://github.com/kimhwanhoon/pr-review && cd pr-review
scripts/build.sh          # test, build, and install into /Applications
scripts/build.sh build    # or into another folder
```

There is no Xcode project; the script calls `swiftc`. It also runs the engine's tests and fails if a text has no translation.

```
app/       the SwiftUI app and its translations
engine/    review.py, which does the work, its texts and its tests
scripts/   build, release, translation check, icon
docs/      architecture and pictures
```

## Limits

- github.com only, not GitHub Enterprise Server
- Apple silicon and macOS 26 only
- One person: records can follow you to another Mac through iCloud Drive, but they are not shared with a team

## License

[MIT](LICENSE). Made by [Hwanhoon Kim](https://hwanhoon.kim). Not affiliated with GitHub, Anthropic or OpenAI.
