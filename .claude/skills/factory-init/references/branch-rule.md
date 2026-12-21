# The branch rule: GitHub requires the gate

The merge gate lives in the agents' instructions and in records that are read after the merge. GitHub itself lets
anyone with write access merge any pull request, so a person who forgets the gate merges past it, and nothing says
so until the next gate or release fails on that merge. A branch ruleset on the default branch that requires the
commit status `factory/gate` makes GitHub refuse such a merge, whoever runs it: the merge button, the command
line, or an agent. `factory gate <P> --record`, and a hand gate ([merge-gate.md › 6](../../../../.factory/reference/merge-gate.md#6-the-records-then-the-merge),
item 4), set that status on the pull request's head only after its gate record is written and read back.

This is a step for the person (an outward action, H9): they apply it from their own terminal with their own `gh`
login, which needs admin rights on the repository. You write no ruleset and never run these commands. Give the person
the blocks below with every value filled in, as [human-gates.md › Commands a person pastes](../../../../.factory/reference/human-gates.md#commands-a-person-pastes)
says (`<owner/name>` is `project.repo`), and put them in the install PR ([pr-body.md](pr-body.md)), never only in
chat.

## What it blocks, and what it does not

- **Blocked:** a merge into the default branch of a pull request whose head commit has no `factory/gate` status at
  `success`. That is every pull request that never went through the gate, one pushed after its gate (the status is
  on the old head), and one whose status is still `pending`. With "branches up to date" on, also a pull request whose
  branch is behind the default branch, so a gate record whose base is no longer the tip cannot be merged until the
  branch is updated and the new head gated again. A direct push of a commit without the status to the default branch
  is refused too.
- **Not blocked:** a member of the bypass list (below), and a person with write access who sets the status by hand.
  The rule stops a merge by mistake, not a person who sets out to get around it. Such a merge is still caught after
  the fact, as below.

When: after the install pull request has merged. Its own merge does not need the rule, and the gate of every pull
request after it sets the status the rule asks for.

The gate sets the status whether or not the rule exists. So in agent-token mode on, the agents' token needs the
**Commit statuses** permission at **Read and write**, and the machine needs a broker with `gate-status`, from the
first gate of this core version on, not only once the rule is applied: without them every gate posts its record and
then stops, saying the status is not set (the factory's agent token guide, "Before an update that sets the gate's
status").

## Apply

One line, in any shell. It creates a ruleset named `factory gate` on the default branch, with the admin role on the
bypass list, for pull requests only:

```sh
printf '%s' '{"name":"factory gate","target":"branch","enforcement":"active","conditions":{"ref_name":{"include":["~DEFAULT_BRANCH"],"exclude":[]}},"rules":[{"type":"required_status_checks","parameters":{"strict_required_status_checks_policy":true,"do_not_enforce_on_create":false,"required_status_checks":[{"context":"factory/gate"}]}}],"bypass_actors":[{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"pull_request"}]}' | GH_PAGER=cat gh api --method POST repos/<owner/name>/rulesets --input -
```

GitHub answers with the new ruleset, its `id` included. The same in the browser: Settings → Rules → Rulesets → New
ruleset → New branch ruleset; name `factory gate`, enforcement Active; bypass list: Repository admin, for pull
requests only; target branches: the default branch; the rule "Require status checks to pass", with "Require branches
to be up to date before merging" and the check `factory/gate` (any source).

Check it: `GH_PAGER=cat gh api repos/<owner/name>/rulesets --jq '.[] | select(.name == "factory gate") | "\(.id) \(.enforcement)"'`
prints its id and `active`, and the ruleset's page in Settings → Rules → Rulesets shows "Repository admin" on its
bypass list.

## Undo

The browser: Settings → Rules → Rulesets → `factory gate` → Delete ruleset, or set its enforcement to Disabled to
pause it. Or this block, which deletes every ruleset of that name:

```sh
bash
for id in $(GH_PAGER=cat gh api repos/<owner/name>/rulesets --jq '.[] | select(.name == "factory gate") | .id'); do GH_PAGER=cat gh api --method DELETE "repos/<owner/name>/rulesets/$id"; done
exit
```

Running Apply again creates a second ruleset of the same name; Undo removes them all.

## An emergency: the bypass list

Only when a merge cannot wait for the gate (a broken default branch whose fix cannot be gated, say). A repository
admin opens the pull request on GitHub and, in the merge box, ticks "Merge without waiting for requirements to be met
(bypass rules)", then merges. GitHub records the bypass in the ruleset's insights (Settings → Rules → Insights), with
who and when. Say on the pull request, in a comment, why the gate was bypassed.

The bypass is seen afterwards, as well as recorded: the merge has no gate record that proves, so the next pull
request's `factory gate` fails rule 1 on it (between nightlies), and the release checker names it `not-gated`. That
failed check is an incident, which the next compound run (`factory-compound`) takes up. The recovery is in
[merge-gate.md › Merged without the records](../../../../.factory/reference/merge-gate.md#merged-without-the-records).
