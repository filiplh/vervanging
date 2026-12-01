# Sources

`factory-hunt` is written for the factory. No file here is copied from a third party; the idea below was adapted, and
the wording is new.

## Adapted: the bug-hunter quickstart in anthropics/skills

| Field | Value |
| --- | --- |
| Repo | https://github.com/anthropics/skills |
| Commit | `e4bb5d960d87126ff3b3a8af1a104b7db67560ba` (16 Nov 2026) |
| Licence | Apache-2.0 |
| File read | `skills/claude-api/shared/managed-agents-quickstarts/bug-hunter.md`, in full; `skills/claude-api/LICENSE.txt` |
| Run-time behaviour | none: plain instructions, nothing fetched, no package run. Read through `gh api` at the commit above; nothing was executed |
| Taken (idea, reworded) | for code with no running app: read every line; check each function against what its name, docs and callers promise; look for the quiet kinds of defect (wrong defaults and return values, dropped branches, swapped arguments, wrong constants); try a suspicion with a quick experiment in a temp folder; a second pass that looks only for what the first did not list. These are the "Code-reading depth" in `references/areas.md` |
| Not taken | the fan-out into many slices and many agents, the separate prover agents, the scoring and candidate cut-offs, the cloud environment and the report format: here an area has one hunter and one pass |

When the source changes, re-read it at a new commit before taking anything more, and update this file.
