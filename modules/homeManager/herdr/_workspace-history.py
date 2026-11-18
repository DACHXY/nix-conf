import contextlib
import fcntl
import json
import os
import socket
import sys
import time
from pathlib import Path

SOCKET_PATH = os.environ.get("HERDR_SOCKET_PATH") or os.path.expanduser(
    "~/.config/herdr/herdr.sock"
)
STATE_HOME = os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state")
STATE_DIR = Path(
    os.environ.get("HERDR_WORKSPACE_HISTORY_DIR")
    or Path(STATE_HOME) / "herdr-workspace-history"
)
STATE_FILE = STATE_DIR / "state.json"
LOCK_FILE = STATE_DIR / "lock"
MAX_ENTRIES = 100
PENDING_TTL = 10.0


def call(method, params, timeout=10.0):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
        sock.settimeout(timeout)
        sock.connect(SOCKET_PATH)
        sock.sendall(
            (json.dumps({"id": "1", "method": method, "params": params}) + "\n").encode()
        )
        buf = b""
        while b"\n" not in buf:
            chunk = sock.recv(65536)
            if not chunk:
                break
            buf += chunk
    line = buf.split(b"\n", 1)[0]
    if not line:
        raise RuntimeError(method + ": empty reply")
    message = json.loads(line)
    if "error" in message:
        raise RuntimeError(method + ": " + json.dumps(message["error"]))
    return message["result"]


def list_workspaces():
    return call("workspace.list", {}).get("workspaces", [])


def focused_id(workspaces):
    for workspace in workspaces:
        if workspace.get("focused"):
            return workspace["workspace_id"]
    return None


def load_state():
    try:
        state = json.loads(STATE_FILE.read_text())
        if isinstance(state, dict) and isinstance(state.get("entries"), list):
            state.setdefault("index", -1)
            state.setdefault("pending", {})
            return state
    except (OSError, ValueError):
        pass
    return {"entries": [], "index": -1, "pending": {}}


def save_state(state):
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    tmp = STATE_FILE.with_name(STATE_FILE.name + ".tmp")
    tmp.write_text(json.dumps(state))
    tmp.replace(STATE_FILE)


@contextlib.contextmanager
def state_lock():
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    with open(LOCK_FILE, "w") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(handle, fcntl.LOCK_UN)


def prune_pending(pending, now):
    return {ws: stamp for ws, stamp in pending.items() if now - stamp <= PENDING_TTL}


def record_visit(workspace_id):
    now = time.time()
    with state_lock():
        state = load_state()
        pending = prune_pending(state.get("pending") or {}, now)
        state["pending"] = pending
        if workspace_id in pending:
            # Focus we asked for ourselves: the index already points here.
            del pending[workspace_id]
            save_state(state)
            return
        entries = state["entries"]
        index = state["index"]
        if entries and 0 <= index < len(entries) and entries[index] == workspace_id:
            save_state(state)
            return
        # A new visit drops everything forward, like nvim's jumplist.
        entries = entries[: index + 1] if index >= 0 else []
        entries.append(workspace_id)
        state["entries"] = entries[-MAX_ENTRIES:]
        state["index"] = len(state["entries"]) - 1
        save_state(state)


def forget_visit(workspace_id):
    with state_lock():
        state = load_state()
        entries = state["entries"]
        index = state["index"]
        if workspace_id not in entries:
            return
        position = entries.index(workspace_id)
        del entries[position]
        if position <= index:
            index -= 1
        state["index"] = index
        save_state(state)


def jump(direction):
    workspaces = list_workspaces()
    live = {ws["workspace_id"] for ws in workspaces}
    current = focused_id(workspaces)
    if current is None:
        return 0
    with state_lock():
        state = load_state()
        entries = [ws for ws in state["entries"] if ws in live]
        index = state["index"]
        if current in entries:
            index = entries.index(current)
        else:
            # Closed workspaces were pruned above; the focused one is the
            # position to navigate from.
            index = index + 1 if 0 <= index <= len(entries) else len(entries)
            entries = entries[:index]
            entries.append(current)
            index = len(entries) - 1
        target_index = index + direction
        if not 0 <= target_index < len(entries):
            state.update(entries=entries, index=index)
            save_state(state)
            return 0
        target = entries[target_index]
        pending = prune_pending(state.get("pending") or {}, time.time())
        pending[target] = time.time()
        state.update(entries=entries, index=target_index, pending=pending)
        save_state(state)
    call("workspace.focus", {"workspace_id": target})
    return 0


def handle_event(line):
    if not line:
        return
    try:
        message = json.loads(line)
    except ValueError:
        return
    event = message.get("event")
    data = message.get("data") or {}
    workspace_id = data.get("workspace_id")
    if not workspace_id:
        return
    if event == "workspace_focused":
        record_visit(workspace_id)
    elif event == "workspace_closed":
        forget_visit(workspace_id)


def daemon():
    subscriptions = {
        "subscriptions": [
            {"type": "workspace.focused"},
            {"type": "workspace.closed"},
        ]
    }
    delay = 0.5
    while True:
        try:
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
                sock.connect(SOCKET_PATH)
                sock.sendall(
                    (
                        json.dumps(
                            {
                                "id": "subscribe",
                                "method": "events.subscribe",
                                "params": subscriptions,
                            }
                        )
                        + "\n"
                    ).encode()
                )
                delay = 0.5
                # herdr does not replay the current focus on subscribe and may
                # start after this service, so seed the focused workspace and
                # reconnect loop; record_visit is a no-op when state already
                # points there, so a restart keeps the history.
                current = focused_id(list_workspaces())
                if current:
                    record_visit(current)
                with sock.makefile("r", encoding="utf-8") as reader:
                    for line in reader:
                        handle_event(line.strip())
        except (OSError, RuntimeError):
            pass
        time.sleep(delay)
        delay = min(delay * 2, 5.0)


def main(argv):
    command = argv[1] if len(argv) > 1 else ""
    if command == "daemon":
        daemon()
        return 0
    if command in ("back", "forward"):
        try:
            return jump(-1 if command == "back" else 1)
        except (OSError, RuntimeError):
            return 1
    print("usage: herdr-workspace-history {daemon|back|forward}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
