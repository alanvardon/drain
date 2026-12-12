# Drain

A native macOS 26 app (SwiftUI + Liquid Glass) that shows, live, what is draining your MacBook's battery, and lets you quit what's safe to quit.

- **Overview**: whole-Mac power draw (from the battery controller), battery health, power/CPU history, load, memory, swap, uptime, and plain-language insights.
- **Apps**: processes grouped by app (Chrome helpers under Chrome, the Docker VM under Docker).
- **Processes**: sortable, searchable table with a safety rating per process.
- **Clean up**: dev leftovers (Vite servers, Playwright MCP + automation browsers, Vitest, esbuild, caffeinate, orphaned Node), with their worktree and port.
- **Sleep blockers**: what's keeping the Mac awake.
- **History**: today's power draw in 10-minute buckets and the biggest CPU users over today / 7 / 14 days (stored locally in `~/Library/Application Support/Drain`).
- **Notifications** when one of your processes stays at ≥50% CPU for 10 min (configurable). Tapping one opens Drain; quitting still asks for confirmation.
- **Settings** (⌘,): open at login, notification threshold, refresh rate, clear history.
- A menu-bar item showing the current draw in watts.

## Safety model

- Drain only signals processes you own. macOS and other users' processes are shown but locked.
- **Safe** = recognised dev tooling. **Care** = your apps; quitting asks first, and apps are asked to quit normally so they can save.
- Every quit is confirmed, re-checks that the pid still belongs to the same program, sends SIGTERM first, and only offers **Force** (SIGKILL) if the process is still alive after 4 s.

## Power numbers

- The big number is whole-Mac draw reported by the battery controller (`SystemLoad`).
- Per-process "Est. power" is CPU energy from `proc_pid_rusage` (`ri_energy_nj`); it excludes GPU and display, and only works for your own processes.
- Sampling is every 2 s (configurable) and slows to 15 s while the window is hidden. Periodic updates are not animated; Drain uses ~4% of one core with the window open and ~0% when hidden.

## Build

Needs macOS 26 and the Xcode Command Line Tools (Xcode itself is not required).

```sh
zsh build.sh            # -> build/Drain.app
zsh build.sh --install  # also replaces /Applications/Drain.app and relaunches it
open build/Drain.app
```

`build/Drain.app/Contents/MacOS/Drain --dump` prints one classified snapshot to the terminal.

Drain registers itself as a login item on first launch from /Applications; toggle it in Settings.
