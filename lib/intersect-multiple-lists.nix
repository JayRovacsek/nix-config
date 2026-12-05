{ self }:
let
  inherit (self.inputs.nixpkgs) lib;
  inherit (lib.lists) intersectLists;
in
# Intersect every list in `lists`. Recurses on the tail so any number of
# lists is handled: a ∩ b ∩ c ∩ d = a ∩ (b ∩ (c ∩ d)).
lists:
if (builtins.length lists) > 1 then
  intersectLists (builtins.head lists) (self.lib.intersect-multiple-lists (builtins.tail lists))
else
  builtins.head lists
