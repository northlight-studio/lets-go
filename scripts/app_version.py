"""The app's version (CFBundleShortVersionString), worked out from what App Store Connect already
holds, so nobody bumps a number by hand. The same rule as Mochi's (Pulse's
ios/fastlane/app_version.rb), so every app numbers its releases the same way.

The scheme is <year>.<month>.<n>: the year counts from 2026 (2026 is 1, 2027 is 2), the month is
the calendar month, and n counts App Store submissions within it. The version moves once per App
Store submission, never per TestFlight build; the build number is what goes up with every upload.

Given the app's App Store versions and its TestFlight trains:

  1. An App Store version that hasn't gone to Apple yet is the one about to be submitted, so every
     build goes on it. That covers a draft made in App Store Connect, a version Apple rejected and
     one pulled from review: each takes new builds under its own number.
  2. Otherwise the newest version anywhere. If it has gone to Apple (waiting, in review, approved,
     live), the next build starts the next version: n + 1 in the same month, .1 in a new one.
  3. If it hasn't, it's a TestFlight train still being built up, and builds keep going on it,
     whatever the month, until it's submitted.
  4. Nothing at all: the first version of the current month.

Pure, so the tests need no network: `asc.py next-version` does the lookups and hands them in.
"""

import datetime
import re

LAUNCH_YEAR = 2026

# App Store version states in which the version hasn't been sent to Apple, or came back from
# Apple, so it still takes a new build. Every other state means Apple has it or has released it.
OPEN_STATES = {
    "PREPARE_FOR_SUBMISSION",
    "READY_FOR_REVIEW",
    "DEVELOPER_REJECTED",
    "REJECTED",
    "METADATA_REJECTED",
    "INVALID_BINARY",
}


def parse(text):
    """[year, month, n] for "1.11.2", or None when it isn't one to three whole numbers. A short
    one like "1.0" reads as [1, 0, 0], below 1.11.1."""
    pieces = str(text or "").strip().split(".")
    if not 1 <= len(pieces) <= 3 or not all(re.fullmatch(r"\d+", p) for p in pieces):
        return None
    numbers = [int(p) for p in pieces]
    return numbers + [0] * (3 - len(numbers))


def fmt(parts):
    return ".".join(str(p) for p in parts)


def this_month(today):
    return [today.year - LAUNCH_YEAR + 1, today.month]


def next_after(parts, today):
    """The version after `parts`: the next n in the same month, .1 once the month has moved on.
    Never lower than what it follows, so a version dated ahead of the clock still moves forward."""
    year, month, n = parts
    month_now = this_month(today)
    candidate = [year, month, n + 1] if [year, month] == month_now else month_now + [1]
    if candidate <= parts:
        candidate = [year, month, n + 1]
    return fmt(candidate)


def choose(app_store, testflight, today):
    """The version for the next build.

    app_store:  [(version_string, state), ...], the app's App Store versions.
    testflight: [version_string, ...], its TestFlight (pre-release) trains.
    today:      a date, in the time zone the builds are dated in (Pacific).
    """
    known = [(parse(s), str(state or "")) for s, state in app_store] + [(parse(s), None) for s in testflight]
    known = [(parts, state) for parts, state in known if parts]

    open_versions = [parts for parts, state in known if state in OPEN_STATES]
    if open_versions:
        return fmt(max(open_versions))
    if not known:
        return fmt(this_month(today) + [1])

    newest = max(parts for parts, _ in known)
    submitted = any(state is not None and parts == newest for parts, state in known)
    return next_after(newest, today) if submitted else fmt(newest)


def today_pacific():
    """Today in Pacific time, so a build just after midnight UTC on the last of the month is
    still that month's."""
    from zoneinfo import ZoneInfo

    return datetime.datetime.now(ZoneInfo("America/Los_Angeles")).date()
