# Prefetch Swift package dependencies and compute their hashes.
# This script reads Package.resolved, runs nix-prefetch-git for each
# git dependency, and outputs a JSON file with all the hashes.
{
  lib,
  source,
  packageResolvedFile,
  findRoot,
  python3,
  nix-prefetch-git,
  gitMinimal,
  coreutils,
  writePureShellScript,
}: let
  # Resolve the Package.resolved file path
  resolvedFile =
    if packageResolvedFile != null
    then packageResolvedFile
    else source + "/Package.resolved";

  path = [coreutils gitMinimal nix-prefetch-git python3];

  script = writePureShellScript path ''
        ${python3}/bin/python3 << 'PYTHON_SCRIPT'
    import json
    import subprocess
    import sys
    import os

    def nix_prefetch_git(url, rev):
        """Run nix-prefetch-git and return the hash."""
        try:
            result = subprocess.run(
                ["nix-prefetch-git", "--url", url, "--rev", rev, "--quiet"],
                capture_output=True,
                text=True,
                check=True,
            )
            data = json.loads(result.stdout)
            # nix-prefetch-git returns sha256 in base32, convert to SRI format
            return "sha256-" + data.get("hash", data.get("sha256", ""))
        except subprocess.CalledProcessError as e:
            print(f"Error prefetching {url} at {rev}: {e.stderr}", file=sys.stderr)
            raise

    def parse_package_resolved(path):
        """Parse Package.resolved and return list of git dependencies."""
        with open(path) as f:
            resolved = json.load(f)

        # Support both v1 and v2 Package.resolved formats
        # v1: { "object": { "pins": [...] }, "version": 1 }
        # v2/v3: { "pins": [...], "version": 2 or 3 }
        version = resolved.get("version", 2)
        if version == 1:
            pins = resolved.get("object", {}).get("pins", [])
        else:
            pins = resolved.get("pins", [])

        dependencies = []
        for pin in pins:
            # v1 uses "package" for identity, v2/v3 uses "identity"
            identity = pin.get("identity") or pin.get("package")

            # v1 uses "repositoryURL", v2/v3 uses "location"
            url = pin.get("location") or pin.get("repositoryURL")

            # Get the revision from state
            state = pin.get("state", {})
            rev = state.get("revision")

            # Get kind (v2+) or assume remoteSourceControl for v1
            kind = pin.get("kind", "remoteSourceControl")

            # Only process remote git sources
            if kind == "remoteSourceControl" and url and rev:
                dependencies.append({
                    "identity": identity,
                    "url": url,
                    "rev": rev,
                    "version": state.get("version") or state.get("branch") or rev[:12],
                })
            elif kind == "localSourceControl":
                print(f"Skipping local dependency: {identity}", file=sys.stderr)
            elif kind == "registry":
                print(f"Warning: Registry dependencies not yet supported: {identity}", file=sys.stderr)

        return dependencies

    def main():
        resolved_path = "${resolvedFile}"
        out_path = os.environ.get("out")

        if not out_path:
            print("Error: $out environment variable not set", file=sys.stderr)
            sys.exit(1)

        print(f"Reading Package.resolved from: {resolved_path}", file=sys.stderr)
        dependencies = parse_package_resolved(resolved_path)

        print(f"Found {len(dependencies)} git dependencies to prefetch", file=sys.stderr)

        result = {"dependencies": {}}

        for dep in dependencies:
            identity = dep["identity"]
            url = dep["url"]
            rev = dep["rev"]

            print(f"Prefetching {identity} from {url} at {rev}...", file=sys.stderr)

            try:
                hash_value = nix_prefetch_git(url, rev)
                result["dependencies"][identity] = {
                    "url": url,
                    "rev": rev,
                    "version": dep["version"],
                    "hash": hash_value,
                }
                print(f"  -> {hash_value}", file=sys.stderr)
            except Exception as e:
                print(f"Failed to prefetch {identity}: {e}", file=sys.stderr)
                sys.exit(1)

        with open(out_path, "w") as f:
            json.dump(result, f, indent=2)

        print(f"Wrote lock data to {out_path}", file=sys.stderr)

    if __name__ == "__main__":
        main()
    PYTHON_SCRIPT
  '';
in
  script
