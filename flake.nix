# flakelight-mitchty: All the "other" crap I normally setup in my flakelight derived flakes.
# SPDX-License-Identifier: BlueOak-1.0.0
#
# This isn't for you dear reader, but me. Unless you like to do the exact same
# crap I do for flakelight repos. Then maybe it is for you too... only the
# shadow knows its all your choice I guess.
{
  description = "mitchty flakelight module for my own shared crap";

  outputs =
    {
      self,
      flakelight,
      flakelight-treefmt,
      git-hooks,
      ...
    }:
    flakelight ./. (
      { lib, ... }:
      {
        imports = [
          flakelight.flakelightModules.extendFlakelight
          flakelight-treefmt.flakelightModules.default
          ./flakelight-mitchty.nix
        ];
        inputs.self = self;
        inputs.git-hooks = git-hooks;
        nixDir = ./.;

        systems = [
          "x86_64-linux"
          "aarch64-linux"
          "aarch64-darwin"
        ];

        # check examples is only here to be a git push check so examples can't
        # fail to be pushed.
        gitHooks.hooks = lib.mkAfter {
          check-examples = {
            enable = true;
            name = "check examples";
            entry = "scripts/test-examples.sh";
            pass_filenames = false;
            stages = [ "pre-push" ];
          };
        };

        flakelightModule =
          { lib, ... }:
          {
            imports = [ ./flakelight-mitchty.nix ];
            inputs.git-hooks = lib.mkDefault git-hooks;
          };

        treefmtConfig = {
          programs.prettier.enable = true;
        };

        # Needs network so can't be in checks, ci needs to run this on top of
        # .#checks
        # `nix run .#check-examples`
        apps.check-examples =
          { pkgs, ... }:
          {
            type = "app";
            program = "${
              pkgs.writeShellApplication {
                name = "check-examples";
                runtimeInputs = [
                  pkgs.nix
                  pkgs.git
                ];
                text = ''
                  exec ${./scripts/test-examples.sh} "$@"
                '';
              }
            }/bin/check-examples";
          };
      }
    );

  inputs = {
    flakelight.url = "github:nix-community/flakelight";
    flakelight-treefmt = {
      url = "github:m15a/flakelight-treefmt";
      inputs.flakelight.follows = "flakelight";
    };
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    git-hooks = {
      url = "github:cachix/git-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
}
