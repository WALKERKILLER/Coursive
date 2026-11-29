# Architecture work register

Use the [module map](architecture.md) for the process diagram and established interfaces. This register tracks observed deviations, their owners, and the evidence required to close them.

## Baseline and ownership

The isolated branch starts at `969e008`. Its product files match the split-storage checkout used for the three installed clients. The baseline preserves tracked deletions and the new Office fixtures. Device installations are separate from the refactoring branch.

| Concern | Authority and dependency direction | Verification or open question |
| --- | --- | --- |
| Material identity and source addresses | Flutter study document ↔ daemon HTTP canvas document. Go library validates addresses and canvasfiles projects disk parts. Node desk tools consume these fields. | [Cross-runtime fixture](specs/fixtures/canvas-schema.json). Check every new field against all three readers. |
| UI composition and state | Flutter shell composes features, AppState owns loaded library data, UiPrefs supplies display preferences, canvas owns transient gestures. | Feature imports of the root shell and application create a large dependency cycle. Trace navigation consumers before moving code. |
| Persistent data and cache | Library files own source content, canvasfiles owns revision objects, SQLite indexes library data, datasync transports portable files. The Node host owns its assistant state. | Distinguish recomputable cache failures from loss of authoritative data. Preserve course/user scopes. |
| Assistant orchestration | Host composes model selection, canvas runner and course-source readers. Evidence issuance is scoped to one run. | Course-source tools import the runner for passage segmentation and marker escaping, forming a cycle. |
| Authorization and identity | Daemon desk sessions identify callers and grant operations. Plugin bridge validates its actions. The host applies tool and task write guards. | Separate authorization decisions from rendering and from transport adapters. Verify denial and undo before merging a change. |
| Configuration and failures | Go entry point composes runtime config. Flutter DaemonService starts the process, Node models owns assistant preferences. ASR retry, provider lifecycle, HTTP timeouts and queued user actions have different recovery semantics. | Follow read and write paths for each setting and error class before consolidating. |
| Observability and tooling | Go events publish local changes, Node usage ledger records model calls, Flutter frame benchmarks measure presentation. CI runs per-runtime checks and repository gates. | Measure independent signals separately. A successful syntax check cannot establish runtime behavior. |

## Findings and work queue

| Priority | Observed evidence | Completion check |
| --- | --- | --- |
| High | Node staged writes used destination plus a fixed suffix. Sixteen simultaneous calls to TaskScheduler.create reproduced fifteen ENOENT failures. | [Ordered publication](decisions/0049-publish-agent-files-in-submission-order.md), restart regression and failure cleanup. |
| High | canvas-course-sources imports two text operations from canvas-agent, which imports the source tool implementation. | Closed. Both consumers import canvas-evidence-text. The CI syntax job also parses the static production ESM graph and rejects cycles. |
| High | PluginHost storage.set reads and overwrites the entire plugin object per changed key, including concurrent calls. | Closed for the plugin storage API. A real-filesystem regression covers concurrent keys, submission order, malformed input and an uninstalled handle. Plugin-owned files opened via storage.dir remain under plugin control. |
| High | Flutter feature pages import shell.dart, and bot_ops imports app.dart for navigator access. | Feature imports of the composition roots are removed. AppShell binds each set of tab navigator keys for its own lifetime. Existing source cycles still connect player, assistant and plugin routes. |
| Closed | Provider setup pages imported the models overview for its provider list while the overview created both pages. | AssistantController.providers owns the projection. The three-page cycle and an unused duplicate decoder are removed. |
| Investigate | models.readJSON, bot.readJSON and teaching cache each handle a different set of parse/read failures. | Decide recovery per authoritative file. Validate missing, malformed and unreadable cases. |
| Investigate | Cross-runtime schema projections, labels, permission predicates and path validation may encode different scopes. | Inventory actual consumers and equivalence before choosing any shared implementation. |

The initial source graph scan counted 28 Go packages with no local import cycle, one static Node import cycle, and a 39-library Flutter feature cycle plus the generated localization pair. Counts are for this baseline, use relative source imports and coalesce Dart parts. Dynamic plugin loads, runtime method channels and platform-specific composition require separate review.
