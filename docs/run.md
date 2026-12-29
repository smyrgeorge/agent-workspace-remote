# Running a command on another machine

```sh
cd ~/projects/app
agent-workspace-remote run --on heavy -- make test
```

It sends the folder over SSH to the first of [the project's machines](machines.md) that has the label `heavy` and [a
free place](machines.md#how-many-jobs-at-once), waiting for one if all are full. It runs the command in that copy, shows
its output as it comes, and ends with the command's exit status. The command is `bin/agent-workspace-remote`, in the
package's folder.

| Option | What it does |
|---|---|
| `--on LABEL` | The label the machine must have ([which one it gets](machines.md#which-machine-a-job-gets)). Required. |
| `--folder DIR` | The folder to send. Default: the current one. |
| `--send PATH` | An ignored file or folder to send too, by its path in the folder. Repeatable. |
| `--get PATH` | A file or folder of the copy to bring back once the command ended ([The files it brings back](#the-files-it-brings-back)). Repeatable. |
| `--env NAME` | A variable of the environment here that the command gets too, if it's set. Repeatable. |
| `--bash` | The command is one argument, a line that bash runs there: `--bash -- 'make 2>&1 \| tail'`. |
| `--project DIR` | The project whose machines count. Default: the one the folder sent belongs to. |

- **Your Emacs runs,** with its server (`M-x server-start`) and Agent workspace remote loaded: it reads the project's
  list, and asks you [whether you trust the machine](machines.md#trusting-a-machine).
- **What it needs:** `git`, `rsync` and `ssh` here, `sh`, `rsync` and `ps` on the machine. You connect to it with a key.
  [`check`](machines.md#checking-a-machine) says what a machine lacks.
- **The command** is run as it is, by no shell, and reads no input. For a pipe or a variable:
  `-- sh -c 'make 2>&1 | tail'`, or `--bash`, which ends with 125 when the machine has no bash.
- **Its environment** is the machine's own. `--env` adds a variable of yours, its value as it is. Not
  for a secret: whoever is on the machine can see it in the list of its processes.
- **Its `PATH`** is what `ssh HOST COMMAND` has there, often shorter than in a terminal: `-- sh -lc 'make test'` reads
  the machine's profile first.
- **What it leaves in the background** gets 5 seconds to end once the command has, and is then stopped, unless it
  started a process group of its own, as a daemon does.

## The connection

- **One for all:** every command to a machine, `rsync`'s too, shares one SSH connection. It closes once unused for 5
  minutes. One that was lost is opened again, by a running job or by the next command.
- **Its socket** is in `$XDG_RUNTIME_DIR/aw-remote/`, or in `/tmp/aw-remote-UID/`, a folder that only you can read.
- **Nothing is forwarded:** not your SSH agent, nor a port, nor X11, whatever your `~/.ssh/config` says.
- **No question:** it never asks for a password, nor whether to accept a new machine's key. Connect once with
  `ssh HOST` first.
- **A machine that doesn't answer** is given up after 10 seconds, or 20 when it answered a command a moment ago.

## If the connection drops

The command doesn't need the connection: it goes on, and its output is kept on the machine meanwhile.

- **It's tried again for 5 minutes.** Once it's back, the output goes on from where it stopped, and you get the
  command's exit status, even if it ended meanwhile.
- **After 5 minutes** it ends with 125, and says that the command may still run on the machine.
- **The machine stops the command** once it hasn't heard from your computer for 7 minutes. So a computer asleep for
  longer than that loses the job, and so does `agent-workspace-remote` suspended with Ctrl-Z.
- **A reader of the output that pauses,** such as `less` left on a page, doesn't stop the command.
- **If another job of the folder took the copy meanwhile,** it ends with 125, and says that how the command ended isn't
  known.
- **While the files are sent,** before the command begins, a lost connection ends it with 125 at once.

It sees a lost connection after 45 to 60 seconds.

## Stopping it

Ctrl-C stops the command on the machine, with everything it started, and then ends with 130. So do the signals `TERM`
and `HUP`.

- **They're asked to end first** (`TERM`), and killed after 5 seconds.
- **A second Ctrl-C** doesn't wait for the machine.
- **If the machine can't be reached,** it says so, and the command is stopped there after those 7 minutes.
- **Killed outright** (`kill -9`), it can't stop anything: the machine does, after the 7 minutes.
- **A daemon** that has left its parent is found too, on Linux. On another system it may go on.

## Its time limit

A machine's [`timeout_minutes`](machines.md#the-list) is how long a command may take there. Past it, the command is
stopped in the same way, and the job ends with 124 and says so. The files of `--get` still come back.

- **It counts from the command's start,** not while the job waits for a place or the folder's copy, or sends the files.
- **The machine keeps it,** so it holds without a connection too.
- **Without `timeout_minutes`** there's no limit.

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
  files as they are by then. Jobs of other folders run meanwhile, as many as
  [the machine takes](machines.md#how-many-jobs-at-once).
- **A job that died** doesn't keep the others waiting. If its command still runs on the machine, or its computer is
  asleep or cut off, they wait until that's over, 7 minutes at most.
- **Once the folder is gone,** a worktree removed for example, the next job on that machine removes its copy. Only
  copies made from this computer, and only folders that have the library's own marker file.

[`machines --copies`](machines.md#the-copies-on-them) lists them.

## Its exit status

| Status | Meaning |
|---|---|
| 124 | The command took longer than the machine's `timeout_minutes`, and was stopped. |
| 125 | It failed itself: a wrong use, no Emacs, no machine with the label, none reached, none left to wait for, one you refused, no bash there for `--bash`, the files not sent, those of `--get` not brought back from a command that passed, or the connection lost for more than 5 minutes. It says which. |
| 130 | You interrupted it, and the command was stopped. Or you cancelled its job in [the machines' pane](machines-pane.md#its-jobs). |
| Any other | The command's own. |

A command that ends with one of these itself is passed on too: without a message from `agent-workspace-remote`, it's the
command's. The command never runs on your computer instead.
