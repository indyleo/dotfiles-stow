#!/usr/bin/env python3
"""Read-only anonymous Twitch chat. Prints one JSON object per message."""
import json, random, socket, ssl, sys, time


def parse(line):
    tags = {}
    if line.startswith("@"):
        raw, _, line = line[1:].partition(" ")
        tags = dict(t.partition("=")[::2] for t in raw.split(";"))
    if " PRIVMSG #" not in line:
        return None
    prefix, _, rest = line.partition(" PRIVMSG #")
    _, sep, text = rest.partition(" :")
    if not sep:
        return None
    if text.startswith("\x01ACTION "):
        text = text[8:].rstrip("\x01")
    name = tags.get("display-name") or prefix.lstrip(":").split("!")[0]
    return {"user": name, "text": text}


def run(channel):
    raw = socket.create_connection(("irc.chat.twitch.tv", 6697), timeout=15)
    with ssl.create_default_context().wrap_socket(raw, server_hostname="irc.chat.twitch.tv") as s:
        s.settimeout(360)  # Twitch pings about every 5 minutes
        s.sendall(f"CAP REQ :twitch.tv/tags\r\nNICK justinfan{random.randint(10000, 99999)}\r\nJOIN #{channel}\r\n".encode())
        buf = b""
        while True:
            data = s.recv(4096)
            if not data:
                return
            *lines, buf = (buf + data).split(b"\r\n")
            for b in lines:
                line = b.decode("utf-8", "replace")
                if line.startswith("PING"):
                    s.sendall(("PONG" + line[4:] + "\r\n").encode())
                    continue
                msg = parse(line)
                if msg:
                    print(json.dumps(msg), flush=True)


if __name__ == "__main__":
    name = sys.argv[1].lstrip("#").lower()
    if not name.replace("_", "").isalnum():
        sys.exit("bad channel name")
    while True:
        try:
            run(name)
        except (OSError, ssl.SSLError) as e:
            print(f"twitch-chat: {e}", file=sys.stderr, flush=True)
        time.sleep(5)
