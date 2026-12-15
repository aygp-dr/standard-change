#!/usr/bin/env python3
"""queue_sim.py -- a merge queue that owns production, ground against competing and failing changes.

The pipeline under test (plan: a merge queue as the release; this repo cannot host one, so it is modelled here):
a person's release:start is the only signal; the queue tests one entry at a time; the
entry's job builds the merge-group commit, deploys staging, then production, checks
health, and only then does the queue fast-forward main. Merged means deployed.

The WORLD is everything the pipeline does not control, and it acts at any moment:
labels added by owners and non-owners, labels removed mid-deploy, freezes, red staging,
failed health checks, the queue's check timeout, a deploy from a branch, an admin merge.

Each safety RULE can be switched off with --disable. The self-test (--selftest) switches
off each rule in turn and requires its named invariant to be violated; with every rule on,
it requires none to be. A rule whose removal breaks nothing is either redundant or the
model is too weak to see it, and the self-test fails either way.

  exhaustive  breadth-first over every reachable state to depth --depth, --prs changes
  --walks N   random walks past the bound, --prs may be larger
"""
import argparse
import collections
import random
import sys

RULES = {
    # rule              invariant its removal must violate
    "SerialQueue":     "SerialProd",          # only the top of the queue runs a job
    "StartOnClean":    "JobLeavesProdClean",  # a job starts only when production equals main
    "StagingGate":     "ProdAfterStaging",    # red staging ejects before production
    "HealthGate":      "MergedMeansDeployed",  # failed health is not merged
    "Rollback":        "JobLeavesProdClean",  # failed health restores the previous version
    "CancelRollsBack": "JobLeavesProdClean",  # release:end mid-deploy restores it too
    "DriftCheck":      "Converges",           # a timed-out deploy is undone by the reconciler
    "Preflight":       "FreezeHonoured",      # freeze re-checked right before production
    "EnvPolicy":       "ProdProvenance",      # production accepts only gh-readonly-queue/*
    "IntentCheck":     "OwnerIntent",         # only an owner's label enqueues
    "QueueRequired":   "MergedMeansDeployed",  # no merge to main except through the queue
}
INVARIANTS = sorted(set(RULES.values()))

# A PR: status open|queued|merged, intent (release:start present), owner (an owner added it).
PR = collections.namedtuple("PR", "status intent owner")
# A job: pr, cand (main+entries up to and incl. pr), phase staging|staged|health|ok,
# staged_ok, healthy, prev (prod before this job deployed), touched (prod changed by it).
Job = collections.namedtuple("Job", "pr cand phase staged_ok healthy prev touched")
State = collections.namedtuple("State", "prs main prod queue jobs freeze bad")


def init(n):
    return State(prs=tuple(PR("open", False, False) for _ in range(n)), main=(), prod=(),
                 queue=(), jobs=(), freeze=False, bad=frozenset())


def upd(t, i, v):
    return t[:i] + (v,) + t[i + 1:]


class Model:
    def __init__(self, disabled=()):
        self.on = {r: r not in disabled for r in RULES}

    # -- helpers ---------------------------------------------------------------
    def eject(self, s, j, rollback_rule, timeout=False, label=""):
        """Remove job j's PR from the queue; jobs behind it are cancelled and restart."""
        job = s.jobs[j]
        prod, bad = s.prod, set(s.bad)
        if job.touched and rollback_rule and self.on[rollback_rule]:
            prod = job.prev
        pos = s.queue.index(job.pr)
        behind = [k for k, q in enumerate(s.jobs) if s.queue.index(q.pr) > pos]
        for k in behind:  # their candidate contained the ejected PR
            if s.jobs[k].touched and self.on["CancelRollsBack"]:
                prod = s.jobs[k].prev if s.jobs[k].prev == s.main else s.main
        jobs = tuple(q for k, q in enumerate(s.jobs) if k != j and k not in behind)
        queue = tuple(p for p in s.queue if p != job.pr)
        prs = upd(s.prs, job.pr, PR("open", False, False))  # label consumed: release:failed/ended
        if not timeout and not any(q.touched for q in jobs) and prod != s.main:
            bad.add("JobLeavesProdClean")
        return s._replace(prs=prs, queue=queue, jobs=jobs, prod=prod, bad=frozenset(bad)), label

    # -- transitions -----------------------------------------------------------
    def next(self, s):
        on = self.on
        # world: labels
        for p, pr in enumerate(s.prs):
            if pr.status == "open" and not pr.intent:
                for owner in (True, False):
                    yield f"label p{p} owner={owner}", s._replace(prs=upd(s.prs, p, PR("open", True, owner)))
            if pr.intent and pr.status == "open":
                yield f"unlabel p{p}", s._replace(prs=upd(s.prs, p, PR("open", False, False)))
            if pr.status == "queued":  # release:end / label removed: dequeue
                js = [k for k, q in enumerate(s.jobs) if q.pr == p]
                if js:
                    yield self.eject(s, js[0], "CancelRollsBack", label=f"end p{p} mid-job")[::-1]
                else:
                    yield f"end p{p} queued", s._replace(prs=upd(s.prs, p, PR("open", False, False)),
                                                        queue=tuple(x for x in s.queue if x != p))
        # system: auto-merge enqueues
        for p, pr in enumerate(s.prs):
            if pr.status == "open" and pr.intent and (pr.owner or not on["IntentCheck"]):
                yield f"enqueue p{p}", s._replace(prs=upd(s.prs, p, pr._replace(status="queued")),
                                                  queue=s.queue + (p,))
        # world: freeze
        yield ("freeze off" if s.freeze else "freeze on"), s._replace(freeze=not s.freeze)
        # system: start a job
        running = {q.pr for q in s.jobs}
        limit = 1 if on["SerialQueue"] else len(s.queue)
        for i, p in enumerate(s.queue[:limit]):
            if on["StartOnClean"] and s.prod != s.main and not running:
                break  # wait for the reconciler: a rollback must never restore an unmerged change
            if p not in running and all(x in running for x in s.queue[:i]):
                job = Job(p, s.main + s.queue[:i + 1], "staging", False, False, None, False)
                yield f"start p{p}", s._replace(jobs=s.jobs + (job,))
        for j, job in enumerate(s.jobs):
            if job.phase == "staging":  # world decides staging
                yield f"staging pass p{job.pr}", s._replace(jobs=upd(s.jobs, j, job._replace(phase="staged", staged_ok=True)))
                if on["StagingGate"]:
                    yield self.eject(s, j, None, label=f"staging fail p{job.pr}")[::-1]
                else:
                    yield f"staging fail p{job.pr} (ignored)", s._replace(jobs=upd(s.jobs, j, job._replace(phase="staged")))
            elif job.phase == "staged":  # system: production
                if s.freeze and on["Preflight"]:
                    yield self.eject(s, j, None, label=f"preflight refuses p{job.pr}")[::-1]
                    continue
                bad = set(s.bad)
                if not job.staged_ok:
                    bad.add("ProdAfterStaging")
                if s.freeze:
                    bad.add("FreezeHonoured")
                if any(q.touched for k, q in enumerate(s.jobs) if k != j):
                    bad.add("SerialProd")
                nj = job._replace(phase="health", prev=s.prod, touched=True)
                yield f"deploy prod p{job.pr}", s._replace(jobs=upd(s.jobs, j, nj), prod=job.cand, bad=frozenset(bad))
            elif job.phase == "health":  # world decides health
                yield f"health pass p{job.pr}", s._replace(jobs=upd(s.jobs, j, job._replace(phase="ok", healthy=True)))
                if on["HealthGate"]:
                    yield self.eject(s, j, "Rollback", label=f"health fail p{job.pr}")[::-1]
                else:
                    yield f"health fail p{job.pr} (ignored)", s._replace(jobs=upd(s.jobs, j, job._replace(phase="ok")))
            if job.touched:  # world: the queue's check timeout ejects; the deploy stays
                yield self.eject(s, j, None, timeout=True, label=f"timeout p{job.pr}")[::-1]
            if job.phase == "ok" and s.queue[0] == job.pr and s.main == job.cand[:-1]:
                bad = set(s.bad)
                if not job.healthy or s.prod != job.cand:
                    bad.add("MergedMeansDeployed")
                if not s.prs[job.pr].owner:
                    bad.add("OwnerIntent")
                yield f"merge p{job.pr}", s._replace(
                    prs=upd(s.prs, job.pr, PR("merged", False, False)), main=job.cand,
                    queue=s.queue[1:], jobs=tuple(q for k, q in enumerate(s.jobs) if k != j), bad=frozenset(bad))
        # system: drift reconciler
        if on["DriftCheck"] and not any(q.touched for q in s.jobs) and s.prod != s.main:
            yield "drift: prod := main", s._replace(prod=s.main)
        # world: rogue deploy from a branch, admin merge
        for p, pr in enumerate(s.prs):
            if pr.status != "merged" and p not in s.prod:
                if not on["EnvPolicy"]:
                    yield f"rogue deploy p{p}", s._replace(prod=s.main + (p,), bad=s.bad | {"ProdProvenance"})
                if not on["QueueRequired"] and pr.status == "open":
                    yield f"admin merge p{p}", s._replace(prs=upd(s.prs, p, PR("merged", False, False)),
                                                          main=s.main + (p,), bad=s.bad | {"MergedMeansDeployed"})

    def violations(self, s):
        v = set(s.bad)
        if not s.jobs and s.prod != s.main and not self.on["DriftCheck"]:
            v.add("Converges")  # nothing left in the pipeline will ever fix production
        return v


def bfs(model, n, depth):
    start = init(n)
    parent = {start: None}
    frontier, found, d = [start], {}, 0
    while frontier and d < depth:
        nxt = []
        for s in frontier:
            for label, t in model.next(s):
                if t in parent:
                    continue
                parent[t] = (s, label)
                for inv in model.violations(t) - found.keys():
                    found[inv] = t
                if not model.violations(t):
                    nxt.append(t)
        frontier, d = nxt, d + 1
    return len(parent), d, found, parent


def trace(parent, s):
    out = []
    while parent[s] is not None:
        s, label = parent[s]
        out.append(label)
    return out[::-1]


def walks(model, n, count, length, seed):
    rng, found, steps = random.Random(seed), {}, 0
    for _ in range(count):
        s, path = init(n), []
        for _ in range(length):
            succ = list(model.next(s))
            label, s = rng.choice(succ)
            path.append(label)
            steps += 1
            for inv in model.violations(s) - found.keys():
                found[inv] = list(path)
    return steps, found


def selftest(n, depth):
    ok = True
    _, _, found, parent = bfs(Model(), n, depth)
    print(f"all rules on: {'PASS' if not found else 'FAIL ' + ', '.join(sorted(found))}")
    for inv, st in found.items():
        print(f"  {inv}: " + " -> ".join(trace(parent, st)))
    ok &= not found
    for rule, inv in RULES.items():
        _, _, found, parent = bfs(Model({rule}), n, depth)
        hit = inv in found
        ok &= hit
        print(f"--disable {rule:<16} {'PASS' if hit else 'FAIL'}  expects {inv:<20} saw {sorted(found) or '-'}")
        if hit:
            print("    " + " -> ".join(trace(parent, found[inv])))
    return ok


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--prs", type=int, default=2)
    ap.add_argument("--depth", type=int, default=14)
    ap.add_argument("--disable", action="append", default=[], choices=sorted(RULES))
    ap.add_argument("--walks", type=int, default=0)
    ap.add_argument("--length", type=int, default=60)
    ap.add_argument("--seed", type=int, default=0)
    ap.add_argument("--selftest", action="store_true")
    a = ap.parse_args()
    if a.selftest:
        sys.exit(0 if selftest(a.prs, a.depth) else 1)
    m = Model(a.disable)
    if a.walks:
        steps, found = walks(m, a.prs, a.walks, a.length, a.seed)
        print(f"walks={a.walks} prs={a.prs} steps={steps} violations={sorted(found) or 'none'}")
        for inv, path in found.items():
            print(f"  {inv}: " + " -> ".join(path))
        sys.exit(1 if found else 0)
    states, d, found, parent = bfs(m, a.prs, a.depth)
    print(f"exhaustive prs={a.prs} depth={d} states={states} violations={sorted(found) or 'none'}")
    for inv, st in found.items():
        print(f"  {inv}: " + " -> ".join(trace(parent, st)))
    sys.exit(1 if found else 0)


if __name__ == "__main__":
    main()
