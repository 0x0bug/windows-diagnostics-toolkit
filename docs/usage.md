# Windows Diagnostics Toolkit (WDT) Usage Guide

This guide covers the interactive TUI, command-line mode, standalone modules, report behavior, Privacy Mode, and common troubleshooting cases for Windows Diagnostics Toolkit.

All production diagnostics are read-only by design.

## Structured snapshots and offline comparison

Explicitly select supported modules to request JSON in
addition to the ordinary TXT report (and optional Markdown):

```powershell
.\Invoke-WindowsDiagnostics.ps1 -Module System,Crashes,Events,Updates -SaveSnapshot -PrivacyMode -ExportMarkdown -OutputDirectory C:\WdtReports
.\Invoke-WindowsDiagnostics.ps1 -BeforeSnapshot C:\WdtReports\before.json -AfterSnapshot C:\WdtReports\after.json -ExportMarkdown -OutputDirectory C:\WdtReports
```

Replace the example input names with actual generated paths. `-SaveSnapshot`
requires an explicit selection consisting only of System, Crashes, Events, and
Updates; it cannot be combined with `-All` or `-Interactive`. Existing individual
selectors, such as `-System -SaveSnapshot`, also work. Without `-SaveSnapshot`,
no JSON is created and legacy time-window defaults remain unchanged.

Snapshot history uses a single seven-day UTC window, `[start,end)`. System OS
version/build, reboot indicators, and Get-HotFix inventory describe the current
collection time, rather than the state at the start of that window. Get-HotFix
is a limited inventory, not all Windows updates or drivers. Installed dates
retain source-reported `yyyy-MM-dd` values; an unknown historical timezone does
not become an invented UTC time. Reports show effective history bounds and
structured availability separately from execution success.

`-BeforeSnapshot` and `-AfterSnapshot` are a required pair, incompatible with
live collection options. Comparison only reads the two JSON files and writes a
new TXT comparison, with Markdown when requested; it does not query Windows or
open the TUI. Inputs remain unchanged. File names use timestamps and random
GUIDs. JSON writes use create-new semantics, including concurrent writers.

The selected pair is assumed to describe the intended system; WDT does not
verify that both snapshots came from the same PC and stores no stable personal
machine identifier. Known semantic keys can be compared. Redacted or local
identities remain explicitly not comparable across snapshot scopes, including
identical-looking privacy tokens. If either input uses Privacy Mode, the new
comparison inherits Privacy Mode; raw inputs are not rewritten. Use
`-PrivacyMode` to request stricter output from two non-private inputs.

The previously unlimited Windows Update log and dedicated event queries in
beta.4 can be compared with the new limits (500 per update log and 128 each
for IDs 41 and 55) when both queries completed with matching scopes and neither
sample was truncated. Otherwise, check the source-specific `NotComparable`
reason before interpreting a missing event.

Comparison distinguishes `Changed`, `Added`, `Removed`, `NewlyObserved`,
`InformationLost`, `InformationGained`, `NotComparable`, and
`WindowedObservations`; unchanged facts appear only in the summary. An inventory
addition requires a complete comparable before inventory; removal requires a
complete comparable after inventory. Scope, filters, query limits, execution,
and source completeness matter. Unknown/unavailable/not-collected data cannot
stand in for a complete empty inventory. A date-quality change is metadata,
not proof that an update was reinstalled.

Windowed groups show evidence-observation counts and first/last known times,
with snapshot/module/evidence references. Every contributing source must have
matching scope and a complete query in both snapshots for the counts to be
comparable. A complete source may return zero matching observations. Multiple sources can describe one
incident; these counts have not undergone incident correlation. Window
movement, unknown retention, caps, and missing sources limit comparisons.
Absence in the after window does not establish resolution. Count changes,
configuration differences, and temporal ordering do not establish a regression
or cause. Coverage details and safe source/protocol reasons remain visible.

The persisted schema is version 1, independent of `VERSION`. Its closed envelope
contains `SchemaVersion`, `ToolkitVersion`, random capture `SnapshotId` and
`RedactionScopeId` (preserved when rewriting a copy of the same capture), `CreatedUtc`, `CollectionStartedUtc`,
`CollectionFinishedUtc`, Boolean `PrivacyMode`, `SelectedModules`, nullable
paired `WindowStartUtc`/`WindowEndUtc`, and `Modules`. Each module carries
`ModuleId`, runtime `Status`, nullable integer `ExitCode`, execution
`Completeness`, Boolean `OutputComplete`, `DataStatus`, `DataErrors`, and nullable
`Data` using the [normalized module contract](module-authoring.md#opt-in-structured-diagnostic-data-schema-1).
Privacy contexts and token maps are never serialized. The reader accepts only
JSON, validates types and references, rejects unsupported schema versions and
malformed/truncated input, and limits input to 64 MiB UTF-8 bytes and 16 Mi
characters. Errors omit input content and input paths. Missing or damaged
requested machine data makes the snapshot action fail, even when the child
process exited successfully; valid unavailable source data stays explicit.

## Incident investigation by symptom and time

Investigate an approximate time without selecting modules:

```powershell
.\Invoke-WindowsDiagnostics.ps1 -IncidentSymptom AppFailure -IncidentAt '2026-11-02T14:30:00+02:00' -IncidentBeforeMinutes 30 -IncidentAfterMinutes 30 -PrivacyMode -ExportMarkdown -OutputDirectory C:\WdtReports
.\Invoke-WindowsDiagnostics.ps1 -IncidentSymptom UnexpectedRestart -IncidentAt '2026-11-02T12:30:00Z' -PrivacyMode -OutputDirectory C:\WdtReports
```

`IncidentSymptom` and `IncidentAt` are a required pair. `AppFailure` targets
recognized application crashes and hangs. `UnexpectedRestart` targets recognized
BugChecks and the existing System / Microsoft-Windows-Kernel-Power / Event 41 /
Critical (level 1) signal. Event 41 does not prove a BugCheck or a restart cause.
Other normalized events and Windows Update failures remain context. The command
collects Crashes, Events, and Updates once each through the existing process
runner and uses normalized data rather than parsing their human-readable output.

The ISO 8601 center requires seconds and an explicit `Z` or `+/-HH:mm` offset;
timezone-less input is rejected. Explicit offsets disambiguate repeated DST
hours. Each shoulder is an integer number of minutes, defaults to 30, and can
be zero; their total must be positive and at most 43,200 minutes (30 days).
The UTC interval includes its start and excludes its end: `[start,end)`.
The user-supplied center is approximate, and evidence timestamps describe
recording time rather than a verified exact failure time. Reports show the
requested offset, UTC bounds, collection time, and the latest possible observed
bound. Future portions are unobserved; source timestamps after collection
finish are retained as clock inconsistencies outside the exact timeline.

Incident options cannot be combined with `-All`, `-Module`, individual module
switches, `-Interactive`, snapshot options, or network probe options. Invalid
combinations are rejected before collection or directory creation. Existing
ordinary CLI, TUI, standalone launchers and pinned beta bootstrap retain their
behavior. Snapshots, offline comparison, and incident reports are included in
`v0.2.0-beta.1` and later; earlier release packages are unchanged.

The command writes `WindowsDiagnosticsIncident-<timestamp>-<GUID>.txt` and, with
`-ExportMarkdown`, matching Markdown. It creates no incident JSON. Privacy is
applied in memory before artifact writes; identity tokens share one scope across
summary, timeline, evidence appendix and source errors. URL/command secrets are
removed even without Privacy Mode. Review reports before sharing them.

The summary contains up to five deterministic meaningful observations, with
target evidence first; a small or empty dataset does not receive invented
observations or a health verdict. `Fact` identifies a confirmed observation.
`TemporalCoincidence` identifies timing or ambiguous duplicate reporting and
does not establish cause. The MVP generates no causal `Hypothesis`. Installation
and download failures (including Event 20/31) do not establish successful update
installation, and an update preceding a crash does not establish update or
driver causality.

Deduplication links the exact same source record using channel, provider,
event ID, positive record ID and exact UTC time, or a nonzero GUID ReportId with
compatible failure kind, known component and non-conflicting failure code.
All module/evidence references are retained. Different record/report identities
remain separate unless a compatible shared ReportId proves a link. Close times
and the same application alone never remove a record. Ambiguous possible
duplicates are annotated while retaining both timeline entries. Incident
correlation is separate from legacy report grouping.

Date-only HotFix evidence appears separately from the exact timeline. A known
day interval is an uncertainty interval, not an event at midnight. When the
historical timezone is unknown, a source-reported date can supply possible
overlap context using conservative +/-14-hour bounds only for filtering; those
inferred bounds are not presented as installation times. Get-HotFix is a limited
current inventory, so missing entries do not prove that no updates occurred.
Current reboot/service states are not historical evidence of the incident.

Source coverage distinguishes successful empty queries, missing data,
Partial/Unavailable/NotCollected sources, caps, protocol errors and execution
failure. Retention remains unknown, including successful queries. Recognized
signals do not change the process exit code; execution or missing/damaged
requested machine data does. Valid unavailable sources remain explicit without
being treated as a failed process or a healthy system.

## Requirements

- Windows 10 or Windows 11
- Windows PowerShell 5.1 or PowerShell 7+
- No third-party PowerShell modules
- A terminal of at least `40x18` for the interactive interface

Administrator rights are optional. Some Windows data sources expose less detail without elevation; the toolkit reports unavailable data and continues where possible.

## Installation

The public `v0.2.0-beta.4` prerelease is available through the fixed-release bootstrap:

```powershell
irm https://wdt.digital/run.ps1 | iex
```

The bootstrap downloads the `v0.2.0-beta.4` ZIP and its `.sha256` file from the [GitHub prerelease](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/tag/v0.2.0-beta.4). It verifies the ZIP before extraction and launches it in a child PowerShell process only when the hash matches. A mismatch stops the bootstrap before anything is extracted or executed, and no files are installed permanently.

The repository bootstrap sets `Invoke-WebRequest -TimeoutSec 60` for each ZIP and checksum request. It also sets `OperationTimeoutSeconds` to 60 when that parameter is supported. That stream read timeout limits inactivity between reads; it is not an overall download deadline. A timeout stops the bootstrap before extraction or execution and removes its temporary directory.

To inspect the bootstrap before running it:

```powershell
irm https://wdt.digital/run.ps1 -OutFile .\wdt-run.ps1
notepad .\wdt-run.ps1
.\wdt-run.ps1
```

SHA-256 verification protects the downloaded release ZIP, not `run.ps1`. The `irm | iex` form still requires trust in the bootstrap served by GitHub Pages. Inspect it first on sensitive systems.

Clone the repository for development and complete source inspection:

```powershell
git clone https://github.com/0x0bug/windows-diagnostics-toolkit.git
cd windows-diagnostics-toolkit
```

No installation step is required.

### Manual download and verification

If you prefer not to execute a downloaded bootstrap, use the pinned GitHub prerelease archive and checksum:

1. Download the [release ZIP](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/download/v0.2.0-beta.4/windows-diagnostics-toolkit-v0.2.0-beta.4.zip) and its [SHA-256 checksum](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/download/v0.2.0-beta.4/windows-diagnostics-toolkit-v0.2.0-beta.4.zip.sha256) from GitHub Releases.
2. In the directory containing both files, compute the archive hash and display the published checksum:

```powershell
Get-FileHash .\windows-diagnostics-toolkit-v0.2.0-beta.4.zip -Algorithm SHA256
Get-Content .\windows-diagnostics-toolkit-v0.2.0-beta.4.zip.sha256
```

3. Compare the SHA-256 hex values (case-insensitive). If they differ, stop. A matching checksum checks file integrity but does not independently establish who produced the archive.
4. Extract the verified archive, open PowerShell in its directory, and run `.\Invoke-WindowsDiagnostics.ps1`. The executable script and diagnostic modules require no installation.

For examples of collecting evidence before changing Windows settings, see the [official Windows troubleshooting guides](https://wdt.digital/cases/) and [sample Windows support report](https://wdt.digital/sample-report/).

## Interactive TUI

Run the entry point without module switches:

```powershell
.\Invoke-WindowsDiagnostics.ps1
```

<p align="center">
  <img src="https://wdt.digital/assets/tui-wide-real.png" alt="Windows Diagnostics Toolkit interactive Wide dashboard" width="100%">
</p>

The initial state enables the recommended diagnostics, Privacy Mode, and Markdown export. The interface lets you:

- select or clear individual diagnostic modules;
- select all modules or restore the recommended set;
- toggle Privacy Mode;
- toggle Markdown report generation;
- change the output directory;
- run diagnostics;
- return to the menu after collection.

### Keyboard controls

| Key | Action |
| --- | --- |
| `Up` / `Down` | Move through menu items |
| `Space` | Toggle the highlighted module or option |
| `Enter` | Activate `RUN DIAGNOSTICS`, output directory, or exit |
| `A` | Select all diagnostic modules |
| `R` | Restore the recommended module selection |
| `O` on the result screen | Open the folder containing the saved TXT report |
| `Esc` | Exit the TUI |

The current selection and cursor position are preserved when the terminal is resized.

### Responsive layouts

| Layout | Minimum size | Description |
| --- | ---: | --- |
| Wide | `110x28` | Full two-column dashboard with the large logo |
| WideShort | `110x22` | Two-column dashboard with a compact header |
| Normal | `60x25` | Single-column layout capped for readability |
| Compact | `40x18` | Viewport showing the menu items that fit |
| TooSmall | below `40x18` | Resize instructions instead of a clipped menu |

A terminal around `120x30` or larger is recommended for the full dashboard.

### Unicode and ASCII logo selection

The logo mode is selected conservatively:

- interactive UTF-8 output can use the Unicode block logo;
- OEM encodings such as `cp866` use the ASCII fallback;
- redirected output always uses ASCII;
- an exception or unknown encoding falls back to ASCII.

Override the mode for the current process:

```powershell
$env:WDT_TUI_LOGO = 'auto'
$env:WDT_TUI_LOGO = 'unicode'
$env:WDT_TUI_LOGO = 'ascii'
```

`unicode` can be forced in an interactive host, but the host and font must support the glyphs. Redirected output remains ASCII even with the override.

Clear the override:

```powershell
Remove-Item Env:WDT_TUI_LOGO -ErrorAction SilentlyContinue
```

### Running and result screens

While diagnostics run, the TUI shows the current module and its position in the selection, for example `3/7  Performance snapshot`. Report-writing messages are suppressed so they do not corrupt the frame renderer.

After collection completes, the result screen displays:

- whether collection completed and whether captured output was incomplete;
- TXT and optional Markdown report paths, masked when Privacy Mode is enabled;
- `WARN` and `ERROR` finding counts;
- elapsed time;
- reported source limitations, including partial history;
- controls for opening the report folder, returning to the menu or exiting.

Press `O` to open the saved report folder in Explorer. This action uses the actual
directory locally, while the result screen keeps privacy-safe paths. When direct
key input is unavailable, type `O` and press Enter. No folder opens automatically.

<p align="center">
  <img src="https://wdt.digital/assets/tui-result-real.png" alt="Windows Diagnostics Toolkit result screen after collection" width="100%">
</p>

`WARN` represents diagnostic state that deserves review. It does not change the process exit code. A non-zero exit code indicates an execution, output I/O, or requested structured-data failure; it is not a diagnosis of Windows health.

## Command-line mode

Use `-All` or one or more module selectors to skip the TUI:

```powershell
.\Invoke-WindowsDiagnostics.ps1 -All
.\Invoke-WindowsDiagnostics.ps1 -All -PrivacyMode -ExportMarkdown
.\Invoke-WindowsDiagnostics.ps1 -Module System,Network
.\Invoke-WindowsDiagnostics.ps1 -Module Events,Updates
.\Invoke-WindowsDiagnostics.ps1 -System -Security -Network
```

`-Module` accepts built-in manifest IDs without regard to case. Duplicate IDs are removed and the final execution order comes from the registry, not from argument order. The general selector can be combined with the existing individual switches. `-All` selects every reviewed package discovered under `modules/`.

WDT does not load external plugin directories, current-directory scripts, user-profile modules, or remotely downloaded code. Built-in packages are part of the repository and must pass review, parser checks, and AST safety validation.

Module execution is bounded independently. The default is `-ModuleTimeoutSeconds 180`. After timeout WDT performs a bounded best-effort cleanup of the observed child tree and revalidates PID, ancestry, and creation time immediately before termination. Snapshot races and descendants created after the snapshot cannot be ruled out without stronger OS primitives, so cleanup failure is reported rather than hidden. Results from other modules are kept, and timeout is reported as `MODULE_EXECUTION_TIMEOUT` with duration and `Partial` completeness.

Windows PowerShell 5.1:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File .\Invoke-WindowsDiagnostics.ps1 -All -PrivacyMode -ExportMarkdown
```

Combined TXT and Markdown reports end with stage timings in milliseconds. Collection includes launching and waiting for the selected modules. Protection includes URL credential filtering and optional Privacy Mode. Snapshot timing appears only with `-SaveSnapshot`. Formatting measures the current report format before writing the file. These measurements exclude setup and some file I/O, so their sum can differ from total elapsed time.

### Output directory

CLI reports default to the current directory. The TUI defaults to the
`.\WindowsDiagnosticsReports` subdirectory. Both modes accept a different
filesystem directory:

```powershell
.\Invoke-WindowsDiagnostics.ps1 -System -Network `
  -OutputDirectory .\reports
```

Generated filenames:

```text
WindowsDiagnosticsReport-YYYYMMDD-HHMMSS-<GUID>.txt
WindowsDiagnosticsReport-YYYYMMDD-HHMMSS-<GUID>.md
```

Before live report, snapshot or incident collection, WDT checks the output folder
by creating, writing one fixed nonsensitive byte to, and automatically deleting
its own unique temporary probe. The folder must allow file creation, writing and
deletion. This checks current access; later filesystem failures can still prevent
report writes. Successful report generation writes TXT even when some selected
modules are partial or unavailable. Markdown is optional in CLI mode and enabled
by default in the TUI.

See [Built-in Diagnostic Module Authoring](module-authoring.md) for the trusted package and manifest contract.

## Privacy Mode

Enable Privacy Mode when the combined report may be shared:

```powershell
.\Invoke-WindowsDiagnostics.ps1 -All -PrivacyMode -ExportMarkdown
```

Privacy Mode centrally redacts captured module output, findings, headers, and report paths before the wrapper writes TXT or Markdown. Identical values receive the same typed token within one report:

- `<HOST-1>` for a computer name
- `<USER-1>` for a user name
- `<IP-1>` for an IPv4 or IPv6 address
- `<MAC-1>` for a MAC address
- `<ID-1>` for a SID, GUID, or device identifier

The token map resets for each report. Recognizable process names, application names, and dump-file names remain visible for diagnostic context. Ambiguous names without a file extension may be redacted to protect identities. Privacy Mode cannot guarantee removal of arbitrary sensitive text embedded in Windows Event Log messages. Review every report before publishing it.

Privacy Mode also protects complete email addresses, DNS suffix/search-list
values, and proxy/PAC configuration values. WinHTTP native output and errors use
the `WinHTTP proxy details:` prefix so their payload can be protected regardless
of the Windows display language. The separate `Query status` reports whether
collection succeeded; it does not establish whether a proxy is configured.
Configuration tokens represent opaque values, not linked identities across
reports. Public DNS and HTTPS probe targets remain visible.

Combined reports always replace proxy URL credentials and sensitive query values with `<REDACTED>`, including when Privacy Mode is disabled.

Standalone scripts do not accept Privacy Mode. Their output remains raw and local.

## Findings and exit codes

Each combined report starts with `Findings Summary`.

Findings and collection metadata use these meanings:

- `OK` means a module completed with captured output and emitted no warning or error findings.
- `WARN` means a diagnostic signal or a collection limitation needs review.
- `ERROR` means a serious finding or execution failure occurred.
- `Indeterminate` means available signals do not justify a positive or negative diagnosis.

`MODULE_OUTPUT_INCOMPLETE` identifies an incomplete capture after a successful
module exit. The report retains captured output and the TUI flags the partial result.

Module completeness describes execution and output capture: `Success` with complete captured output maps to `Complete`; successful execution with incomplete output, non-zero exit, and timeout map to `Partial`; launch error and cancellation map to `Unavailable`. It does not infer source availability from finding-code names. Overall collection is `Unavailable` only when every module is unavailable, `Complete` only when every module is complete, and `Partial` otherwise. A completed process does not establish that every Windows data source was available.

`Source limitations` lists modules that reported a missing source or a capped
sample, even when execution is complete and there are no warning findings.
Check the relevant module for details. An empty list cannot establish Windows
health or guarantee that older records were retained.

Overall severity follows `ERROR` > `WARN` > `OK`.

Finding severity does not determine the wrapper exit code. Module execution failures return a non-zero code. A requested snapshot or incident action also fails when its required machine-data protocol is missing or damaged, even if the child process exited successfully. Valid unavailable source data remains explicit and does not by itself mean execution failed. Invalid arguments and output read/write failures also fail the action. An ordinary text report can therefore have `Partial` captured output with a successful child exit; inspect completeness as well as the exit code.

Internal finding protocol markers are removed before TXT and Markdown reports are written. Selected reviewed findings also include a short read-only next check in the TXT and Markdown summary. These checks are suggestions for verifying evidence, not diagnoses or automatic repairs.

## Module reference

### System Information

Collects operating system, CPU, memory, GPU, uptime, and system-drive information. The Graphics Adapters section in v0.2.0-beta.4 and later reports presence, driver provider and version, and Windows problem codes for display devices. Records are joined by instance ID in memory only, with bounded queries and explicit unknown or incomplete results. Driver-only records do not establish device presence, and a version alone does not establish that a driver is up to date. The Device Manager section combines confirmed problems from both PnP queries by instance ID. If the general inventory is capped or unavailable, explicitly present display devices can still contribute to the same finding. Privacy Mode preserves numeric driver versions in the System report. A bounded Device Manager context check reports selected nonzero problem codes for explicitly present devices (such as missing drivers or a device that cannot start). Disabled, absent, pending and unrecognized states do not independently create findings. Unknown or unavailable source data and capped results stay explicit. This additional text context does not extend the System snapshot schema.

```powershell
.\Invoke-WindowsDiagnostics.ps1 -System
pwsh -NoProfile -File .\scripts\system-info.ps1
```

### Security Posture

Reads Defender, Windows Firewall, Secure Boot, TPM, and BitLocker status. Recovery keys, key protectors, and hardening changes are not requested.
The BitLocker CIM fallback retains successful fields per volume. A failed
method includes its collection note and a `SECURITY_BITLOCKER_PARTIAL` finding.

```powershell
.\Invoke-WindowsDiagnostics.ps1 -Security
pwsh -NoProfile -File .\scripts\security-posture.ps1
```

### Performance Snapshot

Takes three short CPU load samples and two process samples. Current process activity is calculated from the `TotalProcessorTime` delta divided by elapsed time and logical processor count. A single high CPU sample is not a confirmed warning. Cumulative CPU time remains a separate metric. Process paths, owners, and command lines are not collected.

A successful `Win32_PageFileUsage` query with no records is shown as indeterminate runtime context. It does not establish whether a pagefile was intentionally disabled or configured for a later restart. No allocation, usage amount, or percentage is invented for that empty result. A failed query or invalid zero allocation still creates `PERFORMANCE_PAGEFILE_UNAVAILABLE`. The class describes [pagefile runtime state](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-pagefileusage), rather than configuration intent.

```powershell
.\Invoke-WindowsDiagnostics.ps1 -Performance
pwsh -NoProfile -File .\scripts\performance-snapshot.ps1
```

Standalone thresholds can be adjusted:

```powershell
pwsh -NoProfile -File .\scripts\performance-snapshot.ps1 `
  -TopProcessCount 20 -LowMemoryPercent 20 -HighCpuPercent 90
```

### Network Diagnostics

Collects adapters, addresses, DHCP, DNS, gateways, routes, WinINET/WinHTTP proxy context, and independent reachability signals.

```powershell
.\Invoke-WindowsDiagnostics.ps1 -Network
pwsh -NoProfile -File .\scripts\network-check.ps1
```

Optional standalone parameters:

```powershell
pwsh -NoProfile -File .\scripts\network-check.ps1 `
  -DnsTestName www.microsoft.com -HttpsEndpoint https://www.microsoft.com/ -IcmpTarget 1.1.1.1 -TimeoutSeconds 3
```

The wrapper exposes the same probes as `-NetworkDnsTestName`, `-NetworkHttpsEndpoint`, and `-NetworkIcmpTarget`. DNS uses the system resolver; TCP opens a connection to the HTTPS endpoint host/port without sending user data or an HTTP request; ICMP is optional evidence and cannot by itself prove internet failure. Results are `Reachable`, `Unreachable`, `BlockedOrFiltered`, `Indeterminate`, or `NotTested`. Use `-NoExternalNetworkTests` to skip DNS, external TCP, and external ICMP probes. Local adapter, route, gateway, and proxy collection still runs. Gateway checks
cover IPv4 and IPv6 when available. The CIM route fallback covers IPv4. When
that fallback finds no default route, the overall route state is `Partial`.

The module only uses the read-only `netsh.exe winhttp show proxy` form.

### Time Sync Diagnostics

Reads W32Time service state, domain membership, timezone, local and UTC time, configured source, verbose status, and optional Time-Service events.

```powershell
.\Invoke-WindowsDiagnostics.ps1 -Time
pwsh -NoProfile -File .\scripts\time-sync-diagnostics.ps1
```

Optional standalone events:

```powershell
pwsh -NoProfile -File .\scripts\time-sync-diagnostics.ps1 `
  -SinceDays 14 -MaxEvents 20 -IncludeTimeServiceEvents
```

The module only queries `w32tm.exe /query /source` and `w32tm.exe /query /status /verbose`. It does not configure or resynchronize time. Native output is decoded with the current Windows OEM code page.

Each query has a 10-second process deadline, followed when needed by separate bounded cleanup and stream-drain attempts. Windows process-provider delays can extend the total elapsed time. Both output streams are read concurrently; a timeout, read failure, or inherited open pipe preserves available text as partial output and creates an availability warning.

Local-clock detection uses exact English clock names or the invariant `0x4C4F434C` reference ID paired with a quoted `LOCL` or `LOCAL` token on the same line of a complete, successful status query. This recognizes local-clock status without a dictionary of translated source names. A bare numeric ID, zero ID, missing status, or ambiguous text does not establish a local clock or successful synchronization. Microsoft documents the [runtime reference ID](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-w32t/f60ebce0-df96-4c96-b40b-fdbd34a2c936) and a [local-clock status example](https://learn.microsoft.com/en-us/windows-server/networking/windows-time-service/windows-server-2016-improvements). Domain servers and the [VM IC Time Synchronization Provider](https://learn.microsoft.com/en-us/azure/virtual-machines/windows/time-sync) remain valid source context.

### Storage Status

Reads Windows-reported physical disk state, volume free space, and reliability counters when `Get-StorageReliabilityCounter` supports the device. Missing counters are normal for some USB, RAID, virtual, and controller-backed disks and are not a warning. This is not a complete SMART or NVMe diagnostic. No new serial numbers or device identifiers are collected. The default low-space warning threshold is 15 percent.

If neither the primary storage API nor its CIM fallback returns physical disk or volume data, `DISK_DATA_UNAVAILABLE` or `VOLUME_DATA_UNAVAILABLE` reports a `WARN` that the corresponding assessment could not be completed. These findings describe data availability, not a confirmed disk health or free-space problem. A successful fallback does not create an availability finding.

```powershell
.\Invoke-WindowsDiagnostics.ps1 -Disk
pwsh -NoProfile -File .\scripts\disk-health.ps1
```

Custom threshold:

```powershell
pwsh -NoProfile -File .\scripts\disk-health.ps1 `
  -LowFreeSpacePercent 20
```

### Crash and Hang Diagnostics

Reads Application Error, Windows Error Reporting, Application Hang, BugCheck, available Reliability Monitor records, and dump-file metadata. Records are merged when they refer to the same Event Log record or share a
valid report ID and compatible failure details. Nearby records from different
sources without confirmed shared identity remain visible and are flagged as
possible duplicate reporting. The report groups remaining records by component,
failure type and code. Ambiguous records alone do not establish repeated failures. Dump contents are never read.

The default lookback is 7 days. A single application crash older than 24 hours remains context; recent or repeated failures can create `WARN`, while `ERROR` is reserved for repeated recent BugChecks. If Reliability Monitor is unavailable, Event Log remains the assessment fallback. Individual unavailable sources remain context; `CRASH_ASSESSMENT_UNAVAILABLE` appears only when all four crash Event Log sources and Reliability Monitor are unavailable. Dump metadata never substitutes for those assessment sources.

```powershell
.\Invoke-WindowsDiagnostics.ps1 -Crashes
pwsh -NoProfile -File .\scripts\crash-hang-diagnostics.ps1
```

Custom bounds:

```powershell
pwsh -NoProfile -File .\scripts\crash-hang-diagnostics.ps1 `
  -SinceDays 14 -MaxEvents 100 -MaxDumpFiles 10
```

### Event Log Check

Reads and groups recent Critical and Error events from the System and Application logs. Groups include provider, Event ID, level, count, first and last occurrence, and one representative message.

The default lookback is 24 hours. Each primary log keeps up to `-MaxEvents`
context events (default 50). One extra matching record detects truncation, so
exactly 50 records still count as a complete query. TXT, Markdown and JSON
use the same result. Most Critical and Error events remain context. The dedicated System log queries each retain up to 128 records for their ID and severity (Kernel-Power 41 critical and NTFS 55 error), then verify the provider. Partial history identifies capped IDs. `EVENT_LOG_ASSESSMENT_UNAVAILABLE` appears only when the System log, Application log, and both dedicated signal queries are unavailable.

Two independent WHEA queries collect up to 20 critical/error events and up to 20 warnings. A burst of warnings cannot displace an older error from the summary. Only critical/error events can create a WHEA finding. Each query reports its own limit or availability issue. Event logs do not establish which physical component failed. The WHEA section is supplementary text, not an extension of the existing structured snapshot or incident schema.

```powershell
.\Invoke-WindowsDiagnostics.ps1 -Events
pwsh -NoProfile -File .\scripts\event-log-check.ps1
```

### Services and Startup

Checks service states, startup entries, and scheduled tasks. The main wrapper enables both optional inventories so the title matches the work performed. Startup entries include registry `Run` sources in both registry views plus the user and common Startup folders. Each row reports `State`, `State source`, `Source type`, `Location`, `Name`, and `Startup Command Line`. A registered entry is not necessarily active: only recognized `StartupApproved` records are reported as `Enabled` or `Disabled`; missing, malformed, inaccessible, or unknown records remain `Unknown` and do not create findings.

`Auto + Stopped` alone is displayed as `Indeterminate`, because trigger-start, delayed, conditional, and intentionally idle services can be stopped normally. Pending states are suspicious context; findings require a stronger signal such as an actionable service exit code or the explicitly documented critical RPC service being disabled. Exit code `1077` (not started since boot) remains context. An unavailable core `Win32_Service` inventory creates `SERVICE_INVENTORY_UNAVAILABLE`; unavailable startup entries and scheduled tasks remain context. Scheduled task results distinguish zero, not-yet-run (0x00041303), other documented lifecycle states, unknown results and nonzero results to review. Routine lifecycle entries are counted without listing every task. Other nonzero results remain context.

Scheduled task detail collection uses batches of 32 when pipeline input is available. Missing or ambiguous results get individual lookups. A 10-second budget stops new batches and retries, and the report lists how many tasks were skipped. An in-progress Windows call can finish after the budget. The module timeout still applies. The standalone `-MaxItems` setting limits displayed rows only.

```powershell
.\Invoke-WindowsDiagnostics.ps1 -Services
pwsh -NoProfile -File .\scripts\services-check.ps1
```

Optional standalone checks:

```powershell
pwsh -NoProfile -File .\scripts\services-check.ps1 `
  -IncludeStartup -IncludeScheduledTasks
```

### Windows Update

Reads Windows version, recent installed updates, reboot indicators, update-related service context, and confirmed Windows Update installation or download failures. Matching failures are grouped with timestamp range, source, Event ID, update identifier or title, error code, and count.

The default failure lookback is 30 days. WDT retains up to 500 matching events per channel independently of the displayed group limit. A capped channel is marked in the report and as partial in structured data. Counts and first/last timestamps describe the collected sample. A stopped update-related service does not create a warning by itself because Windows can start manual and trigger-start services only when needed. A finding requires a confirmed recent failure, an update-specific pending reboot indicator, or an explicitly unavailable core update infrastructure state. Individual source failures remain context; `WINDOWS_UPDATE_ASSESSMENT_UNAVAILABLE` appears only when both failure logs, service inventory, and both update-specific reboot checks are unavailable.

```powershell
.\Invoke-WindowsDiagnostics.ps1 -Updates
pwsh -NoProfile -File .\scripts\windows-update-check.ps1
```

Use `-IncludeEventLog` with the standalone script to include representative event messages in addition to the grouped failure fields.

### Finding code migration

This signal-quality update removes generic-severity findings and consolidates source availability at assessment level. Consumers of finding codes should use the following migration:

| Previous code | Current behavior or code |
|---|---|
| `RECENT_CRITICAL_EVENTS`, `RECENT_ERROR_EVENTS` | Generic events are context; documented matches use `EVENT_UNEXPECTED_SHUTDOWN` or `EVENT_FILE_SYSTEM_CORRUPTION` |
| `EVENT_LOG_SOURCE_UNAVAILABLE` | `EVENT_LOG_ASSESSMENT_UNAVAILABLE` only when System, Application, and both dedicated signal queries are unavailable; individual failures are context |
| `WINDOWS_UPDATE_EVENT_ISSUES` | `WINDOWS_UPDATE_INSTALL_FAILURE` or `WINDOWS_UPDATE_DOWNLOAD_FAILURE` |
| `WINDOWS_UPDATE_SERVICE_ISSUES` | `WINDOWS_UPDATE_INFRASTRUCTURE_UNAVAILABLE` only for the core-service rule |
| `WINDOWS_UPDATE_SOURCE_UNAVAILABLE` | `WINDOWS_UPDATE_ASSESSMENT_UNAVAILABLE` only when both failure logs, service inventory, and update-specific reboot checks are all unavailable; individual failures are context |
| `SERVICE_STATE_CONFIRMED` | `SERVICE_EXIT_CODE_NONZERO` or `CRITICAL_SERVICE_DISABLED`; pending state is context |
| `SERVICE_INVENTORY_UNAVAILABLE` | Retained for unavailable core `Win32_Service` inventory |
| `STARTUP_SOURCE_UNAVAILABLE`, `SCHEDULED_TASK_SOURCE_UNAVAILABLE` | Unavailable optional inventory is context only |
| `CRASH_APPLICATION_EVENTS_UNAVAILABLE`, `CRASH_BUGCHECK_EVENTS_UNAVAILABLE` | `CRASH_ASSESSMENT_UNAVAILABLE` only when all crash Event Log sources and Reliability Monitor are unavailable; individual failures are context |
| `CRASH_DUMP_METADATA_UNAVAILABLE`, `CRASH_RECENT_DUMPS_FOUND` | Dump availability and presence are context only |

`PENDING_REBOOT`, `CRASH_APPLICATION_FAILURES_DETECTED`, and `CRASH_BUGCHECK_DETECTED` are retained. Their evidence now includes grouped counts and timestamps; crash severity also accounts for recency and repetition.

## Troubleshooting

### Script execution is disabled

Use a process-only bypass:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File .\Invoke-WindowsDiagnostics.ps1
```

This does not modify persistent execution-policy settings.

### `pwsh` is not recognized

PowerShell 7 is optional. Use the built-in Windows PowerShell command:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File .\Invoke-WindowsDiagnostics.ps1
```

### ASCII appears instead of the Unicode logo

Check the active output encoding:

```powershell
[Console]::OutputEncoding.WebName
```

An OEM value such as `cp866` intentionally selects the ASCII fallback. A compatible interactive host can be tested with:

```powershell
$env:WDT_TUI_LOGO = 'unicode'
.\Invoke-WindowsDiagnostics.ps1
Remove-Item Env:WDT_TUI_LOGO -ErrorAction SilentlyContinue
```

### The interface asks for a larger terminal

Resize the terminal to at least `40x18`. Use `110x28` or larger for the full Wide dashboard.

### Some values are unavailable

Run from an elevated terminal only when the missing source is important and you understand the additional access. The toolkit continues when individual read-only sources are unavailable.

### The report contains warnings

A warning describes observed state. Read the evidence in `Findings Summary` and the corresponding module section. The toolkit does not apply a fix automatically.

### Russian `w32tm` text is unreadable

Use the current version of the toolkit. It launches `w32tm.exe` with redirected streams and decodes output using the Windows OEM code page instead of PowerShell's native pipeline.

## Validate the repository

PowerShell 7:

```powershell
pwsh -NoProfile -File .\scripts\validate.ps1
```

Windows PowerShell 5.1:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File .\scripts\validate.ps1
```
