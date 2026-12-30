# A crew's agents on another machine

```markdown
---
description: builds the features
labels: build
runs-on: heavy
---
```

An agent whose [role](https://github.com/smyrgeorge/agent-workspace/blob/main/docs/roles.md#on-another-machine) has a
`runs-on` works on the first of [the project's machines](machines.md) with that label that's reached and has
[a place for it](machines.md#how-many-agents-at-once). Its session, its issue and the crew stay in your Emacs. Its
worktree goes to the machine before each of its turns, and its work is back here once the turn is over.

## Setting it up

1. **Install the agent's program on the machine:** the one that Emacs runs here, such as `claude-agent-acp`, with what
   it needs. It has to be in the `PATH` that `ssh HOST COMMAND` has there, often shorter than in a terminal.
2. **Sign in there once,** in a terminal on the machine, with the agent's own program. No key, token or credentials file
   of yours is ever sent there.
3. **List the machine** in the project's `crew.json`, with a label ([The list](machines.md#the-list)), and trust it:
   `M-x agent-workspace-remote-trust`.
4. **Add `runs-on: LABEL`** to the role's file.
5. **See what the machine lacks:** `agent-workspace-remote check` looks for `git` and the program of each role that runs
   there too.

Your Emacs's server has to run (`M-x server-start`), as for [a job](run.md). An `agent-workspace-agent-runs-on-function`
set before the package is loaded is kept.

## As it starts

- **You're asked once** whether you trust a machine that you don't yet, in the crew's Activity panel. Trusting it for
  jobs is trusting it for agents. The agent waits for your answer.
- **It never runs here instead.** No machine with the label, none reached, all full, or one that you refused: the agent
  is stuck, and says why. Wake it to try again.
- **What it has of yours:** its worktree, the project's main branch, the same of its role's
  [other repositories](#its-roles-other-repositories) and the crew's skills. Of your environment, only the
  names it goes by in the crew and, for OpenCode, what its role is denied. `agent-workspace`, `bd` and `agent-ui` there
  run on your computer, if they're [what an agent may ask for](crew-commands.md).
- **Not signed in there,** it says so in its session, and on which machine.

## Its files

One side has the files at a time ([An agent's worktree](worktree.md)):

- **Before a turn** they go to the machine, and then the agent gets the prompt, whether you typed it or the crew sent
  it. A branch opened here since its last turn is the one it's on.
- **After a turn** its commits and uncommitted changes are here before Emacs shows the turn as over. So are those of a
  turn that it started by itself, woken by a command it had left running.
- **During a turn,** don't change its worktree here: its work can't come back over your change. A prompt steered into
  the turn syncs nothing.
- **At [`finish`](crew-commands.md)** its work comes back first, so whoever has the issue next finds it.

## Its role's other repositories

A role can name
[other repositories](https://github.com/smyrgeorge/agent-workspace/blob/main/docs/roles.md#other-repositories) that its
work changes. The agent's worktree of each goes to the machine and comes back with its own: before and after a
turn, at `finish`, and after a lost connection. Each is in a clone of its repository there, with that one's main branch.

- **Its paths are the ones there:** `{worktree:NAME}` in the role's instructions, `tools` and `deny`, and each worktree
  that a message names. That's known as the session starts, of those it doesn't have yet too.
- **[`agent-workspace repository NAME`](crew-commands.md)** gives it one more in the middle of a turn: it's on the
  machine, at the path of the answer, once the command has ended.
- **One that can't be synced is named,** and why. The others are synced all the same. But the turn counts as not synced:
  the agent doesn't get the prompt, or the turn ends with that error ([When a sync fails](#when-a-sync-fails)).
- **What git ignores there isn't sent,** a folder of dependencies for example. The project's
  [`send`](run.md#the-files-it-sends) names files of the project alone.
- **Once its worktree of one is gone here,** its issue over, the one on the machine goes before the agent's next turn.
  One with work that isn't back is kept, on both sides, and said.
- **The repository's main checkout isn't on the machine,** nor is any other that the role's file names by its path.

Trusting a machine for the project lets it have these repositories too ([Trusting a
machine](machines.md#trusting-a-machine)).

## Commands it leaves running

A turn can end with a command still running on the machine, a build say. The agent is then
[waiting on it](https://github.com/smyrgeorge/agent-workspace/blob/main/docs/agents.md#waiting-on-its-background-work),
as an agent here is, and gets no issue. The same commands count as here: not what ran under the agent before its first
prompt, nor what a command itself started.

- **The machine has the files meanwhile,** as the command may change them. What's there as the turn ends comes back, but
  nothing is sent there.
- **A prompt you send meanwhile** goes to the agent at once, with no sync before it. What you changed here since doesn't
  go there: leave the worktree here alone, as during a turn. Only a worktree of
  [another repository](#its-roles-other-repositories) that isn't there yet, or only half, is sent first.
- **Once they're over,** or at the end of the agent's next turn, their work comes back. Only then is the agent free.
- **They're counted** as a turn ends, then every 3 seconds, and every 10, then every 30, while nothing changes. Emacs
  doesn't wait for it.
- **With the connection lost,** the last count stays until the machine answers again.
- **Another branch opened here meanwhile,** or a file changed: their work can't come back over that. The session says why,
  nothing is changed on either side, and the work stays on the machine. Undo what changed here, then send a prompt.

`agent-workspace-remote background --machine buildbox`, in the worktree, lists what runs under its agent there.

## When a sync fails

Its session says why, and no work is lost:

- **Before a turn,** the agent didn't get your prompt. See to what it says, a merge under way in the worktree here for
  example, and send the prompt again.
- **After a turn,** the turn ends with that error, and the work stays on the machine. Your next prompt, or the agent's
  next start, brings it back first. So does `M-x agent-workspace-remote-bring-back`, once the agent doesn't run.
- **When both sides changed,** nothing is overwritten: it names the files that changed here, and the folder on the
  machine with the other version. Undo or stash them, then send the next prompt.

## Stopping it

Asleep, gone home, started again, or Emacs quitting: the agent is stopped on the machine too, with everything it
started. What a turn that's cut off had done stays there, and comes back as the agent's next session starts.

## If the connection is lost

**For a while:** the agent goes on there. Its session says `the connection to buildbox was lost; trying again for 5
minutes`, then `buildbox: connected again`, and what it wrote meanwhile comes.

**For more than 5 minutes:** the agent goes home, and says why on its bar and in the Activity panel: `gone home: the
connection to buildbox was lost for 5 minutes; its last work may still be there, and comes back as it starts again`. The
machine stops it once it hasn't heard from your computer for 7 minutes. The same holds when Emacs was killed or your
computer slept or was switched off during a turn: which side has the files is noted on disk, in the worktree's git folder.

Until that work is back:

- **The agent's next session brings it back first,** its commits and its uncommitted changes in each
  repository, and then starts, on them.
  It's a new session: the conversation isn't gone on with. One that still ran on the machine is stopped before.
- **With the machine still away, it doesn't start.** It's stuck, and says so. Wake it once the machine is reached again.
- **When both sides changed, it doesn't start either.** It names the files that changed here, and the folder on the
  machine with the other version. Nothing is overwritten. Undo or stash what changed here, and wake it.
- **Its worktrees here stay as they are:** each on its branch, though its issue was given back, and no other agent takes
  that branch.
- **Forgetting the agent asks first,** and says that its last work may still be on the machine.

Without starting it:

| Command | What it does |
|---|---|
| `M-x agent-workspace-remote-bring-back` | Brings its work back. In the background: the Activity panel says how it went |
| `M-x agent-workspace-remote-give-up` | Gives up what's on the machine, once you confirm it: the files here are the ones that count from then on. The machine needn't be reached |

Work that you gave up stays in the agent's worktree on the machine until files are sent there again.
`agent-workspace-remote bring`, in the worktree here, still gets it until then.

## What it can't do yet

- **A path in what it says is one on the machine:** it doesn't open here as a link. The project's main checkout isn't
  there, only its branch.
- **A heavy command that it runs itself** takes no job's place on the machine, and waits for none
  ([`max_jobs`](machines.md#how-many-jobs-at-once)).
