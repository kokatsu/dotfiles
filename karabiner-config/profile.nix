let
  arrowKeys = ["up_arrow" "down_arrow" "left_arrow" "right_arrow"];
  terminalKeys =
    ["a" "b" "c" "d" "e" "f" "g" "h" "i" "j" "k" "l" "m" "n" "o" "p" "q" "r" "s" "t" "u" "v" "w" "x" "y" "z"]
    ++ [
      "spacebar"
      "return_or_enter"
      "escape"
      "delete_or_backspace"
      "tab"
      "open_bracket"
      "close_bracket"
      "backslash"
      "semicolon"
      "quote"
      "grave_accent_and_tilde"
      "comma"
      "period"
      "slash"
      "hyphen"
      "equal_sign"
    ]
    ++ arrowKeys
    ++ ["1" "2" "3" "4" "5" "6" "7" "8" "9" "0"];

  frontmostApplication = bundle_identifiers: {
    type = "frontmost_application_if";
    inherit bundle_identifiers;
  };

  basic = from: to: {
    type = "basic";
    inherit from to;
  };

  commandToControl = condition: modifiers: key_code:
    (basic {
        inherit key_code;
        modifiers.mandatory = ["command"] ++ modifiers;
      } [
        {
          inherit key_code;
          modifiers = ["control"] ++ modifiers;
        }
      ])
    // {conditions = [condition];};

  terminalCommandToControl = commandToControl (frontmostApplication [
    "^com\\.github\\.wez\\.wezterm$"
    "^com\\.mitchellh\\.ghostty$"
    "^com\\.superlogical\\.rex$"
    "^com\\.apple\\.Terminal$"
    "^com\\.googlecode\\.iterm2$"
  ]);

  chromeCommandToControl = commandToControl (frontmostApplication ["^com\\.google\\.Chrome$"]);

  disableCommandTab = modifiers:
    basic {
      key_code = "tab";
      modifiers.mandatory = ["command"] ++ modifiers;
    } [
      {
        set_variable = {
          name = "__disabled__";
          value = 1;
        };
      }
    ];
in {
  simple_modifications = [
    {
      from.key_code = "left_control";
      to = [{key_code = "left_command";}];
    }
    {
      from.key_code = "left_command";
      to = [{key_code = "left_control";}];
    }
  ];

  complex_modifications = {
    parameters = {
      "basic.to_if_alone_timeout_milliseconds" = 1000;
      "basic.to_if_held_down_threshold_milliseconds" = 500;
      "basic.to_delayed_action_delay_milliseconds" = 500;
      "basic.simultaneous_threshold_milliseconds" = 50;
      "mouse_motion_to_scroll.speed" = 100;
    };

    rules = [
      {
        description = "Terminal: Command to Control (for CLI apps)";
        manipulators =
          # The Japanese input method takes Ctrl+Shift+R for reconversion before the terminal sees it,
          # so the resume pickers in Rex and WezTerm listen on F18
          [
            ((basic {
                key_code = "r";
                modifiers.mandatory = ["command" "shift"];
              } [{key_code = "f18";}])
              // {
                conditions = [
                  (frontmostApplication [
                    "^com\\.github\\.wez\\.wezterm$"
                    "^com\\.superlogical\\.rex$"
                  ])
                ];
              })
          ]
          ++ map (terminalCommandToControl []) terminalKeys
          ++ map (terminalCommandToControl ["shift"]) terminalKeys
          # herdr resize_pane_* uses Ctrl+Option+Shift+arrow.
          ++ map (terminalCommandToControl ["option" "shift"]) arrowKeys;
      }
      {
        description = "Chrome: Command+Tab to Control+Tab";
        manipulators = [(chromeCommandToControl [] "tab") (chromeCommandToControl ["shift"] "tab")];
      }
      {
        description = "Disable Command+Tab app switcher";
        manipulators = [(disableCommandTab []) (disableCommandTab ["shift"])];
      }
      {
        description = "ABC: Yen key types backslash";
        # The Japanese IME's yen-key setting does not apply to herdr's ABC prefix mode.
        manipulators = [
          ((basic {key_code = "international3";} [
              {
                key_code = "international3";
                modifiers = ["option"];
              }
            ])
            // {
              conditions = [
                {
                  type = "input_source_if";
                  input_sources = [{input_source_id = "^com\\.apple\\.keylayout\\.ABC$";}];
                }
              ];
            })
        ];
      }
      {
        description = "Option+Tab to Raycast Switch Windows";
        manipulators = [
          (basic {
            key_code = "tab";
            modifiers.mandatory = ["option"];
          } [{shell_command = "open raycast://extensions/raycast/navigation/switch-windows";}])
        ];
      }
    ];
  };
}
