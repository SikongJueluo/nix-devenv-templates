{
  pkgs,
  ...
}:

{
  packages = with pkgs; [
    git
    python3
  ];

  scripts.test-templates.exec = ''
    exec bash "$DEVENV_ROOT/scripts/test-templates.sh" "$@"
  '';

  enterTest = ''
    bash "$DEVENV_ROOT/scripts/test-templates.sh"
  '';
}
