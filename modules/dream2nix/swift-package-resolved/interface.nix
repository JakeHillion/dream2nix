{
  config,
  lib,
  ...
}: let
  l = lib // builtins;
  t = l.types;
in {
  options.swift-package-resolved = l.mapAttrs (_: l.mkOption) {
    source = {
      type = t.either t.path t.package;
      description = "Source containing Package.swift and Package.resolved";
      default = config.mkDerivation.src;
      defaultText = "config.mkDerivation.src";
    };

    packageResolvedFile = {
      type = t.nullOr t.path;
      description = "Path to Package.resolved file. Defaults to source + /Package.resolved";
      default = null;
    };

    packageName = {
      type = t.nullOr t.str;
      description = "Name of the Swift package (used as default package in dream-lock)";
      default = config.name;
      defaultText = "config.name";
    };

    packageVersion = {
      type = t.nullOr t.str;
      description = "Version of the Swift package";
      default = config.version;
      defaultText = "config.version";
    };

    buildConfiguration = {
      type = t.enum ["debug" "release"];
      description = "Swift build configuration";
      default = "release";
    };

    buildFlags = {
      type = t.listOf t.str;
      description = "Additional flags to pass to swift build";
      default = [];
    };

    product = {
      type = t.nullOr t.str;
      description = "Specific product to build. If null, builds all products.";
      default = null;
    };

    dreamLock = {
      type = t.attrs;
      internal = true;
      description = "The generated dream-lock from Package.resolved";
    };

    vendoredDeps = {
      type = t.attrsOf t.package;
      internal = true;
      description = "Fetched dependencies keyed by identity";
    };
  };
}
