_: {
  # Emit Hyprland Lua monitor rules (hl.monitor) from monitor definitions.
  generate-monitors = builtins.map (m: {
    output = m.name;
    mode = m.resolution;
    inherit (m) position;
    inherit (m) scale;
  });
}
