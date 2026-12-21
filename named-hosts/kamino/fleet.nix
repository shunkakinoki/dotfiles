{
  count ? 100,
}:
assert builtins.isInt count && count >= 0;
let
  prefix = "kamino";
  tailnet = "tail950b36.ts.net";
  user = "root";
  # Crabbox static-SSH CI boxes. They run no agent services (Herdr, T3).
  ciBoxHosts = [
    "kamino8"
    "kamino9"
    "kamino10"
    "kamino11"
    "kamino12"
    "kamino13"
    "kamino14"
    "kamino15"
  ];
in
{
  inherit prefix count ciBoxHosts;
  machines = builtins.genList (
    index:
    let
      name = if index == 0 then prefix else "${prefix}${toString index}";
    in
    {
      inherit name user;
      hostname = "${name}.${tailnet}";
      ci_box = builtins.elem name ciBoxHosts;
    }
  ) (count + 1);
}
