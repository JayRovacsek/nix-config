#!/usr/bin/env python3
"""Transport probes for the bedrock-connect NixOS VM integration test.

Usage: probe.py MODE HOST PORT [TIMEOUT_SECONDS]

Modes:
  http      Any HTTP response (including 4xx/5xx) from the NetherNet
            signalling listener counts as "accepted the connection".
  filtered  TCP connect must time out silently (openFirewall=false drops
            rather than rejects; NixOS's firewall emits no rejection for
            unauthorised traffic, even on closed ports).

Exit codes:
  0  assertion satisfied
  1  usage error
  2  http: no transport-level answer at all
  4  filtered: listener unexpectedly open
  5  filtered: connection answered instead of dropping
"""

import socket
import sys
import urllib.error
import urllib.request


def main(argv):
    if len(argv) not in (4, 5):
        print(__doc__, file=sys.stderr)
        return 1

    mode, host, port = argv[1], argv[2], int(argv[3])
    timeout = float(argv[4]) if len(argv) == 5 else 5.0
    addr = (socket.gethostbyname(host), port)

    if mode == "http":
        url = "http://%s:%d/" % (host, port)
        try:
            with urllib.request.urlopen(url, timeout=max(timeout, 10.0)) as response:
                print("HTTP %d" % response.status)
        except urllib.error.HTTPError as error:  # still a bona fide HTTP response
            print("HTTP %d" % error.code)
        except Exception as error:
            print("no HTTP answer: %r" % (error,), file=sys.stderr)
            return 2
        return 0

    if mode == "filtered":
        try:
            with socket.create_connection(addr, timeout=max(timeout, 1.0)):
                pass
            print("listener unexpectedly open", file=sys.stderr)
            return 4
        except socket.timeout:
            print("connection timed out as expected")
            return 0
        except (ConnectionRefusedError, OSError) as error:
            print("answered instead of dropping: %r" % (error,), file=sys.stderr)
            return 5

    print("unknown mode %r" % mode, file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
