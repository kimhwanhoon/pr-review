import json, re, tempfile, threading, time, unittest
from pathlib import Path
from unittest import mock
import review as r


def finding(**k):
    return {"path": "a.ts", "line": 1, "code": "", "severity": "important", "body": "b", "failure_scenario": "", "duplicate_of": "", **k}


class Texts(unittest.TestCase):
    def test_every_language_has_every_text(self):
        source, languages = Path(r.__file__).read_text(), set(r.LANGUAGES) - {"en"}
        self.assertEqual(set(re.findall(r'\btr\("(.*?)"', source)) - set(r.TEXTS["messages"]), set())
        for text, translated in r.TEXTS["messages"].items():
            self.assertIn(f'"{text}"', source)
            self.assertEqual({k: v.count("{}") for k, v in translated.items()}, dict.fromkeys(languages, text.count("{}")), text)
        shape = lambda language: {k: v.count("{}") for k, v in r.TEXTS["posted"][language].items()}
        for language in languages:
            self.assertEqual(shape(language), shape("en"), language)
            for k in ("important", "pre_existing"):  # what is posted can be read back in every language
                posted = {"comments": {"nodes": [{"body": f"{r.MARK}\n**{r.TEXTS['posted'][language][k]}**{r.TEXTS['posted'][language]['near'].format(3)} — why"}]}}
                self.assertEqual(r.problem_of(posted), "why", language)


class Placement(unittest.TestCase):
    def test_hunks(self):
        d = ("--- a/a.ts\n+++ b/a.ts\n@@ -1,3 +1,4 @@ x\n a\n+++ b/fake\n@@ -9 +10 @@\n+z\n"
             "--- a/gone\n+++ /dev/null\n@@ -1,2 +0,0 @@\n-a\n--- a/s p.ts\t\n+++ b/s p.ts\t\n@@ -5,2 +5,0 @@\n-a\n@@ -9,1 +7,2 @@\n+a\n")
        self.assertEqual(r.parse_hunks(d), {"a.ts": [(1, 4), (10, 10)], "s p.ts": [(7, 8)]})

    def test_locate(self):
        hunks = {"a.ts": [(3, 5), (20, 22)]}
        lines = ["x"] * 30
        lines[3] = "  boom()"
        self.assertEqual(r.locate(finding(line=9, code="boom()"), lines, hunks), (4, 4))   # quoted code wins
        self.assertEqual(r.locate(finding(line=18, code="gone"), lines, hunks), (18, 20))  # nearest commentable line
        self.assertEqual(r.locate(finding(path="b.ts"), [], hunks), (1, None))

    def test_build(self):
        found = [finding(line=3), finding(severity="nit"), finding(path="other.ts"), finding(duplicate_of="T1"), finding(duplicate_of="made-up", line=4)]
        kept = r.place(found, {"T1"}, {"a.ts": [(3, 5)]}, lambda p: [])
        self.assertEqual([(k["path"], k["line"], k["spot"]) for k in kept], [("a.ts", 3, 3), ("a.ts", 1, 3), ("other.ts", 1, None), ("a.ts", 4, 4)])
        rev = r.build_review({"sha": "f" * 40, "header": "H", "summary": "s @bob `@types/x`"}, kept)
        self.assertEqual([c["line"] for c in rev["comments"]], [3, 4])
        self.assertIn("@\u200bbob `@types/x`", rev["body"])
        self.assertIn("`other.ts:1` — **important** — b", rev["body"])

    def test_excerpt(self):
        kept = r.place([finding(line=1), finding(line=5), finding(line=99)], set(), {}, lambda p: list("abcdef"))
        self.assertEqual([(k["first"], "".join(k["code"])) for k in kept], [(1, "abc"), (2, "bcdef"), (96, "")])


class Post(unittest.TestCase):
    def post(self, *findings, threads=(), reviewed=None, approve=True, mine=False, head="f" * 40):
        """What goes to GitHub, and the record that comes out."""
        placed = [{**finding(), "spot": 1, "first": 1, "code": [], **f} for f in findings]
        draft = {"id": "1", "repo": "o/r", "pr": 7, "sha": "f" * 40, "header": "H", "summary": "S", "mine": mine, "findings": placed,
                 "threads": [{"id": i, "verdict": v, "reply": "because", **k} for i, v, k in threads]}
        on_github = [{"id": i, "comments": {"nodes": [{"databaseId": 1, "body": k.get("last", "x")}]}} for i, _, k in threads] + [{"id": "of someone's later review"}]
        sent = []
        def api(env, method, path, payload):
            sent.append(payload.get("event") or payload.get("body", "").split("\n")[-1] or "resolve")
            return {"html_url": "u"}
        with mock.patch.multiple(r, github_env=mock.Mock(), me=mock.Mock(return_value="me"), no_stopping=mock.Mock(), api=api,
                                 get_pr=mock.Mock(return_value={"html_url": "p", "head": {"sha": head}}), open_threads=mock.Mock(return_value=on_github),
                                 last_reviewed=mock.Mock(return_value=reviewed)), \
             mock.patch.dict(r.SETTINGS, approve=approve), mock.patch.object(r, "emit") as emit:
            try:
                r.post(draft)
            except r.Stop:
                sent.append("trouble")
        return sent, next(c.kwargs["review"] for c in emit.call_args_list if c.args[0] == "review")

    def test_approves_only_when_there_is_nothing_to_say(self):
        fixed, still = ("A", "fixed", {}), ("B", "still_open", {})
        self.assertEqual(self.post(threads=[fixed])[0], ["COMMENT", "Fixed: because", "resolve", "APPROVE"])
        self.assertEqual(self.post(approve=False)[0], ["COMMENT"])
        self.assertEqual(self.post(mine=True)[0], ["COMMENT"])
        self.assertEqual(self.post({"severity": "nit"})[0], ["COMMENT"])
        self.assertEqual(self.post(threads=[still])[0], ["COMMENT", "Still open: because"])
        sent, record = self.post(head="0" * 40)  # someone pushed while it was being reviewed
        self.assertEqual((sent, record["approved"], record["canApprove"]), (["COMMENT", "trouble"], False, True))

    def test_what_the_user_took_out_stays_out(self):
        sent, record = self.post({"off": True}, {"severity": "nit"}, threads=[("A", "fixed", {"off": True})])
        self.assertEqual(sent, ["COMMENT"])
        self.assertEqual(([f["severity"] for f in record["findings"]], record["threads"][0]["verdict"], record["canApprove"]), (["nit"], "still_open", False))

    def test_a_draft_comes_back_from_the_app_without_its_nulls(self):
        far = finding(body="far away")  # as `run` returns it for a line outside the diff, but without "spot": null
        review = r.build_review({"sha": "s", "header": "H", "summary": "S"}, [far])
        self.assertEqual(review["comments"], [])
        self.assertIn("far away", review["body"])

    def test_not_posted_twice(self):
        self.assertEqual(self.post({}, reviewed="f" * 40)[0], [])
        same, other = f"{r.MARK}\nStill open: because", f"{r.MARK}\nStill open: before"
        self.assertEqual(self.post(threads=[("A", "still_open", {"last": same})])[0], ["COMMENT"])
        self.assertEqual(self.post(threads=[("A", "still_open", {"last": other})])[0], ["COMMENT", "Still open: because"])  # the user ticked it

    def test_already_said(self):
        thread = lambda body: {"comments": {"nodes": [{"body": f"{r.MARK}\n**nit** — x"}, {"body": body}]}}
        self.assertTrue(r.said(thread(f"{r.MARK}\nStill open: x"), "still_open"))
        self.assertFalse(r.said(thread("I fixed it"), "still_open"))  # someone answered since
        self.assertFalse(r.said(thread(f"{r.MARK}\nStill open: x"), "disputed"))
        sent, record = self.post(threads=[("A", "still_open", {"off": True})])
        self.assertEqual((sent, record["threads"][0]["reply"]), (["COMMENT"], "because"))  # not posted, but kept to read


class AnyMac(unittest.TestCase):
    def calls(self, owner, command, *answer):
        """The gh calls a command makes, and what it hands to the app."""
        with mock.patch.dict(r.SETTINGS, owner=owner), mock.patch.object(r, "github_env"), mock.patch.object(r, "emit") as emit, \
             mock.patch.object(r, "sh", return_value=mock.Mock(stdout=answer[0])) as sh:
            command(*answer[1:])
        return " ".join(sh.call_args.args[0]), emit.call_args.kwargs

    def test_everywhere_or_one_owner(self):
        call, out = self.calls("", r.repos, '["b/x",false]\n["a/x",true]\n')
        self.assertEqual(out["repos"], [{"name": "a/x", "writable": True}, {"name": "b/x", "writable": False}])
        call, out = self.calls("a", r.repos, '[{"nameWithOwner": "a/x", "viewerPermission": "READ"}]')
        self.assertEqual((out["repos"], "repo list a" in call), ([{"name": "a/x", "writable": False}], True))
        empty = '{"data": {"search": {"nodes": []}}}'
        self.assertNotIn("user:", self.calls("", r.inbox, empty, [])[0])
        self.assertIn(" user:a", self.calls("a", r.inbox, empty, [])[0])

    def test_finds_programs_where_the_shell_does(self):
        with tempfile.TemporaryDirectory() as d:
            shell = Path(d, "shell")
            shell.write_text(f"#!/bin/sh\necho welcome\necho PATH={d}/bin:/bin\n")
            shell.chmod(0o755)
            for found, ends in ((None, f"{d}/bin:/bin"), ("/usr/bin/x", "/sbin")):
                r.search_path.cache_clear()
                with mock.patch.object(r.shutil, "which", return_value=found), mock.patch.object(r.pwd, "getpwuid", return_value=mock.Mock(pw_shell=str(shell))):
                    self.assertTrue(r.search_path().endswith(ends))
        r.search_path.cache_clear()

    def test_missing_program(self):
        with self.assertRaisesRegex(r.Stop, "nosuch"):
            r.sh(["nosuch"], {"PATH": "/bin"})


class Limits(unittest.TestCase):
    def test_claude(self):
        text = ("Current session: 18% used · 1h 12m of 5h · resets Dec 22 at 7:40pm (Europe/Paris)\nCurrent week (all models): 28% used · day 4 of 7 · resets Jan 2 at 8am (X)\n"
                "Current week (Fable): 20% used\nLast 24h · 9% used")
        rows = r.claude_limits(text, r.datetime.datetime(2026, 12, 22, 15))
        self.assertEqual([(x["window"], x["used"], (x["resets"] or "")[:7]) for x in rows], [("session", 18, "2026-12"), ("week", 28, "2027-01"), ("Fable", 20, "")])

    def test_codex(self):
        event = {"payload": {"rate_limits": {"primary": {"used_percent": 34.4, "window_minutes": 300, "resets_at": 50}, "secondary": {"used_percent": 51.0, "window_minutes": 10080, "resets_at": 200}}}}
        self.assertEqual([(x["window"], x["used"]) for x in r.codex_limits(event, 100)], [("week", 51)])

    def test_versions(self):
        self.assertTrue(r.number("2.10") > r.number("2.9.1") > r.number("2.9"))
        self.assertFalse(r.number("") > r.number("2.0"))


class Looks(unittest.TestCase):
    def test_looked_at(self):
        files = ["src/a/index.ts", "src/b/index.ts", "src/use-chat.tsx"]
        self.assertEqual(r.looked_at({"command": "git show abc:src/a/index.ts | head"}, files), ["src/a/index.ts"])
        self.assertEqual(r.looked_at({"pattern": "x", "path": "/repo/src/use-chat.tsx"}, files), ["src/use-chat.tsx"])
        self.assertEqual(r.looked_at({"command": "grep -n x index.ts use-chat.tsx"}, files), ["src/use-chat.tsx"])  # index.ts: which one?
        self.assertEqual(r.looked_at({"command": "cat my-use-chat.tsx"}, files), [])

    def test_follow_reviewer(self):
        call = json.dumps({"type": "assistant", "message": {"content": [{"type": "tool_use", "name": "Read", "input": {"file_path": "/w/a.ts"}}]}})
        with tempfile.TemporaryDirectory() as d, mock.patch.object(Path, "home", return_value=Path(d)), mock.patch.object(r, "emit") as emit:
            log = Path(d, ".claude/projects/x/S/subagents/agent.jsonl")
            log.parent.mkdir(parents=True)
            finished = threading.Event()
            log.write_text(call + "\nnot json\n" + call[:20])  # the last line is still being written
            follower = threading.Thread(target=r.follow_reviewer, args=("S", "/w", ["a.ts"], finished))
            follower.start()
            time.sleep(0.8)
            with open(log, "a") as f:
                f.write(call[20:] + "\n")
            finished.set()
            follower.join()
            self.assertEqual(emit.call_args_list, [mock.call("look", paths=["a.ts"], what="a.ts")] * 2)

    def test_problem_of(self):
        body = f"{r.MARK}\n**pre-existing** (about line 3, which this PR does not change) — It leaks.\n\n<details><summary>x</summary>y</details>"
        self.assertEqual(r.problem_of({"comments": {"nodes": [{"body": body}]}}), "It leaks.")


class History(unittest.TestCase):
    def test_judge(self):
        fixed = {"id": "T1", "verdict": "fixed", "reply": "ok"}
        self.assertEqual([v["verdict"] for _, v in r.judge([{"id": "T1"}, {"id": "T2"}], [fixed])], ["fixed", "still_open"])


class Talk(unittest.TestCase):
    req = {"repo": "o/r", "pr": 1, "sha": "b" * 40, "seen": "a" * 40, "base": "c" * 40, "title": "T", "about": "the finding",
           "messages": [{"by": "me", "text": "earlier words"}], "session": "S"}

    def talk(self, *answers, **changes):
        with mock.patch.object(r, "github_env"), mock.patch.object(r, "clone"), \
             mock.patch.object(r, "sh", return_value=mock.Mock(returncode=0)), mock.patch.object(r, "agent", side_effect=answers) as agent:
            r.talk({**self.req, **changes}, "why?")
        return [("session" in c.kwargs, c.args[2]) for c in agent.call_args_list]

    def test_session_goes_on(self):
        (resumed, prompt), = self.talk({})
        self.assertTrue(resumed and "b" * 40 in prompt and "earlier words" not in prompt)  # told about the new commit, nothing repeated
        self.assertEqual(self.talk({}, seen="b" * 40), [(True, "why?")])

    def test_lost_session_starts_over_from_the_words(self):
        _, (resumed, prompt) = self.talk(r.Lost(), {})
        self.assertFalse(resumed)
        self.assertTrue("earlier words" in prompt and "the finding" in prompt and prompt.endswith("why?"))
        with self.assertRaises(r.Stop):
            self.talk(r.Stop("not logged in"), {})


class Agents(unittest.TestCase):
    def codex(self, *events, noise=(), **k):
        def play(cmd, cwd, minutes, prompt, heard):
            heard.extend(noise)
            return iter(events)
        with mock.patch.object(r, "events", play), mock.patch.object(r, "emit") as emit:
            out = r.codex("/w", 1, "p", "s", "low", k.get("session"), k.get("schema"), ["src/a.ts"], False, False)
        return out, emit.call_args_list

    def test_codex(self):
        run = {"type": "item.started", "item": {"type": "command_execution", "command": "/bin/zsh -lc 'git show abc:src/a.ts'"}}
        say = lambda t: {"type": "item.completed", "item": {"type": "agent_message", "text": t}}
        out, looks = self.codex({"type": "thread.started", "thread_id": "T"}, run, say("looking"), say('{"a": 1}'), schema={})
        self.assertEqual((out["text"], out["session"]), ('{"a": 1}', "T"))
        self.assertEqual(looks, [mock.call("look", paths=["src/a.ts"], what="git show abc:src/a.ts")])
        self.assertEqual(self.codex(say('{"a": 1}'), session="T", schema=r.NOTE)[0]["data"], {"a": 1})
        with self.assertRaisesRegex(r.Stop, "bad key"):
            self.codex(say("half"), {"type": "turn.failed", "error": {"message": "bad key"}})
        with self.assertRaises(r.Lost):
            self.codex(noise=["no rollout found for thread id T", "exit 1"], session="T")

    def test_a_talk_with_the_other_agent_starts_over(self):
        with self.assertRaises(r.Lost):
            r.agent("/w", 1, "p", system="", effort="low", session="codex:T")


class Size(unittest.TestCase):
    def test_count_and_level(self):
        self.assertEqual([f for f in ("yarn.lock", "a/Cargo.lock", "bun.lockb", "go.sum", "deadlock.py", "lock.ts", "go.summary") if not r.NOT_COUNTED.search(f)],
                         ["deadlock.py", "lock.ts", "go.summary"])
        self.assertEqual(r.count_lines("10\t5\ta.ts\n900\t0\tpnpm-lock.yaml\n-\t-\tx.png\n"), [("a.ts", 15), ("pnpm-lock.yaml", 0), ("x.png", 0)])
        self.assertEqual([r.pick_level(n)[0] for n in (0, 149, 150, 499, 500, 1499, 1500, 99999)],
                         ["low", "low", "medium", "medium", "high", "high", "xhigh", "xhigh"])


class Range(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(); self.addCleanup(self.tmp.cleanup)
        self.env = {**r.base_env(), **{f"GIT_{a}_{b}": "t" for a in ("AUTHOR", "COMMITTER") for b in ("NAME", "EMAIL")}}
        self.git("init", "-q", "-b", "dev")
        self.commit("base.ts", "1\n"); self.git("checkout", "-q", "-b", "pr")
        self.first = self.commit("mine.ts", "1\n")

    def git(self, *a, ok=(0,)): return r.sh(["git", *a], self.env, self.tmp.name, ok=ok)

    def commit(self, path, text):
        Path(self.tmp.name, path).write_text(text)
        self.git("add", "-A"); self.git("commit", "-qm", path)
        return self.git("rev-parse", "HEAD").stdout.strip()

    def pick(self, head, reviewed):
        self.git("update-ref", "refs/remotes/origin/dev", "dev")
        start, mode = r.pick_range(self.git, "dev", head, reviewed)
        return mode, self.git("diff", "--name-only", start, head).stdout.split()

    def test_full_incremental_unchanged(self):
        second = self.commit("more.ts", "1\n")
        self.assertEqual(self.pick(second, None), ("full", ["mine.ts", "more.ts"]))
        self.assertEqual(self.pick(second, self.first), ("incremental", ["more.ts"]))
        self.assertEqual(self.pick(second, second), ("unchanged", []))

    def test_base_merged_in_and_base_moved_on(self):
        self.git("checkout", "-q", "dev"); self.commit("theirs.ts", "1\n")
        self.git("checkout", "-q", "pr"); self.git("merge", "-q", "--no-edit", "dev")
        head = self.commit("more.ts", "1\n")
        self.git("checkout", "-q", "dev"); self.commit("later.ts", "1\n")
        self.assertEqual(self.pick(head, self.first), ("incremental", ["more.ts"]))

    def test_a_folder_for_every_review_at_the_same_time(self):
        second = self.commit("more.ts", "1\n")
        with tempfile.TemporaryDirectory() as cache, mock.patch.object(r, "CACHE", Path(cache)):
            self.git("clone", "-q", "--no-checkout", self.tmp.name, f"{cache}/o/r")
            one, base, mine = r.checkout(self.env, "o/r", "dev", self.first)
            two, _, theirs = r.checkout(self.env, "o/r", "dev", second)
            here = lambda d: sorted(p.name for p in d.iterdir() if p.name != ".git")
            self.assertEqual((here(one), here(two)), (["base.ts", "mine.ts"], ["base.ts", "mine.ts", "more.ts"]))
            self.assertEqual(base, self.git("rev-parse", "dev").stdout.strip())
            mine.close()
            again, _, last = r.checkout(self.env, "o/r", "dev", second)  # the first one is through
            self.assertEqual((again, len(here(again))), (one, 3))
            theirs.close(); last.close()

    def test_rewritten(self):
        self.git("commit", "-q", "--amend", "-m", "amended")
        head = self.git("rev-parse", "HEAD").stdout.strip()
        self.assertEqual(self.pick(head, self.first), ("rewritten", ["mine.ts"]))
        self.assertEqual(self.pick(head, "0" * 40)[0], "rewritten")  # commit we no longer have


if __name__ == "__main__":
    unittest.main()
