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

        # ci is only here to be a git push check so examples can't fail to
        # be pushed.
        gitHooks.hooks = lib.mkAfter {
          ci = {
            enable = true;
            name = "ci";
            entry = "nix run .#ci --";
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
          programs.ruff-format.enable = true;
        };

        # Python used for nixos-text/* behaves similar to the test driver and
        # runs via a testScript. This is just to make the python more easily
        # tested on its own outside of a nixos test expression. And make it work
        # like pytest would in doing checks at runtime.
        checks = {
          python-ruff = pkgs: ''
            export HOME=$TMPDIR
            cd nixos-test
            ${pkgs.ruff}/bin/ruff check .
          '';
          python-ty = pkgs: ''
            export HOME=$TMPDIR
            ${pkgs.ty}/bin/ty check nixos-test/testlib.py
          '';
          python-tests = pkgs: ''
            export HOME=$TMPDIR
            cd nixos-test
            ${pkgs.python3.withPackages (p: [ p.pytest ])}/bin/python -m pytest -q -p no:cacheprovider
          '';
        };

        # Needs network so can't be in checks, ci needs to run this on top of
        # .#checks
        # `nix run .#ci`
        apps.ci =
          { pkgs, ... }:
          {
            type = "app";
            program = "${
              pkgs.writeShellApplication {
                name = "ci";
                runtimeInputs = [
                  pkgs.nix
                  pkgs.git
                ];
                text = ''
                  exec ${./scripts/ci-examples.sh} "$@"
                '';
              }
            }/bin/ci";
          };

        # Here for ci to update example nix deps to make sure everything
        # still works. Obvs needs network.
        # `nix run .#update-examples`
        apps.update-examples =
          { pkgs, ... }:
          {
            type = "app";
            program = "${
              pkgs.writeShellApplication {
                name = "update-examples";
                runtimeInputs = [
                  pkgs.nix
                  pkgs.git
                ];
                text = ''
                  exec ${./scripts/update-examples.sh} "$@"
                '';
              }
            }/bin/update-examples";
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
