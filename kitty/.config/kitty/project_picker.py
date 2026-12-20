#!/usr/bin/env python3
"""
project_picker.py - git project picker / session opener for kitty.
Port of the "Project session" section of wezterm.lua.

PICKER CHOICE: fzf, shown in a `launch --type=overlay` window.
  kitty ships no general "stdin list -> fuzzy filter -> stdout" chooser that
  I could verify (`kitten choose-files` picks filesystem paths, not an
  arbitrary list). fzf is fuzzy, ubiquitous and returns the selection on
  stdout, so the script uses it. The overlay is started with
  `kitty @ launch --type=overlay --match id:<active window>`, because this
  script itself runs as a `launch --type=background` process with no tty.
  The overlay has no --hold, so it closes by itself on selection and on Esc.

REQUIREMENTS
  kitty with `allow_remote_control yes`, fzf, nvim (with the Yazi plugin
  providing :Yazi), yazi, find, python3 (stdlib only).
  Optional: notify-send (used for the "No projects found." toast).

SUBCOMMANDS
  pick      (default) scan if the cache is stale, show picker, open project
  refresh   drop the cache, rescan, then behave like `pick`
  list      print "<name>\t<path>" for every repo (no kitty needed)

BEHAVIOUR (same as wezterm.lua)
  * Repos = dirs containing a `.git` directory, found with
    `find <root> -mindepth 2 -maxdepth 4 -type d -name .git` under
    ~/Projects and ~/Github. Deduplicated and sorted.
  * Name = basename; if two repos share a basename, both become
    <parent_basename>_<basename>. Every '.' and whitespace char -> '_'.
  * Selecting a repo: if a session with that name is already live, focus
    it. Otherwise open a new OS window (cwd = repo) with tab 1 running
    `nvim -c ':Yazi'` and tab 2 running the default shell; tab 1 stays
    active and the window is focused.
  * The "exists?" check always runs `kitty @ ls`; only the repo list is
    cached (cache file below).

FILES
  $XDG_RUNTIME_DIR/kitty-project-picker.cache.json
      keys: roots, repos, names, scanned_at
  $XDG_RUNTIME_DIR/kitty-projects.json
      name -> os_window_id. Each entry is revalidated against `kitty @ ls`
      on every lookup; stale entries are dropped. If the entry is missing,
      the script also looks for a tab titled exactly <name>, so sessions
      survive loss of the state file.
  (if XDG_RUNTIME_DIR is unset, /tmp/kitty-projects-<uid>/ is used)

KITTY-SPECIFIC LIMITATIONS / FALLBACKS
  * kitty has no workspaces. "Workspace" = OS window, identified by the
    title of its first (nvim) tab, which is set to <name> with --tab-title,
    plus the state file above. The shell tab is titled "<name>:sh".
    `kitty @ ls` exposes no OS-window title, hence tab titles.
  * `kitty @` from a `--type=background` process has no controlling tty.
    If you see a "no controlling terminal" style error, add
    --allow-remote-control to the keybinding (see the kitty.conf snippet).
  * `nvim` is launched directly (not through zsh -ic), like WezTerm's
    spawn_window, so it uses kitty's own PATH.

HOW TO TEST
  1. python3 ~/.config/kitty/project_picker.py list
       -> one "<name>\t<path>" line per repo, sorted by path. Shared
          basenames appear as <parent>_<basename>.
  2. python3 ~/.config/kitty/project_picker.py pick   (from inside kitty)
       -> an fzf overlay appears; pick a repo: a new OS window opens with
          nvim+Yazi (tab 1) and a shell (tab 2), both in the repo. Pick
          the same repo again: the existing window is focused, no
          duplicate. Esc: the overlay closes and nothing else happens.
  3. python3 ~/.config/kitty/project_picker.py refresh
       -> same as pick but rescans first; `touch`/clone a new repo under
          ~/Projects first and confirm it now appears (it does not with
          plain `pick` until you refresh).
"""

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

ROOTS = [
    os.path.join(os.path.expanduser("~"), "Projects"),
    os.path.join(os.path.expanduser("~"), "Github"),
]
PICKER_TIMEOUT = 600  # seconds to wait for the fzf overlay

FZF_SCRIPT = (
    'fzf --prompt="Project> " --layout=reverse --border '
    '< "$1" > "$2"; echo $? > "$3"'
)


class Fail(Exception):
    pass


# ---------------------------------------------------------------- helpers --

def runtime_dir():
    d = os.environ.get("XDG_RUNTIME_DIR")
    if d and os.path.isdir(d):
        return d
    d = os.path.join(tempfile.gettempdir(), f"kitty-projects-{os.getuid()}")
    os.makedirs(d, mode=0o700, exist_ok=True)
    return d


def cache_path():
    return os.path.join(runtime_dir(), "kitty-project-picker.cache.json")


def state_path():
    return os.path.join(runtime_dir(), "kitty-projects.json")


def write_json(path, obj):
    tmp = f"{path}.{os.getpid()}.tmp"
    with open(tmp, "w") as f:
        json.dump(obj, f)
    os.replace(tmp, path)


def read_json(path, default):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def kitty(*args):
    try:
        proc = subprocess.run(
            ["kitty", "@", *map(str, args)], text=True, capture_output=True
        )
    except FileNotFoundError:
        raise Fail("`kitty` not found in PATH")
    if proc.returncode != 0:
        msg = proc.stderr.strip() or proc.stdout.strip() or "unknown error"
        raise Fail(f"kitty @ {args[0]} failed: {msg}")
    return proc.stdout


def get_ls():
    try:
        data = json.loads(kitty("ls"))
    except ValueError:
        raise Fail("could not parse `kitty @ ls` output")
    return data if isinstance(data, list) else data.get("os_windows", [])


def notify(msg):
    exe = shutil.which("notify-send")
    if exe:
        subprocess.run([exe, "project-session", msg], capture_output=True)
    else:
        print(f"project_picker: {msg}", file=sys.stderr)


# ------------------------------------------------- scan / names / caching --

def basename(path):
    return os.path.basename(path.rstrip("/")) or path


def safe_name(name):
    return re.sub(r"[.\s]", "_", name)


def scan_repos():
    existing = [r for r in ROOTS if os.path.isdir(r)]
    if not existing:
        raise Fail("none of the search roots exist: " + ", ".join(ROOTS))

    repos, seen = [], set()
    for root in existing:
        try:
            proc = subprocess.run(
                ["find", root, "-mindepth", "2", "-maxdepth", "4",
                 "-type", "d", "-name", ".git"],
                text=True, capture_output=True,
            )
        except FileNotFoundError:
            raise Fail("`find` not found in PATH")
        # find exits non-zero on unreadable dirs; stdout is still usable.
        for line in proc.stdout.splitlines():
            if line.endswith("/.git") and len(line) > 5:
                repo = line[:-5]
                if repo not in seen:
                    seen.add(repo)
                    repos.append(repo)
    repos.sort()
    return repos


def build_names(repos):
    counts = {}
    for r in repos:
        b = basename(r)
        counts[b] = counts.get(b, 0) + 1

    names = {}
    for r in repos:
        b = basename(r)
        if counts[b] > 1:
            parent = basename(os.path.dirname(r))
            names[r] = safe_name(f"{parent}_{b}")
        else:
            names[r] = safe_name(b)
    return names


def load_projects(refresh=False):
    """Return (repos, names). Rescan if refresh, or the cache is missing,
    unreadable or was made for different roots."""
    if not refresh:
        c = read_json(cache_path(), None)
        if (isinstance(c, dict) and c.get("roots") == ROOTS
                and isinstance(c.get("repos"), list)
                and isinstance(c.get("names"), dict)):
            return c["repos"], c["names"]

    repos = scan_repos()
    names = build_names(repos)
    try:
        write_json(cache_path(), {
            "roots": ROOTS,
            "repos": repos,
            "names": names,
            "scanned_at": time.time(),
        })
    except OSError as e:
        print(f"project_picker: could not write cache: {e}", file=sys.stderr)
    return repos, names


# ------------------------------------------------------------------ picker --

def active_window_id(os_windows):
    """Same selection logic as tile_kitty.active_context()."""
    osw = next((o for o in os_windows if o.get("is_focused")), None)
    if osw is None and os_windows:
        osw = os_windows[0]
    if not osw:
        raise Fail("no kitty OS window")
    tabs = osw.get("tabs", [])
    tab = next((t for t in tabs if t.get("is_active")), None)
    if tab is None and tabs:
        tab = tabs[0]
    if not tab:
        raise Fail("no kitty tab")
    wins = tab.get("windows", [])
    win = next((w for w in wins if w.get("is_focused") or w.get("is_active")), None)
    if win is None and wins:
        win = wins[0]
    if not win:
        raise Fail("no kitty window")
    return win["id"]


def window_exists(os_windows, wid):
    return any(
        w.get("id") == wid
        for o in os_windows for t in o.get("tabs", []) for w in t.get("windows", [])
    )


def pick_project(repos):
    """Show fzf in an overlay; return the chosen path or None if cancelled."""
    if not shutil.which("fzf"):
        raise Fail("`fzf` not found in PATH (needed for the picker)")

    anchor = active_window_id(get_ls())
    tmpdir = tempfile.mkdtemp(prefix="kitty-pp-", dir=runtime_dir())
    list_f = os.path.join(tmpdir, "list")
    out_f = os.path.join(tmpdir, "out")
    rc_f = os.path.join(tmpdir, "rc")
    overlay = None
    try:
        with open(list_f, "w") as f:
            f.write("\n".join(repos) + "\n")

        resp = kitty(
            "launch", "--type=overlay", "--match", f"id:{anchor}",
            "--title", "Projects",
            "sh", "-c", FZF_SCRIPT, "_", list_f, out_f, rc_f,
        ).strip()
        overlay = int(resp) if resp.isdigit() else None

        def finished():
            try:
                return os.path.getsize(rc_f) > 0
            except OSError:
                return False

        deadline = time.time() + PICKER_TIMEOUT
        while not finished():
            if time.time() > deadline:
                raise Fail("picker timed out")
            # Overlay gone without writing rc (killed/closed) -> cancelled.
            if overlay is not None and not window_exists(get_ls(), overlay):
                if finished():
                    break
                return None
            time.sleep(0.2)

        with open(rc_f) as f:
            rc = f.read().strip()
        if rc != "0":  # 1 = no match, 130 = Esc / Ctrl-C
            return None
        with open(out_f) as f:
            choice = f.read().strip()
        return choice or None
    finally:
        if overlay is not None:
            try:  # no-op if it already closed itself
                kitty("close-window", "--match", f"id:{overlay}")
            except Fail:
                pass
        shutil.rmtree(tmpdir, ignore_errors=True)


# ------------------------------------------------------------- sessions --

def prune_state(state, os_windows):
    live = {o.get("id") for o in os_windows}
    return {k: v for k, v in state.items() if v in live}


def find_session(name, os_windows, state):
    """Return the live OS window dict for `name`, or None. Mutates state."""
    by_id = {o.get("id"): o for o in os_windows}
    sid = state.get(name)
    if sid in by_id:
        return by_id[sid]
    state.pop(name, None)  # stale: window is gone
    for o in os_windows:
        for t in o.get("tabs", []):
            if t.get("title") == name:
                state[name] = o["id"]
                return o
    return None


def focus_session(osw, name):
    tabs = osw.get("tabs", [])
    tab = next((t for t in tabs if t.get("title") == name), None) \
        or next((t for t in tabs if t.get("is_active")), None) \
        or (tabs[0] if tabs else None)
    if not tab or not tab.get("windows"):
        raise Fail(f"session '{name}' has no windows")
    wins = tab["windows"]
    win = next((w for w in wins if w.get("is_active") or w.get("is_focused")), wins[0])
    try:
        kitty("focus-tab", "--match", f"id:{tab['id']}")
    except Fail:
        pass  # focus-window below also switches tab
    kitty("focus-window", "--match", f"id:{win['id']}")


def locate_window(os_windows, wid):
    for o in os_windows:
        for t in o.get("tabs", []):
            for w in t.get("windows", []):
                if w.get("id") == wid:
                    return o, t
    return None, None


def open_project(path, names):
    name = names.get(path) or safe_name(basename(path))

    os_windows = get_ls()  # live check, never cached
    state = prune_state(read_json(state_path(), {}), os_windows)
    existing = find_session(name, os_windows, state)
    if existing:
        write_json(state_path(), state)
        focus_session(existing, name)
        return

    if not os.path.isdir(path):
        raise Fail(f"project directory no longer exists: {path}")

    # Tab 1 of a new OS window: nvim + Yazi.
    resp = kitty(
        "launch", "--type=os-window", "--cwd", path,
        "--tab-title", name, "--os-window-title", name,
        "nvim", "-c", ":Yazi",
    ).strip()
    if not resp.isdigit():
        raise Fail(f"unexpected response from launch: {resp!r}")
    nvim_win = int(resp)

    # Tab 2: default shell, in the same OS window.
    kitty(
        "launch", "--type=tab", "--match", f"id:{nvim_win}",
        "--cwd", path, "--tab-title", f"{name}:sh", "--keep-focus",
    )

    osw, nvim_tab = locate_window(get_ls(), nvim_win)
    if osw is None:
        raise Fail("new window not found in `kitty @ ls`")
    state[name] = osw["id"]
    write_json(state_path(), state)

    # Activate the nvim tab and focus the new OS window.
    try:
        kitty("focus-tab", "--match", f"id:{nvim_tab['id']}")
    except Fail:
        pass
    kitty("focus-window", "--match", f"id:{nvim_win}")


# --------------------------------------------------------------- commands --

def cmd_list():
    repos, names = load_projects()
    for r in repos:
        print(f"{names[r]}\t{r}")
    return 0


def cmd_pick(refresh=False):
    repos, names = load_projects(refresh=refresh)
    if not repos:
        notify("No projects found.")
        return 0
    choice = pick_project(repos)
    if choice:
        open_project(choice, names)
    return 0


def main(argv):
    cmd = argv[1] if len(argv) > 1 else "pick"
    try:
        if cmd == "pick":
            return cmd_pick()
        if cmd == "refresh":
            return cmd_pick(refresh=True)
        if cmd == "list":
            return cmd_list()
    except Fail as e:
        print(f"project_picker: {e}", file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 130
    except (OSError, ValueError, KeyError) as e:
        print(f"project_picker: {type(e).__name__}: {e}", file=sys.stderr)
        return 1

    print("usage: project_picker.py [pick|refresh|list]", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
