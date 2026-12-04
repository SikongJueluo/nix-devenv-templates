# Shared Python devenv module for NixOS hosts and glibc GPU containers.
# Manages Python/uv/venv defaults, .venv symlinking, and guarded LD_LIBRARY_PATH / EGL setup.
{
  pkgs,
  lib,
  config,
  ...
}:
let
  cfg = config.tpl.python;

  baseContainerLibs = with pkgs; [
    glib
    xorg.libxcb
  ];

  baseRuntimeLibs = with pkgs; [
    stdenv.cc.cc.lib
    zlib
  ];

  glLibs =
    (with pkgs; [
      libGL
      libGLU
      libGLX
      libglvnd
      libdrm
      mesa
      egl-wayland
      wayland
      libxkbcommon
    ])
    ++ (with pkgs.xorg; [
      libX11
      libXext
      libXrandr
      libXi
      libXcursor
      libXinerama
      libXrender
      libXfixes
      libXdamage
      libXcomposite
      libXScrnSaver
      libxshmfence
      libXtst
      libxcb
    ]);

  containerLibs = baseContainerLibs ++ cfg.extraContainerLibs;
  runtimeLibs =
    baseRuntimeLibs
    ++ containerLibs
    ++ lib.optionals cfg.gl.enable glLibs
    ++ cfg.extraRuntimeLibs;
in
{
  options.tpl.python = {
    linkVenv.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Symlink .venv to .devenv/state/venv on shell entry.";
    };

    nvidia.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Bridge host NVIDIA driver libraries and EGL vendor ICDs inside glibc containers.";
    };

    gl.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Add Mesa/OpenGL/EGL/X11/Wayland runtime libraries and an isolated Mesa EGL vendor JSON.";
    };

    extraRuntimeLibs = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      default = [ ];
      description = "Extra packages added to LD_LIBRARY_PATH on NixOS hosts.";
    };

    extraContainerLibs = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      default = [ ];
      description = "Extra dlopen-safe packages added to LD_LIBRARY_PATH on both NixOS hosts and glibc containers.";
    };
  };

  config = {
    languages.python = {
      enable = lib.mkDefault true;
      uv.enable = lib.mkDefault true;
      venv.enable = lib.mkDefault true;
    };

    scripts = lib.mkIf cfg.linkVenv.enable {
      linkVenv.exec = ''
        if [ -L ".venv" ] || [ ! -e ".venv" ]; then
          rm -f ".venv"
          ln -s ".devenv/state/venv" ".venv"
        else
          echo "Warning: .venv exists and is not a symlink. Not replacing it." >&2
        fi
      '';
    };

    enterShell = ''
      unset PYTHONPATH
      export MPLCONFIGDIR="$DEVENV_STATE/matplotlib"

      if [ ! -e /lib/x86_64-linux-gnu/libc.so.6 ] && [ ! -e /usr/lib/x86_64-linux-gnu/libc.so.6 ]; then
        export LD_LIBRARY_PATH="${lib.makeLibraryPath runtimeLibs}"
      else
        export LD_LIBRARY_PATH="${lib.makeLibraryPath containerLibs}"
        ${lib.optionalString cfg.nvidia.enable ''
          NVDIR="$DEVENV_STATE/nvidia-libs"
          if [ -e /usr/lib/x86_64-linux-gnu/libcuda.so.1 ]; then
            mkdir -p "$NVDIR"
            ln -sf /usr/lib/x86_64-linux-gnu/libcuda.so.1 "$NVDIR/"
            for f in /usr/lib/x86_64-linux-gnu/libnvidia-*.so.* \
                     /usr/lib/x86_64-linux-gnu/libEGL_nvidia.so* \
                     /usr/lib/x86_64-linux-gnu/libGLX_nvidia.so*; do
              [ -e "$f" ] && ln -sf "$f" "$NVDIR/"
            done
            export LD_LIBRARY_PATH="$LD_LIBRARY_PATH:$NVDIR"
          fi
        ''}
      fi

      ${lib.optionalString cfg.gl.enable ''
        VENDOR_DIR="$DEVENV_STATE/glvnd/egl_vendor.d"
        mkdir -p "$VENDOR_DIR"
        cat > "$VENDOR_DIR/50_mesa.json" <<VENDOR_JSON
        {
          "file_format_version": "1.0.0",
          "ICD": {
            "library_path": "${pkgs.mesa}/lib/libEGL_mesa.so"
          }
        }
        VENDOR_JSON
        export __EGL_VENDOR_LIBRARY_DIRS="$VENDOR_DIR"
      ''}
      ${lib.optionalString cfg.nvidia.enable ''
        if [ -d /usr/share/glvnd/egl_vendor.d ]; then
          export __EGL_VENDOR_LIBRARY_DIRS="/usr/share/glvnd/egl_vendor.d''${__EGL_VENDOR_LIBRARY_DIRS:+:$__EGL_VENDOR_LIBRARY_DIRS}"
        fi
      ''}
      ${lib.optionalString cfg.linkVenv.enable "linkVenv"}
    '';
  };
}
