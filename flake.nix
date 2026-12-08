{
  description = "Cadence music player";
  nixConfig = {
    extra-substituters = [ "https://scarlet-rust-toolchain.cachix.org" ];
    extra-trusted-public-keys = [ "scarlet-rust-toolchain.cachix.org-1:p+coBExi0nNTIvWF/oM9H9/1/GhwFtqGZ2Vs+4pYl6o=" ];
  };
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/3e41b24abd260e8f71dbe2f5737d24122f972158";
    # The Scarlet toolchain and its Cargo builder.
    scarlet-rust-toolchain.url = "github:petitstrawberry/scarlet-rust-nix/4fc8f51c28700bcdf99d3e6a9df8efe7345ccef7";
    # cargo-scarlet, which packages the executable as a Scarlet .app.
    scarlet-sdk = {
      url = "github:petitstrawberry/scarlet-sdk/0fa7ee192db1e40815cd1811b2d90aac6052fecb";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.scarlet-rust-toolchain.follows = "scarlet-rust-toolchain";
    };
  };
  outputs = { nixpkgs, scarlet-rust-toolchain, scarlet-sdk, ... }: let
    systems = [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];
    shell = system: let
    pkgs = import nixpkgs { inherit system; };
    rust = scarlet-rust-toolchain.packages.${system}.scarlet-rust-toolchain;
    runtime = with pkgs; lib.optionals stdenv.isLinux [ alsa-lib fontconfig freetype vulkan-loader mesa libxkbcommon wayland libGL libx11 libxcursor libxi libxrandr libxcb stdenv.cc.cc.lib ];
  in pkgs.mkShell {
      packages = [ rust pkgs.rustfmt pkgs.llvmPackages.llvm pkgs.python3 pkgs.pkg-config pkgs.fontconfig pkgs.dejavu_fonts  ] ++ pkgs.lib.optionals pkgs.stdenv.isLinux [ pkgs.xorg-server pkgs.xauth pkgs.vulkan-tools pkgs.xdotool pkgs.imagemagick pkgs.alsa-utils ] ++ runtime;
      LD_LIBRARY_PATH = "${pkgs.lib.makeLibraryPath runtime}";
      FONTCONFIG_FILE = pkgs.makeFontsConf { fontDirectories = [ pkgs.dejavu_fonts ]; };


      CARGO_NET_GIT_FETCH_WITH_CLI = "true";
      CARGO_BUILD_JOBS = "4";
      CARGO_PROFILE_DEV_DEBUG = "0";
      CARGO_PROFILE_TEST_DEBUG = "0";
      SSL_CERT_FILE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
      GIT_SSL_CAINFO = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
      shellHook = ''
        export PATH="${rust}/bin:${pkgs.rustfmt}/bin:$PATH"
        # Honor a host-provided certificate bundle (for example on managed networks).
        # TLS verification stays enabled for Nix, Cargo, and Git.
        export SSL_CERT_FILE="''${NIX_SSL_CERT_FILE:-$SSL_CERT_FILE}"
        export GIT_SSL_CAINFO="$SSL_CERT_FILE"
        export TMPDIR=/tmp/cadence-dev
        mkdir -p "$TMPDIR"
        export XDG_RUNTIME_DIR=/tmp/cadence-runtime
        mkdir -p "$XDG_RUNTIME_DIR"
        chmod 700 "$XDG_RUNTIME_DIR"
      '';
    };

    # Scarlet artifacts, for Scarlet images to compose:
    #
    #   scarlet-<arch>  what platforms/scarlet/bundle.toml stages:
    #                   applications/cadence.app
    scarlet = system: arch: let
      pkgs = import nixpkgs { inherit system; };
      lib = pkgs.lib;
      target = { aarch64 = "aarch64-unknown-scarlet"; riscv64 = "riscv64gc-unknown-scarlet"; }.${arch};
      src = lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions [ ./.cargo ./Cargo.toml ./Cargo.lock ./crates ./vendor ./platforms/scarlet ./scripts/audit-scarlet.py ];
      };
      # As scripts/verify-scarlet builds it: std rebuilt as PIC for the native PIE,
      # then the exact bytes audited.
      executable = scarlet-rust-toolchain.lib.buildRustPackage {
        inherit pkgs src target;
        name = "cadence-${arch}";
        cargoHash = "sha256-Xc/nuYP3IgNfE7OpDT7oX0eZDR8CBD/0ror/WYZntxw=";
        package = "cadence";
        bins = [ "cadence" ];
        # -Z flags after the subcommand replace the builder's -Z trim-paths.
        extraCargoArgs = [ "-Ztrim-paths" "-Zbuild-std=std,panic_abort" "-Zbuild-std-features=compiler-builtins-mem" ];
        postInstall = ''
          python3 ${src}/scripts/audit-scarlet.py $out/bin/cadence --arch ${arch}
        '';
      };
    in pkgs.runCommand "cadence-scarlet-${arch}" { nativeBuildInputs = [ scarlet-sdk.packages.${system}.cargo-scarlet ]; } ''
      # The recipe's metadata with the audited executable as its prebuilt build.
      mkdir recipe
      sed '/^\[build\]/,$d' ${src}/platforms/scarlet/app.toml > recipe/app.toml
      printf '[build]\nkind = "prebuilt"\nsource = "cadence"\n' >> recipe/app.toml
      cp ${executable}/bin/cadence recipe/cadence
      mkdir -p $out/applications
      cargo-scarlet app build --source recipe --target ${target} --release --output $out/applications/cadence.app
    '';
  in {
    devShells = nixpkgs.lib.genAttrs systems (system: { default = shell system; });
    packages = nixpkgs.lib.genAttrs systems (system: {
      scarlet-aarch64 = scarlet system "aarch64";
      scarlet-riscv64 = scarlet system "riscv64";
    });
  };
}
