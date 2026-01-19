{
  lib,
  config,
  dream2nix,
  ...
}: {
  imports = [
    dream2nix.modules.dream2nix.swift-package-resolved
  ];

  # Package name and version
  name = "my-swift-app";
  version = "1.0.0";

  # For local Swift projects in your flake, use the source directly:
  # swift-package-resolved.source = ./.;
  #
  # The module reads Package.resolved from the source directory
  # and automatically fetches all Swift dependencies.

  swift-package-resolved = {
    # Point to your Swift project source
    # This should contain Package.swift and Package.resolved
    source = ./.;

    # Build configuration: "debug" or "release" (default: "release")
    buildConfiguration = "release";

    # Optionally build only a specific product
    # product = "my-swift-app";

    # Additional swift build flags
    # buildFlags = ["--verbose"];
  };
}
