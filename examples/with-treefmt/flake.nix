# Example showing this flake paired with flakelight-treefmt.
#
# Here to just make sure the flake works with flakelight-treefmt without issue.
# Bit of an integration test/example.
#
# Note for ci reasons and to force downstream users to be explicit about their
# own nix dependencies, there is no flake.lock file provided for the example
# itself.
#
# You'll be updating the url anyway...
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
