{
  config,
  lib,
  dream2nix,
  ...
}: let
  l = lib // builtins;
  cfg = config.swift-package-resolved;

  simpleTranslate2 = import ../../../lib/internal/simpleTranslate2.nix {inherit lib;};

  translate = import ./translate.nix {
    inherit lib simpleTranslate2;
  };

  # Generate the dream-lock from Package.resolved
  dreamLock = translate {
    inherit (cfg) source packageResolvedFile packageName packageVersion;
  };

  # Filter sources to only include git dependencies (not the root package)
  gitSources = l.filterAttrs (
    name: versions:
      l.any (sourceSpec: sourceSpec.type == "git") (l.attrValues versions)
  ) (dreamLock.sources or {});

  # Fetch each git dependency
  # Uses builtins.fetchGit which doesn't require pre-computed hashes
  # For reproducible builds, users should use the lock mechanism
  fetchGitDep = name: versions:
    l.mapAttrs (version: sourceSpec:
      builtins.fetchGit ({
          url = sourceSpec.url;
          submodules = false;
        }
        // (
          # If we have a semver version, use it as a tag ref for better compatibility
          # Otherwise fall back to allRefs for branch/commit-based versions
          if l.match "[0-9]+\\.[0-9]+.*" version != null
          then {ref = "refs/tags/${version}";}
          else {
            rev = sourceSpec.rev;
            allRefs = true;
          }
        )))
    versions;

  # Build vendored deps map: { identity = fetchedSource; }
  vendoredDeps = l.mapAttrs (name: versions:
    # Take the first (usually only) version
      l.head (l.attrValues (fetchGitDep name versions)))
  gitSources;

  # Generate the script to set up .build/checkouts
  setupCheckoutsScript = l.concatStringsSep "\n" (
    l.mapAttrsToList (identity: src: ''
      echo "Linking dependency: ${identity}"
      ln -sfn ${src} .build/checkouts/${identity}
    '')
    vendoredDeps
  );

  # Build flags
  productFlag =
    if cfg.product != null
    then ["--product" cfg.product]
    else [];

  allBuildFlags =
    ["-c" cfg.buildConfiguration "--skip-update"]
    ++ productFlag
    ++ cfg.buildFlags;

  buildFlagsStr = l.concatStringsSep " " allBuildFlags;
in {
  imports = [
    ./interface.nix
    dream2nix.modules.dream2nix.mkDerivation
    dream2nix.modules.dream2nix.core
  ];

  # Expose internal state
  swift-package-resolved = {
    inherit dreamLock vendoredDeps;
  };

  # Dependencies from nixpkgs
  deps = {nixpkgs, ...}:
    l.mapAttrs (_: l.mkOverride 997) {
      inherit
        (nixpkgs)
        swift
        swiftpm
        stdenv
        ;
      inherit
        (nixpkgs.darwin.apple_sdk.frameworks)
        Foundation
        Security
        ;
    };

  # Configure mkDerivation
  mkDerivation = {
    src = l.mkDefault cfg.source;

    nativeBuildInputs = [
      config.deps.swift
      config.deps.swiftpm
    ];

    # Darwin typically needs Foundation and Security frameworks
    buildInputs = l.optionals config.deps.stdenv.isDarwin [
      config.deps.Foundation
      config.deps.Security
    ];

    # Set up vendored dependencies before build
    configurePhase = ''
      runHook preConfigure

      # Create the checkouts directory for vendored dependencies
      mkdir -p .build/checkouts

      ${setupCheckoutsScript}

      # Create workspace-state.json to tell SwiftPM about resolved packages
      # This prevents SwiftPM from trying to resolve/fetch packages
      mkdir -p .build
      cat > .build/workspace-state.json << 'WORKSPACE_EOF'
      {
        "version": 6,
        "object": {
          "dependencies": []
        }
      }
      WORKSPACE_EOF

      runHook postConfigure
    '';

    buildPhase = ''
      runHook preBuild

      echo "Building Swift package with: swift build ${buildFlagsStr}"
      swift build ${buildFlagsStr}

      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall

      # Install executables
      if [ -d ".build/${cfg.buildConfiguration}" ]; then
        mkdir -p $out/bin
        find .build/${cfg.buildConfiguration} -maxdepth 1 -type f -executable -exec cp {} $out/bin/ \;
      fi

      # Install libraries if present
      if [ -d ".build/${cfg.buildConfiguration}" ]; then
        for lib in .build/${cfg.buildConfiguration}/*.{a,dylib,so} 2>/dev/null; do
          if [ -f "$lib" ]; then
            mkdir -p $out/lib
            cp "$lib" $out/lib/
          fi
        done
      fi

      # Install Swift module interfaces if present
      for swiftmodule in .build/${cfg.buildConfiguration}/*.swiftmodule 2>/dev/null; do
        if [ -d "$swiftmodule" ]; then
          mkdir -p $out/lib/swift
          cp -r "$swiftmodule" $out/lib/swift/
        fi
      done

      runHook postInstall
    '';
  };
}
