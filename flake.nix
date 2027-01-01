# The environment of every tool, test and export: Godot, its export templates, ref/'s Python, software
# Vulkan and EGL, xvfb and Monado. Apart from it, as a package: Mesa's Turnip with its noop drm-shim,
# which takes minutes to make and only tools/adreno_stats.sh needs.
# The PC, CI and a cloud session all take it from here, so what passes on one passes on the others.
# The tools enter it by themselves (tools/repo.sh); by hand: direnv (.envrc) or nix develop -c COMMAND.
# It holds also on a PC that runs SteamVR and has GPUs: in this shell Godot finds Monado as its
# OpenXR runtime (not running unless tools/test_openxr.sh starts it), Vulkan uses lavapipe with
# implicit layers (including Steam's overlay) disabled, EGL uses software Mesa. Only the
# tests' --radv takes a video card (tools/env.sh). The headset app runs from Steam.
{
  # Not from GitHub, whose archives of other people's repositories a cloud session can't download.
  inputs.nixpkgs.url = "https://channels.nixos.org/nixos-unstable/nixexprs.tar.xz";

  outputs =
    { self, nixpkgs }:
    let
      lib = nixpkgs.lib;
      # Godot's own builds, like the export templates, which make the game: a new version is here on its
      # release day, and nixpkgs' editor brings 0.9 GB more of libraries for CI to unpack.
      V = "4.7.2";
      release =
        file:
        "https://github.com/godotengine/godot/releases/download/${V}-stable/Godot_v${V}-stable_${file}";
      editors = {
        x86_64-linux = {
          url = release "linux.x86_64.zip";
          hash = "sha256-yt0yBOcoo10/E623/Q15AmNrefa5XEDCZetztsNTKeQ=";
        };
        aarch64-linux = {
          url = release "linux.arm64.zip";
          hash = "sha256-XdDYZAXPforfeftjd7OLpoKihGyzeP/lNk84wBrSm50=";
        };
      };
      # The headset's driver, as it calls itself. tools/frame.sh put and run compare it with the headset's
      # and say when SteamOS has brought another (they read this line as text). Then both of these are due,
      # and the source's hash.
      FRAME_DRIVER = "Mesa 27.0.0-devel (git-4e819fcaa2)";
      # It is Valve's own build, of a commit they don't publish. MESA_COMMIT is where theirs left Mesa's
      # repository: it has the Vulkan version and the texts of the headset's library, and none that came
      # later. That library itself, run on a PC, makes the same instructions of every program in the
      # report as this commit does. How to find the next one and check it: issue #290.
      MESA_COMMIT = "f11a048b36244143d39ac380e2c02799b34e3cfa";
      forSystems = f: lib.genAttrs (lib.attrNames editors) (s: f nixpkgs.legacyPackages.${s});
      packages = pkgs: {
        godot = pkgs.stdenvNoCC.mkDerivation {
          pname = "godot";
          version = V;
          src = pkgs.fetchurl editors.${pkgs.stdenv.hostPlatform.system};
          nativeBuildInputs = with pkgs; [
            makeWrapper
            patchelf
            unzip
          ];
          dontUnpack = true;
          installPhase = ''
            mkdir -p $out/bin
            unzip -p $src > $out/bin/godot
            chmod +x $out/bin/godot
            patchelf --set-interpreter ${pkgs.stdenv.cc.bintools.dynamicLinker} --set-rpath ${lib.makeLibraryPath (libraries pkgs)} $out/bin/godot
            # Every Godot 4.7 keeps the editor's help in one file of the user's cache. Over a file from
            # another build it crashes at the end of an import, each time, so this one has a cache of its own.
            wrapProgram $out/bin/godot \
              --run 'export XDG_CACHE_HOME="''${XDG_CACHE_HOME:-$HOME/.cache}/godot-${V}-official"'
          '';
          # It opens its libraries as it runs: to the usual fixup they look unused.
          dontPatchELF = true;
          dontStrip = true;
        };
        # An exported build is for ordinary systems, with their loader and libraries at their usual places:
        # ordinary-linux COMMAND runs it in such a one, made of the same libraries as here.
        ordinary = pkgs.buildFHSEnv {
          name = "ordinary-linux";
          targetPkgs = libraries;
          runScript = "";
        };
        # what the export presets take: the Frame's and the PC's, of the release's file for every platform
        templates =
          pkgs.runCommand "godot-export-templates-${V}"
            {
              nativeBuildInputs = [ pkgs.unzip ];
              src = pkgs.fetchurl {
                url = release "export_templates.tpz";
                hash = "sha256-8phJC41E2TS+QlpaZaUb8V9CJCiyKaBqbhHZ/+okgBE=";
              };
            }
            ''
              mkdir -p $out/${V}.stable
              unzip -jq $src 'templates/linux_*.arm64' 'templates/linux_*.x86_64' templates/version.txt -d $out/${V}.stable
            '';
        # Only its simulated headset is used here. Without the libraries for real cameras and trackers
        # the whole environment is 1.4 GB smaller, and every CI job unpacks it.
        monado = (pkgs.monado.override {
          bluez = null;
          gst_all_1 = {
            gst-plugins-base = null;
            gstreamer = null;
          };
          librealsense = null;
          libsurvive = null;
          libuvc = null;
          libv4l = null;
          onnxruntime = null;
          opencv4 = null;
          openvr = null;
          SDL2 = null;
        }).overrideAttrs (old: {
          # Every server gave the memory it shares with an app the same name. Two whose apps came at once
          # (SHARES=2 tools/test_openxr.sh) could get one memory between them, and one then took a frame of
          # the other's app for its own and held its app's next ones back for minutes (issue #341).
          patches = (old.patches or [ ]) ++ [ ./tools/monado_shm.patch ];
        });
        # clang: C leaves open which argument of a call is worked out first. In Mesa these calls add a
        # shader's instructions, and gcc on x86_64 goes the other way round than on arm64, as the headset's
        # driver was built: a third of the programs came out different. clang goes the headset's way on both.
        turnip = pkgs.clangStdenv.mkDerivation {
          pname = "mesa-turnip-drm-shim";
          version = lib.substring 0 10 MESA_COMMIT;
          src = pkgs.fetchzip {
            urls = [
              "https://gitlab.freedesktop.org/api/v4/projects/mesa%2Fmesa/repository/archive.tar.gz?sha=${MESA_COMMIT}"
              # its mirror, where a cloud session's network lets only the known hosts through
              "https://gitlab.com/api/v4/projects/freedesktop-sdk%2Fmirrors%2Ffreedesktop%2Fmesa%2Fmesa/repository/archive.tar.gz?sha=${MESA_COMMIT}"
            ];
            extension = "tar.gz";
            hash = "sha256-14lPzin09nyuBK+2VsIAt6FTBg6ecdlJFe6SQXwmm3Y=";
          };
          patches = [ ./tools/ir3_wrong_index.patch ]; # it only adds a message
          MESA_GIT_SHA1_OVERRIDE = MESA_COMMIT;
          nativeBuildInputs = with pkgs; [
            meson
            ninja
            pkg-config
            flex
            bison
            glslang
            (python3.withPackages (p: [
              p.mako
              p.pyyaml
              p.pycparser
              p.packaging
            ]))
          ];
          buildInputs = with pkgs; [
            libdrm
            expat
            zlib
            zstd
            elfutils
            libx11
            libxext
            libxfixes
            libxcb
            libxshmfence
            libxxf86vm
            libxrandr
            xorgproto
          ];
          mesonBuildType = "release";
          mesonAutoFeatures = "auto"; # meson's own default (nixpkgs': enabled)
          postPatch = "patchShebangs ."; # its generators start with #!/usr/bin/env python3
          mesonFlags = [
            "-Dgallium-drivers="
            "-Dvulkan-drivers=freedreno"
            "-Dfreedreno-kmds=msm"
            "-Dtools=drm-shim"
            "-Dplatforms=x11"
            "-Dglx=disabled"
            "-Degl=disabled"
            "-Dgbm=disabled"
            "-Dopengl=false"
            "-Dgles1=disabled"
            "-Dgles2=disabled"
            "-Dllvm=disabled"
            "-Dvalgrind=disabled"
            "-Dlibunwind=disabled"
            "-Dvideo-codecs="
          ];
        };
      };
      # gh, but on a machine with the bots' keys it only reads unless tools/bot.sh gave it a token: its
      # own login there is the owner's, and an agent that forgot the bots would write in their name.
      # auth: the owner's login itself, which tells nobody anything on GitHub.
      readingGh =
        pkgs:
        pkgs.writeShellScriptBin "gh" ''
          if [ -n "''${GH_TOKEN:-}''${GITHUB_TOKEN:-}" ] || [ "''${1:-}" = auth ] \
            || [ ! -r "''${XDG_CONFIG_HOME:-$HOME/.config}/wormhole-vr/bots/author/key.pem" ]; then
            exec ${pkgs.gh}/bin/gh "$@"
          fi
          exec ${pkgs.bash}/bin/bash ${./tools/bot.sh} read ${pkgs.gh}/bin/gh "$@"
        '';
      # what Godot opens as it runs: a window, Vulkan, OpenGL, fonts
      libraries =
        pkgs: with pkgs; [
          stdenv.cc.libc
          fontconfig
          libGL
          libx11
          libxcursor
          libxext
          libxi
          libxinerama
          libxkbcommon
          libxrandr
          libxrender
          vulkan-loader
        ];
    in
    {
      packages = forSystems packages;

      devShells = forSystems (
        pkgs:
        let
          p = packages pkgs;
          cpu = pkgs.stdenv.hostPlatform.parsed.cpu.name;
          icds = "${pkgs.mesa}/share/vulkan/icd.d";
        in
        {
          default = pkgs.mkShellNoCC {
            packages = with pkgs; [
              p.godot
              p.ordinary
              (python3.withPackages (ps: [
                ps.numpy
                ps.scipy
                ps.pillow
                ps.moderngl
              ]))
              xvfb
              xvfb-run
              vulkan-tools
              p.monado
              gitMinimal
              (readingGh pkgs)
              openssl
              procps
              util-linux
              unzip
            ];
            # tools/repo.sh, ref/in_flake.py: the tools are in it
            WORMHOLE_SHELL = "nix";
            # tools/export.sh: the export templates, which Godot takes from its user data
            GODOT_TEMPLATES = "${p.templates}";
            VK_ICD_FILENAMES = "${icds}/lvp_icd.${cpu}.json";
            RADV_ICD = "${icds}/radeon_icd.${cpu}.json";
            VK_LOADER_LAYERS_DISABLE = "~implicit~";
            XR_RUNTIME_JSON = "${p.monado}/share/openxr/1/openxr_monado.json";
            __EGL_VENDOR_LIBRARY_FILENAMES = "${pkgs.mesa}/share/glvnd/egl_vendor.d/50_mesa.json";
            LIBGL_ALWAYS_SOFTWARE = "1";
            # llvmpipe and lavapipe of Mesa 26.3.0 without LLVM's optimiser. On processors with AVX-512 it makes wrong code of
            # some of our shaders: loops that never end, meshes torn apart. The checks take as long without it.
            GALLIVM_PERF = "nopt";
            # what the system or Steam sets that would pick other drivers, layers or a runtime than
            # these. VK_DRIVER_FILES would override VK_ICD_FILENAMES here and in tools/adreno_stats.sh.
            # Every entry also leaves two empty folders in the caller's TMPDIR, which Nix never deletes, and
            # points TMPDIR at one of them: delete both and point it back.
            shellHook = ''
              export TMPDIR="''${NIX_BUILD_TOP%/*}"
              rmdir "$NIX_BUILD_TOP" "$TMPDIR/nix-develop-$$-"* 2>/dev/null || true
              unset NIX_BUILD_TOP TMP TEMP TEMPDIR
              unset VK_DRIVER_FILES VK_ADD_DRIVER_FILES VK_LOADER_DRIVERS_SELECT VK_LOADER_DRIVERS_DISABLE \
                VK_LAYER_PATH VK_ADD_LAYER_PATH VK_INSTANCE_LAYERS VK_LOADER_LAYERS_ENABLE XR_API_LAYER_PATH DRI_PRIME
            '';
          };
        }
      );
    };
}
