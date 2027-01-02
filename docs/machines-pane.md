# The machines' pane

The crew's app shows what each of the project's machines is doing, your own computer included: a bar on the stage, and
its pane.

```
▾ M machines · 3 up · 6 jobs, 2 waiting · 2 agents · 1 unreachable     ⚠ buildbox: disk 94% full
```

`H` opens the pane from anywhere in the app. So do `RET`, `TAB` or a click on its bar, and
`M-x agent-workspace-remote-machines`. `TAB` closes it.

## The machines

Your computer is first, then the machines [the project lists](machines.md#the-list):

| Column | What it shows |
|---|---|
| CPU · load | How busy its processors are, now and over the last 10 minutes, and its load |
| Memory | The memory used, now and over the last 10 minutes, and how much of how much |
| Disk | How full the disk of its home folder is, and what's free there |
| Jobs | The jobs that run there, of the most it takes at once (`max_jobs`, or [the machine's own limit](machines.md#its-limits) if that's lower), and those that wait |

- **Your computer's jobs** are the commands that the crew's agents left running in the background here, and wait
  on. Those of [an agent on a machine](crew-agents.md#commands-it-leaves-running) aren't counted.
- **In the warning colour:** a disk or a memory that's 85% full or more. The bar names it too.
- **A machine that doesn't answer** is `unreachable`, with when it was last seen. It's tried again by itself.
- **`?` under Jobs:** the folder that the machine's users share
  [can't be used](machines.md#when-the-folder-cant-be-used), so its jobs and agents aren't known. Point at it to see why.
- **A machine you don't trust yet** is listed, and not connected to. `[Trust…]` shows it to you and asks, as
  [`M-x agent-workspace-remote-trust`](machines.md#trusting-a-machine) does.
- **With no machine listed,** it shows your computer alone. To add one, list it in the project's `crew.json`, under
  `settings`, `remote`, `machines`: `"buildbox": {"host": "buildbox"}` ([the whole file](machines.md#the-list)).
- **In a narrow window** the bars go first, then the columns.

It's read every 5 seconds while the pane is shown, and never else: the last 10 minutes fill up as you look. `gr` reads
now. Emacs never waits for a machine, and a slow one holds up no other.

Nothing is installed on a machine: a shell script says it, over the connection that the jobs share. Your Emacs's server
has to run for the machines, as for [the shell command](getting-started.md#loading-it). Your own computer, macOS or Linux,
is read without a connection.

## Its jobs

Under the machines are [the jobs on them](machines.md#the-jobs-on-them), of every project and computer: whose each is
(the agent, or `you`), its command, its folder, for how long it has run or waited.

| Key | What it does |
|---|---|
| `RET` | The last output of the job on the line, in a window below: `gr` reads it again, `q` closes it |
| `x`, or `[Cancel]` | Cancel the job, asked first: stopped if it runs, out of the queue if it waits |
| `gr` | Read the machines now |

The command of a job you cancel ends with the [exit status](run.md#its-exit-status) 130, and says that you cancelled it.
Only you can cancel a job: an agent stops its own by interrupting its command.

**Another user's job,** on a machine with
[one limit for all its users](machines.md#one-limit-for-all-the-users-of-a-machine), shows their account under **For**,
and "another user's job" as its command. It has no folder and no `[Cancel]`: `RET` and `x` on it say whose it is.

## Its agents

Under the jobs are [the agents on the machines](machines.md#how-many-agents-at-once), of every project and computer: each
one's name, its project, and for how long it has been there. They're not counted as jobs. There's no key to cancel one:
the crew's own keys put it to sleep or stop it. Another user's shows their account, and no project.

## Its colours

The bars are in the faces `agent-workspace-remote-cpu` and `agent-workspace-remote-memory`.
