#!/usr/bin/env -S bash -c 'bash <( tail -n+3 "$0" ) "$0" "$@"'
/* begin script:

nix-instantiate --timeout 1 --eval-only --show-trace --read-write-mode --json -E "$script" -A "$attr"

exit # end script, begin document: */

{ lib, config, ... }: let

  appendToAll = suffix: (list: lib.map (x: x + suffix) list);

  tests = {
    array = { # listOf uses the v2 combined merge and check
      type = lib.types.listOf lib.types.str;
      apply = builtins.sort builtins.lessThan;
      expected = [ "a!" "b!" "c!" "d!" ];
      definitions = [
        ["a"]
        (lib.mkApply (appendToAll "!"))
        ["b" "d"]
        ["c"]
      ];
    };
    ordered = {
      type = lib.types.listOf lib.types.str;
      apply = builtins.sort builtins.lessThan;
      expected = [ "a!+?" "b!+?" "c+?" "d?" ];
      definitions = [
                      ["c"]
        (lib.mkAfter  (lib.mkApply (appendToAll "?")))
                      (lib.mkApply (appendToAll "+"))
        (lib.mkBefore (lib.mkApply (appendToAll "!")))
        (lib.mkBefore ["a" "b"])
        (lib.mkAfter  ["d"])
      ];
    };
    no-merge-v2 = { # as of writing, does not use v2 merging
      type = lib.types.commas;
      expected = "([{b},c],d)";
      definitions = [
                      "c"
        (lib.mkAfter  (lib.mkApply (s: "(${s})")))
                      (lib.mkApply (s: "[${s}]"))
        (lib.mkBefore (lib.mkApply (s: "{${s}}")))
        (lib.mkBefore "b")
        (lib.mkAfter  "d")
      ];
    };
    delete-attr = {
      type = lib.types.attrsOf lib.types.anything;
      expected = { good-entry = true; };
      definitions = [
        { good-entry = true; must-be-gone = true; }
        { must-be-gone = lib.mkForce null; } # can't delete entry
        (lib.mkApply (a: builtins.removeAttrs a [ "must-be-gone" ]))
      ];
    };
    change-default = {
      type = lib.types.str;
      expected = "good";
      definitions = [ # Change a default without affecting its priority:
        (lib.mkOptionDefault "bad")
        (lib.mkOptionDefault (lib.mkApply (value: "good")))
        #(lib.mkOptionDefault "good") # Would not work: "The option `...' has conflicting definition values"
        #(lib.mkDefault "good") # Would not work: changes priority
      ];
    };
    change-default-override = {
      type = lib.types.str;
      expected = "custom";
      definitions = [ # A changed default can be overridden:
        (lib.mkOptionDefault "bad")
        (lib.mkOptionDefault (lib.mkApply (value: "good")))
        (lib.mkDefault "custom") # no conflict
      ];
    };
    fallback-default = {
      type = lib.types.listOf lib.types.str;
      apply = builtins.sort builtins.lessThan;
      expected = [ "good!" "more!" "yes!" ];
      definitions = [ # When no value is set on the level that mkApply is used on, use the next lower priority level as input:
        (lib.mkOptionDefault ["no"])
        (lib.mkApply (appendToAll "!"))
        (lib.mkIf true (lib.mkDefault ["yes"]))
        (lib.mkMerge [ (lib.mkDefault ["more"]) (lib.mkDefault ["good"]) ])
        (lib.mkIf false (lib.mkDefault ["never"]))
      ];
    };
    fallback-default-override = {
      type = lib.types.listOf lib.types.str;
      apply = builtins.sort builtins.lessThan;
      expected = [ "more!" "yes!" ];
      definitions = [ # When no value is set on the level that mkApply is used on, use the next lower priority level as input:
        (lib.mkOptionDefault ["no"])
        (["yes"])
        (lib.mkForce (lib.mkApply (appendToAll "!")))
        (["more"])
      ];
    };
    extend-script = {
      type = lib.types.path;
      expected = "/nix/store/wrapped";
      definitions = [ #
        "/nix/store/default"
        (lib.mkApply (prev: "/nix/store/wrapped"))
        #(lib.mkApply (prev: pkgs.writeShellScript "wrapped" ''
        #  echo preparing ; source ${prev} ; echo done
        #''))
      ];
    };
    remove-package = {
      type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
      apply = builtins.sort (a: b: throw "can't sort");
      # programs.foo.enable = true;
      # users.bar.packages = [ config.programs.foo.package ];
      # environment.systemPackages = lib.mkApply (lib.remove config.programs.foo.package);
      expected = [ { pname = "baz"; } ];
      definitions = let
        bar = { pname = "bar"; };
        baz = { pname = "baz"; };
      in [
        [bar] [baz]
        (lib.mkApply (lib.remove bar))
      ];
    };
  };

  importTest = name: args@{
    type, definitions,
    apply ? null,
    ok ? (value: value == expected),
    expected ? throw "missing default",
  }: {
    _file = "case '${name}' option";
    options.${name} = lib.mkOption ({ inherit type; } // lib.optionalAttrs (args?apply) { inherit apply; });
    options."${name}.ok" = lib.mkOption {
      type = lib.types.bool; readOnly = true;
      default = if ok config.${name} then true else lib.warn ''
        Expected "${name}"
        to be   ${lib.generators.toPretty { } expected},
        but got ${lib.generators.toPretty { } config.${name}}
      '' false;
    };
    imports = lib.imap1 (i: value: {
      _file = "case '${name}' definition ${toString i}";
      config.${name} = value;
    }) definitions;
  };

in {
  imports = builtins.attrValues (builtins.mapAttrs importTest tests);
  options.result = lib.mkOption {
    type = lib.types.bool; readOnly = true;
    default = builtins.all (name: config."${name}.ok") (builtins.attrNames tests);
  };
}
