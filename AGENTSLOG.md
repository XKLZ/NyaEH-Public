# Agent Log

- Release-only work reuses development acceptance instead of rerunning functional suites or repairing QA probes. Keep packaging, signature, payload and remote-update integrity checks, and report unverified coverage without turning it into a pass.
- Release notes after 1.6.2 use the development guide's categorized CHANGELOG template, reused as GitHub Markdown and equivalent inline Sparkle HTML. Keep recurring platform/signing disclosures in installation and packaging documentation, retain upgrade warnings, and leave earlier published notes unchanged.
- Public update checks go directly to Sparkle's signed raw feed without a GitHub API access gate. The update-feed diagnostic uses system networking; the separate tag-translation diagnostic retains its download URL and app proxy. Never treat connectivity as signature or installation acceptance.
- Ordinary public releases are not prereleases. Verify the draft asset before publication, then sign and push the feed separately. Source and ZIP audits now reject Python caches, which can embed local build paths; release type does not imply Apple notarization.
- The public Xcode shell uses a layered Icon Composer AppIcon. The candidate builder rejects bundles missing its compiled icon files or icon metadata.
- This snapshot starts a new public history. Tests must generate their fixtures; do not import private data or historical release assets.
- The standalone packaging project lives in `Packaging/NyaEH`. Public updates are anonymous and must never access the private channel's saved token.
- Publish from this repository only. Its signed appcast uses anonymous GitHub Release asset URLs and the independent public Sparkle key. Verify the release ZIP before publishing each feed entry; never copy older private assets or Git refs.
- Shared card menu commands resolve the displayed edition in the current catalog. Group navigation targets stable series/version IDs, including groups whose other editions are hidden.
- Work detail keeps one active character shelf per route. Assigning a character from its unclassified list adds a book-scoped tag and refreshes derived evidence in the same database transaction.
- Direct Swift tests and QA share registered, process-leased fixture cleanup. Ordinary unit failures retain output only. The scratch verification entry owns disposable build projects separately from shared caches and explicitly exported evidence.
- v23 records actual book membership changes for seven-day backup eligibility. The installation inventory owns backup locations and cross-kind retention outside the restorable database. External manager imports create one local rollback package after source validation.
- The work-topic display projects edition-level character claims into version-group slots. Its unclassified queue and tag edits retain individual edition identities.
- Character topics use the same edition-level evidence and visible-primary slots across their work shelves. Portrait pixels and palette share a revision, and visual-profile writes advance that revision even within one clock tick.
- One character visit owns a stable presentation host across peer changes. Route identity follows the last prepared character while shared works retain their local layout and anchor.
- Character Hero UI verification uses the repository-owned window-local driver and checks QA inputs before launch. Each work plaque hosts its character stack. One route-local introduction expands from the selected panel’s current portrait and retains its progress across handoffs.
- The development-only merged topic preview reuses both detail snapshots. Its overview folds visible editions once across all sections. The shared Hero and each subpage’s reading position belong to the preview visit. The `unified-topic` verification entry exercises both debug entry points in a synthetic library.

- Formal work and character routes now open the same merged browser as the development pickers. The navigation visit retains browsing state while a book covers the topic and releases it when the topic leaves the path.
- The opt-in `topic-scroll` QA scenario measures endpoint settling and changed-frame intervals in the topic window. A frozen SwiftPM Debug build can use the same input sequence for a before-and-after comparison.
- v24 adds fixed smart-import member snapshots, durable candidate review, per-book gallery choices and organization review history. Explicit confirmation commits the entire batch before version analysis.
- The SwiftPM import-test launcher owns a persistent project-local data root and plist preferences. The manual host accepts user-selected archives and uses its own process identity for restart.
- Smart-import confirmation checks the revisions of the whole fixed batch and applies eligible page-checked preselections atomically. History distinguishes individual and whole-batch choices.
- Project-plist import testing creates, resolves and renews ordinary directory bookmarks. Its restart probe reuses the first process's bookmark and checks draft preservation on resolution failure.
- Smart import keeps independent request intervals for search pages and gallery details across books. Search continuations belong to the review draft and advance only on request. Candidate display order and whole-batch automatic eligibility are independent.
- v25 persists per-execution task history with a 50-ended-run retention window. Smart-import cards follow their original batch transactions and keep the full import history independent. Keyword requests normalize their outgoing text to NFC while review evidence retains the original input.
- Home arrival days and import history share date-scoped edition searches. History derives the range from member arrival snapshots. Date edits preserve the pending 350 ms text search. The native field owns IME composition, the catalog owns query cancellation, and explicit tag, scope and mode choices search immediately. `./script/verify.sh search-filters` checks both native navigation paths.

- Category recent-arrival sorting aggregates linked editions at tag-summary query time. The category-toolbar verification command exercises the centered selector, right-side controls and native search in an isolated window.
- The management-toolbar scenario exercises the series, version and book-detail actions through navigation, native overflow and compact candidate sheets.
- Root toolbar layouts declare stable capsule and item identities. A shared window coordinator measures native frames and animates their changes across all sidebar destinations. The root-transitions probe records representative arrangements and checks the retained native task button, all pairs of sidebar destinations, interrupted navigation and reduced motion.
- Unpinned Search shares one native editor between its scrolling input row and the leading toolbar space. The measured toolbar geometry drives both the editor and its glass panel. Keep the scrolling source anchor stable as filters collapse; editing at the top retains the responder through result changes.
- Full QA now requires an explicit `verify.sh run`. A bare invocation exits with usage, and standalone host options skip the full test suites. Development handoffs use evidence for the requested behavior, including user confirmation.

- Home and Search hand their shared glass backgrounds to the native toolbar during ordinary layout and resizing. Window measurements still serve route morphs, search docking, task popovers and overflow menus.
- The window resolves its toolbar from the root and topmost detail. Native controls draw at rest and during resizing. During navigation their registered artwork follows the measured glass capsules. The same task-center responder survives pushes and pops.
- The isolated search-covers window scenario exercises cover layout and member navigation with its own series, edition and cover-image fixtures.

- Work topics group visible overview slots by the union of artist or group tags on their in-work editions. The navigation visit owns the per-work selections and restores each subgroup independently.
