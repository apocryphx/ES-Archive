#!/usr/bin/env python3
"""Write-safety drill: what a session may call, and what a write leaves behind.

  1. --tools limits one session's tool list and calls, whether it hosts the
     engine or relays to a host, and never limits anyone else's session.
  2. A changed summary is recoverable: replace, append and summary-only updates
     all keep the old one in the revision history.
  3. Writes still save with ESWriteGuard in the path. What the guard does when a
     save fails is covered by ESWriteGuardTests, on the class alone; its two calls
     in MCPToolDispatcher are not exercised with a failing save anywhere: the ways to break a live
     store from outside either crash Core Data or only delay the save.

Runs the MCP binary in an isolated fake HOME, like the other drills.
"""
import json, os, queue, shutil, subprocess, sys, threading, time

APP = sys.argv[1]; FAKE_HOME = sys.argv[2]
shutil.rmtree(FAKE_HOME, ignore_errors=True); os.makedirs(FAKE_HOME)
SOCK = os.path.join(FAKE_HOME, "engine.sock")
DEV_STORE_DIR = os.path.expanduser("~/Library/Application Support/ES Archive MCP/")
# Created by (and only by) unsigned test hosts like this one; start from empty.
shutil.rmtree(DEV_STORE_DIR, ignore_errors=True)
env = dict(os.environ, HOME=FAKE_HOME, UDS_SOCKET_PATH=SOCK)
env.pop("CFFIXED_USER_HOME", None)

class Proc:
    def __init__(self, name, *extra):
        self.name = name
        self.p = subprocess.Popen(
            [APP, "--author", name, *extra, "-ESActivationMode", "0", "-ESShowMainWindowAtLaunch", "NO"],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env, bufsize=0)
        self.out = queue.Queue(); self.err = []; self.nid = 0
        threading.Thread(target=self._pump_out, daemon=True).start()
        threading.Thread(target=self._pump_err, daemon=True).start()
    def _pump_out(self):
        for line in iter(self.p.stdout.readline, b""):
            self.out.put(line.decode("utf-8", "replace"))
    def _pump_err(self):
        for line in iter(self.p.stderr.readline, b""):
            self.err.append(line.decode("utf-8", "replace").rstrip())
    def send(self, obj):
        self.p.stdin.write((json.dumps(obj) + "\n").encode()); self.p.stdin.flush()
    def call(self, method, params=None, timeout=60):
        self.nid += 1; rid = self.nid
        self.send({"jsonrpc": "2.0", "id": rid, "method": method, "params": params or {}})
        deadline = time.time() + timeout
        while time.time() < deadline:
            try: line = self.out.get(timeout=max(0.1, deadline - time.time()))
            except queue.Empty: break
            try: msg = json.loads(line)
            except Exception: continue
            if msg.get("id") == rid: return msg
        return None
    def tool(self, tool_name, **arguments):
        r = self.call("tools/call", {"name": tool_name, "arguments": arguments})
        text = ((r or {}).get("result", {}).get("content") or [{}])[0].get("text", "{}")
        try: return json.loads(text)
        except Exception: return {"_raw": text, "_rpc": r}
    def init(self):
        r = self.call("initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                                     "clientInfo": {"name": "e2e", "version": "0"}})
        self.send({"jsonrpc": "2.0", "method": "notifications/initialized"})
        return r
    def has(self, needle): return any(needle in s for s in self.err)
    def wait_for(self, needle, timeout):
        deadline = time.time() + timeout
        while time.time() < deadline:
            if self.has(needle): return True
            time.sleep(0.05)
        return False
    def kill(self):
        try: self.p.kill()
        except Exception: pass

results = []
def ok(cond, name):
    results.append(bool(cond)); print(("  ✓ " if cond else "  ✗ ") + name, flush=True)


def error(proc, tool, **arguments):
    """The JSON-RPC error message of a refused or failed call, else ''."""
    r = proc.call("tools/call", {"name": tool, "arguments": arguments}) or {}
    return (r.get("error") or {}).get("message", "")
def names(proc): return sorted(t["name"] for t in proc.call("tools/list")["result"]["tools"])

A = B = C = D = None
try:
    print("[phase 1] tool limit on a relay")
    A = Proc("A"); ok(A.init() is not None, "A: initialize")
    ok(A.wait_for("serving locally", 30), "A: hosts")
    lsof = subprocess.run(["lsof", "-Fn", "-p", str(A.p.pid)], capture_output=True, text=True).stdout
    stores = [l[1:] for l in lsof.splitlines() if l.startswith("n") and l.endswith(".sqlite")]
    if not stores or any(not f.startswith((FAKE_HOME, DEV_STORE_DIR)) or "/Containers/" in f for f in stores):
        raise SystemExit("ABORT: host store is not isolated: %r" % stores)
    ok(True, "A: Core Data store isolated")
    WRITE = ["archive_link", "archive_store", "archive_update"]
    B = Proc("A", "--tools", "archive_store, archive_update,archive_link,archive_typo")
    B.init(); ok(B.wait_for("relay — headless", 20), "B: relays to A")
    ok(names(B) == WRITE, "B: lists exactly its three tools")
    ok(B.has("archive_typo"), "B: warns about an unknown tool name")
    ok(len(names(A)) == 22, "A: still lists all 22")
    r = B.tool("archive_store", body="Kept\nfirst line", summary="Old summary of the kept entry.")
    ok(r.get("status") == "created", "B: a listed tool works")
    B.tool("archive_store", body="Erase target\nbody", summary="Erase target.")
    ok("not offered" in error(B, "archive_erase", title="Erase target"), "B: an unlisted tool is refused")
    ok(A.tool("archive_read", title="Erase target").get("title") == "Erase target", "the refused erase did not run")

    print("[phase 2] old summaries stay recoverable")
    def history(): return json.dumps(A.tool("archive_revisions", title="Kept"))
    B.tool("archive_update", title="Kept", body="second line", append=True)
    ok(A.tool("archive_revisions", title="Kept").get("revisions") == [], "plain append makes no revision")
    r = B.tool("archive_update", title="Kept", body="third line", append=True, summary="Summary two.")
    ok(r.get("status") == "updated" and "Old summary of the kept entry." in history(), "append with a new summary keeps the old one")
    B.tool("archive_update", title="Kept", summary="Summary three.")
    ok("Summary two." in history(), "summary-only update keeps the old one")
    B.tool("archive_update", title="Kept", body="Kept\nrewritten", summary="Summary four.")
    ok("Summary three." in history(), "replace keeps the old one")
    B.tool("archive_update", title="Kept", body="again", append=True, summary="Summary four.")
    ok(len(A.tool("archive_revisions", title="Kept")["revisions"]) == 3, "append repeating the same summary makes no revision")
    d = json.dumps(A.tool("archive_revisions", title="Kept", format="delta"), ensure_ascii=False)
    ok("Summary two." in d and "Summary three." in d and "summary:" in d, "delta view shows the summary change")
    time.sleep(2)   # the new summary's vector is encoded in the background
    found = json.dumps(A.tool("archive_search", query="Summary of the kept entry", limit=10, min_score=0))
    ok(found.count('"Kept"') == 1 and "Summary four." in found, "search finds the entry once, by its current summary")

    print("[phase 3] every kind of write still saves")
    read = lambda: json.dumps(A.tool("archive_read", title="Kept"))
    A.tool("archive_tags", mode="create", name="drilltag", kind="thing")
    ok(A.tool("archive_comment", title="Kept", op="add", note="real note").get("status") == "noted" and "real note" in read(), "comment")
    A.tool("archive_cli", expression='grep "rewritten" | tag drilltag')
    ok("Kept" in json.dumps(A.tool("archive_tagged", tag="drilltag")), "pipeline tag")
    ok(B.tool("archive_update", title="Kept", body="good 5", append=True).get("status") == "updated" and "good 5" in read(), "append")
    ok(A.tool("archive_reference", op="add", title="Kept", type="url", handle="https://example.com/ref").get("status") == "added" and "example.com/ref" in read(), "reference")
    A.tool("archive_untag", title="Kept", tags=["drilltag"])
    ok("Kept" not in json.dumps(A.tool("archive_tagged", tag="drilltag")), "untag")
    A.tool("archive_tag", title="Kept", tags=["drilltag"])
    ok("Kept" in json.dumps(A.tool("archive_tagged", tag="drilltag")), "tag")
    B.tool("archive_link", sourceTitle="Kept", targetTitle="Erase target", edge="extends")
    ok("extends" in json.dumps(A.tool("archive_links", title="Kept")), "link")
    A.tool("archive_unlink", sourceTitle="Kept", targetTitle="Erase target")
    ok("extends" not in json.dumps(A.tool("archive_links", title="Kept")), "unlink")
    A.tool("archive_store", body="Bare\nbody"); A.tool("archive_update", title="Bare", summary="First summary.")
    ok("First summary." in json.dumps(A.tool("archive_revisions", title="Bare", format="delta")), "delta shows a first summary")
    ok(A.tool("archive_erase", title="Bare").get("status") and A.tool("archive_read", title="Bare").get("status") == "not_found", "erase")
    ok(error(A, "archive_erase"), "a tool's own error is still an error")

    print("[phase 4] the limit survives becoming the host")
    A.kill()
    ok(B.wait_for("this session now hosts", 30), "B: takes over as host")
    ok(names(B) == WRITE, "B: still lists exactly its three tools")
    ok("not offered" in error(B, "archive_erase", title="Erase target"), "B: still refuses an unlisted tool")
    D = Proc("A", "--tools=archive_read"); D.init(); D.wait_for("relay — headless", 20)
    ok(names(D) == ["archive_read"], "D: --tools=… works too")
    C = Proc("A"); C.init(); C.wait_for("relay — headless", 20)
    ok(len(names(C)) == 22, "C: a peer of a limited host lists all 22")
    ok("good 5" in json.dumps(C.tool("archive_read", title="Kept")), "C: and reads the saved text")
finally:
    for p in (A, B, C, D):
        if p: p.kill()
print(f"\n{sum(results)}/{len(results)} passed")
sys.exit(0 if results and all(results) else 1)
