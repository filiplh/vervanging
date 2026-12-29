# Tools the factory uses

| Tool | Operation | Parameters the factory sets |
| --- | --- | --- |
| `orchestrator_capabilities` | `resolve` | none; `search` to find a model the short list omits |
| `t3_thread_read` | `check-home`, `read-child`, `recover-403`, `launch-lead`: the new lead's home and answer | `threadId`, `view`, `limit`, `maxCharsPerItem`; `beforePosition` to page back through a history |
| `t3_project_list`, `t3_project_read` | `check-home` | `projectId` |
| `t3_thread_list` | finding a child by its run id ([`t3.md`](../t3.md#find-a-child-by-its-run-id)) and an office start cut short ([`t3.md`](../t3.md#a-call-cut-short-in-an-audit-office)); `launch-lead`: the highest lead number among this project's titles, and the search for the planned title before a retry ([`handoff.md`](handoff.md#the-new-leads-title)) | `titleContains`, `includeSubagents`, `projectId`; `cursor` (the last answer's `nextCursor`) for the next page |
| `delegate_task` | `start` | `title`, `role`, `isolation`, `mode`, `target`, `task`, `clientRequestId` |
| `task_status` | `result` | `taskId` |
| `t3_thread_send` | `continue`, `notify`, `relay`, `recover-403`, `launch-lead` (the new lead's wake, the handover or stop message), fallback reports | `threadId`, `message`, `mode`, `clientRequestId` |
| `task_cancel` | `cancel` | `taskId`, `reason` |
| `link_pull_request` | `link-pr` | `url` |
| `watch_pull_request` | `watch-pr` | `url` |
| `unwatch_pull_request` | `unwatch-pr` | `url` |
| `list_thread_pull_requests` | handoff | `threadId` |
| `t3_background_wait` | `watch-run`, `heavy-gate`: the lead marks its thread as working while its background command runs | `taskIds` |
| `schedule_task` | `back-off` wake: arm, and move by `scheduledTaskId`; `night-wake`: arm; `follow-up`: create, and rebind by `scheduledTaskId` from the new lead's thread; `launch-lead`: the handoff's deadline wake, a follow-up | `title`, `schedule` (`type: "once"`, `runAt`; or `type: "fixed_time"`, `timeOfDay`, `weekdays` for a follow-up), `bindToCurrentThread`, `prompt`, `clientRequestId`, `scheduledTaskId` |
| `list_scheduled_tasks`, `delete_scheduled_task` | `back-off`, `night-wake`, `follow-up`: list, remove a wake or task, clean up at a handoff | `scheduledTaskId` |
| `preview_open`, `preview_recording_start`, `preview_recording_stop`, `t3_preview_close` | `record` (a `ui` flow) | `target` (`kind: "environment-port"`, `port`, `path`), `reuseExistingTab: false`, `tabId` |
| `preview_navigate`, `preview_snapshot`, `preview_act`, `preview_wait_for` | `record`: the flow's steps, inside the recorded tab | `tabId` and each step's own parameters |
| none: the lead's own shell | `refresh-usage` | `factory-usage refresh claude --model <model id>`, as [`t3.md`](../t3.md#refresh-usage) says |
| `t3_thread_update` | `launch-lead`: the outgoing lead adds its end date to its own title, right after the handover message; a stopped new lead marks its own ([`handoff.md`](handoff.md#the-outgoing-leads-end-date)) | `action: "rename"`, `title`; never `threadId` (only its own thread) |
| `t3_thread_launch` | `launch-lead`, fallback | `title`, `message`, `modelSelection`, `clientRequestId`; `workspaceStrategy` in the fallback, and in `launch-lead` when the new home is a worktree ([`handoff.md`](handoff.md#the-new-leads-home)); `projectId` only in the fallback |
| `t3_thread_wait` | `launch-lead`: the wait for the new lead's home check, until the deadline at most ([`handoff.md`](handoff.md#the-new-leads-home-check)) | `threadId` |
