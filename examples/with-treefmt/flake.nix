# Example showing this flake paired with flakelight-treefmt.
#
# Here to just make sure the flake works with flakelight-treefmt without issue.
# Bit of an integration test/example.
#
# flake.lock is committed here, same as flakelight-rust/flakelight-lean: a
# known-good pinned state that `nix run .#check-examples` validates as-is.
# `nix run .#update-examples` is what bumps it, not the check itself.
{
  description = "flakelight-mitchty and flakelight-treefmt example";
  outputs =
    {
      self,
      flakelight,
      flakelight-mitchty,
      flakelight-treefmt,
      ...
    }:
    flakelight ./. {
      imports = [
        flakelight-treefmt.flakelightModules.default
        flakelight-mitchty.flakelightModules.default
      ];
      inputs.self = self;

      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
    };
  inputs = {
    flakelight.url = "github:nix-community/flakelight";
    flakelight-mitchty.url = "path:../..";
    flakelight-treefmt = {
      url = "github:m15a/flakelight-treefmt";
      inputs.flakelight.follows = "flakelight";
    };
  };
}
