# A crew's flows on another machine

A [flow](https://github.com/smyrgeorge/agent-workspace/blob/main/docs/working-together.md) of a crew has steps that no
agent does: a merge with its suite, a command. With `runs-on`, that suite or command runs on one of
[the project's machines](machines.md):

```yaml
jobs:
  merge:
    uses: merge
    with:
      suite: make test
    runs-on: heavy
```

`heavy` is a label: the first machine that has it and a free place gets the job
([which one](machines.md#which-machine-a-job-gets)).

## Setting it up

1. Load Agent workspace remote, `(require 'agent-workspace-remote)`, and have your Emacs's server run:
   `M-x server-start`. An `agent-workspace-runs-on-function` set before it's loaded is kept.
2. List a machine with the label in the project's `crew.json`: [A project's machines](machines.md). Add `"bash"` to its
   `needs`: a flow's commands are run by bash, there too.
3. Trust it: `M-x agent-workspace-remote-trust`. Without, you're asked as the first step comes to it.
4. See what it lacks: `agent-workspace-remote check`.
5. Try the command: `agent-workspace-remote run --on heavy --bash -- 'make test'`.

## What runs where

- **The merge stays here:** it's made in a worktree of its own, and lands from there. Only the suite runs on the
  machine, on a copy of that worktree. So does the command of each other repository the merge names.
- **A step's `run` command** gets a copy of the project's main checkout, with its uncommitted changes.
- **The copy has no `.git`:** a command that asks git something fails there. It has
  [the files git lists](run.md#the-files-it-sends), and what the project's `send` names.
- **What the command makes stays there.** Only its output and its exit status come back.
- **Its variables:** `BRANCH` and `MAIN_BRANCH` for a merge's suite. `AGENT_WORKSPACE_ISSUE`, `AGENT_WORKSPACE_BRANCH`
  and `AGENT_WORKSPACE_STEP` for a `run`. Those that hold a folder of your computer don't go along: `MAIN`, `WORKTREE`,
  `AGENT_WORKSPACE_PROJECT`.
- **A merge's worktree is a new folder each time,** so its copy starts without what an earlier build made.

## When the machine fails

A command that fails there returns the issue, as one that fails here does. When the machine is what failed, you're
asked, and the issue stays where it is:

- no machine has the label, none can be reached, or you refused the one there is;
- the connection was lost for more than 5 minutes, or bash isn't there (all of these are exit status 125);
- the command took longer than the machine's [`timeout_minutes`](run.md#its-time-limit) (124);
- you cancelled its job in [the machines' pane](machines-pane.md#its-jobs) (130).

`Try again` runs the step again. The command never runs on your computer instead.

## Stopping a step

`S` in the flow's pane stops the command on the machine too, with all it started ([Stopping it](run.md#stopping-it)). It
gets a minute for that. If Emacs itself is killed, the machine stops the command 7 minutes later.
