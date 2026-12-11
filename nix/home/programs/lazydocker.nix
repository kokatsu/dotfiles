{config, ...}: let
  p = config.tokyonightLib.palettes.${config.tokyonight.style};
in {
  programs.lazydocker = {
    enable = true;
    settings = {
      gui = {
        sidePanelWidth = 0.333;
        theme = {
          activeBorderColor = [p.blue.hex "bold"];
          inactiveBorderColor = [p.comment.hex];
          selectedLineBgColor = [p.bg_visual.hex];
          optionsTextColor = [p.blue.hex];
        };
      };

      logs = {
        timestamps = true;
        tail = "300";
      };

      customCommands.containers = [
        {
          name = "shell (bash)";
          attach = true;
          command = "docker exec -it {{ .Container.ID }} bash";
          serviceNames = [];
        }
        {
          name = "shell (sh)";
          attach = true;
          command = "docker exec -it {{ .Container.ID }} sh";
          serviceNames = [];
        }
        {
          name = "view logs (last 100)";
          command = "docker logs --tail 100 {{ .Container.ID }}";
          serviceNames = [];
        }
      ];

      stats.graphs = [
        {
          caption = "CPU (%)";
          statPath = "DerivedStats.CPUPercentage";
          color = "blue";
        }
        {
          caption = "Memory (%)";
          statPath = "DerivedStats.MemoryPercentage";
          color = "green";
        }
      ];
    };
  };
}
