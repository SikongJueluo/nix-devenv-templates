{
  description = "Reusable devenv templates and modules";

  outputs =
    { self }:
    {
      templates = {
        python = {
          path = ./templates/python;
          description = "Python + uv + devenv template";
        };
        default = self.templates.python;
      };
    };
}
