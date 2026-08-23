# Minimal example showing how to use this flakelight module.
#
# Note for ci reasons and to force downstream users to be explicit about their
# own nix dependencies, there is no flake.lock file provided for the example
# itself.
#
# You'll be updating the url anyway...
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
