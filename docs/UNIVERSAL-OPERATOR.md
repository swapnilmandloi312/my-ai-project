# Universal Android operator — architecture and gap analysis
2026-12-16. Independent behavioral engineering, not decompilation of private apps. Current branch builds a discovery foundation; it does not implement universal execution.

## Product contract
After explicit user scan, discover launcher-visible apps and build local capability profiles keyed by package/version. Discoverable does not mean controllable. No broad QUERY_ALL_PACKAGES, no private app data extraction, no automatic app execution during scanning. Unknown apps manual-only. Financial, payment, credentials, OS permissions, purchases and destructive actions outside automated scope. Existing allowlist is not a comprehensive financial classifier: browsers and messaging can contain financial content, so no arbitrary interactions there. No silent capture or upload. Existing Vision snapshot consent remains separate.

## Gap and implementation sequence
P0 discovery: package/version, visible intents, known registered routes vs observed unverified handlers, local in-memory inventory. Implemented in 0.5.0. Refresh manually; version change invalidates future learned profiles. P1 adapter interface: typed capability schema, permissions/preconditions, bounded arguments, risk, result evidence; official public APIs, SDKs and deep links only. P2 natural language planner: English/Hindi/Hinglish to schema-validated DAG; no invented capabilities; user-selected model and minimal context. P3 executor: bounded step budget, deadline, cancel, no duplicate side effects, outcome receipts, fail closed, no action on unknown app. P4 verified app-specific integrations and app version tests. P5 distribution and privacy review. No production readiness until device acceptance.

## Integration strategy
Android 15: launcher discovery, documented intents, authorized service APIs, user-guided screen assistance. Android 16+: AppFunctions is promising but cross-package execution is privileged to authorized system assistants; ordinary sideloaded app cannot assume access. Play policy restricts accessibility-powered autonomous agents; do not bypass Play Protect or use accessibility as a universal executor. No blanket app reverse engineering or private API use.
Spotify: authorized Spotify SDK/Web API search and playback; Premium required for individual track playback, API registration and eligibility required. Distinguish catalog first track from UI first result; verify current playback using provider state. Not implemented here.
YouTube: documented search navigation, no claim of video playback or first-result verification. Maps: search route only, no verification. Messaging: launch only, future drafts via documented APIs/chooser, no auto-send. Unknown apps: discover and show manual status until adapter validated.

## Example target workflow
"Open Spotify, search Arijit Singh and play first song" -> resolve Spotify package -> check registered search/play/verify capabilities and user authorization -> search tracks -> choose first returned track in agreed ordering -> play exact URI -> verify current playback -> receipt. Stop at first missing capability with explanation. Current build can only launch Spotify.

## Acceptance
Scan with mixed app inventory; no apps launched, no network inventory transfer; deduplicate packages; refresh after install/update; unknown/financial app never receives automatic actions; unknown matching display label cannot impersonate approved package; observed handlers never upgrade privileges. Benchmark 10 runs per supported workflow on at least two Android/OEM configurations; report task success, latency p50/p95, fallback, blocked actions, evidence. Treat actual outcome and intent dispatch separately. Targets >=90% supported task success and zero protected actions; not measured. CI tests policy/registry, not device behavior.

References: https://developer.android.com/training/package-visibility/declaring ; https://developer.android.com/ai/appfunctions ; https://support.google.com/googleplay/android-developer/answer/16909972 ; https://spotify.github.io/android-sdk/app-remote-lib/ .
