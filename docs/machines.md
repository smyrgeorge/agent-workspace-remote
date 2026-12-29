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
        "buildbox": {"host": "buildbox", "labels": ["linux", "heavy"], "max_jobs": 1, "timeout_minutes": 30},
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
| `max_jobs` | How many jobs it takes at once. Checked, but not used yet. |
| `timeout_minutes` | How long a job's command may take there, before it's stopped ([Its time limit](run.md#its-time-limit)). Without it: no limit. |

- **Two files:** `.agent-workspace/crew.json` is the project's, committed. `.agent-shell/agent-workspace/crew.json` is
  yours alone. A `machines` there takes the place of the whole committed list, and so do a `needs` and a `send`.
- **A change counts at once,** in either file.
- **Names and labels** are of letters, digits, `.`, `_` and `-`.
- **A wrong entry** (no `host`, an unknown key, `labels` that isn't a list) isn't used. `run` and `machines` say what's
  wrong with it. The other machines still work.

## Which machine a job gets

The first in the list that has the label. If it can't be reached over SSH, the next one with the label. If none is left,
or none has the label, the job fails with status 125. It never runs on your computer instead.

The list is that of the project the folder sent belongs to. A worktree has its main checkout's list, whatever its own
`crew.json` says. To send a folder of another repository, name the project:

```sh
agent-workspace-remote run --on heavy --project ~/projects/app --folder ~/projects/library -- make test
```

## Trusting a machine

A project's list can change with any pull, and a machine in it gets your files and runs commands with your account
there. So Emacs asks you before a machine is first used for a project, showing its name, its host and its labels. It
asks again when anything in the machine's entry changes. Until you say yes, nothing connects to it. It doesn't ask when
`send` changes: a machine you trust gets what the list names.

- **With the project's crew open,** the question is in its Activity panel, and the job waits. `Trust it` lets it run.
  `Refuse` ends it with status 125, and the next job asks again.
- **With no crew open,** the job ends with status 125. Run `M-x agent-workspace-remote-trust` in the project, then the
  job again.
- **For one project:** trusting `buildbox` in a project says nothing of another's. A project's worktrees share its
  trust.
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

- **What a machine needs:** `sh`, `rsync`, `ps`, and the commands in `needs`. They're looked for in the `PATH` that a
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
               "max_jobs": 1, "timeout_minutes": 30, "trusted": true}],
 "problems": []}
```

`max_jobs` and `timeout_minutes` are `null` when the entry doesn't say. `problems` has what's wrong in the list, a
string each.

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

It only lists them. It ends with 125 when a machine wasn't listed: not reached, or not trusted.
