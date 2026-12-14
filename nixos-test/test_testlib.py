"""Unit tests for testlib.py with a fake machine, no VM needed so you can kinda
test stuff on macos nix."""

import datetime as dt

import pytest

import testlib

# TODO: Need to think about how this all can be more dynamic. Future mitch
# problem as is tradition.
NETEM_OUTPUT = """\
qdisc netem 8001: root refcnt 2 limit 100 delay 200ms  50ms loss gemodel p 3% r 25% 1-h 70% 1-k 0.1% rate 1Mbit
 Sent 4284 bytes 46 pkt (dropped 3, overlimits 0 requeues 0)
 backlog 0b 0p requeues 0
"""

TBF_OUTPUT = """\
qdisc tbf 8002: root refcnt 2 rate 1Mbit burst 4Kb lat 400ms
 Sent 1000 bytes 10 pkt (dropped 0, overlimits 2 requeues 0)
 backlog 0b 0p requeues 0
"""

FQ_CODEL_OUTPUT = """\
qdisc fq_codel 0: root refcnt 2 limit 10240p flows 1024 quantum 1514
 Sent 99 bytes 1 pkt (dropped 0, overlimits 0 requeues 0)
 backlog 0b 0p requeues 0
"""


class FakeMachine:
    """Record what a test would have run and answer via `replies` by substring match."""

    def __init__(self, replies: dict[str, str] | None = None) -> None:
        self.commands: list[str] = []
        self.replies = replies or {}
        self.waited: list[tuple[str, object]] = []
        self.fail_wait = False

    def succeed(self, *commands: str, timeout: object = None) -> str:
        out = ""
        for command in commands:
            self.commands.append(command)
            for needle, reply in self.replies.items():
                if needle in command:
                    out = reply
        return out

    def execute(self, command: str) -> tuple[int, str]:
        self.commands.append(command)
        for needle, reply in self.replies.items():
            if needle in command:
                return 0, reply
        return 0, ""

    def wait_until_succeeds(self, command: str, timeout: object) -> str:
        self.waited.append((command, timeout))
        if self.fail_wait:
            raise TimeoutError("nope")
        return ""


def test_every_profile_is_a_netem_or_tbf_qdisc() -> None:
    for name, args in testlib.NETEM_PROFILES.items():
        assert args.split()[0] in ("netem", "tbf"), name


def test_a_profile_name_resolves_and_raw_args_pass_through() -> None:
    assert testlib.resolve_profile("wifi") == testlib.NETEM_PROFILES["wifi"]
    assert testlib.resolve_profile("netem delay 7ms") == "netem delay 7ms"


def test_egress_is_one_replace_on_root() -> None:
    m = FakeMachine()

    testlib.apply_netem(m, "lte", "eth1")

    assert m.commands == [
        f"tc qdisc replace dev eth1 root {testlib.NETEM_PROFILES['lte']}"
    ]


def test_ingress_redirects_through_an_ifb_and_shapes_that() -> None:
    m = FakeMachine()

    testlib.apply_netem(m, "netem loss 5%", "eth1", direction="ingress")

    assert m.commands == [
        "ip link show ifb-eth1 >/dev/null 2>&1 || ip link add ifb-eth1 type ifb",
        "ip link set dev ifb-eth1 up",
        "tc qdisc del dev eth1 ingress 2>/dev/null || true",
        "tc qdisc add dev eth1 handle ffff: ingress",
        (
            "tc filter add dev eth1 parent ffff: protocol all prio 1 "
            "u32 match u32 0 0 action mirred egress redirect dev ifb-eth1"
        ),
        "tc qdisc replace dev ifb-eth1 root netem loss 5%",
    ]


def test_both_shapes_root_and_ingress() -> None:
    m = FakeMachine()

    testlib.apply_netem(m, "wifi", "eth1", direction="both")

    assert m.commands[0].startswith("tc qdisc replace dev eth1 root ")
    assert m.commands[-1].startswith("tc qdisc replace dev ifb-eth1 root ")
    assert len(m.commands) == 7


def test_applying_twice_does_not_stack_filters() -> None:
    # The ingress qdisc is deleted before it is added again, which drops its
    # filter, so a second apply starts from none, basically resets stats.
    m = FakeMachine()

    testlib.apply_netem(m, "lan", direction="ingress")
    testlib.apply_netem(m, "wifi", direction="ingress")

    dels = [c for c in m.commands if c.startswith("tc qdisc del dev eth1 ingress")]
    assert len(dels) == 2


def test_clear_is_safe_when_nothing_was_applied() -> None:
    m = FakeMachine()

    testlib.clear_netem(m, "eth1")

    assert all("|| true" in c for c in m.commands)
    assert any("ip link del ifb-eth1" in c for c in m.commands)


def test_an_interface_that_is_not_a_name_is_refused_before_a_shell_sees_it() -> None:
    m = FakeMachine()

    with pytest.raises(ValueError):
        testlib.apply_netem(m, "lan", "eth1; reboot")
    with pytest.raises(ValueError):
        testlib.iface_bytes(m, "../../etc")
    assert m.commands == []


def test_a_long_interface_name_gets_a_valid_ifb_name() -> None:
    assert len(testlib.ifb_name("enp0s31f6-long")) <= 15


def test_netem_stats_parse() -> None:
    stats = testlib.parse_qdisc_stats(NETEM_OUTPUT)

    assert stats == testlib.QdiscStats(kind="netem", bytes=4284, packets=46, dropped=3)


def test_tbf_stats_parse_too() -> None:
    stats = testlib.parse_qdisc_stats(TBF_OUTPUT)

    assert stats is not None and stats.kind == "tbf" and stats.packets == 10


def test_no_stats_for_text_that_is_not_a_qdisc() -> None:
    assert testlib.parse_qdisc_stats("") is None
    assert testlib.parse_qdisc_stats("Cannot find device") is None


def test_ingress_stats_come_from_ifb_not_nic() -> None:
    m = FakeMachine({"dev ifb-eth1": NETEM_OUTPUT, "dev eth1": FQ_CODEL_OUTPUT})

    ingress = testlib.qdisc_stats(m, "eth1", "ingress")
    egress = testlib.qdisc_stats(m, "eth1", "egress")

    assert ingress is not None and ingress.kind == "netem"
    assert egress is not None and egress.kind == "fq_codel"


def test_shaping_that_saw_no_traffic_fails_assertion() -> None:
    quiet = NETEM_OUTPUT.replace("46 pkt", "0 pkt")
    m = FakeMachine({"tc -s qdisc": quiet})

    with pytest.raises(AssertionError, match="saw 0 packets"):
        testlib.assert_shaping_active(m)


def test_missing_shaping_fails_assertion() -> None:
    m = FakeMachine({"tc -s qdisc": ""})

    with pytest.raises(AssertionError, match="no shaping qdisc"):
        testlib.assert_shaping_active(m)


def test_shaping_that_saw_traffic_passes_and_returns_stats() -> None:
    m = FakeMachine({"tc -s qdisc": NETEM_OUTPUT})

    assert testlib.assert_shaping_active(m, min_packets=40).packets == 46


def test_byte_windows_subtract() -> None:
    a = testlib.IfaceBytes(rx=100, tx=40)
    b = testlib.IfaceBytes(rx=30, tx=10)

    assert a - b == testlib.IfaceBytes(rx=70, tx=30)


def test_bytes_during_reports_only_window() -> None:
    reads = iter(["1000", "500", "1750", "620"])  # rx, tx before, rx, tx after

    class Counters(FakeMachine):
        def succeed(self, *commands: str, timeout: object = None) -> str:
            super().succeed(*commands)
            return next(reads)

    m = Counters()

    result, moved = testlib.bytes_during(m, lambda: "done")

    assert result == "done"
    assert moved == testlib.IfaceBytes(rx=750, tx=120)


def test_a_failed_wait_raises_with_dumps_attached() -> None:
    m = FakeMachine({"journalctl": "boom: it broke"})
    m.fail_wait = True

    with pytest.raises(testlib.WaitFailed, match="boom: it broke") as err:
        testlib.wait_or_dump(
            m, "true", dt.timedelta(seconds=1), [("daemon", m, "journalctl -u d")]
        )

    assert "--- daemon ---" in str(err.value)


def test_a_dump_that_fails_cannot_hide_failure() -> None:
    class Broken(FakeMachine):
        def execute(self, command: str) -> tuple[int, str]:
            raise RuntimeError("vm is gone")

    text = testlib.collect_dumps([("x", Broken(), "true")])

    assert "(dump failed: vm is gone)" in text


def test_a_wait_that_succeeds_attaches_nothing() -> None:
    m = FakeMachine()

    testlib.wait_or_dump(m, "true", 5, [])

    assert m.waited == [("true", 5)]


def test_stop_and_cont_signal_unit() -> None:
    m = FakeMachine()

    testlib.sigstop(m, "app")
    testlib.sigcont(m, "app")

    assert m.commands == [
        "systemctl kill --signal=SIGSTOP app.service",
        "systemctl kill --signal=SIGCONT app.service",
    ]


def test_node_ip_strips_newline() -> None:
    m = FakeMachine({"ip -4 addr": "192.168.1.2\n"})

    assert testlib.node_ip(m) == "192.168.1.2"
