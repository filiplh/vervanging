# Deploy contract

Contract version: **3** (3: only a version-tagged commit supplies the checker and starts the range, rule 2; 2: every
release gets a version, rule 5).

What every deploy target must provide, whatever the platform. `factory-lead`, `factory deploy`, `factory doctor` and
the merge gate point here; they do not restate it. A project describes its targets in the `deploy` section of
`factory.yaml`. Each target names a **recipe**: a folder under `recipes/` (in a project: `.factory/recipes/<recipe>/`)
that knows how to build, deploy, smoke-test and roll back on one platform. A recipe is written the first time a project
needs its platform, and it must meet every rule below before it merges.

Terms:

| Term | Meaning |
| --- | --- |
| Target | One thing that gets deployed, such as a web app or an app for one store: a key under `deploy`. |
| Environment | Where a target runs: `preview`, `staging` or `production`. A target has at least one. A store target has `testflight` and `app-store` instead ([Store targets](#store-targets-the-store-app-variant)). |
| Deploy | Putting one build of one commit into one environment. |
| Release | A deploy to `production`. |
| Rollback | Putting the version that was live before back into an environment, without a new build. |
| Live version | What the platform says is running now. The platform's own record is the truth, never a file in the repo. |

## What every target provides

A store target (an app that reaches its users through a store's review) meets the
[store-app variant](#store-targets-the-store-app-variant) in place of rules 1, 3, 4 and 5; every other target meets
the rules below as written.

### 1. Environments

- The environments come from `deploy.<target>.environments` in `factory.yaml`, each with a `when` trigger, an `approve`
  mode and, where it has one, a `url`.
- A recipe lists the environments and the triggers it supports (see [How a recipe declares itself](#how-a-recipe-declares-itself)).
  `factory doctor` refuses a target that asks for an environment or trigger its recipe does not support.
- `preview` is never a release: it builds a pull request's **head commit** (not the merge commit the host may offer),
  and everything it records (the version's tag, its message, the comment) names that same commit. It never touches
  production traffic, and it is opt-in (`pr-label:<label>`) so it costs nothing until someone asks for it.
- An environment whose recipe needs a URL for its smoke check must set `url`.
- **A `runs_on: machine` recipe supports the `manual` trigger only, for now.** Nothing on the machine listens for
  merges, nightly runs or labels, so such a recipe lists only `manual` in `environments`, and `factory doctor` refuses
  `merge`, `nightly` and `pr-label:<label>` for its targets. A machine recipe that adds another trigger changes this
  rule first.

### 2. A build from a green gate, on the exact commit

- **Releases build only commits on the default branch that passed the gate, and the release proves it for the exact
  commit.** That a commit belongs to some merged pull request proves nothing: the pull request may have merged outside
  the gate, or its content may differ from what the gate tested. The commit each trigger releases:

  | Trigger | The commit | Extra proof besides the gate chain |
  | --- | --- | --- |
  | `merge` | the merge commit the push brought | none |
  | `nightly` | the commit the nightly run tested | the nightly CI run on that exact commit concluded green |
  | `manual` | the tip of the default branch | none |
  | `pr-label:<label>` | the pull request's head | none: previews are not releases and need no proof |

- **The gate chain.** For every first-parent commit from the start of the range (the live commit, or the one in its
  place: see "Which checker proves it" below) to the released one, or only the released commit when no commit can start
  it, the release shows all of this, and refuses (fails, changing nothing) when any link is missing. **The proof is
  time-ordered:** each record must already have existed, and been in force, at the moment it was relied on, and nothing
  still visible on the pull request may contradict it. A chain completed afterwards proves nothing.
  1. a pull request was merged into the default branch **as this exact commit** (its merge commit SHA is this commit);
  2. **the gate record in force at the merge** (the latest gate record written no later than the merge) is for the
     pull request's final head and says `result=pass`, and it is the last word: no gate marker of any kind is later
     than it. `factory gate` writes it when it passes, just before it merges, with full 40-character SHAs:
     `<!-- factory:gate head=<head SHA> base=<base SHA> result=pass checks=<ci|local> evidence=<comment id|-> -->`.
     A head that was gated, pushed over and pushed back is refused, since the record in force is for another head;
  3. the commit's first parent is that base, and the commit's tree is the head's tree: the merged result is exactly
     what the gate tested (squash merges of an up-to-date head, the core's merge method, meet this);
  4. **the checks as they stood when the gate record was written** back it, following the merge gate's table in
     `factory-yaml.md`. **Nothing is judged in aggregate:** every check (by app and name) and every commit status
     context needs its own evidence in force at that moment, so one green check never stands in for another that
     was still running, failing or unknown. Every attempt and every page is read; a listing that returns fewer
     items than it says it holds refuses. For each check:
     - the latest attempt finished by then is the one in force, and it must have passed;
     - no attempt may have been running when the gate record was written or at the merge (an attempt runs from its
       start to its completion; an unknown start counts as before the gate), and none may be unfinished now;
     - a failure is only superseded by a re-run in the same check suite (the same workflow run), and no attempt may
       have failed since;
     - a check whose first attempt started after the merge was not part of what was gated: it only counts if it
       fails.

     For each status context, the latest status reported by then must be `success`; a context first reported
     afterwards counts as having been running (a status has no start time) unless its history starts with
     `pending`; it may not have been pending at the merge, and may not have failed since. With `checks=ci`, at
     least one check had run and succeeded by then, and every check in force had passed: a job that concluded
     `skipped` or `neutral` counts as passed, as `success` does, and a job the CI service never started does not.
     With `checks=local`, local evidence is accepted only where CI did not run, check by check (a job the CI
     service refused to start, for billing or a spending limit, or no job at all; never a job that was running or
     had failed), and the comment
     `evidence=<id>` holds an evidence record written before the gate record, as `factory verify` writes it:
     `<!-- factory:evidence head=<head SHA> tree=<tree SHA> result=pass -->`. `tree` is the git tree the checks
     ran on, full 40 characters (`git rev-parse <commit>^{tree}`), and `head` the pull request's head when they
     ran. **The tree is what was tested:** the record counts for the gated head when its `tree` is that head's
     tree, whichever commit carried it (a batch gate's combined tree, a head updated to identical content), and
     never otherwise, not even for the head it names; one byte of difference is another tree. A record without
     `tree` (written before this key existed) counts for its exact `head` only. Every later evidence marker must
     say the same: `result=pass`, for the gated head or its tree. **Local evidence never overrides a job that ran
     and failed.** Which entries the evidence holds for each check that did not run (a check's own command, a
     `ci.external` job's steps, or, for a `ci.external` job GitHub refused, the checks its entry's `covered_by`
     names) is the merge gate's rule 2, which judges it before it writes the gate record; a skipped job of a
     workflow no list names, which the PR leaves unchanged, needs none there. The release reads the record and the
     checks, not `factory.yaml`, and decides the same way check by check: a refused job counts only under
     `checks=local`, a skipped one counts as passed under either kind (also one skipped because a job it needs was
     refused), and one that failed, timed out or was cancelled refuses whatever the evidence. Whether a
     `ci.external` job is red on the default branch (the merge gate's rule 1, where a job skipped only because GitHub
     refused jobs it needs is not run, and not red) is the gate's alone: the release reads no workflow run of the
     default branch, so it decides the same whichever way that run went. A recipe's own deploy jobs (its `ci_jobs`)
     are not checks, and the two readers treat them differently: the release skips the ones its recipe passes with
     `--ignore-check` (those that run on a pull request), while the merge gate never reads `ci_jobs` and judges them
     like every other check on the head, so one that ran and failed blocks the merge until it is re-run (see what
     each reader does with `recipe.yaml`, under "How a recipe declares itself");
  5. **the review in force when the gate record was written** (the latest review record written before it) is of
     that exact head (full SHA), or carries over to it (below), with `verdict=merge`, no open P0–P2 and no
     unresolved merge-blocking human gate, and every review marker later than it says the same (a clean merge
     review of the gated head or of the reviewed one). So a review posted only after the gate or the merge, open
     findings at the gate with a clean review afterwards, and a review that turned dirty or stale later all refuse.

     **A review carries over clean merges of the default branch, a version raised in them or in one commit before
     them, and nothing else.** A review of head R stands for a later head H only when every first-parent commit from
     R to H (but the version commit below) is a merge of two parents whose second parent is a commit of the default
     branch (an ancestor of the gate record's base) and whose tree is exactly git's own conflict-free merge of its
     two parents (`git merge-tree --write-tree`, the default strategy), which the release recomputes. **One change
     inside the merge is allowed: a version.** The merge may set the `version` line of a version file
     (`.claude-plugin/plugin.json`, at the root or in any folder, where the factory core keeps its version) to a
     version higher than both parents' (`X.Y.Z`, compared number by number), and must leave everything else as git
     merges it, in either case:
     - git's merge conflicts in that one path only, a conflict of content: every other file is git's, and that file
       is git's conflict-free merge of the three sides once each side's version line carries the resolved value;
     - git's merge is clean (for example, both sides made the same bump): every other file, and every other byte of
       that one, is git's.

     The release recomputes that too (`version_only_merge()` in `factory-release-check`). **The same raise may be a
     commit of its own** (as when main has not moved since R): the first commit after R alone may be one non-merge
     commit on R that changes only the `version` line of a version file, to a version higher than R's and the
     default branch's (on the merge bases of R and the gate record's base), every other byte and file as R has them;
     merges as above may follow it (`version_only_commit()`). Any other conflict, any other resolution, any other
     edit made inside the merge, a merge of any other branch, any other commit between R and H (a fix, a lead
     commit, a second version commit, a version commit after a merge), and a rebase or force-push that rewrote R all
     need a review record of H.
     Evidence carries over a merge only as link 4 says: by its exact tree. The release reads the pull request's own
     commits from its clone, fetching `refs/pull/<number>/head` when a squash merge left them out; when it cannot,
     the review does not carry over.

  **Proof is read strictly, doubt loosely.** A record that *proves* (the gate, evidence and review records above)
  counts only when all of this holds; anything else proves nothing:
  - its author is a User account (never a bot, an organisation or a deleted account) whose permission on the
    repository, looked up when the release runs, is write, maintain or admin. GitHub's author association
    (`MEMBER`, `COLLABORATOR`) is not enough, since a member may have read access only. When the lookup itself
    fails, the release refuses;
  - the comment was never edited after it was written. Records are ordered by when they were written (within one
    second, by comment id), never by where a listing puts them;
  - the record is the comment's **first line**, or the line right after a first-line `#` heading (as the reviewer
    writes `## Review: …` above its marker). Lines end only at CR, LF or CRLF, as in Markdown;
  - the line is exactly the marker: `<!-- factory:<kind> key=value ... -->` with single spaces, ASCII only, the
    exact set of keys for its kind and no key twice. The evidence record has two exact sets: `head tree result`,
    and the older `head result`.

  A marker that *contradicts* is read loosely: any `factory:gate`, `factory:evidence` or `factory:review` marker
  anywhere on the pull request (a comment, a formal review, an inline review comment, the description), by anyone,
  edited or not, quoted or in code, counts when it is later than the record it would contradict (an edited comment
  counts from its last edit; the description always counts as later). To clear one that is not a real result, edit
  or delete that comment. A mention of one of the three tags in prose is not a marker: a tag counts when a record
  field (one of the record keys, then `=`) follows it in its comment before the next tag, or when it opens an HTML
  comment; with neither, it is prose. So "not contradicted" is a claim about what is still visible on the pull request, not an
  immutable history: a marker edited out or deleted leaves nothing to inspect, and the earlier record stands again.
  That is the clearing policy, and it stays inside the trust boundary below.

  Known limits, stated plainly: times have one-second granularity; a writer's permission is read when the release
  runs, not when the record was written; and a deleted comment, or text edited out of one, cannot be seen (GitHub's
  API exposes no edit history; changing another person's comment needs the same write access that writes records).

  A commit that came onto the default branch any other way (a direct push, or a merge outside the gate) is never
  released on its own proof, and neither is any later commit while it sits in the release range. The one way past
  such an earlier commit, or one whose records broke after its merge, is a person's approval that names it, within
  the limits of rule 7 ("an earlier commit of the range can never be proven"); a recipe that does not offer that
  refuses.
- **Which checker proves it.** Every proof above, and the holds, migrations, breaking changes and version of rules 5
  and 7, comes from the core's release checker (`.factory/bin/factory-release-check`), and **never from the copy in
  the checkout being released**: that copy is part of what is under proof, so a commit that weakened it would grade
  itself (an extra edit after the review that also turns off the carry-over guard). The recipe reads the checker
  from git (`git ls-tree`, then `git cat-file blob`) out of an earlier commit (which one: below), writes it
  to a private folder and runs it in the checkout, where it reads the range, always in Python's isolated mode
  (`python3 -I`), so no module of the checkout can load into it through `PYTHONPATH`, the user's site folder or
  the current directory:
  - **A release:** one commit gives the checker and starts the range (for the proof, the holds and the version alike).
    It must be on the released commit's first-parent line (the default branch's own history; a pull request's own
    commit never counts) and **tagged**: it carries a version tag of this target (rule 5), which is written only after a
    passing check of the live version, so a release proved it.

    | The live commit | Checker, and start of the range | Waits for your OK (rule 7) |
    | --- | --- | --- |
    | tagged | the live commit | only for another reason |
    | not tagged, a commit before it is | the newest tagged commit before it on the first-parent line, by position | always |
    | not tagged, and none before it is | as when it is unknown | always |
    | unknown: **a first release** (nothing deployed yet, a live version the factory did not deploy, split traffic) | the checker of the released commit's **first parent**, the default branch just before it; only the released commit is proven and read | always |
    | off the first-parent line | refuses | |

    The step that decides reads the tags from origin itself, after whatever named the live commit. A tag that is only in
    the checkout, another target's tag and a store target's reservation do not count. When origin's tags cannot be
    read, the release refuses, changes nothing and says to run it again.
  - **A rollback:** the checker of the live commit whenever the live commit is known, and of the restored commit
    only when the live one is unknown, with or without a version tag: both were released, and the version a rollback
    undoes often has none. Never the tip's own copy,
    which may hold commits no release has proved yet. The chosen commit must be on the first-parent line of the
    default branch's tip and hold a checker (below); when it fails either, there is no checker and the rollback
    holds. A known live commit that fails never falls back to the restored commit's checker.
  - Only a regular file counts (mode `100644` or `100755`): a symlink, a folder, a submodule, a symlinked folder
    above it, or no file at all is no checker, and the release refuses (the rollback holds). So the merge that
    first installs the factory releases nothing itself (its first parent has no checker); the next merge does.

  **How a change to the checker is approved, and when it takes effect.** A change to the checker is a pull request
  like any other: reviewed, gated and merged through the merge gate, which judges it with the default branch's
  checker, never with the pull request's own copy ([merge-gate.md](merge-gate.md), rule 6). The release that ships
  it is proved by the old checker, the one of the tagged commit its range starts at. Once that release has its own
  version tag, the new checker proves every release after it; live without one, it judges only where
  the table above falls back to the first parent. After a rollback past it, the restored commit's checker judges the next release when that commit is tagged (else that of the newest tagged
  commit before it), so a rolled-back change to the checker stops judging until a release ships it again. The release
  steps of one commit run the checker of the commit before it, so **its command line and output lines stay compatible
  across one release**: a new argument or output line ships in the checker first, and the release steps use it only from
  a later core version. A release whose steps ask an older checker for something it does not know refuses, changing
  nothing, and so does every one after it while that checker judges: revert the steps' side, release, then bring it
  back. Behind an untagged live commit the checker can be more than one release old. It refuses in the same way, and a
  record in a form newer than it knows proves nothing to it.

  Known limits, stated plainly: GitHub runs a workflow from the commit that triggered it, so the release workflow
  and the recipe's own scripts (among them the one that asks the platform what is live) come from the released
  commit, and a machine recipe's actions from the default branch's tip; a change to them is trusted because it
  passed the merge gate like any other file, not by a commit an earlier release proved. The version tag keeps a live
  commit they name to one a release proved. That holds against a wrong answer, not against a script that changes the
  job it runs in (what later steps run, or where `origin` points); and whoever may write tags on origin can tag a
  commit no release proved.
- The build runs from a clean checkout of that commit with its whole history (a shallow clone would cut the range
  short, so the release refuses one), never from a working tree. The deploy records the **full** commit SHA on the
  platform (a tag, label or message on the version), so the live version always names its commit. A live commit
  that is not named in full, in the recipe's own format, is unknown (a short prefix could match another commit),
  and so is the live commit while traffic is split between versions; an unknown live commit holds.
- **The build runs once per deploy and never after a rollback.** A rollback restores a version the platform already
  has.

### 3. A smoke check after every deploy and every rollback

- The recipe checks the environment right after it changes. The checks are the recipe's, in one of two forms:
  - **a URL check**, against the environment's `url` (or the address the platform reports for a preview): at
    minimum, the configured paths answer with success;
  - **a command run on the target itself**, for a target with no URL the deploying side can reach (a device, a
    server on a private network): a command named in the target's settings, run where the target runs and in the
    version that is now live (for example over SSH, in the live release's folder). Exit 0 means healthy. Where the
    platform reports its own state, the recipe checks that too (for example, every service unit active). A recipe
    that checks this way lists no environment in `needs_url`, and `url` is then optional.

  Either form is retried a bounded number of times before it counts as failed, and either one is "the smoke check"
  below and in rule 4.
- **A failed smoke check on a preview** fails that preview run. Nothing else happens.
- **A failed smoke check on a release** rolls back to the version that was live before, only when putting the old
  code back is known to be safe, checks again, and opens a `type:bug` issue labelled `priority:P1` with the commit,
  the run, what failed and whether the rollback worked. The run fails.
- **The automatic rollback is off whenever the release needed your OK for what it carries:** a migration path, an
  H7 release hold, a breaking change, or a range that cannot be shown (no commit starts it, rule 2). Old code may not
  work with the data or the callers the new version changed, and your approval to release is not an approval to
  roll back: that rollback is a separate decision with its own approval (rule 4). The recipe decides this fail
  closed: any reason for approval it does not know to be harmless turns the automatic rollback off. It is off too when
  the live commit has no version tag (rule 2): nothing shows that a release proved the version it would put back. The P1
  bug then says that nothing was rolled back, why, and how to do it.

### 4. A one-command rollback

- Every release target has exactly one command that puts the previous version back:
  `factory deploy <target> <env> --rollback [<version>]`. Without a version it restores the version that was live
  before the current one. The recipe maps it to the platform's own rollback, not to a rebuild of an older commit.
- A rollback is followed by the smoke check, like a deploy.
- **A rollback names the version it returns to** (rule 5), and the one it leaves, in its summary, its held issue
  and its bug, the automatic rollback of rule 3 included. The recipe reads it from the restored commit with
  `factory-release-check version --target <target> --at <commit>`; a commit released before versions existed, or
  whose version could not be recorded, has none, and the rollback says so. A rollback records no new version: the
  restored commit keeps the one it had.
- **A rollback restores code, not data.** When any commit in the range being undone (not only its two ends, and not
  only the first-parent line) touches a migration path, carries a breaking change, or belongs to a pull request with
  an H7 release hold, the rollback waits for your OK, like the release did, with a warning that stored data keeps
  those changes and the restored code must still work with it. **When that range cannot be shown** (the live or the
  restored version names no known commit, the two are not in order, or the pull requests cannot be read), the
  rollback waits too, whatever the migration settings say: an H7 change to a config schema, a file format or a
  public interface needs no migration path. A rollback reads the same normalised view of its range as a release
  does (rule 7). Recipes say plainly what their platform's rollback does not restore.
- **Client-side stored data is data too.** A client that keeps data on its own side (a browser, an installed app, a
  device) upgrades that data the first time it opens a build with a newer stored-data version, and the older build
  then refuses to open it ("newer version"). A reload does not help, since the platform, or a service worker, now
  serves the older build. So a rollback across such a version bump causes an outage on every client that opened the
  newer build, however healthy the server is. The files that set these versions are migration paths (rule 7):
  - an IndexedDB schema version: the module that declares the database's versions and upgrade steps, such as
    `**/*schema.*`;
  - a local file format: the code that writes and checks the format's version field, such as `**/*format*.*`;
  - an app-cache manifest: the service worker and the manifest of cached files, such as `**/service-worker.*` and
    `**/*.webmanifest`.
- **A rollback across a client-side stored-data version bump is an H7 hold,** automatic and manual alike: the
  automatic rollback is off (rule 3), and the manual one waits for an approval. The held issue states the client-side
  consequence (clients that opened the live version keep data the restored build cannot read), and the approval
  acknowledges it.
- **The remedy for a bad release past such a bump is a roll-forward**: a fix released on top of it, which keeps the
  newer stored-data version. A rollback across the bump is the exception, for when the newer build cannot run at all
  and locking out the clients that opened it is the lesser harm.
- The approval of a held rollback names the live version being undone in full (its full version id or its full
  commit SHA), never a prefix.
- The lead may run a rollback without asking when no migration is in the range: it restores a version that was
  already live.

### 5. A version, and release notes from the changelog

- **Every release gets a version**, computed by the core's release checker (one copy for every recipe:
  `factory-release-check check ... --target <target>`) from the range (rule 2). Semantic
  versioning from its conventional commits: a breaking change raises the major, any `feat` the minor, anything else
  the patch. The checker reads the commits through the same normalised view as the checks of rule 7, in the same run,
  so a release whose range has a `breaking:` finding (a pull request's title included) is always a major one.
  - It counts from the **highest version ever recorded for the target**, not from the live one, so a number is never
    given twice, even after a rollback. With none recorded yet, the release is **`1.0.0`**.
  - When the range cannot be shown (no commit starts it, rule 2) and a version was recorded before, the major goes
    up: in doubt, the larger step.
- **The recipe records the version on the released commit after a passing smoke check**, as the lightweight tag
  `factory/<target>/v<X.Y.Z>`. The factory's own prefix keeps it apart from a project's own tags (`v1.2.3`, `1.2.3`,
  `<package>@1.2.3`), the target's name keeps two targets' numbers apart, and a lightweight tag stays out of
  `git describe` unless asked for (`--tags`). A held release, or one that fails its smoke check, records nothing.
  When recording fails, the run says so and fails; the release stays live without a version, and the next one
  counts from the highest recorded version and waits for your OK (rule 7).
- **Every release writes release notes** for its range and links them from the run's summary. They are one entry:
  - headed `## <version> (<YYYY-MM-DD>)`, with the release's date in UTC;
  - then one line that names the range: `` From `<start of the range>` to `<released commit>` `` (when only the
    released commit is proven, from the live commit if it is known);
  - then one line per commit of the range on the default branch's first-parent line (each merged pull request),
    with its subject and short SHA; or, when the project keeps a changelog file and the range adds lines to it,
    those lines.
- **A project changelog file, when kept, gets the same entry.** The release never writes it there: that would be a
  commit to the default branch outside the gate and, with `when: merge`, a release of its own. The project's pull
  requests add their lines at the top of the file (under a heading such as `## Unreleased`); the release notes give
  those lines their version heading, and the entry is copied into the file, as it is, with the next change to it.
- When the previously live commit is unknown (the live version was not deployed by the factory), the notes say so and
  list only the released commit, and the release waits for your OK once (rule 7).

### 6. Secrets that agents never see

No agent ever reads, prints, stores or passes on a token, key, password or signing certificate. Recipes ship secret
**names** only, as defaults; `factory.yaml` never holds a secret value, and `factory doctor` refuses values that look
like one.

**A secret never shares a job with third-party code.** This holds for every recipe, on either path. The job, or the
process, that holds a deploy secret runs no third-party install or build code. That means no `commands.setup`, no
build command, no package install, no package-manager lifecycle script, and nothing else the project's dependencies
ship. A dependency that ran there could plant a fake deploy tool or read the secret. Such a job runs only:
- the recipe's own scripts and the core's tools, from the checkout of the commit being deployed;
- the platform's deploy tool, **pinned by exact version and by checksum**, every downloaded byte checked before any
  of it runs. Either a committed lockfile that gives every package an integrity hash, installed without lifecycle
  scripts into an empty folder, or a release asset checked against a committed sha256. Never `npx <tool>`, a version
  range, `@latest`, or an install that runs lifecycle scripts;
- the runner's or the operating system's own tools (shell, git, curl, ssh, Python, Node), and actions or tools the
  host provides, pinned as the host allows. Nothing fetched at run time without a checksum.

The project's build runs before that, where no secret is reachable, and hands on its output as **data**. The job
that holds the secret takes only that output. It checks that the output comes from this run and this commit, and
that it is plain files. It writes them only into a separate release tree. It never writes them into the checkout or
anywhere else that a later step runs code from (the recipe's scripts, the core's tools) or that the deploy tool reads
its own settings from (its config, `.env` files, redirects). It never runs any of them. A step that the deploy tool would run on its own, such as a
custom build command in its config, is refused where the secret is. A recipe's tests check this on the rendered
workflows or the deploy code, with a negative case for each rule.

There are two paths, and every recipe picks one (`runs_on` in its manifest):

- **`ci`: web deploys run in GitHub Actions** with repository secrets, split into jobs. A build job, with no secret
  and a token that can only read the repo, runs setup and build and uploads the deploy artefact. A deploy job holds
  the secrets, runs no project install, build or lifecycle script, downloads that artefact from the same run and
  checks it, then runs the pinned deploy tool. A job that only reads the platform, or rolls back to a version the
  platform already has, holds the secrets and builds nothing. In every job, a secret appears only in the `env` of
  the steps that call the platform, never at job or workflow level. A job that holds a secret uses only the host's
  own actions, pinned by full commit SHA, and restores no cache. Every place a recipe deploys follows this: preview,
  production and rollback alike. Pull requests from forks and from bots get no secrets: those runs skip cleanly.
  Agents can start a deploy workflow and read its log and summary; they never see the secrets.
- **`machine`: deploys from the developer's machine** (devices, servers, mobile signing) go through one command,
  `factory deploy`, which reads the secrets itself from the operating system's keychain, outside the agents' sandbox.
  On that path, `factory deploy`:
  1. runs only the recipe's own actions, from a clean checkout of the gated commit that it makes itself, outside every
     agent's worktree, so an agent cannot change what runs with the secrets. The recipe's code, its settings (see
     [Settings of a machine recipe](#settings-of-a-machine-recipe)) and the core's release checker
     (`.factory/bin/factory-release-check`) all come from that checkout;
  2. passes each secret only to the action that needs it, as an environment variable, and never writes it to disk;
  3. replaces every secret value in the output with `***` before anyone, agent or human, sees it. That is not a
     boundary on its own (fragments, values split across lines and encodings pass); rule 7 says which one comes first;
  4. is the only command the sandbox lets through to the keychain and to the deploy hosts. Agents see its output only;
  5. runs a recipe's build step, when it has one, before it reads any secret, inside the agents' sandbox: no keychain,
     no ssh-agent socket, no route to the deploy hosts. What the build leaves is data that the recipe copies or
     uploads; `factory deploy` never runs any of it on the machine. Removing credential variables from the build's
     environment is not enough on its own. The build runs as the same user who owns the keychain and the ssh-agent,
     so outside the sandbox it could find the agent's socket, change `~/.ssh/config` or leave a process running. The
     deploy tools are the operating system's (ssh, tar, Python) and the recipe's own scripts from the checkout, so
     nothing is downloaded at run time.

  Keychain items are named `factory/<owner>/<repo>/<SECRET_NAME>`, so one machine holds the secrets of several
  projects without clashes. You put them there once, by hand (a human gate).

  **SSH keys stay in your ssh-agent.** A recipe that reaches a host over SSH authenticates through your own
  ssh-agent and SSH config, never through a secret of its own:
  - it passes `ssh` the host alias from its settings and fixed options only (`BatchMode=yes`, so SSH never asks for
    a password), and never a key file (`-i`), a config file (`-F`), an `IdentityAgent`, or a key or password in any
    form. Which key, user and port are used is the business of your ssh-agent and `~/.ssh/config`, which you set up
    once, by hand (a human gate). The key never enters the keychain items above, and `secrets` lists none for it;
  - agents get no `SSH_AUTH_SOCK` (nor `SSH_AGENT_PID`), and the sandbox lets no agent command reach a deploy host:
    only `factory deploy` runs with the socket and with a route to the hosts;
  - the recipe's own steps that run project code on the machine (a build) get neither the socket nor any variable
    named like a credential, so a build step cannot reach a host either.

### 7. Human gates

The gates themselves are the core's one list, [`human-gates.md`](human-gates.md); this rule says how a deploy honours
them. Two kinds matter here:

- **Merge-blocking gates stop the change before it reaches the default branch.** H3 (an account, a secret or money),
  H6 (a deploy that needs approval: a new target or environment, a first deploy, `approve: always`) and H8 (a store
  submission or release) are merge-blocking whenever the merge itself would deploy or submit, like every gate except H7. A
  release never relies on catching them later.
- **H7 (a data migration or a breaking change) is a release hold.** The pull request may merge; the review counts the
  hold in `release_hold=<n>` on its marker and lists `release hold: H7 <what>` under "Needs human". The release that
  carries it waits for a person's approval. When the production environment has `when: merge`, the merge is the
  release, so H7 is merge-blocking there and the merge waits too. The deploy still checks, as a second line.

A deploy waits for your OK, whatever `approve` says, when any of these holds:

- it is **the first deploy to a new target or environment** (the platform has nothing there yet), or the live version
  was not deployed by the factory (the first switch-over);
- **the live commit has no version tag** (rule 2). Its smoke check failed and it stayed live, recording its tag failed,
  it went live before versions were recorded, or the wrong commit was named as live. The held issue says this in plain
  words and names the live commit and the commit whose checker was used. Once the release has its own tag, the next one
  does not wait for this;
- the environment has `approve: always`;
- **a pull request merged in the release range recorded an H7 release hold**: any review marker on it, wherever it
  sits, has a `release_hold=` other than 0 (an unreadable count holds too), or a `release hold: H7 …` line appears in
  its description or in a comment by a person. That text stays editable after the merge, and the description keeps
  no edit history, so a token that may write to pull requests, or to issues (GitHub lets either one edit and delete
  a pull request's comments), could remove a hold unseen: in a recipe's workflows, no job whose token may write to
  pull requests, to issues or to the repository's contents runs a checkout, an action other than the pinned ones the
  recipe allows, the deploy tool, or any step not reviewed with it, and the recipe's tests check this on every
  rendered workflow;
- **any commit** in the release range touches **a migration path** (the paths the recipe's settings name as
  migrations: those of stored data on the server, and those that set a client-side stored-data version, rule 4),
  even when a later commit reverts it, since the migration may already have changed stored data; or
  carries **a breaking change** (a commit marked `!` or `BREAKING CHANGE:` under the conventional commit rule, or a
  revert of such a commit: undoing an incompatible change is incompatible too). These supplement the recorded holds,
  they never replace them: the reviewer's H7 hold is the record that counts, the commit text is a second line;
- **Every such check reads one normalised view of the range,** so that no check sees less than another:
  - *every commit* in the range, not only the first-parent line: the commits of a branch merged without squashing,
    and merge commits nested inside it;
  - *one complete set of changed paths*: each non-merge commit against its parent and each merge commit, nested or
    octopus, against its first parent (what the merge brought in, plus anything edited in the merge itself), read
    raw from git rather than from its quoted display, and compared with the migration paths in one Unicode form
    and case;
  - *one normalised text per message*: every kind of line break counts as one (CR, LF, CRLF, VT, FF, NEL, U+2028,
    U+2029 and other control characters), compatibility forms and accents are folded, invisible characters dropped,
    and common Cyrillic and Greek look-alikes of Latin letters, `!` and `:` mapped. In that text, `type!:` anywhere
    on a line (a squash or merge commit lists its commits in its body) and the words "breaking change" anywhere
    mark a breaking change; so does a pull request title that says so when its squash message no longer does;
- **When in doubt, it holds.** These readings are loose on purpose, so they hold more than strictly needed: a
  negative sentence ("no breaking changes"), or a branch that merged the default branch into itself and so carries
  migrations that are already live. A recipe lists its known false holds and refusals, and how to clear each, in
  its README. A false hold costs one approval; a missed one could cost data;
- **an earlier commit of the range can never be proven** (rule 2): the release checker printed a `not-gated:` line
  for it that no rerun can change, since records cannot be repaired after a merge. A recipe may hold for it instead
  of refusing, and then only within these limits, which its README spells out for the person:
  - a commit starts the range (rule 2), and the commit is an earlier first-parent commit of it that the checker's own
    line names: never the released commit, never a commit GitHub or the remote could not be read for, and never a
    refusal about which checker judges;
  - the approval names the released commit **and exactly** the unprovable commits that run found, each in full; a
    missing, extra or shortened SHA counts for nothing, so an approval is never widened or replayed for other
    commits. It counts only when an earlier run of the same deploy workflow, on the default branch, at the released
    commit, created and finished before the approving run was created, held that commit for unprovable commits, as
    only the platform's own record of that run shows (the run and the result of a step that runs only for such a
    hold), never text in it or about it (an issue, a comment, a log), which an issue writer or a run's inputs can
    shape. The list is the one the approving run finds itself;
  - the held issue lists each such commit in full with the checker's reason; the approval is noted there with that
    list before anything is deployed, and when that note cannot be written, nothing is; the deploy is the recipe's
    ordinary one, so the live commit is named in the recipe's own format afterwards;
  - such a release is never rolled back automatically (its range could not be shown), and the checker is never
    asked to accept anything: it still prints the line, and the recipe's release step decides;
- it needs **an account, money or a signing key** that is not set up yet;
- it is **a store submission** (every one; test builds go out after a green gate without waiting).

How waiting works:

- A deploy that must wait does not fail. It stops before anything changes, opens (or updates) one issue labelled
  `status:needs-human` that names the target, the environment, the commit, the reasons and the release notes, and
  ends green with "held" in its summary. Holding never turns the default branch red, so merges continue.
- You approve **one commit**: the approval carries the released commit's **full** 40-character SHA (a prefix could
  match another commit), so it never covers a later commit by accident, and it covers every reason the held issue
  lists for that commit, except commits that can never be proven, which it must also name one by one (above). The
  deploy run that carries it links it
  on each pull request whose H7 hold it resolves and on the held issue (`<!-- factory:release-approved target=<t>
  env=<e> sha=<SHA> -->`), as `human-gates.md` asks. An approval for another commit counts for nothing. A held
  release stays held, night after night, until you approve it or a later approved release replaces it.
- **Before you approve a migration**, as the plan requires: the migration has run first on real-shaped data (a
  staging environment or a copy of production data), and a backup of the production data is taken right before it
  runs. The held issue lists these as a checklist. A recipe that does not apply migrations itself says so, and the
  person applies the migration as rehearsed. A release whose range has a migration, an H7 hold or a breaking change
  is never rolled back automatically (rule 3): a rollback would not undo the data, and the held issue says so. Past
  a client-side stored-data version bump, a rollback would also lock out every client that opened the release
  (rule 4), so a bad release there is fixed forward.
- You give the OK yourself, in the native tool: on GitHub (Actions → the deploy workflow → Run workflow,
  with the SHA in its approve field), with your own `gh workflow run <workflow> --ref <default branch> -f
  approve=<sha>`, or, for a `runs_on: machine` recipe, with the recipe's own command in your own terminal, as its
  README says.

**`factory deploy`, approvals and the machine path: the owner's decisions of 25 Nov 2026 (gate H4).**

- **D1. `factory deploy` never carries an approval.** People approve on GitHub or through each recipe's own command,
  as above. The command refuses `--approve` in every spelling before it reads any file, and refuses a manifest action
  with a word that names an approval; in agent-token mode the broker forwards no workflow input named like one, in
  any command. This is a standing decision, not a gap a later change fills, because nothing in the factory proves
  that an approval came from a person.
  The agents share your GitHub identity, so GitHub cannot tell your OK from an agent's. An interactive
  terminal proves a terminal, not a person: an agent acting as you can open one. The `PreToolUse` hook that blocks an
  agent command carrying an approval guards against mistakes, not against deliberate circumvention. In
  agent-token mode, and only while the project's isolation record passes, the agents' sandbox keeps them from the
  ssh-agent, the keychain, the deploy hosts and your own login, so an approval that went through did not come from a
  sandboxed agent. That says where it came from, not who gave it, and it does not cover tools outside the sandbox that
  an agent can call (an MCP server that runs commands, an extension driving your logged-in browser). In mode off the
  agents run as you, unsandboxed, and nothing tells their actions from yours. The decision is revisited only if
  agents get an identity of their own, the option the factory deferred.
- **D2. A machine deploy or rollback through `factory deploy` runs only in agent-token mode.** In mode off the agents
  run as you, outside any sandbox, so no boundary this command draws would hold against them. There it refuses every
  deploy and rollback of a `runs_on: machine` recipe for good, and you run the recipe's own command by hand (its
  README, Manual commands). A `runs_on: ci` recipe is not affected: its workflows run in GitHub Actions with
  repository secrets, and `factory deploy` starts them in either mode.
- **D3. The deploy escape opens one verb at a time.** Once the fixed, read-only machine status (step 2 below) has
  merged and the project's isolation probe covers it, agents may run it outside their sandbox. The escape names
  `factory-machine-status`, a command that runs that status verb and nothing else, never `factory deploy`, which since
  step 4 also runs a machine deploy and rollback. Opening the escape is a later change to your own settings, which
  agents cannot make (the runtime adapter's deploy escape, its condition 3).

What `factory deploy` does today, and what each later step opens (each one is a reviewed core change of its own):

| Step | What `factory deploy` then runs |
| --- | --- |
| **Today** | A `runs_on: ci` recipe: deploy, rollback and status start or read its workflows and follow the run, in either mode. A `runs_on: machine` recipe that lists no secrets: **`--status` in either mode, and deploy and rollback only in agent-token mode on (step 4)**; status runs through the fixed status verb of step 2 (the core's installed copy runs, its answer is re-parsed to a fixed shape, its log goes to the log folder only you can read). A recipe that lists secrets refuses every action, `--status` included. Deploy and rollback of a machine recipe (step 4) run only in agent-token mode on (D2), from your own terminal, with a passing isolation record that says `apply: pass` for the macOS version now running; in mode off they refuse for good. No keychain item is read. `--approve` refuses everywhere. The deploy escape stays disabled until you open it, in your own settings, for the status verb alone, through `factory-machine-status` (D3); you keep it open only once the control, the escape probe and the record have passed, and take it out otherwise (factory repo, `docs/agent-tokens.md`, step 10). |
| 1. A contained output boundary | Opens no machine action. Everything a machine action prints goes to a log that only you can read; the agent sees one fixed line that the command builds from its own inputs and a result it has checked. Replacing secret values in the output is not such a boundary: fragments, values split across lines and encodings pass. |
| 2. The fixed, read-only machine status | `--status` for a machine recipe that lists no secrets, in either mode: a verb the command builds itself, never a word from the manifest, run from the installed, reviewed core copy, its output re-parsed to a fixed shape. In agent-token mode the sandbox keeps it from the ssh-agent until you open the escape for it (D3), once the isolation probe shows that an escaped command cannot run anything else unsandboxed. |
| 3. A sandboxed build | Opens no deploy. A machine recipe's build runs before any credential is reached, in a sandbox without the keychain, the ssh-agent or the network, and only while the isolation probe shows that sandbox holds on this machine's operating system version. |
| 4. Machine deploy and rollback (built) | Deploy and rollback of a machine recipe, in agent-token mode only (D2), from your own terminal, through steps 1 and 3: a plan with no SSH and no GitHub login (the release checker's GitHub reads go through the broker), the sandboxed build, the step that holds the ssh-agent inside step 1's boundary under a second sandbox profile (no keychain service, no credential file it names, writes only its own folders, unix sockets only the ssh-agent's; it still reads `~/.ssh` and `~/.gnupg`, which ssh and an ssh-agent need, and what it does not name), proven on your machine by the isolation check's apply probe (the record must say `apply: pass` for this macOS version), and a record whose GitHub steps go through the broker: the held issue closed (`issue-close`) and the version tag written (`tag-create`), after the target's version tags were fetched from GitHub before the plan. A held release or rollback is still approved by you with the recipe's own command (D1). The terminal check is a guard against mistakes, not a boundary; the deploy escape does not reach these verbs because it names `factory-machine-status` only. Extending it to them is a separate decision of yours, not made. |
| 5. Keychain secrets on the machine path | Only once a recipe declares machine secrets; they are read only inside step 1's boundary. Until then a machine recipe that lists `secrets` refuses every action, status included. |

## Store targets: the store-app variant

A **store target** is an app that reaches its users through a store's review and a release that a person presses,
such as an iPhone app on Apple's App Store. The factory cannot switch it live, check it at a URL or put an earlier
build back, so a store target meets S1, S3, S4 and S5 below **in place of rules 1, 3, 4 and 5**. Rules 2, 6 and 7
hold as written, with the additions in S2, S6 and S7. A recipe opts in with `store: true` in its manifest
([`recipe.yaml`](#recipeyaml)); a recipe without it is no store target, and nothing in this section applies to it.
The names here are Apple's; a recipe for another store adds its own two environment names to this section first.

Terms, for a store target:

| Term | Meaning |
| --- | --- |
| Version | What users see, `X.Y.Z` (Apple: `CFBundleShortVersionString`). |
| Build number | A second number on each upload, one positive integer (Apple: `CFBundleVersion`). Apple tells builds apart by bundle ID, version and build number together, and may take a number again after a failed upload; the factory's own rule is stricter (S5). |
| Processed build | An uploaded build that the platform has finished processing and lists as valid, so testers can install it. |
| Live on `testflight` | The newest processed build that TestFlight lists for the app, whoever uploaded it. |
| Live on `app-store` | The version the store sells now, with its build. A phased release is live from its start: new downloads get it at once, and only automatic updates follow over days. A version that is submitted, in review, or approved and waiting for its release is not live. |

### S1. Environments (in place of rule 1)

- A store target has at most two environments, each from `deploy.<target>.environments` with `when` and `approve` as
  in rule 1, and no `url`:
  - **`testflight`** uploads a build of one commit to the store's test track, where the app's internal testers can
    install it. Triggers: those the recipe lists from `manual`, `merge` and `nightly`; rule 1's limit for a
    `runs_on: machine` recipe (`manual` only) still holds. Test builds go out after a green gate without waiting
    within rule 7.
  - **`app-store`** submits a build that is already processed on `testflight` for the store's review, and nothing
    else. Trigger `manual` only, and `approve: always`: `factory doctor` refuses any other value, since every
    submission waits for a person (S7). A target with `app-store` also has `testflight`.
- **No `preview` and no `staging`.** A pull request's build never goes to the test track, since whatever is processed
  there can be submitted to the store. The recipe lists no environment in `needs_url`.
- **The upload is the release.** The upload to `testflight` builds the binary that users will get, with its version
  inside, so rules 2, 5 and 7 apply to it as to a release, over the range from the commit live on `testflight`.
  `app-store` builds nothing: it submits a build that an upload already proved, and reads its own range again (S7).
- **The platform's record is the truth** for both environments, as for every target: what TestFlight lists as
  processed, and what the store sells.

### S2. The build and its commit (in addition to rule 2)

- The recipe records the commit's full SHA with each build, in a field that the platform keeps with the build and
  returns through its API (the README names which field). The live commit of either environment is the one named on
  its live build. A build that names none (one uploaded by hand or by another tool) makes the live commit unknown,
  so the next upload or submission holds (rule 7).
- The factory submits only a processed build that it uploaded itself, never one that failed processing or came
  from elsewhere.

### S3. A processed-build check after every upload (in place of rule 3)

- After every upload, the recipe waits for the platform to finish processing that build (found by its version, its
  build number and the commit named on it), for a bounded time that is a recipe setting. Processing often takes
  minutes and sometimes much longer.
- **It passes** when the platform lists that build as processed and valid, so that testers can install it. A build
  the platform holds back (⚠ Unconfirmed: for Apple, a build whose export compliance is not answered stays
  uninstallable) does not pass.
- **It fails** when the platform reports the build invalid, or the time runs out. There is nothing to roll back:
  testers keep the build that was live before. The version is not recorded (S5), the run fails, and a `type:bug`
  issue labelled `priority:P1` names the commit, the run, the build number and what the platform said. The build
  number is spent, so the next upload takes a new one (S5). A build that finishes processing after the time ran out
  can still appear in TestFlight; the run says so, and that build is live without a version, like a release whose
  recording failed (rule 5).
- **After a submission** (S7), the recipe checks that the platform accepted it for review. A refused submission (for
  example, store information missing) fails the run and adds the platform's reason to the held issue; it opens no P1
  bug, since no user has the build. What the review decides is the recipe's `status` to report; acting on a
  rejection is a person's (S4).

### S4. Roll forward, never back (in place of rule 4)

- **A store target has no rollback.** Its recipe has no `rollback` action, and `factory deploy <target> <env>
  --rollback` refuses for it and points here. Neither step can put an earlier binary back.
- **A bad build is fixed by a newer one:** the fix merges through the gate and goes to `testflight` with a higher
  version and build number; when the bad build reached the store, the fixed one is submitted again (S7).
  Client-side stored data needs no extra rule: a roll-forward keeps the newer stored-data version (rule 4).
- **The factory may, on its own:** upload the fix to `testflight` under the usual rules, holds included; report the
  state of both steps (`status`); prepare the held submission with its release notes.
- **Only a person may**, in the store's own tool (App Store Connect): expire a build in TestFlight, so
  testers can no longer install it; withdraw a submission from review, or swap its build; pause or resume a phased
  release; ask for an expedited review; remove a version from sale (new downloads stop; phones that have it keep it).
  The recipe never calls these actions on the platform, and its README says how to do each one.
- **There is no rollback hold.** Rule 4's holds for a rollback have nothing to guard; rule 7's holds before a
  release matter more, since a build on the store stays on every phone that installed it, whatever comes after.

### S5. Version, build number and release notes (in place of rule 5)

- **The version** is computed by the core's release checker exactly as in rule 5, at the upload to `testflight`
  (the range is rule 2's, with the commit live there as the live one; the count starts from the highest version ever
  recorded for the target). Each upload of a new commit gets a new version, so the store may skip versions that only
  testers saw. An upload of the commit already live on `testflight` uploads nothing.
- **Only a checker that reads store tags may version a store build.** The version is inside the binary from the
  moment it is built, so a count that missed earlier store tags cannot be corrected afterwards. Before every
  upload, before anything is built, the recipe asks the checker that rule 2 selects (the trusted copy, never the
  checkout's) whether it reads `factory/<target>/v<X.Y.Z>+<build>` tags as recorded versions. The checker reports
  this itself, as part of its command line (so it stays compatible across one release, rule 2). When it does not
  say so, says no, or cannot be asked, the upload refuses, changing nothing.
- **The build number belongs to the recipe**, in CI or on the machine, never to a person or a file in the repo. Its
  policy is stricter than Apple's: every upload of a target takes a number higher than every number the app has had,
  whatever the version, so a number never comes twice from the factory's own uploads even where Apple would allow
  it. The factory never relies on the platform to refuse a duplicate. The guarantee covers the factory's uploads only:
  a person or another tool that uploads to the same app between the last read and the upload is outside the
  recipe's lock and reservations, and can take the same number for another version. Projects that want no such
  collision upload only through the factory.
  - **One at a time.** Only one upload of a target runs at a time (the recipe's concurrency group in CI, a lock on
    the machine), or the recipe reserves the number before the build in a way that two runs cannot share.
  - **The number** is one more than the highest of: every build number the platform lists for the app (every version
    and every state: builds uploaded by hand or by another tool, and builds that failed processing, included); every
    build number in the target's tags, fetched fresh from the remote; and every number the recipe has reserved for
    the target, when it reserves. An attempt that failed before the platform listed it left no build behind, so its
    number may come again; a number the platform listed, in any state, never comes again from the factory, as far as
    its reads show (the intro's limit applies). A run that ends without uploading releases its reservation; one it
    could not release stays counted, so a number is skipped, never reused.
  - **Checked again right before the upload.** The recipe reads all of these again just before it uploads, with its
    own reservation left out: it first checks that the reservation is still its own and no other run's, then takes
    the highest of the platform's numbers, the tags and every other reservation. When that highest has reached its
    number in the meantime, or the reservation is no longer its own, the upload refuses: the number is inside the
    binary, so the next run builds again with a new one. A higher number another run reserved meanwhile refuses the
    earlier run on purpose: numbers then go up in the order the uploads happen, never down.
  - **Refused when unknown.** When any of these reads fails, returns fewer items than it says it holds, or holds a
    number that does not parse, the highest is unknown and the upload refuses, changing nothing.
- **Both numbers go into the build when it is built**, passed to the build tool so that they override what the
  project's files say; never by a commit to the default branch, which would land outside the gate and, with
  `when: merge`, be a release of its own.
- **The recipe records them after a passing processed-build check**, as the lightweight tag
  `factory/<target>/v<X.Y.Z>+<build>` on the released commit. `+<build>` is semantic versioning's build metadata,
  which is ignored when versions are compared: the checker reads the `X.Y.Z` of such a tag as a recorded version
  (checked before the upload, above), so rule 5's count and `version --at` stay as they are. A failed or held upload
  records nothing.
- **Every upload writes release notes**: rule 5's entry, with one more line after the range line,
  `` Build `<build>`. ``
- **Every submission's held issue carries the store's notes**: one entry for the range from the commit the store
  sells to the submitted one (so it may span several test versions), headed with the submitted version. The text the
  store shows for the version (Apple's "What's New") comes from the submitted commit, from a file the recipe's
  settings name, or, without one, from that entry. Never from an issue, a comment or an input to the run, which could
  change after your approval. The held issue shows that text before you approve.

### S6. Signing (in addition to rule 6)

Signing is part of the deploy, not of the build. The archive is built where no secret is reachable, and the job or
action that holds the signing certificate and the store's API key takes it as data, signs it, uploads it and runs
nothing from it (⚠ Unconfirmed: whether Apple's tools can sign an archive that was built without signing; the recipe
confirms it). Both are secrets under rule 6, and setting them up is a person's (gate H3).

### S7. Human gates for a store target (in addition to rule 7)

- **The first upload to `testflight` waits for your OK**, as every first deploy does (rule 7), and the pull request
  that adds the target or the environment is gate H6. Later uploads go out after a green gate without waiting,
  unless rule 7 holds them (an H7 hold, a migration, a breaking change, a live commit that is unknown or has no version
  tag, a commit that can never be proven).
- **The submission's commit** is the full SHA named on the processed build being submitted (S2), not the default
  branch's tip that rule 2 gives the `manual` trigger. That is the one exception to rule 2's choice of commit: rule
  2's gate-chain proof, its trusted checker and every hold of rule 7 apply to that SHA unchanged. It must be a later
  commit on the default branch's first-parent line than the one the store sells (any commit, while the store sells
  nothing yet), and its build one the factory uploaded.
- **Nothing goes to the store's review before a person approves it** (rule 7). The `app-store` deploy
  reads the range up to the submission's commit with every check of rules 2 and 7. The checker and the start of the
  range are the ones rule 2 picks when the commit the store sells is taken as the live one. Then it holds:
  one issue with the reasons, the store's notes and the store's text, and nothing changed on the platform. You
  approve it as every held release is approved (rule 7): one full SHA, the submission's commit, given only by a
  person. Only then does the factory's run that carries the approval send that build, its version and its text for
  review, set to **manual release**, and it does nothing more.
- **The store release is always a person's**, in App Store Connect once the review has passed: release now, or,
  for an update, a phased release (Apple lets it be chosen while the version waits for its release). The recipe
  never asks for an automatic release and never presses release, so no merge and no factory run puts a build in
  front of store users. A change that would is gate H8.
- **External testers are a person's too.** Giving a build to external testers sends it to Apple's beta review, a
  store submission (H8); the factory's `testflight` reaches the internal testers only.
- **Accounts and keys** (Apple Developer Program enrolment, the app's record in App Store Connect, the store's API
  key, the distribution certificate) are gate H3, set up once by a person and listed in the recipe's `human_steps`.

## How a recipe declares itself

Each recipe folder holds:

| File | Holds |
| --- | --- |
| `recipe.yaml` | The manifest below. `factory doctor`, `factory-init`, `factory deploy` and the gate read it. |
| `README.md` | For you and the lead: what the recipe does, its `with` keys, the steps only you can do, the manual command per environment, how to roll back, and what its rollback does not restore. |
| `templates/` | Files `factory-init` renders into the project (CI workflows for `runs_on: ci`). |
| `bin/` | Helpers the templates or actions call, installed under `.factory/recipes/<recipe>/bin/`. |
| `tests/` | The recipe's own tests (stubs only, never a real platform call). Never installed into a project. |
| `SOURCES.md` | Only when the recipe vendors third-party files. |

### `recipe.yaml`

```yaml
recipe: <name>                 # same as the folder name
contract: 3                    # the version of this contract the recipe meets
summary: <one line>           # descriptive: for people and agents only; no code reads it
runs_on: ci                    # ci | machine: where deploy, smoke check and rollback run, so where secrets live
store: false                   # true only for a store target (the store-app variant); leaving it out means false
environments:                  # the environments it supports, with the triggers each supports
  preview: [pr-label]
  production: [manual, merge, nightly]
needs_url: [production]        # environments whose `url` must be set
with:                          # its settings: a small JSON Schema subset (type, required, default, items, pattern, description)
  <key>: { type: string, required: true, description: ... }
secrets:                       # names only, never values
  - { name: <NAME>, where: github-actions | keychain, why: <what it allows> }
actions:                       # what `factory deploy` runs; for `ci`, workflow dispatches
  deploy: <command>
  approve: <command>           # the deploy with an approval; only you run it (rule 7)
  rollback: <command>          # none for a store target (S4)
  status: <command>
  preview: <command>           # when it supports preview
  submit: <command>            # a store recipe: the app-store submission, in place of deploy for app-store (S1)
  approve_submission: <command>  # a store recipe: the submission with an approval; only you run it (S7)
build:                         # a `runs_on: machine` recipe with a build step only (see "The build of a machine recipe")
  command: <settings key>      # the key of .factory/deploy/<target>.yml that holds the build command
  files: <settings key>        # the key that holds the JSON list of paths the build hands over
  network: false               # whether the build needs the network; true refuses every build (v1 builds offline)
templates:                     # what factory-init renders, and where
  - { from: templates/<file>, to: <path in the project>, for: <environment> }
ci_jobs: [<job name>, ...]     # deploy jobs in CI: never required checks; read by the recipe's own tests (below)
render:                        # descriptive: every template placeholder and where factory-init takes its value (see
                               # "Rendering rules for templates"); a recipe's own tests may check it
  values:
    <NAME>: { from: <factory.yaml key or a fixed source>, as: <json | true or false>, default: <value> }
  blocks:
    <NAME>: { <choice>: <block text>, ... }   # or { from: <factory.yaml key>, as: <block text> }
human_steps: [<one-time step only you can do>, ...]   # descriptive: factory-init lists them in its PR
```

What each reader does with it:

- **`factory doctor`** validates the target's `with` against `with` (each `required` key set, no key the recipe does
  not list, each value of its `type`, and of its `pattern` for a string), checks that `recipe` is the folder's name and
  `contract` the version above, that every environment and trigger is in `environments`, and `manual` only for a
  `runs_on: machine` recipe (rule 1; for a store recipe, the environments are `testflight` and `app-store`, and
  `app-store` has `approve: always`, S1), that every environment in `needs_url` has a `url`, that the rendered templates
  match the current `factory.yaml` (a drifted workflow is a finding), and that no value looks like a secret. It judges
  these against the installed manifest, `.factory/recipes/<recipe>/recipe.yaml`; a manifest it cannot read refuses a
  store environment and leaves the plain ones unjudged.
- **`factory-init` and `factory-update`** render `templates` for each target that uses the recipe, and list
  `human_steps` and `secrets` for you to do once. Re-rendering after a `factory.yaml` change is a normal PR.
- **`factory deploy <target> <env> [--rollback [<version>] | --status]`** runs the matching action of a `runs_on: ci`
  recipe: it starts the recipe's workflows on the default branch and follows the run GitHub names for that start to
  its end (`--status` lists the latest runs), so the secrets stay in CI. It never passes an approval: `--approve`
  refuses, and a person approves through the recipe's own path (rule 7). For a `runs_on: machine` recipe that lists
  no secrets it runs `--status` in either mode, and deploy and rollback only in agent-token mode on, from the
  person's own terminal (rule 7, step 4); in mode off those refuse, and the person runs the recipe's own command by
  hand, as its README says. A recipe that lists secrets refuses every action. It refuses a store target's rollback
  (S4) and anything while the factory is paused. `factory machine-status <target> <env>` (and the machine tool
  `factory-machine-status`, the deploy escape's one command) runs the machine status verb and nothing else.
- **The recipe's own tests** read `ci_jobs`: every job of every rendered workflow must be named there
  (cloudflare-workers `test_job_split.py`, ios-app-store `test_job_split.py`), and a recipe with no CI deploy lists
  none (device `test_device.py`). No core code reads it.
- **The merge gate** never reads `ci_jobs`. A deploy job is never a required check, and its workflow is in no
  `ci.external` list, so the gate judges it as a job of a workflow no list names (merge-gate.md rule 2):
  - skipped on the pull request's head, it needs no evidence while the pull request leaves its workflow's one file
    unchanged, and blocks otherwise;
  - **ran and failed, timed out or was cancelled, or is still running, on the head, it blocks the merge whatever the
    evidence, until it is re-run and passes** (a failed preview or preview comment included);
  - refused by Actions on the head, it blocks too, since no evidence entry can name it, until it runs.

  The default branch's colour (merge-gate.md rule 1) reads the nightly and the `ci.external` jobs, never a deploy
  job, so a failed or held deploy on the default branch never makes it red. Between nightlies, though, rule 1 proves
  the tip's own merge with no deploy job set aside: a deploy job on that pull request's head that was still running
  at its gate record or merge, or failed after the gate record, leaves the tip not shown green until a nightly passes
  on it. Production failures surface as `priority:P1` bugs instead (rule 3).
- **The release** (its gate-chain check, rule 2) skips the deploy jobs its recipe passes with `--ignore-check`: the
  ones that run on a pull request, each named for its target. A failure of one of them never refuses a release; every
  other check is judged as rule 2 says.
- **The lead** reads `README.md` when it must deploy, roll back or explain a held release, and mentions a manual
  command only when the automatic path is unavailable (for example while CI is refused for billing).

### Settings of a machine recipe

A `runs_on: ci` recipe's settings end up in its rendered workflow files. A `runs_on: machine` recipe has no workflow,
so its settings for each target live in **`.factory/deploy/<target>.yml`**:

- `factory-init` renders the file from the target's entry in `factory.yaml` (a `templates` entry of the recipe,
  `to: .factory/deploy/__FACTORY_TARGET__.yml`), and re-renders it whenever `factory.yaml` changes, in the same pull
  request; `factory doctor` reports a file that no longer matches, like a drifted workflow. Nobody edits it by hand.
- It holds one `key: 'value'` line per render value, single-quoted under the rendering rules below (lists and maps as
  JSON inside the quotes), and comments. It names its own target, environment, repository and default branch. Like
  `factory.yaml`, it never holds a secret value: names only (rule 6).
- **The recipe reads it only from the clean checkout being deployed** (the gated commit `factory deploy` checks out,
  rule 6), never from `factory.yaml`, a working tree, an agent's worktree, the command line or the environment. So a
  settings change reaches a target only through the gate, and changing `factory.yaml` is gate H4.
- The recipe checks every value again when it reads the file (types, patterns, ranges), and refuses, changing
  nothing, a file that is missing, does not parse, holds an unknown or repeated key or a placeholder that was never
  rendered, misses a required value, or names another target.

### The build of a machine recipe

A `runs_on: machine` recipe that builds anything before it deploys declares it in a `build:` map of its manifest
(`command`, `files`, `network`, as in [`recipe.yaml`](#recipeyaml) above). The map names settings; it holds no command.
The core reads the manifest from its own installed copy of the recipe, never from the project, so a project's change
cannot widen it. The device recipe's is `command: build`, `files: files`, `network: false`: the target's `build` setting
is the command and its `files` setting is the list of paths to hand over.

**When it runs.** A machine deploy through `factory deploy` (rule 7, step 4) calls it (`machine_build()` in
`core/bin/factory.py`) once its plan says go, before the step that holds the ssh-agent; a held, refused or
nothing-to-do plan builds nothing.

The build runs in three steps, before any credential is reached:

1. **Prepare.** A fresh folder under `~/Library/Caches/factory-build/<owner>__<repo>/` holds `src/`, the default
   branch's tip written from git's objects (each object checked against its own name; no `.git`, no submodule), and an
   empty `home/` and `tmp/`.
2. **Build, sandboxed.** If the target's `build` setting is not empty, it runs as `/bin/sh -c <command>` under macOS
   `sandbox-exec`, in `src/`, with an environment rebuilt from nothing, a fresh `HOME`, no input, and a time limit
   (3600 seconds). Its output goes to a log in `~/Library/Logs/factory-deploy/<owner>__<repo>/`; the agent sees one
   line with the outcome and the log's path. The sandbox denies by default and allows reads of the system folders, of
   the toolchain folders you list on the machine (`build.read` in `~/.factory/github.json`, never from a project, see
   the factory repo's `docs/agent-tokens.md`) and of its own three folders; it writes only to those three and `/dev/null`; it has no
   network, unix sockets included. **Six folders are denied last, so that they win over every allow before them**
   (their contents, extended attributes and every write; their metadata stays readable, so the build's own stdout and
   stderr, a log in the sixth, still work): `~/Library/Keychains`, `~/.ssh`, `~/.config/gh`, `~/.factory`,
   `~/.git-credentials` and `~/Library/Logs/factory-deploy` (the sixth: it holds what secret-holding actions printed).
3. **Take.** The core, not the build, copies each path of the `files` setting into a new `release/` folder, by
   descriptor: plain files, folders and links only, a link copied as a link, no setuid, setgid or sticky bit. It starts
   only when `lsof` shows that no process of the build still holds anything in the run folder, and checks that again
   after the copy. `release.manifest` lists the commit, its tree and every entry with its path, type, mode, and a
   file's size and sha256 or a link's target.

A target with an empty `build` setting runs no sandbox and needs no isolation record: its `files` are taken straight
from `src/`.

**What refuses, before anything is made or run** (each message says that nothing was run):

- `network: true` in the manifest: a build on the machine runs offline. Build in CI, or leave `build` empty.
- A platform other than macOS, when the target has a build command: there is no sandbox profile for it yet.
- A project whose isolation record (`~/.factory/isolation/<owner>__<repo>.json`, written by you) does not say
  `build: pass` for the macOS version now running, or says `pass` for another version. The message names the reason.
  The record comes from the isolation check's `build` mode and `record --build pass` (factory repo, `docs/agent-tokens.md`); an
  update of macOS voids it until you run the probe again.
- A `build.read` entry that is the home folder or holds it, or that holds or sits in a denied folder or the build
  folder.
- A `files` setting that is not a list of relative paths inside the checkout (no `..`, no `.git`), and a settings file
  with a line the core does not read.

### Rendering rules for templates

So that one renderer serves every recipe, and the templates stay valid YAML before rendering:

- A value placeholder is `__FACTORY_<NAME>__`, and it always sits inside a single-quoted string: a YAML string, or a
  string inside a GitHub expression. Both escape `'` by doubling it, so the renderer doubles any `'` in the value.
  Lists and maps are rendered as JSON inside that string. Workflow scripts read values from `env`, never from a
  placeholder inside a `run` script, so no value can inject shell code.
- A block placeholder is a line holding only `# __FACTORY_<NAME>__`. The renderer replaces the whole line with the
  rendered block at the same indentation, or removes it when the block is empty.
- The recipe lists every placeholder, where its value comes from and its default, under `render` in `recipe.yaml`.
- Every action a template uses is pinned to a full commit SHA, with its version in a comment
  (`uses: owner/action@<40-char SHA> # v1.2.3`), so a moved tag never changes what runs next to the secrets. Updating
  a pin is a reviewed change to the recipe; adding a new action is gate H2.
- Rendered values are part of the workflow file, so changing them needs the `workflow` permission that agents do not
  get by default. A pull request cannot redirect a deploy by editing `factory.yaml` alone.

## Changing this contract

A change to this file is a change to the core: a PR to the factory repo, reviewed like any other. Raise `Contract
version` when a recipe would have to change to keep meeting it, and update every recipe in the same PR or open an
issue per recipe.
