# A project's machines

A project lists the machines its jobs may run on, each with labels. A job names a label, not a machine:

```sh
agent-workspace-remote run --on heavy -- make test
```

## The list

It's in the project's `crew.json`, in Agent workspace's settings for other packages:

```json
{
  "version": 2,
  "agents": [],
  "settings": {
    "remote": {
      "machines": {
        "buildbox": {"host": "buildbox", "labels": ["linux", "heavy"], "max_jobs": 1, "max_agents": 2,
                     "timeout_minutes": 30},
        "farm": {"host": "farm", "labels": ["heavy"]}
      },
      "needs": ["emacs", "make", "git"],
      "send": [".deps"]
    }
  }
}
```

In a project that has the file already, add only `"settings"`: `"agents"` is its crew, and the file isn't read without
it.

`needs` is optional: the commands that the project's jobs call on a machine, for [`check`](#checking-a-machine) to look
for. `send` is optional too: the ignored paths that every job needs in its copy
([The files it sends](run.md#the-files-it-sends)). A machine's own keys:

| Key | What it is |
|---|---|
| `host` | The machine, as `ssh HOST` takes it. Required. Use an alias of your `~/.ssh/config`, so that no address or user name is in a committed file. |
| `labels` | What a job can ask for. Without any, no job gets the machine. |
| `max_jobs` | How many jobs it takes at once ([How many jobs at once](#how-many-jobs-at-once)). Without it: 1. |
| `max_agents` | How many [agents](crew-agents.md) it has at once, apart from its jobs ([How many agents at once](#how-many-agents-at-once)). Without it: no limit. |
| `timeout_minutes` | How long a job's command may take there, before it's stopped ([Its time limit](run.md#its-time-limit)). Without it: no limit. |

- **Two files:** `.agent-workspace/crew.json` is the project's, committed. `.agent-shell/agent-workspace/crew.json` is
  yours alone. A `machines` there takes the place of the whole committed list, and so do a `needs` and a `send`.
- **A change counts at once,** in either file.
- **Names and labels** are of letters, digits, `.`, `_` and `-`.
- **A wrong entry** (no `host`, an unknown key, `labels` that isn't a list) isn't used. `run` and `machines` say what's
  wrong with it. The other machines still work.

## Which machine a job gets

The first in the list that has the label and a free place. A machine that can't be reached over SSH, or that is full, is
passed over for the next one with the label. If all that are reached are full, the job
[waits](#how-many-jobs-at-once). If none is reached, or none has the label, the job fails with status 125. It never runs
on your computer instead.

The list is that of the project the folder sent belongs to. A worktree has its main checkout's list, whatever its own
`crew.json` says. To send a folder of another repository, name the project:

```sh
agent-workspace-remote run --on heavy --project ~/projects/app --folder ~/projects/library -- make test
```

## How many jobs at once

A machine runs at most `max_jobs` jobs at once, 1 by default, as some test suites time what they run and fail when
another runs beside them. The jobs of every project, crew and computer that use the machine with the same account count.
Those of its other accounts count too once its admin has made
[one limit for all its users](#one-limit-for-all-the-users-of-a-machine).

When all the machines with the label are full, the job waits, and says who has the places:

```
agent-workspace-remote: buildbox: waiting for a place (max_jobs 1): make test (from 2026-12-29 10:02) in /home/me/projects/app; 1 job waits before this one
```

- **It waits on all of them,** and takes the first place that gets free on any. A machine that it can't reach, or loses
  the connection to while it waits, isn't tried again. If none is left, it ends with 125.
- **In order:** the jobs waiting for a machine start in the order they came.
- **No time limit:** it waits as long as it takes, and that doesn't count in `timeout_minutes`. Ctrl-C takes it out of
  the queue.
- **Its place is free again** when the job ends, however it ends. One whose command still runs on the machine, its
  connection lost or `agent-workspace-remote` killed, keeps its place until that's over. A computer asleep or cut off
  while its job waits loses its turn after 2 minutes.
- **Projects with different limits:** each job goes by its own project's `max_jobs`. One that allows 2 starts beside a
  running job of a project that allows 1, but never before a job that already waits.
- **Jobs of one folder** never run at once on a machine, whatever `max_jobs` says. One that waits for another of its
  folder leaves the place to the next job.
- **A machine you don't trust yet** isn't waited for, nor asked about, when the first one is full. The job says so.

[`machines --jobs`](#the-jobs-on-them) lists them.

## How many agents at once

A machine has at most `max_agents` agents at once, those of every project, crew and computer that use it with the same
account, or with any account once its admin has made
[one limit for all its users](#one-limit-for-all-the-users-of-a-machine). Without the key there's no limit. An agent
never takes a job's place, nor a job an agent's.

- **A full machine is passed over** for the next one with the label. When all those reached are full, the agent doesn't
  start, and says who has the places:

  ```
  buildbox: no place for an agent (max_agents 1): ken (from 2026-12-29 10:02) in /home/me/projects/app
  no machine with the label heavy has a place for the agent (buildbox is full)
  ```

- **It doesn't wait** for a place as a job does, as an agent may stay for hours. Wake it to try again.
- **It has its place** from when its files are first sent until it's stopped: asleep, gone home, or its connection lost
  [for good](agent.md#if-the-connection-drops). A place kept for an agent that then never starts is free again after
  about 3 minutes.
- **Projects with different limits:** each agent goes by its own project's `max_agents`, and counts those of the others.
- **A heavy command that an agent runs itself** on the machine takes no job's place: it runs beside the machine's jobs,
  whatever `max_jobs` says.

## One limit for all the users of a machine

Several users, each with an account of their own on a machine, are counted apart: two with `max_jobs` 1 run two jobs at
once. The machine's admin can have them counted together, with a folder that they share. Without it, nothing changes: a
machine with one user needs no setup.

### The admin's setup

The folder is `/var/lib/agent-workspace-remote`, on macOS too, and `builders` any group that the users are in. Once, as
root, on Linux:

```sh
groupadd builders
usermod -aG builders maria   # each user
install -d -m 755 /var/lib/agent-workspace-remote /var/lib/agent-workspace-remote/agents
install -d -m 770 -g builders /var/lib/agent-workspace-remote/jobs /var/lib/agent-workspace-remote/agents/jobs
```

On macOS:

```sh
sudo dseditgroup -o create builders
sudo dseditgroup -o edit -a maria -t user builders   # each user
sudo install -d -m 755 /var/lib /var/lib/agent-workspace-remote /var/lib/agent-workspace-remote/agents
sudo install -d -m 770 -g builders /var/lib/agent-workspace-remote/jobs /var/lib/agent-workspace-remote/agents/jobs
```

- **From then on** the jobs and agents of all its users take their places there. Nothing is set in a project.
- **A user added to the group** has to log in again. The connection that the jobs share stays open for 5 minutes after
  the last one: until it closes, they're told that they can't write in the folder.
- **Only root writes in the top folder,** so that no user can change the limits.

### Its limits

The admin may set limits in `/var/lib/agent-workspace-remote/limits`, a file that every user can read (mode 644), a line
each:

```
# The builds need 16 GB each.
max_jobs 2
max_agents 4
```

The file is optional, and each of the two too. They're a ceiling: the lower of it and the project's `crew.json` applies.

| `limits` | `crew.json` | Applied |
|---|---|---|
| 2 | 4 | 2 |
| 2 | 1 | 1 |
| 2 | not set | 2 |
| no value | 3 | 3 |
| no value | not set | 1 for jobs, no limit for agents |

- **A job or an agent that the machine's limit holds back** says so:

  ```
  agent-workspace-remote: buildbox: waiting for a place (max_jobs 2, the machine's limit): maria (from 2027-01-02 10:02); make test (from 2027-01-02 10:05) in /home/me/projects/app
  ```

- **A change counts at once,** for the jobs that wait too.
- **A wrong line stops everything:** an unknown key, one that's there twice, a value that isn't a whole number above 0.
  No job and no agent starts there until it's corrected, and the error names the file and what's wrong.

### What the others see of your jobs

Your account's name, whether the job runs or waits, and since when. Not its command, its folder or your computer's name.
They can't read its output or cancel it. The [copies](run.md#the-folders-copy), the worktrees and the output stay
in your home folder, where the other users can't read them.

As before, whoever is on the machine can see a running command in the list of its processes.

### What isn't counted

It's a limit between colleagues, not a security barrier.

- Builds started by hand over SSH, and heavy commands that an agent runs itself.
- Users with an older version of this package: they still count in their home folder.
- Jobs and agents that started before the folder was made.

### When the folder can't be used

Nothing starts on the machine then, and the error says why. It never counts in your home folder instead.

- **You can't read and write in `jobs/` or `agents/jobs/`:** ask the admin to add you to the group.
- **The machine hides its other users' processes** (`/proc` mounted with `hidepid`): their jobs would look dead. The
  admin mounts it without, or lets the group see them with its `gid=` option.
- **`limits` is wrong,** or you can't read it.

## Trusting a machine

A project's list can change with any pull, and a machine in it gets your files and runs commands with your account
there. So Emacs asks you before a machine is first used for a project, showing its name, its host and its labels. It
asks again when anything in the machine's entry changes. Until you say yes, nothing connects to it. It doesn't ask when
`send` changes: a machine you trust gets what the list names.

- **With the project's crew open,** the question is in its Activity panel, and the job waits. `Trust it` lets it run.
  `Refuse` ends it with status 125, and the next job asks again.
- **With no crew open,** the job ends with status 125. Run `M-x agent-workspace-remote-trust` in the project, then the
  job again.
- **For agents too:** an agent whose role [runs on a machine](crew-agents.md) asks the same question, and one answer
  counts for both.
- **For one project:** trusting `buildbox` in a project says nothing of another's. A project's worktrees share its
  trust.
- **With the repositories its roles name:** an agent on the machine works in
  [its role's other repositories](crew-agents.md#its-roles-other-repositories), so their files go there too. The question
  says so. You aren't asked again when a role names one more.
- **No shell command trusts a machine,** as an agent could run it.

What you trust is kept in `agent-workspace-remote/trusted.eld`, in your Emacs directory. Delete a machine's line there,
or the whole file, to be asked again.

## Checking a machine

```sh
agent-workspace-remote check            # each of the project's machines
agent-workspace-remote check buildbox   # that one
```

It connects to each machine and says what a job would find there:

```
buildbox: something is missing
  system      Linux 6.8.0 x86_64
  processors  16
  memory      62.7 GB
  missing     rsync, make
farm: can't be reached over SSH
  ssh: connect to host farm port 22: Connection timed out
```

- **What a machine needs:** `sh`, `rsync`, `ps`, and the commands in `needs`. For the roles that
  [run on one of its labels](crew-agents.md), `git` and their agents' programs too. They're looked for in the `PATH` that a
  job has there, often shorter than in a terminal ([its `PATH`](run.md)).
- **It only reports:** it changes nothing on the machine. Installing what's missing is yours to do.
- **Only machines you trust** are connected to. It names the others, and doesn't ask you about them.
- **`--project DIR`** checks another project's machines.

| Exit status | Meaning |
|---|---|
| 0 | Every machine was checked, and nothing is missing. |
| 1 | Something is missing on a machine. |
| 125 | Nothing is missing on those checked, but one wasn't: not reached, or not trusted. Or the check itself failed: a wrong use, no Emacs, no such machine, a wrong `needs`. |

## Listing them

```sh
agent-workspace-remote machines
agent-workspace-remote machines --on heavy --project ~/projects/app
```

It prints JSON, and connects to no machine:

```json
{"project": "/home/me/projects/app",
 "machines": [{"name": "buildbox", "host": "buildbox", "labels": ["linux", "heavy"],
               "max_jobs": 1, "max_agents": 2, "timeout_minutes": 30, "trusted": true}],
 "problems": []}
```

`max_jobs`, `max_agents` and `timeout_minutes` are `null` when the entry doesn't say: 1 job, and no limit
of the others. `problems` has what's wrong in the list, a string each.

## The jobs on them

```sh
agent-workspace-remote machines --jobs
agent-workspace-remote machines --jobs --on heavy
```

It connects to each machine you trust, and lists the jobs that run and wait there, in the order they came, then its
agents:

```
buildbox: 1 running, 2 waiting; 1 agent
  runs   make test (from 2026-12-29 10:02) in /home/me/projects/app
  waits  make lint (from 2026-12-29 10:05) in /home/me/projects/app-fix
  waits  make test (from 2026-12-29 10:07) in /home/me/projects/site, of the computer laptop
  agent  ken (from 2026-12-29 09:40) in /home/me/projects/app
farm: no job
```

On a machine with [one limit for all its users](#one-limit-for-all-the-users-of-a-machine), another user's job or agent
has only their account. When the machine has limits of its own, a line says what applies to this project:

```
buildbox: 1 running, 1 waiting; 1 agent
  limits max_jobs 1, max_agents 2
  runs   another user's job: maria (from 2027-01-02 10:02)
  waits  make test (from 2027-01-02 10:05) in /home/me/projects/app
  agent  another user's agent: maria (from 2027-01-02 09:40)
```

[The machines' pane](machines-pane.md) shows them too, in the crew's app, and cancels a job. An agent's folder is its
project's; one that's about to start is said to be `starting`.

A job that waits on several machines is listed on each. It ends with 125 when a machine wasn't listed: not reached, not
trusted, or its users' folder [can't be used](#when-the-folder-cant-be-used).

## The copies on them

```sh
agent-workspace-remote machines --copies
agent-workspace-remote machines --copies --on heavy
```

It connects to each machine you trust, and lists the [copies](run.md#the-folders-copy) there, with their size and the
folder each is of:

```
buildbox: 3 copies, 1.4 GB
    41.0 MB  /home/me/projects/app
     1.1 GB  /home/me/projects/old, gone: the next job there removes its copy
   300.2 MB  /home/me/projects/app, of the computer laptop
```

The [worktrees of agents](worktree.md#where-it-is-there) and the clones they're in are listed too, each said to be one.
It only lists them. It ends with 125 when a machine wasn't listed: not reached, or not trusted.
