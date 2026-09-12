# Minimal example showing how to use this flakelight module.
#
# flake.lock is committed here, same as flakelight-rust/flakelight-lean: a
# known-good pinned state that `nix run .#check-examples` validates as-is.
# `nix run .#update-examples` is what bumps it, not the check itself.
{
  description = "flakelight-mitchty basic example";
  outputs =
    { flakelight, flakelight-mitchty, ... }:
    flakelight ./. {
      imports = [ flakelight-mitchty.flakelightModules.default ];

      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
    };
  inputs = {
    flakelight.url = "github:nix-community/flakelight";
    flakelight-mitchty.url = "path:../..";
  };
}
