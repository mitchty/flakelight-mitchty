# Example of the NixOS VM test helpers I abuse.
#
# Three nodes, daemon, and near and far clients. Near being on network, far not.
#
# Traffic is all shaped on the far client to simulate a lossy network.
#
# Only applicable to nixos not darwin cause these can't be run directly there.
{
  description = "nixos-test example";
  outputs =
    {
      self,
      flakelight,
      flakelight-mitchty,
      ...
    }:
    flakelight ./. (
      { lib, ... }:
      {
        imports = [ flakelight-mitchty.flakelightModules.default ];
        inputs.self = self;

        systems = [
          "x86_64-linux"
          "aarch64-linux"
          "aarch64-darwin"
        ];

        checks =
          pkgs:
          lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
            netem-demo = flakelight-mitchty.lib.nixosTest.mkTest pkgs {
              name = "netem-demo";

              nodes = {
                server = _: { };
                near = _: { };
                far = _: { };
              };

              testScript = ''
                import re

                def avg_rtt_ms(machine, target):
                    out = machine.succeed(f"ping -c 5 -i 0.2 {target}")
                    found = re.search(r"= [\d.]+/([\d.]+)/", out)
                    assert found, out
                    return float(found.group(1))

                start_all()
                for machine in (server, near, far):
                    machine.wait_for_unit("multi-user.target")

                target = node_ip(server)

                # No link is jacked just yet, both are close.
                assert avg_rtt_ms(near, target) < 50
                assert avg_rtt_ms(far, target) < 50

                # Make the far node delay super bad on receive traffic.
                apply_netem(far, "netem delay 100ms", direction="ingress")

                far_rtt, moved = bytes_during(far, lambda: avg_rtt_ms(far, target))
                near_rtt = avg_rtt_ms(near, target)

                # Replies to far are 100ms delayed. near should be fine.
                assert far_rtt >= 95, far_rtt
                assert near_rtt < 50, near_rtt

                # Ensure the qdisc saw the replies and were shaped.
                assert_shaping_active(far, direction="ingress", min_packets=5)
                assert moved.rx > 0 and moved.tx > 0, moved

                clear_netem(far)
                assert avg_rtt_ms(far, target) < 50
              '';
            };
          };
      }
    );
  inputs = {
    flakelight.url = "github:nix-community/flakelight";
    flakelight-mitchty.url = "path:../..";
  };
}
