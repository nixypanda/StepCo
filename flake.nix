{
  description = "StepCo — Step Tracker";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs =
    {
      nixpkgs,
      flake-utils,
      ...
    }:
    # StepCo only builds with Xcode, so there is nothing to offer other systems.
    flake-utils.lib.eachSystem [ "aarch64-darwin" ] (
      system:
      let
        pkgs = import nixpkgs { inherit system; };
      in
      {
        # NoCC: the default shell's Apple SDK sets SDKROOT/DEVELOPER_DIR and
        # shadows xcrun, which breaks the justfile's direct xcodebuild calls.
        devShells.default = pkgs.mkShellNoCC {
          packages = with pkgs; [
            just
            swift-format
            xcbeautify
            xcodegen
          ];

          shellHook = ''
            echo "StepCo dev shell"
            echo ""
            echo "  Commands:"
            echo "    just generate          — regenerate StepCo.xcodeproj"
            echo "    just dev-frontend-ios  — run the iOS app"
            echo "    just dev-watch         — run the watch app"
            echo "    just test              — check design tokens, run unit tests and build all targets"
          '';
        };
      }
    );
}
