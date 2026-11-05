# quickshell-sunstone (patch only, not packaged)

`0001-core-clock-schedule-ticks-across-DST-fall-back.patch` fixes Quickshell's `SystemClock`
(`src/core/clock.cpp`, same code in 0.3.2 and master 9b0f339, 2026-10-21). In the repeated hour
after a DST fall-back, `QDateTime::setTime()` resolves the ambiguous local time to its first
occurrence, an hour in the past. The delay goes negative, `QTimer` clamps it to 1 ms, and the clock
spins for the whole hour, logging "QTimer::start: negative intervals aren't allowed" ~1500 times a
second.

On the tablet (2026-11-01 05:00 UTC, America/Chicago) that log grew to 359 MB and filled
`/run/user/1000` (363 MB tmpfs). uwsm's app daemon then failed every launch with "No space left on
device", and the shell showed "App Failure: Invalid arguments" for every menu action, Update
included. Found and cleared 2026-11-05 (the log emptied; nothing restarted).

`dst-repro.cpp` runs the old and patched next-tick math every 7 s across the 2026 fall-back and
2027 spring-forward nights in America/Chicago:

    g++ -std=c++17 -fPIC dst-repro.cpp -o dst-repro $(pkg-config --cflags --libs Qt6Core) && ./dst-repro

Old: delay -3543250 ms at 01:00:03 local. Patched: no bad delays, and the tick lands on the boundary
the wall clock shows.

Not built: a custom quickshell has to be rebuilt on every Qt bump (Omarchy's shell runs on it), so
the choice is to send this upstream (git.outfoxxed.me/quickshell/quickshell) or package it here.
Next fall-back: 2027-11-07. Until then the cheap guard is to clear `log.log` in
`/run/user/1000/quickshell/by-id/*/` if `/run/user/1000` fills.
