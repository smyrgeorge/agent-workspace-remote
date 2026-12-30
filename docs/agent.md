# Running an agent on another machine

```sh
agent-workspace-remote agent --on heavy -- my-agent --acp
```

It runs a program that's talked to, such as a coding agent, on the first of [the project's machines](machines.md) that
has the label `heavy`, is reached, and has [a place for an agent](machines.md#how-many-agents-at-once). What the command
reads goes to the program, and what the program writes comes out here, as if it ran on your computer.

[A crew's agents](crew-agents.md) run with it by themselves.

| Option | What it does |
|---|---|
| `--on LABEL` | The label the machine must have. This or `--machine` is required. |
| `--machine NAME` | That machine, instead of `--on`. |
| `--folder DIR` | Run it in DIR's [worktree there](worktree.md), which `send` put there. It syncs nothing itself. |
| `--env NAME` | Give it that variable of the command's environment, if it's set. Repeatable. |
| `--project DIR` | The project whose machines count. Default: the current folder's. |

- **Your Emacs runs,** as for [`run`](run.md): it reads the project's list, and asks you [whether you trust the
  machine](machines.md#trusting-a-machine).
- **What it needs:** `ssh` and `rsync` here, `sh`, `ps` and `rsync` on the machine, and the program itself.
- **The program** is run as it is, by no shell. Its environment and its `PATH` are what `ssh HOST COMMAND` has there,
  with [the crew's commands](crew-commands.md) first: `agent-workspace`, `bd` and `agent-ui` there run on your computer.
- **Its folder,** without `--folder`, is empty, a new one each time, in `~/.cache/agent-workspace-remote/agents/` on the
  machine. It goes once the program has ended. No file of yours is sent, only [the skills](crew-commands.md#the-skills) of the crew's commands.
- **An agent's place, no time limit:** it counts in the machine's `max_agents`, not in its `max_jobs`, and
  `timeout_minutes` doesn't stop it. Without a place it doesn't run. The [machines' pane](machines-pane.md#its-agents)
  lists it. With `--folder`, those of one folder have one place.

## Its input and output

- **In order, and once each:** any bytes, a message of 1 MB too. What the program writes on stderr comes out on stderr.
- **As they're written:** one command stays connected and carries both ways, over
  [the shared connection](run.md#the-connection).
- **Kept on the machine:** what the program wrote stays in a file there until it has ended, in a folder that only you can
  read. What it was given is removed as it reads it.

## If the connection drops

The program goes on, and so does the command here: it's tried again for 5 minutes. What was written meanwhile, on either
side, then goes on from where it stopped, with nothing lost or repeated.

- **After 5 minutes** the command ends with 125, and says so.
- **The machine stops the program,** with everything it started, once it hasn't heard from your computer for 7 minutes.
  A computer that wakes up after that is told so, and the command ends with 125.
- **What it changed in a worktree** (`--folder`) stays there: `agent-workspace-remote bring` gets it. For a crew's agent
  that's done [before it starts again](crew-agents.md#if-the-connection-is-lost).

## Stopping it

- **Ctrl-C, `TERM` or `HUP`** stops the program on the machine, with everything it started, as for
  [a job](run.md#stopping-it). The command waits 3 seconds at most for that: the machine kills what's left by itself.
- **The end of its input** ends the program's input too. If the program hasn't ended 5 seconds later, it's stopped.
- **Killed outright** (`kill -9`), the command can't stop anything: the machine does, after the 7 minutes.

## Its exit status

| Status | Meaning |
|---|---|
| 125 | It failed itself: a wrong use, no Emacs, no machine with the label, none reached, all full, one you refused, or the connection lost for too long. It says which. |
| 130 | You interrupted it, or its input ended and the program had to be stopped. |
| Any other | The program's own. |
