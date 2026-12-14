"""Generic helpers for NixOS VM tests

Mostly traffic shaping, byte counters, diagnostics.

Everything here exists just to be reused in "real" nixos vm tests and put in front of a
nixos `testScript` like... `lib.nixosTest.mkTest` that thing, where it is exec'd at module scope
next to the nixos test driver's own globals.. sooooo:

- imports are underscore aliased, so that test `import time` doesn't trip the
  nixos test driver redefinition lint.
- a machine is passed in type wise as `machine: Any`, the driver's own type is checked by
  the driver at test runtime, so we just ignore its type.
- Its also a plain python lib, `test_testlib.py` imports it and drives it with a
  fake nixos machine, so that none of this needs a VM to be unit tested directly.
"""

import dataclasses as _dataclasses
import datetime as _dt
import re as _re
from collections.abc import Callable as _Callable
from collections.abc import Sequence as _Sequence
from typing import Any as _Any
from typing import Literal as _Literal
from typing import TypeVar as _TypeVar

_T = _TypeVar("_T")

# The overall nixos driver timeout in seconds
Duration = _dt.timedelta | int | float

# `netem` and `tbf` only shape NIC egress, so "ingress" shaping means redirecting
# what arrives via an ifb device and shaping that devices egress instead.
Direction = _Literal["egress", "ingress", "both"]

# Named link queue discipline profiles, just the args after `tc qdisc` with
# `replace dev X root`. The numbers are rough as there might be other shared
# traffic on the link beyond the processes. `limit` is queued packets, helps to
# keep a slow link from hiding packet loss behind a huge buffer.
NETEM_PROFILES: dict[str, str] = {
    "lan": "netem delay 1ms",
    "wifi": "netem delay 5ms 3ms loss 0.5%",
    "lte": "netem limit 200 delay 50ms 20ms loss 1% rate 5mbit",
    # gemodel is bursty loss: a good state with almost none and a bad state
    # that drops most, which is what a bad cell does and plain `loss 5%` does
    # not. About 7% overall.
    "bad-cell": (
        "netem limit 100 delay 200ms 50ms loss gemodel 3% 25% 70% 0.1% rate 1mbit"
    ),
    "satellite": "netem limit 1000 delay 600ms 50ms loss 2%",
    "blackhole": "netem loss 100%",
}

_IFACE = _re.compile(r"^[A-Za-z0-9_.-]{1,15}$")


def _check_iface(iface: str) -> str:
    if not _IFACE.match(iface):
        raise ValueError(f"not a relevant interface name: {iface!r}")
    return iface


def ifb_name(iface: str) -> str:
    """The ifb device that carries `iface`'s shaped ingress traffic as
    `ifb-eth1`.

    Interface names are 15 characters at most so kept short. Like my attention
    span.
    """
    return f"ifb-{_check_iface(iface)}"[:15]


def resolve_profile(profile: str) -> str:
    """A name from `NETEM_PROFILES`, or `profile` as `tc` arguments."""
    return NETEM_PROFILES.get(profile, profile)


def node_ip(machine: _Any, iface: str = "eth1") -> str:
    """This node's IPv4 address for `iface`.

    The nixosTest driver puts the private inter node network on eth1, eth0 is
    NAT only but that is ok only need to send traffic betwixt nodes.
    """
    _check_iface(iface)
    return str(
        machine.succeed(
            f"ip -4 addr show dev {iface} | grep -oP '(?<=inet\\s)\\d+(\\.\\d+){{3}}'"
        )
    ).strip()


def apply_netem(
    machine: _Any,
    profile: str,
    iface: str = "eth1",
    direction: Direction = "egress",
) -> None:
    """Shape `machine`'s traffic on `iface` with a specific profile name or raw tc args.

    Idempotent, applying again replaces what existed so it is safe to run as
    often as you want. `egress` applies to what the machine egresses out of
    `iface`, `ingress` what it receives from `iface`, `both` for all traffic
    obs. A link where one side is lossy is `both` on that `machine`, or
    `ingress` on that `machine` and `egress` on the sender, though that would be
    weird af but you do you man, whichever way the data you care about flows
    just apply the shaping the right way. Or not I dunno is your choice.

    Ingress always goes through an ifb device, ref `ifb_name`.
    """
    args = resolve_profile(profile)
    _check_iface(iface)
    if direction in ("egress", "both"):
        machine.succeed(f"tc qdisc replace dev {iface} root {args}")
    if direction in ("ingress", "both"):
        ifb = ifb_name(iface)
        machine.succeed(
            f"ip link show {ifb} >/dev/null 2>&1 || ip link add {ifb} type ifb",
            f"ip link set dev {ifb} up",
            # The ingress qdisc and its filter are not directly replaceable in place, so
            # start from none to make this whole thing idempotent.
            f"tc qdisc del dev {iface} ingress 2>/dev/null || true",
            f"tc qdisc add dev {iface} handle ffff: ingress",
            f"tc filter add dev {iface} parent ffff: protocol all prio 1 "
            f"u32 match u32 0 0 action mirred egress redirect dev {ifb}",
            f"tc qdisc replace dev {ifb} root {args}",
        )


def clear_netem(
    machine: _Any, iface: str = "eth1", direction: Direction = "both"
) -> None:
    """Remove network shaping from `iface`. Safe to call when nothing was
    applied, nothing was there to remove anyway so its silly but yeah whatever."""
    _check_iface(iface)
    if direction in ("egress", "both"):
        machine.succeed(f"tc qdisc del dev {iface} root 2>/dev/null || true")
    if direction in ("ingress", "both"):
        machine.succeed(
            f"tc qdisc del dev {iface} ingress 2>/dev/null || true",
            f"ip link del {ifb_name(iface)} 2>/dev/null || true",
        )


@_dataclasses.dataclass(slots=True)
class QdiscStats:
    """What root qdisc reports via `tc -s qdisc show`."""

    kind: str
    bytes: int
    packets: int
    dropped: int


_QDISC = _re.compile(
    r"^qdisc (?P<kind>\w+) \S+ root .*\n\s*Sent (?P<bytes>\d+) bytes "
    r"(?P<packets>\d+) pkt \(dropped (?P<dropped>\d+)",
    _re.MULTILINE,
)


def parse_qdisc_stats(text: str) -> QdiscStats | None:
    """The root qdisc's counters from `tc -s qdisc show dev X`, `None` if can't
    find it."""
    found = _QDISC.search(text)
    if found is None:
        return None
    return QdiscStats(
        kind=found["kind"],
        bytes=int(found["bytes"]),
        packets=int(found["packets"]),
        dropped=int(found["dropped"]),
    )


def qdisc_stats(
    machine: _Any,
    iface: str = "eth1",
    direction: _Literal["egress", "ingress"] = "egress",
) -> QdiscStats | None:
    """The applied qdisc's counters for one direction of the `iface`."""
    dev = ifb_name(iface) if direction == "ingress" else _check_iface(iface)
    return parse_qdisc_stats(machine.succeed(f"tc -s qdisc show dev {dev}"))


def assert_shaping_active(
    machine: _Any,
    iface: str = "eth1",
    direction: _Literal["egress", "ingress"] = "egress",
    min_packets: int = 1,
) -> QdiscStats:
    """Fail unless traffic actually went through the shaped qdisc for `iface`.

    A test that applies loss and then passes proves nothing if the qdisc never
    saw a packet to shape, so call this after the intended workload before
    trusting the result cause tests lie unless you prove they did something
    useful.
    """
    stats = qdisc_stats(machine, iface, direction)
    assert stats is not None, f"no shaping qdisc on {iface} ({direction})"
    assert stats.packets >= min_packets, (
        f"{iface} {direction} shaping saw {stats.packets} packets, "
        f"wanted at least {min_packets}: {stats}"
    )
    return stats


@_dataclasses.dataclass(slots=True)
class IfaceBytes:
    """Device level byte counters."""

    rx: int
    tx: int

    def __sub__(self, other: "IfaceBytes") -> "IfaceBytes":
        return IfaceBytes(rx=self.rx - other.rx, tx=self.tx - other.tx)


def iface_bytes(machine: _Any, iface: str = "eth1") -> IfaceBytes:
    """`iface`'s received and sent byte counters.

    Measured at the `iface` device level so it is what the wire actually passed,
    not what a process might lie about what it sent, and counts everything on
    the link, not just the process under test.
    """
    base = f"/sys/class/net/{_check_iface(iface)}/statistics"
    return IfaceBytes(
        rx=int(machine.succeed(f"cat {base}/rx_bytes")),
        tx=int(machine.succeed(f"cat {base}/tx_bytes")),
    )


def bytes_during(
    machine: _Any, action: _Callable[[], _T], iface: str = "eth1"
) -> tuple[_T, IfaceBytes]:
    """Run `action` and return its result with the bytes `iface` moved meanwhile."""
    before = iface_bytes(machine, iface)
    result = action()
    return result, iface_bytes(machine, iface) - before


class WaitFailed(AssertionError):
    """A call to a process and the wait for it to finish that timed out,
    carrying hopefully enough diagnostics for the failure."""


def collect_dumps(
    dumps: _Sequence[tuple[str, _Any, str]], lines: int = 25, width: int = 220
) -> str:
    """Run each `(label, machine, shell_command)` and return one labelled block of data.

    Each dump is cut to `lines` of `width` characters. Any command that fails is
    reported in its own section instead of simply raised. Diagnostics shant
    replace the failure they were collected for. Putting the section that
    matters most at the end, the tail is what gets copied into reports in
    ci/forgejo to help diagnostics and hopefully yeeting the problem into a rust
    unit test in some form to red/green/refactor the issue away."""
    sections: list[str] = []
    for label, machine, command in dumps:
        try:
            _status, output = machine.execute(
                f"({command}) 2>&1 | tail -n {lines} | cut -c1-{width}"
            )
        # All Exceptions are wrapped unconditionally, the nixos driver raises
        # its own types for a dead VM and other problems anyway so this is
        # ok..ish whatever it works don't judge me.
        except Exception as e:  # noqa: BLE001
            output = f"(dump failed: {e})"
        sections.append(f"--- {label} ---\n{str(output).rstrip()}")
    return "\n".join(sections)


def wait_or_dump(
    machine: _Any,
    command: str,
    timeout: Duration,
    dumps: _Sequence[tuple[str, _Any, str]],
) -> None:
    """`machine.wait_until_succeeds(command)` just a silly wrapper around try to
    throw a more useful exception on timeout for log parsing shenanigans.

    A bare timeout lacks more useful data about what was happening at the time of the timeout. This raises
    a `WaitFailed` Exception with `collect_dumps(dumps)` text attached, so the failure yeets out the logs that hopefully explain what happened.

    `dumps` allows the dumps to differ from the machines the python test might be running upon.
    """
    try:
        machine.wait_until_succeeds(command, timeout=timeout)
    # Whatever the driver raised for the exception, try making the exception
    # less useless and more of a type.
    except Exception:  # noqa: BLE001
        raise WaitFailed(
            f"{command!r} did not succeed within {timeout}\n{collect_dumps(dumps)}"
        ) from None


def sigstop(machine: _Any, unit: str) -> None:
    """Send SIGSTOP to the specific unit so it stops executing and appears broken.

    To peers it looks like a node that lost network connection magically, but
    not quite as technically all the sockets still exist.
    """
    machine.succeed(f"systemctl kill --signal=SIGSTOP {unit}.service")


def sigcont(machine: _Any, unit: str) -> None:
    """Undo the stop and send continue/SIGCONT."""
    machine.succeed(f"systemctl kill --signal=SIGCONT {unit}.service")
