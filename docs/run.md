# Running a command on another machine

```sh
cd ~/projects/app
agent-workspace-remote run --on heavy -- make test
```

It sends the folder over SSH to the first of [the project's machines](machines.md) that has the label `heavy`, runs the
command in that copy, shows its output as it comes, and ends with the command's exit status. The command is
`bin/agent-workspace-remote`, in the package's folder.

| Option | What it does |
|---|---|
| `--on LABEL` | The label the machine must have ([which one it gets](machines.md#which-machine-a-job-gets)). Required. |
| `--folder DIR` | The folder to send. Default: the current one. |
| `--send PATH` | An ignored file or folder to send too, by its path in the folder. Repeatable. |
| `--project DIR` | The project whose machines count. Default: the one the folder sent belongs to. |

- **Your Emacs runs,** with its server (`M-x server-start`) and Agent workspace remote loaded: it reads the project's
  list, and asks you [whether you trust the machine](machines.md#trusting-a-machine).
- **What it needs:** `git`, `rsync` and `ssh` here, `sh` and `rsync` on the machine. You connect to it with a key.
  [`check`](machines.md#checking-a-machine) says what a machine lacks.
- **The command** is run as it is, by no shell, and reads no input. For a pipe or a variable:
  `-- sh -c 'make 2>&1 | tail'`.
- **Its `PATH`** is what `ssh HOST COMMAND` has there, often shorter than in a terminal: `-- sh -lc 'make test'` reads
  the machine's profile first.

## The connection

- **One for all:** every command to a machine, `rsync`'s too, shares one SSH connection. It closes once unused for 5
  minutes. A connection that was lost is opened again by the next command.
- **Its socket** is in `$XDG_RUNTIME_DIR/aw-remote/`, or in `/tmp/aw-remote-UID/`, a folder that only you can read.
- **Nothing is forwarded:** not your SSH agent, nor a port, nor X11, whatever your `~/.ssh/config` says.
- **No question:** it never asks for a password, nor whether to accept a new machine's key. Connect once with
  `ssh HOST` first.
- **A machine that doesn't answer** is given up after 10 seconds, or 20 when it answered a command a moment ago.

## The files it sends

The folder is in a git checkout. The copy has the files that git lists there, as they are now:

- The tracked ones, with their uncommitted changes, and the new ones that git doesn't ignore. A submodule's too.
- Not `.git`, so a command that asks git something fails there.
- Not what git ignores, as it can hold secrets. `--send` names what a job needs of it:

```sh
agent-workspace-remote run --on heavy --send .deps -- make test
```

Links in what `--send` names are sent as the files they lead to. Where one leads to a git checkout, only the files git
lists there are sent: not its `.git`, nor what it ignores. What's left out of a link is said. A `.git` that `--send`
names, by a link too, is refused, and so is a folder that can't be read.

The copy stays on the machine, in `~/.cache/agent-workspace-remote/`, and the same folder gets the same copy again:

- Only what changed is sent, and a file deleted here is deleted there. If it can't be, the command doesn't run.
- What a build made there stays, so the next one is quicker.
- Nothing comes back but the output and the exit status.
- Don't run two commands on one folder at once: they'd share its copy.

## Its exit status

| Status | Meaning |
|---|---|
| 125 | It failed itself: a wrong use, no Emacs, no machine with the label, none reached, one you refused, the files not sent, or the connection lost. It says which. |
| Any other | The command's own. |

A command that ends with 125 itself is passed on too: without a message from `agent-workspace-remote`, it's the
command's. The command never runs on your computer instead.

If the connection is lost while the command runs, it may still run on the machine.
