{
  lib,
  src,
  config,
  options,
  ...
}:
let
  inherit (lib)
    mkOption
    mkIf
    mkMerge
    optional
    types
    ;

  # Shared so `checks.git-hooks` and the devShell wiring below both build
  # from the same git hooks config instead of needing duplication.
  gitHooksRun =
    pkgs:
    config.inputs.git-hooks.lib.${pkgs.system}.run {
      inherit src;
      hooks = config.gitHooks.hooks;
    };

  # `updateExtra` entries are just inline shell that will be used for calling
  # update apps to share a unified update app script.
  mergeUpdateExtras =
    pkgs: step:
    if lib.isString step then
      "${step}\n"
    else
      "${lib.getExe (if lib.isFunction step then step { inherit pkgs; } else step)}\n";
in
{
  options = {
    # Because I am a lazy git and this keeps me more honest unless I do git
    # commit -n, in which case thats on me.
    gitHooks.enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        If git hook setup is enabled/disabled via `checks.git-hooks` using [git-hooks.nix](https://github.com/cachix/git-hooks.nix).

        By default this enables/forces convco for commit messages, and nix flake check -L to pass for pushes to remotes.
      '';
    };

    gitHooks.hooks = mkOption {
      type = types.attrs;
      default = { };
      description = ''
        The `hooks` attrset passed directly to git-hooks.nix's `lib.''${system}.run`.

        Defaults to running convco and `nix flake check -L` on pre-push. Extend
        via `lib.mkAfter`.
      '';
    };

    # Shared nix formatting/linting story across all my flakelight modules,
    # so I stop copy/pasting the same treefmtConfig bits everywhere.
    nixFormatting.enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Whether to enable the standard nix formatting/linting toolchain
        (nixfmt, deadnix, statix) via `treefmtConfig`.
      '';
    };

    nixFormatting.excludes = mkOption {
      type = types.listOf types.str;
      # Actual default lives in `config` below, see note on `gitHooks.hooks`.
      default = [ ];
      description = ''
        Default exclude patterns for `treefmtConfig.settings.global.excludes`
        when `nixFormatting.enable` is true.

        Downstream consumers can extend via `lib.mkAfter` to add their own
        excludes alongside all of the excludes set here.
      '';
    };

    # Extra bits to add for use by the update app script. Here so each of my
    # flakelight-blah modules and consumer flakes can add steps to update
    # without anything defining `apps.update` twice and conflicting and dealing
    # with option overrides.
    updateExtra = mkOption {
      type = types.listOf (
        types.either types.str (types.either types.package (types.functionTo types.package))
      );
      default = [ ];
      description = ''
        Extra shell steps for `nix run .#update`, run in merge order after this
        modules own steps.

        A string here is inlined as shell and must pass shellcheck, since the
        merged script is checked as a whole.
      '';
    };
  };

  # `treefmtConfig` is declared by flakelight-treefmt, not us. If a consumer
  # only imports this module, that option won't exist, so we don't reference it
  # at all and break with a backtrace.
  config = mkMerge (
    [
      {
        # In config so that `lib.mkAfter` can merge things.
        gitHooks.hooks = {
          convco.enable = true;

          nix-flake-check = {
            enable = true;
            name = "nix flake check";
            entry = "nix flake check -L";
            pass_filenames = false;
            stages = [ "pre-push" ];
          };
        };

        nixFormatting.excludes = [ "*/flake.lock" ];

        # Used by downstream consumer modules, start of a lib function for all this jazz
        lib.prefixChecks =
          prefix: checks: lib.mapAttrs' (name: value: lib.nameValuePair "${prefix}-${name}" value) checks;

        # Generic NixOS VM test plumbing on linux with tc shaping, byte
        # counters, etc... ref nixos-test/default.nix.
        lib.nixosTest = import ./nixos-test { inherit lib; };

        # `nix run .#update` for all consumers of this module for the update app
        # used underneath. Defined only here so mostly flakelight-rust and other
        # users of it (or this) can add update steps but not conflict with their
        # update apps between each other if you import this and say the rust and
        # then want your own stuff in update too. IT COMES IN HANDY OK.
        apps.update =
          { pkgs, ... }:
          {
            type = "app";
            program = "${
              pkgs.writeShellApplication {
                name = "update";
                text = ''
                  ${pkgs.nix}/bin/nix flake update
                  ${lib.concatMapStrings (mergeUpdateExtras pkgs) config.updateExtra}
                '';
              }
            }/bin/update";
          };
      }
      (mkIf config.gitHooks.enable {
        perSystem = pkgs: {
          checks.git-hooks = gitHooksRun pkgs;
        };

        # This should compose fine with other flakelight consumers
        devShell.shellHook = pkgs: (gitHooksRun pkgs).shellHook;
        devShell.packages = pkgs: (gitHooksRun pkgs).enabledPackages;
      })
    ]
    ++ optional (options ? treefmtConfig) (
      mkIf config.nixFormatting.enable {
        treefmtConfig = {
          programs.nixfmt.enable = true;
          programs.deadnix.enable = true;
          programs.statix.enable = true;

          settings.global.excludes = config.nixFormatting.excludes;
        };
      }
    )
  );
}
