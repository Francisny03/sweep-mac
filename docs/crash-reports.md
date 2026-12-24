# Reading Sweep's crash reports

Sweep sends an anonymous report to Sentry when it crashes, freezes or hits an error. Each report carries plain-words labels, so anyone can tell **what broke, where, and what the user saw**, without reading code.

Open a report in Sentry: **Issues → sweep-mac → an issue**. The labels are in two places.

## Tags (top right of the issue, and searchable)

| Tag | Meaning | Example |
|---|---|---|
| `kind` | What kind of failure | `Crash` (Sweep closed), `Freeze` (stopped responding), `Error` (something failed, Sweep kept running) |
| `issue` | One-line summary | `Crash while cleaning developer junk` |
| `area` | Part of Sweep | `Smart Care`, `System Junk`, `Developer Junk`, `Project Cleanup`, `Large Files`, `Automation`, `Menu bar panel`, `Timer`, `Updates`, `Launch` |
| `screen` | Screen in front of the user | `Developer Junk`, `Menu bar panel` |
| `action` | What Sweep was doing | `scanning developer junk`, `cleaning project cleanup`, `running the automatic clean (lowSpace)`, `looking around (no task running)` |
| `app_mode` | Main app or background clean | `App`, `Automatic clean (no window)` |
| `release` | Sweep version | `sweep@1.2` |

Search examples in the issue list: `kind:Crash`, `area:"Developer Junk"`, `action:cleaning*`.

## "What happened" (in the event, under Contexts)

| Field | Example |
|---|---|
| Issue | `Crash while cleaning developer junk` |
| Description | `Sweep closed suddenly while cleaning developer junk, on the Developer Junk screen.` |
| Impact for the user | `Sweep closed and had to be reopened. Some selected files may not have been removed. Nothing outside the selection was touched.` |
| Area / Screen | `Developer Junk` |

## How the labels are made

- While Sweep runs, `CrashContext` (in `Sources/Sweep/Engine/CrashReports.swift`) keeps the `area`, `screen`, `action` and `app_mode` tags current: on each screen change, and when a scan, a clean, the automatic clean, an update check or the timer's ring starts and ends.
- When a report is sent, `CrashSummary` reads those tags and the failure kind, and writes `kind`, `issue` and the "What happened" section. The impact comes from a small table per area (scan, clean, automation, menu bar, timer, updates).
- To label a new feature: call `CrashContext.doing("<Area>", "<doing something>")` when it starts and `CrashContext.done()` when it ends, and add a line for its area in `CrashSummary.impact`.

Freezes are only reported for the main app. The automatic clean has no window, and its main thread waits on purpose until the clean ends.

## What is never sent

No file names or paths (the home folder becomes `~`), no Mac name, no user name, no breadcrumbs. Users can turn reports off in **Settings › General › Privacy**.
