{
  config,
  lib,
  dream2nix,
  ...
}: let
  l = lib // builtins;
  cfg = config.swift-package-resolved;

  writers = import ../../../pkgs/writers {
    inherit lib;
    inherit
      (config.deps)
      bash
      coreutils
      gawk
      path
      writeScript
      writeScriptBin
      ;
  };

  simpleTranslate2 = import ../../../lib/internal/simpleTranslate2.nix {inherit lib;};

  translate = import ./translate.nix {
    inherit lib simpleTranslate2;
  };

  # Generate the dream-lock from Package.resolved
  dreamLock = translate {
    inherit (cfg) source packageResolvedFile packageName packageVersion;
  };

  # Get locked sources from the lock file (contains pre-computed hashes)
  lockedSources = config.lock.content.swiftSources.dependencies or {};

  # Filter sources to only include git dependencies (not the root package)
  gitSources = l.filterAttrs (
    name: versions:
      l.any (sourceSpec: sourceSpec.type == "git") (l.attrValues versions)
  ) (dreamLock.sources or {});

  # Fetch each git dependency using pre-computed hashes from the lock file
  # This makes evaluation pure (no --impure needed)
  fetchGitDep = name: versions:
    l.mapAttrs (version: sourceSpec: let
      locked =
        lockedSources.${
          name
        } or (throw ''
          Dependency '${name}' not found in lock file.
          Run: nix run .#<package>.lock
        '');
    in
      config.deps.fetchgit {
        url = sourceSpec.url;
        rev = sourceSpec.rev;
        hash = locked.hash;
        fetchSubmodules = false;
      })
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

  # Lock file field - runs fetchSwiftSourcesScript to prefetch all dependencies
  lock.fields.swiftSources = {
    script = config.deps.fetchSwiftSourcesScript;
  };

  # Invalidate the lock file when Package.resolved changes
  lock.invalidationData = {
    swift = {
      packageResolvedHash = l.hashString "sha256" (l.readFile (
        if cfg.packageResolvedFile != null
        then cfg.packageResolvedFile
        else cfg.source + "/Package.resolved"
      ));
    };
  };

  # Dependencies from nixpkgs
  deps = {nixpkgs, ...}:
    l.mapAttrs (_: l.mkOverride 997) {
      inherit
        (nixpkgs)
        bash
        coreutils
        fetchgit
        gawk
        gitMinimal
        nix-prefetch-git
        path
        python3
        stdenv
        swift
        swiftpm
        writeScript
        writeScriptBin
        ;
      inherit
        (nixpkgs.darwin.apple_sdk.frameworks)
        Foundation
        Security
        ;
      # Script to prefetch Swift dependencies and compute hashes
      fetchSwiftSourcesScript = import ./fetchSwiftSources.nix {
        inherit lib;
        inherit (cfg) source packageResolvedFile;
        inherit (config.paths) findRoot;
        inherit (config.deps) python3 nix-prefetch-git gitMinimal coreutils;
        inherit (writers) writePureShellScript;
      };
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
