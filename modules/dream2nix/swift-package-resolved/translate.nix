{
  lib,
  simpleTranslate2,
  ...
}: let
  l = lib // builtins;

  translate = {
    source,
    packageResolvedFile,
    packageName,
    packageVersion,
    ...
  }: let
    # Read and parse Package.resolved
    resolvedPath =
      if packageResolvedFile != null
      then packageResolvedFile
      else source + "/Package.resolved";

    resolved = l.fromJSON (l.readFile resolvedPath);

    # Support both v1 and v2 Package.resolved formats
    # v1: { "object": { "pins": [...] }, "version": 1 }
    # v2: { "pins": [...], "version": 2 }
    pins =
      if resolved.version or 2 == 1
      then resolved.object.pins or []
      else resolved.pins or [];

    # Extract version from state - prefer version, then branch, then revision
    extractVersion = pin:
      pin.state.version
        or pin.state.branch
        or (l.substring 0 12 pin.state.revision);

    # Build source spec based on dependency kind
    buildSourceSpec = pin:
      if pin.kind == "remoteSourceControl"
      then {
        type = "git";
        url = pin.location;
        rev = pin.state.revision;
      }
      else if pin.kind == "localSourceControl"
      then {
        type = "path";
        path = pin.location;
        rootName = packageName;
        rootVersion = packageVersion;
      }
      else if pin.kind == "registry"
      then throw "Swift package registry dependencies are not yet supported: ${pin.identity}"
      else throw "Unknown Swift dependency kind: ${pin.kind} for ${pin.identity}";

    # Create dependency references for all pins
    # This connects the root package to all its dependencies
    pinDependencies =
      l.map (pin: {
        name = pin.identity;
        version = extractVersion pin;
      })
      pins;
  in
    simpleTranslate2 ({...}: {
      translatorName = "swift-package-resolved";

      # Relative path within source tree (root)
      location = "";

      # Subsystem name
      subsystemName = "swift";

      # Subsystem-specific attributes
      subsystemAttrs = {};

      # The main/default package
      defaultPackage = packageName;

      # Exported packages (just the root package for Swift)
      exportedPackages = {
        ${packageName} = packageVersion;
      };

      # Raw objects from Package.resolved pins
      serializedRawObjects = pins;

      # Add the root package as an extra object that depends on all pins
      # This ensures all dependencies are included in the dependency closure
      extraObjects = [
        {
          name = packageName;
          version = packageVersion;
          dependencies = pinDependencies;
          # Root package source is the project source (path type)
          sourceSpec = {
            type = "path";
            path = "";
            rootName = null;
            rootVersion = null;
          };
        }
      ];

      # Extractors to convert raw pin objects to dream-lock format
      extractors = {
        # Package identity (lowercase name)
        name = rawObj: finalObj: rawObj.identity;

        # Version from state
        version = rawObj: finalObj: extractVersion rawObj;

        # Source specification for fetching
        sourceSpec = rawObj: finalObj: buildSourceSpec rawObj;

        # Dependencies - Package.resolved flattens all deps at top level
        # so we don't have transitive dependency info
        dependencies = rawObj: finalObj: [];
      };
    });
in
  translate
