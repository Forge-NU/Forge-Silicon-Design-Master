#!/usr/bin/env python3
"""Task manifests and their input choices, for the Design Hub.

Usage: forge tasks [--json]          tasks for the selected project's areas
       forge choices KIND [--json]   values for a task input (KIND: blocks,
                                     benches, analog-libs, analog-cells,
                                     workspace-libs)

Tasks come from forge/tasks/*.json, one task per file (see
docs/dev/interfaces.md, "Tools and tasks"). The project checkout comes from
FORGE_REPO and the workspace from FORGE_WORKSPACE, both set by forge.
Python 3.6 (Rocky Linux 8 system python3).
"""
import glob
import json
import os
import sys

# This file is FORGE_HOME/libexec/tasks.py.
FORGE_HOME = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
TASKS_DIR = os.path.join(FORGE_HOME, "tasks")
AREAS = ("analog", "digital", "integration")
INPUT_TYPES = ("text", "choice", "file", "bool")
KINDS = ("blocks", "benches", "analog-libs", "analog-cells", "workspace-libs")
WORKSPACE_SKIP = (".forge", "build", "logs")


def warn(msg):
    sys.stderr.write("forge: %s\n" % msg)


def usage(msg=None):
    if msg:
        warn(msg)
    sys.stderr.write("Usage: forge tasks [--json]\n"
                     "       forge choices {%s} [--json]\n" % "|".join(KINDS))
    sys.exit(2)


def checkout():
    repo = os.environ.get("FORGE_REPO", "")
    if repo:
        return repo
    # Run directly from a project checkout that contains forge/.
    parent = os.path.dirname(FORGE_HOME)
    if os.path.isfile(os.path.join(parent, "forge.conf")):
        return parent
    return ""


def areas(repo):
    if not repo:
        return []
    return [a for a in AREAS if os.path.isdir(os.path.join(repo, a))]


def is_str(v):
    return isinstance(v, str)


def check_input(inp, where):
    """Return the input with optional keys filled in, or raise ValueError."""
    if not isinstance(inp, dict):
        raise ValueError("%s: an input is not an object" % where)
    for key in ("name", "label", "type"):
        if not is_str(inp.get(key)) or not inp[key]:
            raise ValueError("%s: an input lacks \"%s\"" % (where, key))
    if inp["type"] not in INPUT_TYPES:
        raise ValueError("%s: input %s has unknown type %r" % (where, inp["name"], inp["type"]))
    out = dict(inp)
    out.setdefault("choices_from", None)
    out.setdefault("required", False)
    out.setdefault("default", None)
    out.setdefault("help", "")
    if out["type"] == "choice" and out["choices_from"] not in KINDS:
        raise ValueError("%s: input %s needs choices_from, one of %s"
                         % (where, inp["name"], ", ".join(KINDS)))
    if out["type"] == "bool":
        if not is_str(out.get("flag")) or not out["flag"]:
            raise ValueError("%s: bool input %s needs a \"flag\"" % (where, inp["name"]))
        out["required"] = False
    if not isinstance(out["required"], bool):
        raise ValueError("%s: input %s: required must be true or false" % (where, inp["name"]))
    return out


def load_task(path):
    where = os.path.basename(path)
    with open(path, encoding="utf-8") as fh:
        task = json.load(fh)
    if not isinstance(task, dict):
        raise ValueError("%s: not a JSON object" % where)
    for key in ("id", "title", "area", "description"):
        if not is_str(task.get(key)) or not task[key]:
            raise ValueError("%s: missing \"%s\"" % (where, key))
    if task["area"] not in AREAS + ("any",):
        raise ValueError("%s: unknown area %r" % (where, task["area"]))
    cmd = task.get("command")
    if not isinstance(cmd, list) or not cmd or cmd[0] != "forge" or not all(is_str(c) for c in cmd):
        raise ValueError("%s: command must be a list of strings starting with \"forge\"" % where)
    requires = task.get("requires", [])
    if not isinstance(requires, list) or any(r not in AREAS for r in requires):
        raise ValueError("%s: requires must list areas (%s)" % (where, ", ".join(AREAS)))
    inputs = task.get("inputs", [])
    if not isinstance(inputs, list):
        raise ValueError("%s: inputs must be a list" % where)
    out = dict(task)
    out["requires"] = requires
    out["inputs"] = [check_input(i, where) for i in inputs]
    names = [i["name"] for i in out["inputs"]]
    if len(set(names)) != len(names):
        raise ValueError("%s: two inputs have the same name" % where)
    out["needs_workspace"] = bool(task.get("needs_workspace", False))
    out["interactive"] = bool(task.get("interactive", False))
    out["cwd"] = task.get("cwd", "checkout")
    if out["cwd"] not in ("checkout", "workspace"):
        raise ValueError("%s: cwd must be \"checkout\" or \"workspace\"" % where)
    return out


def all_tasks():
    tasks, seen = [], set()
    for path in sorted(glob.glob(os.path.join(TASKS_DIR, "*.json"))):
        try:
            task = load_task(path)
        except (ValueError, OSError) as err:  # json errors are ValueError
            warn("skipping task file %s: %s" % (os.path.basename(path), err))
            continue
        if task["id"] in seen:
            warn("skipping task file %s: id %s is used twice" % (os.path.basename(path), task["id"]))
            continue
        seen.add(task["id"])
        tasks.append(task)
    return tasks


def cmd_tasks(args):
    as_json = args == ["--json"]
    if args and not as_json:
        usage()
    have = set(areas(checkout()))
    tasks = [t for t in all_tasks()
             if (t["area"] == "any" or t["area"] in have)
             and all(r in have for r in t["requires"])]
    if as_json:
        print(json.dumps(tasks, indent=1, ensure_ascii=False))
        return
    if not tasks:
        print("No tasks for this project.")
    for t in tasks:
        print("%-24s %s" % (t["id"], t["title"]))
        print("%-24s %s" % ("", t["description"]))


def subdirs(path):
    try:
        names = os.listdir(path)
    except OSError:
        return []
    return sorted(n for n in names
                  if not n.startswith(".") and os.path.isdir(os.path.join(path, n)))


def cds_lib_names(cdslib):
    names = []
    try:
        with open(cdslib, encoding="utf-8", errors="replace") as fh:
            for line in fh:
                words = line.split()
                if len(words) >= 2 and words[0] == "DEFINE" and words[1] not in names:
                    names.append(words[1])
    except OSError:
        pass
    return names


def choices(kind):
    repo = checkout()
    if kind == "workspace-libs":
        ws = os.environ.get("FORGE_WORKSPACE", "")
        if not ws or not os.path.isdir(ws):
            return []
        return [os.path.join(ws, n) for n in subdirs(ws)
                if n not in WORKSPACE_SKIP
                and any(os.path.isfile(os.path.join(ws, n, m)) for m in ("cdsinfo.tag", "data.dm"))]
    if not repo:
        return []
    if kind == "blocks":
        base = os.path.join(repo, "digital", "blocks")
        return [n for n in subdirs(base) if os.path.isfile(os.path.join(base, n, n + ".f"))]
    if kind == "benches":
        base = os.path.join(repo, "integration", "cosim")
        return [n for n in subdirs(base) if os.path.isfile(os.path.join(base, n, "bench.f"))]
    defined = cds_lib_names(os.path.join(repo, "analog", "cds.lib"))
    if kind == "analog-libs":
        return defined
    libs_dir = os.path.join(repo, "analog", "libs")
    libs = defined + [n for n in subdirs(libs_dir) if n not in defined]
    return ["%s/%s" % (lib, cell) for lib in libs for cell in subdirs(os.path.join(libs_dir, lib))]


def cmd_choices(args):
    as_json = "--json" in args
    rest = [a for a in args if a != "--json"]
    if len(rest) != 1:
        usage()
    if rest[0] not in KINDS:
        usage("unknown kind of choice: %s" % rest[0])
    values = choices(rest[0])
    if as_json:
        print(json.dumps(values, ensure_ascii=False))
    else:
        for v in values:
            print(v)


def main(argv):
    if not argv:
        usage()
    if argv[0] == "tasks":
        cmd_tasks(argv[1:])
    elif argv[0] == "choices":
        cmd_choices(argv[1:])
    else:
        usage()


if __name__ == "__main__":
    main(sys.argv[1:])
