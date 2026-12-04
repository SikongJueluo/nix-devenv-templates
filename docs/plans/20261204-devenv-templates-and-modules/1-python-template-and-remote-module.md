# Loop contract: Python 模板与远程共享模块最小闭环

## Final goal
将本仓库建成个人统一的 `devenv`/Nix 开发环境母库，支持一条命令初始化任意技术栈的极简项目骨架，并通过远程共享模块让已建项目一条命令同步通用环境更新。

## Starting point
- 本机环境为 `nix 2.35.6`、`devenv 2.4.0`、`direnv 2.38.2`；`cachix/devenv` 最新正式发布版为 `v2.4.0`，远程 `devenv.yaml` 递归组合为尚未发布的 `2.4.1` 能力。
- 仓库使用 Jujutsu (`.jj/`) + Git，根目录已有本仓库自用的开发环境（`devenv.nix`、`devenv.yaml`、`.envrc`、`.gitignore`、`LICENSE`），需完整保留。
- 本机 git `origin` URL 当前拼写为 `git@github.com:SikongJueluo/nix-devenv-templete.git`，实际目标仓库地址为 `https://github.com/SikongJueluo/nix-devenv-templates`。
- 参考基准为本地项目 `Mini-Nav` 与 `ya-vla`，两者均为在 NixOS 宿主机与 Linux/Docker NVIDIA GPU 容器双端开发的 Python/ML/仿真项目。

## Minimum closed loop
- Endpoint:
  - 仓库根目录提供 `flake.nix`，暴露 `templates.python`（同时设为 `templates.default`）；
  - 提供共享模块 `modules/python/devenv.nix` 与极简模板骨架 `templates/python/{.envrc,.gitignore,devenv.yaml,devenv.nix}`；
  - 修正本机 git `origin` remote 为 `nix-devenv-templates`；
  - 跑通「`nix flake init` 初始化 → `devenv 2.4.0` 默认与扩展模式入壳 → 修改模块后 `devenv update dev-templates` 同步更新」完整闭环。
- Boundary:
  - 排除纯 Nix Flake / `flake-parts`（`lib.mkDevShell`）；
  - 排除 Python 以外的其他语言模板（Rust/Node 等留待后续闭环）；
  - 排除宿主机 `nix.registry` 别名配置；
  - 不修改或删除根目录现有的本仓库自用开发环境（`devenv.nix`、`devenv.yaml`、`.envrc`）；
  - 不将 `Mini-Nav`/`ya-vla` 专属依赖（如 `mujoco`、`verilator`、`yosys`、`act`、`ROCm` 环境变量、`podman` `DOCKER_HOST`）混入共享模块。

## Interface and decisions
- **远程模块边界（兼容 `devenv 2.4.0`）**：远程模块只放 `.nix`（`modules/python/devenv.nix`），模板自带最小 `devenv.yaml`（声明 `nixpkgs`、`nixpkgs-python` 与本仓库 `dev-templates`），不依赖未发布的 `2.4.1` 远程 `devenv.yaml` 递归合并。
- **仓库地址与可见性**：公开仓库 `github:SikongJueluo/nix-devenv-templates`；模板中以 `flake: false` 引入。
- **仓库目录结构**：
  ```text
  nix-devenv-templates/
  ├── flake.nix
  ├── modules/
  │   └── python/
  │       └── devenv.nix
  ├── templates/
  │   └── python/
  │       ├── .envrc
  │       ├── .gitignore
  │       ├── devenv.yaml
  │       └── devenv.nix
  └── (保留根目录现有自用 devenv.nix / devenv.yaml / .envrc / .gitignore / LICENSE)
  ```
- **外部 CLI 接口**：
  ```bash
  nix flake init -t github:SikongJueluo/nix-devenv-templates#python
  devenv update dev-templates
  ```
- **模板 `templates/python/devenv.yaml`**：
  ```yaml
  # yaml-language-server: $schema=https://devenv.sh/devenv.schema.json
  inputs:
    nixpkgs:
      url: github:cachix/devenv-nixpkgs/rolling
    nixpkgs-python:
      url: github:cachix/nixpkgs-python
      inputs:
        nixpkgs:
          follows: nixpkgs
    dev-templates:
      url: github:SikongJueluo/nix-devenv-templates
      flake: false

  imports:
    - dev-templates/modules/python
  ```
- **模板 `templates/python/devenv.nix` 与共享模块选项 `tpl.python.*`**：
  - 共享模块默认启用 `languages.python.enable = true`、`uv.enable = true`、`venv.enable = true`，不锁死 `version`/`package`/`uv.sync`，项目直接用 `devenv` 原生选项覆盖。
  - 共享模块统一管理 `enterShell` 中的 `unset PYTHONPATH`、`MPLCONFIGDIR="$DEVENV_STATE/matplotlib"` 以及 NixOS / glibc 容器双模式 `LD_LIBRARY_PATH` 组装：
    - `tpl.python.linkVenv.enable`（默认 `true`）：提供 `linkVenv` 脚本并在 `enterShell` 自动维护 `.venv -> .devenv/state/venv`（若 `.venv` 为非软链目录/文件则发出警告、不破坏）。
    - `tpl.python.nvidia.enable`（默认 `false`）：容器下将 `/usr/lib/x86_64-linux-gnu/libcuda.so.1`、`libnvidia-*.so.*`、`libEGL_nvidia.so*`、`libGLX_nvidia.so*` 软链进 `$DEVENV_STATE/nvidia-libs` 并追加到 `LD_LIBRARY_PATH`；若存在 `/usr/share/glvnd/egl_vendor.d` 则优先排在 `__EGL_VENDOR_LIBRARY_DIRS` 最前。
    - `tpl.python.gl.enable`（默认 `false`）：按需追加 Mesa/libGL/libglvnd/X11/Wayland/libxkbcommon 等原生图形库，并生成隔离的 `$DEVENV_STATE/glvnd/egl_vendor.d/50_mesa.json`（指向当前 `pkgs.mesa/lib/libEGL_mesa.so`）。
    - `tpl.python.extraRuntimeLibs`（默认 `[]`）：NixOS 侧额外注入 `LD_LIBRARY_PATH` 的库列表。
    - `tpl.python.extraContainerLibs`（默认 `[]`）：glibc 容器侧额外注入的安全 dlopen 依赖列表（基础默认包含 `glib`、`xorg.libxcb`）。
- **默认 `.envrc` 与 `.gitignore`**：
  - `.envrc`：`DIRENV_WARN_TIMEOUT=20s` + `eval "$(devenv direnvrc)"` + `use devenv`。
  - `.gitignore`：忽略 `.devenv*`、`devenv.local.nix`、`devenv.local.yaml`、`.direnv`、`.pre-commit-config.yaml` 及常见 Python 缓存/构建产物；不忽略 `.envrc`。

## Acceptance
- Automated:
  - Command: 在临时目录中执行的自动化验证脚本（使用本地路径/本地临时 git 克隆覆盖 `dev-templates` input，不依赖先推送 GitHub）
  - Cases:
    1. **Flake 与模板初始化**：在空目录执行 `nix flake show path:<repo>` 与 `nix flake init -t path:<repo>#python` → 暴露 `templates.python` 与 `templates.default`；空目录生成 `.envrc`、`.gitignore`、`devenv.yaml`、`devenv.nix`，且 `devenv.yaml` 原文指向 `github:SikongJueluo/nix-devenv-templates`（`flake: false`）与 `dev-templates/modules/python`。
    2. **默认轻量 Python 入壳（`devenv 2.4.0`）**：在临时项目中使用本地仓库覆盖 `dev-templates` 后执行 `devenv shell -- ...` → `python`、`uv` 可用且位于 `/nix/store`；`.venv` 为指向 `.devenv/state/venv` 的软链；`PYTHONPATH` 为空；`MPLCONFIGDIR` 指向 `$DEVENV_STATE/matplotlib`；未生成 `$DEVENV_STATE/glvnd/egl_vendor.d/50_mesa.json`；`LD_LIBRARY_PATH` 在当前 NixOS 宿主机下包含基础运行时库。
    3. **扩展能力覆盖与远程更新闭环**：
       - 在临时项目 `devenv.nix` 中覆盖 `languages.python.package = pkgs.python312` 并启用 `tpl.python = { gl.enable = true; nvidia.enable = true; extraRuntimeLibs = [ pkgs.zstd ]; }` → 无模块冲突，入壳后 Python 为 3.12、`$DEVENV_STATE/glvnd/egl_vendor.d/50_mesa.json` 存在且指向 Nix store 中的 `libEGL_mesa.so`、`__EGL_VENDOR_LIBRARY_DIRS` 包含该目录、`LD_LIBRARY_PATH` 包含 `zstd` 与 Mesa/GL 库；
       - 用本地临时 git 克隆作为 `dev-templates` 的 `git+file://` 远端，先锁定并入壳验证旧值，再向该本地远端追加一次新提交修改 `modules/python/devenv.nix`，在临时项目执行 `devenv update dev-templates` → `devenv.lock` 中 `dev-templates` 的 revision 发生变化且重新入壳后新变更生效。
- Manual:
  - **远端实测**：确认 GitHub 仓库 `SikongJueluo/nix-devenv-templates` 已就绪并推送后，在任意新空目录运行 `nix flake init -t github:SikongJueluo/nix-devenv-templates#python && devenv shell`，确认不改任何文件即可直接拉通。
  - **参考基准**：NixOS / glibc 容器双端 `LD_LIBRARY_PATH` 与 NVIDIA/EGL 桥接行为与 `Mini-Nav/devenv.nix`、`ya-vla/devenv.nix` 保持一致。
  - **核心红线**：
    1. 仓库根目录现有自用开发环境（`devenv.nix`、`devenv.yaml`、`.envrc`）不受破坏；
    2. glibc 容器分支绝不将 `/usr/lib/x86_64-linux-gnu` 或 Nix `libstdc++` 写入 `LD_LIBRARY_PATH`；
    3. 共享模块保持克制，不混入 `Mini-Nav`/`ya-vla` 专属依赖（如 `mujoco`、`verilator`、`ROCm` 环境变量）。

## Key path
1. 按 Jujutsu 规范将本机 `origin` remote 修正为 `git@github.com:SikongJueluo/nix-devenv-templates.git`，实现 `flake.nix`、`modules/python/devenv.nix`、`templates/python/{.envrc,.gitignore,devenv.yaml,devenv.nix}`，并运行自动化验收的 3 个核心场景全部通过。
2. Independent review: once the implementation and the automated acceptance pass, start an independent sub-agent that took no part in writing it to review the code and tests against this contract; on blocking issues, fix them and review again until it passes, at most 3 rounds. If it has not converged after 3 rounds, stop immediately and report instead of forcing further changes.
3. Hand off to the loop review: once the independent review passes and the manual acceptance items are handed to the user to confirm, proactively prompt moving into `loop-iterate`.

## Review

### Against expectations
- Met:
  - 根 `flake.nix` 正确暴露 `templates.python` 与 `templates.default`（无额外 flake inputs），`nix flake show` 与 `nix flake init` 通过；
  - 共享模块 `modules/python/devenv.nix` 与极简模板 `templates/python/{.envrc,.gitignore,devenv.yaml,devenv.nix}` 全部交付，且根目录原有自用开发环境完好保留；
  - 本机 git `origin` remote 已修正为 `git@github.com:SikongJueluo/nix-devenv-templates.git` 并成功推送；
  - 自动化验收 3 组场景全通过（模板初始化、默认轻量 Python 壳 + 非软链 `.venv` 保护、`python312`/`gl`/`nvidia`/`extraRuntimeLibs` 覆盖 + 本地 `git daemon` 模拟 `devenv update dev-templates` 更新锁定 rev 生效）；
  - 独立评审 1 轮 PASS，0 阻塞项；
  - 人工验收与远端实测通过：`nix flake init --refresh -t github:SikongJueluo/nix-devenv-templates#python && devenv shell` 零修改拉通并锁定远端 `rev`，三条红线确认守住。
- Carried:
  - `modules/python/devenv.nix` 中 `linkVenv` 当前使用相对路径 `.venv`，在子目录手动调用时可能生成坏软链，下轮改为基于 `${DEVENV_ROOT:-.}/.venv`；
  - `glLibs` 与 `baseContainerLibs` 重复包含 `xorg.libxcb`，下轮去重；
  - 当项目显式设置 `languages.python.venv.enable = false` 时，`tpl.python.linkVenv.enable` 默认仍为 `true` 会产生悬空软链，下轮评估默认跟随 `config.languages.python.venv.enable`。

### Environment and harness
- 将本轮自动化验收脚本沉淀入仓库 `scripts/test-templates.sh`（使用动态仓库路径与本地 `git daemon` 离线验证 `rev` 锁定及 `devenv update`），并补齐 2 项加固断言：`50_mesa.json` 合法 JSON 与 `ICD.library_path` 文件存在校验、以及通过 `devenv eval enterShell` 静态断言 glibc 容器 `else` 分支不含 `gcc`/`libstdc++`/`/usr/lib/x86_64-linux-gnu`。
- 在根目录自用 `devenv.nix` 中接入 `scripts.test-templates` 与 `enterTest`，后续改模块或加模板可直接回归，脚本已实跑全部通过。
- 记录环境摩擦（非仓库修复项）：本机本地目录名仍为 `nix-devenv-templete`（远端已为 `nix-devenv-templates`），后续可按需在会话外改名；直连 GitHub 存在偶发 SSL/超时波动，重试可恢复。

### Input to the next loop
- Big circle: 维持不变——继续将本仓库建成个人统一的 `devenv`/Nix 模板与远程共享模块母库。
- New starting point: `python` 模板、共享模块与仓库内一键回归测试（`scripts/test-templates.sh`）已全部就绪并推送远端；下一轮可从「收口上述 3 条 Carried 小债 + 将 `Mini-Nav`/`ya-vla` 接入验证真实容器/GPU 场景」或「新增下一个语言模板」切入。
