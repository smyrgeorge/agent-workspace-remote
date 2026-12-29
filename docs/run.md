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
| `--get PATH` | A file or folder of the copy to bring back once the command ended ([The files it brings back](#the-files-it-brings-back)). Repeatable. |
| `--project DIR` | The project whose machines count. Default: the one the folder sent belongs to. |

- **Your Emacs runs,** with its server (`M-x server-start`) and Agent workspace remote loaded: it reads the project's
  list, and asks you [whether you trust the machine](machines.md#trusting-a-machine).
- **What it needs:** `git`, `rsync` and `ssh` here, `sh`, `rsync` and `ps` on the machine. You connect to it with a key.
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

What every job of the project needs goes in its `crew.json` instead, beside [its machines](machines.md#the-list):

```json
"send": [".deps"]
```

A path there is one in the folder sent. One that isn't there is said, and the job runs without it. `--send` adds to the
list, for one job.

Links in what `--send` names are sent as the files they lead to. Where one leads to a git checkout, only the files git
lists there are sent: not its `.git`, nor what it ignores. What's left out of a link is said. A `.git` that `--send`
names, by a link too, is refused, and so is a folder that can't be read.

## The files it brings back

Only the output and the exit status come back, and what `--get` names:

```sh
agent-workspace-remote run --on heavy --get test-results --get coverage.xml -- make test
```

- **After a failure too:** they come back whether the command passed or failed.
- **A path that isn't there** is said, and changes nothing else.
- **Into the same place** in the folder here. A file there already is replaced. A folder's other files stay.
- **Never out of the folder:** a job runs code you may not have read. `--get` refuses a path that leads out of the
  folder. A link that leads out of it isn't brought back, nor is a `.git`, and nothing is written through a link here.
  What's left out is said.
- **Not all of them brought back** (one can't be read, the connection is lost): it says so, and ends with 125 if the
  command had passed.

## The folder's copy

The copy stays on the machine, in `~/.cache/agent-workspace-remote/`. The same folder gets the same copy again, and each
worktree has its own, so that agents can use one machine at once:

- **Only what changed is sent,** and a file deleted here is deleted there. If it can't be, the command doesn't run.
- **What a build made there stays,** so the next one is quicker.
- **One job at a time:** a second job of the same folder waits for the first to end, and says so. It then sends the
  files as they are by then. Jobs of other folders run meanwhile.
- **A job that died** doesn't keep the others waiting. If its command still runs on the machine, they wait for that. If
  its computer is asleep or cut off, they wait 2 to 3 minutes.
- **Once the folder is gone,** a worktree removed for example, the next job on that machine removes its copy. Only
  copies made from this computer, and only folders that have the library's own marker file.

[`machines --copies`](machines.md#the-copies-on-them) lists them.

## Its exit status

| Status | Meaning |
|---|---|
| 125 | It failed itself: a wrong use, no Emacs, no machine with the label, none reached, one you refused, the files not sent, those of `--get` not brought back from a command that passed, or the connection lost. It says which. |
| Any other | The command's own. |

A command that ends with 125 itself is passed on too: without a message from `agent-workspace-remote`, it's the
command's. The command never runs on your computer instead.

If the connection is lost while the command runs, it may still run on the machine. The folder's next job there waits
until it ends.
