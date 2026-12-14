# Fake NixOS VM test runner. Exported as `lib.nixosTest` for caller shenanigans.
#
# The python bits are in testlib.py: traffic shaping using tc:
# Have so far:
# - a lossy receiver side using ifb devices
# - device byte counters
# - minimal failure diagnostics for caller abusage
{ lib }:
let
  pythonSource = ./testlib.py;

  # Text to prepend to a testScript. It is plain python at module scope so
  # it sees the driver's own globals, see the header of testlib.py.
  # Prepended testscript python text to mimic what the nixos test lib uses.
  pythonHelpers = builtins.readFile pythonSource;

  # What the script needs on every test vm node
  nodeModule =
    { pkgs, ... }:
    {
      environment.systemPackages = [ pkgs.iproute2 ];
    };
in
{
  inherit pythonSource pythonHelpers nodeModule;

  # runNixOSTest with testlib.py stuff in front of the testScript and tc on
  # every node. Takes the same arguments as normal `testScript` and may be a
  # string or a function of `{ nodes }`, and `defaults` is merged with ours not
  # replaced.
  #
  #   mkTest pkgs { name = "x"; nodes = { ... }; testScript = ''...''; }
  mkTest =
    pkgs:
    {
      testScript,
      defaults ? { },
      ...
    }@args:
    pkgs.testers.runNixOSTest (
      (removeAttrs args [
        "testScript"
        "defaults"
      ])
      // {
        defaults.imports = [
          nodeModule
          defaults
        ];
        testScript =
          if lib.isFunction testScript then
            testArgs: pythonHelpers + "\n" + testScript testArgs
          else
            pythonHelpers + "\n" + testScript;
      }
    );

  # You don't need to use this naming scheme, but its how I name all my nixos
  # tests and helps differentiate the "integration" vm tests from others.
  #
  # The numbering doesn't do squat though, they get executated in parallel, its
  # mostly a namespacing approach. I should probably ditch the numbers for an
  # english word like wtf or damcomputer. Old unix heads liked the /etc/init.d
  # approach though.
  #
  # One nixos vm check per `integration-NN-name.nix` file within `dir`. Renamed
  # `${namePrefix}name` in the flake output, the NN- ordering prefix is dropped
  # from the name but kept for sorting purposes to know which lower tests might
  # have broken later ones. Thats about the only reason for the numbers really.
  #
  # `include` exists to have optional stress tests gated by a feature flag. The
  # tc tests tend to be used against existing tests but injecting more and more
  # network interference. Here mostly to keep expensive tests out of normal runs
  # but ci sets the flag so it then runs the network stress tests too.
  mkIntegrationChecks =
    {
      pkgs,
      dir,
      args ? { },
      filePrefix ? "integration-",
      namePrefix ? "int-",
      include ? (_: true),
    }:
    let
      files = lib.sort (a: b: a < b) (
        lib.attrNames (
          lib.filterAttrs (
            name: type:
            type == "regular" && lib.hasPrefix filePrefix name && lib.hasSuffix ".nix" name && include name
          ) (builtins.readDir dir)
        )
      );
      nameOf =
        file:
        let
          stem = lib.removeSuffix ".nix" (lib.removePrefix filePrefix file);
          ordered = builtins.match "([0-9][0-9]-)(.+)" stem;
        in
        namePrefix + (if ordered != null then builtins.elemAt ordered 1 else stem);
    in
    lib.listToAttrs (
      map (file: lib.nameValuePair (nameOf file) (pkgs.callPackage (dir + "/${file}") args)) files
    );
}
