"""Tries ways to share iOS's 64 waiting alerts between reminders. No phone needed.

Run: python3 hybrid.py
Times are whole seconds (UTC). "Slots" are waiting requests. Nothing here is part of Mnesa.
"""
import random
from dataclasses import dataclass, field
from datetime import datetime, timezone
from zoneinfo import ZoneInfo

ZONE = ZoneInfo("America/New_York")
SYSTEM, USABLE = 64, 63
MIN, HOUR, DAY, WEEK = 60, 3600, 86400, 604800


def at(*parts):
    return int(datetime(*parts, tzinfo=ZONE).timestamp())


def offset(t):
    return int(datetime.fromtimestamp(t, ZONE).utcoffset().total_seconds())


def clock(t):
    """Seconds after local midnight."""
    return (t + offset(t)) % DAY


@dataclass
class Reminder:
    every: int
    next: int                      # one due date
    end: int | None = None
    quiet: tuple | None = None     # local minutes, may pass midnight

    def is_quiet(self, t):
        if not self.quiet:
            return False
        a, b = self.quiet[0] * 60, self.quiet[1] * 60
        c = clock(t)
        return a <= c < b if a < b else c >= a or c < b

    def dates(self, after, limit=10**9, until=None):
        """What the person asked for, with down time on the local clock."""
        t = self.next + max(0, (after - self.next) // self.every + 1) * self.every
        stop = min(x for x in (self.end, until, after + 400 * DAY) if x is not None)
        out = []
        while t <= stop and len(out) < limit:
            if not self.is_quiet(t):
                out.append(t)
            t += self.every
        return out


# --- requests: ("every", seconds, registered) | ("minute", s after the hour) | ("day", s after midnight, local) | ("week", s, utc) | ("once", t)

def fires(request, a, b):
    """Dates in (a, b], worked out without the planner."""
    kind = request[0]
    if kind == "once":
        return [request[1]] if a < request[1] <= b else []
    if kind == "every":
        _, step, start = request
        first = start + max(1, (a - start) // step + 1) * step
        return list(range(first, b + 1, step))
    if kind in ("minute", "week", "utcday"):
        step = {"minute": HOUR, "week": WEEK, "utcday": DAY}[kind]
        first = request[1] + ((a - request[1]) // step + 1) * step
        return list(range(first, b + 1, step))
    out, t = [], a - a % MIN - DAY
    while t <= b + DAY:                       # local day by day
        day = t - clock(t)
        for guess in (day + request[1], day + request[1] - HOUR, day + request[1] + HOUR):
            if a < guess <= b and clock(guess) == request[1] and guess not in out:
                out.append(guess)
                break
        t += DAY
    return sorted(set(out))


def plan(r, now, free):
    """The cheapest exact method: (name, requests). None when nothing within `free` does all of it."""
    ahead = r.dates(now, 1)
    if not ahead:
        return "none", []
    first = ahead[0]
    if r.end is not None:
        dates = r.dates(now, free + 1)
        return ("each", [("once", t) for t in dates]) if len(dates) <= free else None
    if r.quiet:
        if DAY % r.every:
            return None
        # Local clock times, so they stay outside the down time when the clocks change.
        times = sorted({clock(t) for t in r.dates(now, until=now + DAY)})
        return ("daily", [("day", c) for c in times]) if 0 < len(times) <= free else None
    if first == now + r.every and free >= 1:
        return "repeat", [("every", r.every, now)]
    for period, kind in ((HOUR, "minute"), (DAY, "utcday"), (WEEK, "week")):
        if period % r.every == 0:
            n = period // r.every
            return ("pattern", [(kind, (first + i * r.every) % period) for i in range(n)]) if n <= free else None
    return None


# --- 1. exact firing, also across both clock changes

def check_firing():
    count = 0
    starts = [at(2026, 12, 24, 9, 0), at(2027, 3, 13, 20, 15), at(2027, 11, 6, 21, 40)]   # the last two are just before a clock change
    for start in starts:
        for every in (1, 5, 7, 15, 30, 45, 60, 75, 90, 120, 180, 240, 360, 480, 720, 1440):
            for quiet in (None, (23 * 60, 7 * 60)):
                for length in (None, HOUR, 4 * HOUR, 36 * HOUR, 7 * DAY):
                    for shift in (0, 200):
                        r = Reminder(every * MIN, start + every * MIN - (shift if every > 4 else 0), start + length if length else None, quiet)
                        made = plan(r, start, USABLE)
                        if made is None or made[0] == "none":
                            continue
                        until = start + 3 * DAY
                        got = sorted(t for q in made[1] for t in fires(q, start, until))
                        if made[0] == "daily":
                            # On the clock, so only the hour of the change itself may differ from elapsed time.
                            assert not any(r.is_quiet(t) for t in got), (every, "fired in down time")
                            days = {}
                            for t in got:
                                days.setdefault((t + offset(t)) // DAY, set()).add(clock(t))
                            assert days[max(days) - 1] == {q[1] for q in made[1]}, (every, days)
                        else:
                            assert got == r.dates(start, until=until), (every, quiet, length, made[0])
                        count += 1
    return count


def clock_change():
    """The version 0.3 way (GMT patterns, fixed when Mnesa next runs) against local ones, if Mnesa stays closed."""
    start = at(2027, 10, 30, 9, 0)
    r = Reminder(HOUR, start + HOUR, None, (23 * 60, 7 * 60))
    after, until = at(2027, 11, 8, 0, 0), at(2027, 11, 15, 0, 0)
    local = [t for q in plan(r, start, USABLE)[1] for t in fires(q, after, until)]
    gmt = [t for d in r.dates(start, until=start + DAY) for t in fires(("utcday", d % DAY), after, until)]
    return sum(map(r.is_quiet, gmt)), sum(map(r.is_quiet, local)), len(local)


# --- 2. how many mixes fit

INTERVALS = [1, 5, 7, 10, 15, 20, 30, 45, 60, 90, 120, 180, 240, 360, 480, 1440]
LENGTHS = [HOUR, 2 * HOUR, 4 * HOUR, 8 * HOUR, 12 * HOUR, DAY, 36 * HOUR, 7 * DAY, 30 * DAY]


def sample(rng, now, quiet=0.3, endless=0.5):
    while True:
        every = rng.choice(INTERVALS) * MIN
        end = None if rng.random() < endless else now + rng.choice(LENGTHS)
        r = Reminder(every, now + every, end, (23 * 60, 7 * 60) if rng.random() < quiet else None)
        if r.dates(now, 1):
            return r


def allowed_in_03(r, now):
    """Rules in the unreleased 0.3, and whether it would end by itself."""
    if r.every % HOUR:
        return r.every < HOUR and r.end is not None and r.end - now <= HOUR and not r.quiet
    return not r.quiet or DAY % r.every == 0


def mixes(rounds=4000):
    now, rng = at(2026, 12, 24, 9, 0), random.Random(1)
    single = {"hybrid": 0, "0.3": 0}
    for _ in range(rounds):
        r = sample(rng, now)
        fit = plan(r, now, USABLE) is not None
        single["hybrid"] += fit
        # 0.3 keeps 12 slots back, so a longer reminder with an end is left repeating and can run over.
        single["0.3"] += fit and allowed_in_03(r, now) and (r.end is None or r.end - now <= HOUR or len(r.dates(now, 49)) <= 48)
    sizes = {}
    for k in (2, 3, 5, 8):
        both = 0
        for _ in range(rounds // 4):
            used, good = 0, True
            for _ in range(k):
                while True:                                    # only reminders that fit alone
                    r = sample(rng, now)
                    if plan(r, now, USABLE):
                        break
                made = plan(r, now, USABLE - used)
                good = good and made is not None
                used += len(made[1]) if made else 0
            both += good
        sizes[k] = both / (rounds // 4)
    return {k: v / rounds for k, v in single.items()}, sizes


# --- 3. extended reminders: keep all the spare room, or lend it

def lending(policy, rounds=1500):
    """One extended reminder is accepted first. Then others arrive. How often are they refused, and what stays promised?"""
    now, rng = at(2026, 12, 24, 9, 0), random.Random(2)
    refused = asked = 0
    for _ in range(rounds):
        promised = {"all": USABLE, "keep 12": USABLE - 12, "half": 32, "third": 21}[policy]
        used = promised                                        # only the promise is fixed; the rest is lent and can be taken back
        for _ in range(3):
            r = sample(rng, now)
            made = plan(r, now, USABLE)
            if not made:
                continue
            asked += 1
            if used + len(made[1]) <= USABLE:
                used += len(made[1])
            else:
                refused += 1
    return refused / asked


def untouched(every, slots, quiet):
    """Hours until a refilled reminder runs dry if nobody touches the phone, best and worst starting time."""
    spans = []
    for h in range(24):
        now = at(2026, 12, 28, h, 0)
        r = Reminder(every * MIN, now + every * MIN, None, quiet)
        spans.append((r.dates(now, slots)[-1] - now) / HOUR)
    return min(spans), max(spans)


def runs_dry(every, slots, chance, rounds=400, days=30):
    """Share of 30-day runs with a gap, when each alert is tapped, answered or cleared with this chance while awake (7 AM to 11 PM)."""
    rng, dry = random.Random(3), 0
    now = at(2026, 12, 28, 9, 0)
    dates = Reminder(every * MIN, now + every * MIN, None, (23 * 60, 7 * 60)).dates(now, until=now + days * DAY)
    for _ in range(rounds):
        left = slots
        for _ in dates:
            if left == 0:
                dry += 1
                break
            left -= 1
            if rng.random() < chance:
                left = slots
    return dry / rounds


# --- 4. a month of random use

@dataclass
class Phone:
    held: dict = field(default_factory=dict)
    highest: int = 0

    def swap(self, key, requests, now):
        """New requests first, then the old ones go. Old names are reused when both do not fit."""
        old = [k for k in self.held if k[0] == key]
        self.expire(now)
        both = len(self.held) + len(requests)
        if both > SYSTEM:                                       # replacing by name never counts twice
            for k in old:
                self.held.pop(k, None)
        for i, q in enumerate(requests):
            self.held[(key, now, i)] = q
        self.highest = max(self.highest, len(self.held))
        assert len(self.held) <= SYSTEM
        for k in old:
            self.held.pop(k, None)

    def expire(self, now):
        self.held = {k: q for k, q in self.held.items() if q[0] != "once" or q[1] > now}

    def fired(self, key, a, b):
        return sorted(t for k, q in self.held.items() if k[0] == key for t in fires(q, a, b))


def month(seed):
    """Create, pause, resume and delete at random. Every accepted reminder must fire exactly, whatever happens to the others."""
    rng, phone, now = random.Random(seed), Phone(), at(2027, 1, 4, 9, 0)
    active, paused, stats = {}, {}, {"alerts": 0, "refused": 0, "changes": 0, "asked": 0}
    for step in range(120):
        later = now + rng.randrange(1, 12 * HOUR)
        for key, r in active.items():
            got = phone.fired(key, now, later)
            assert got == r.dates(now, until=later), (seed, step, key, r)
            stats["alerts"] += len(got)
        now = later
        phone.expire(now)
        active = {k: r for k, r in active.items() if r.end is None or r.end > now}
        stats["changes"] += 1
        choice = rng.random()
        def free(key=None):
            return USABLE - sum(1 for k in phone.held if k[0] != key)
        if choice < 0.5 and len(active) < 12:
            r = sample(rng, now)
            made = plan(r, now, free())
            if made is None:
                stats["refused"] += plan(r, now, USABLE) is not None
            elif made[1]:
                phone.swap(step, made[1], now)
                active[step] = r
        elif choice < 0.7 and active:
            key = rng.choice(list(active))
            r = active.pop(key)
            phone.swap(key, [], now)
            paused[key] = (r, r.next + ((now - r.next) // r.every + 1) * r.every - now)
        elif choice < 0.9 and paused:
            key = rng.choice(list(paused))
            r, left = paused.pop(key)
            if r.end and r.end <= now:
                continue
            r = Reminder(r.every, now + left, r.end, r.quiet)
            made = plan(r, now, free())
            if made is None:                                     # an uneven interval: the count starts over
                stats["asked"] += 1
                r.next = now + r.every
                made = plan(r, now, free())
            if made and made[1]:
                phone.swap(key, made[1], now)
                active[key] = r
        elif active:
            key = rng.choice(list(active))
            del active[key]
            phone.swap(key, [], now)
    stats["highest"] = phone.highest
    return stats


if __name__ == "__main__":
    print("1. schedules that fired exactly as asked:", check_firing())
    print("   clock change, app closed for a week: alerts in down time with GMT %d, with local clock %d, of %d" % clock_change())
    single, sizes = mixes()
    print("2. random reminders that run unattended, alone:", single)
    print("   mixes in which all of them fit:", sizes)
    print("3. later reminders refused, by what an extended one keeps:", {p: round(lending(p), 3) for p in ("all", "keep 12", "half", "third")})
    for every in (1, 5, 7, 10, 15, 30):
        print(f"   every {every} min untouched, 63 slots: no down time %.1f h, down time %.1f to %.1f h; 32 slots: %.1f h" %
              (untouched(every, 63, None)[0], *untouched(every, 63, (1380, 420)), untouched(every, 32, None)[0]))
    for every in (1, 7, 15):
        print(f"   every {every} min with down time, share of months with a gap:", {f"{int(c * 100)}% answered, {s} slots": runs_dry(every, s, c) for c in (0.02, 0.05, 0.1, 0.2) for s in (63, 32)})
    results = [month(seed) for seed in range(150)]
    print("4. months of random use:", len(results), {k: (max if k == "highest" else sum)(r[k] for r in results) for k in results[0]})
