{ lib, pkgs }:
# GNOME Shell extension that moves only the aggregate (quick settings)
# menu to the left panel box, after Activities. Built from source (not a
# pinned CI artifact) so the first iteration can be tried on rugged
# without a release; see gnome/aggregate_menu_left/.
pkgs.stdenvNoCC.mkDerivation {
  pname = "aggregate-menu-left";
  version = "1";

  src = ../../gnome/aggregate_menu_left;

  installPhase = ''
    runHook preInstall
    install -Dm644 extension.js "$out/share/gnome-shell/extensions/aggregate-menu-left@allegedly.works/extension.js"
    install -Dm644 metadata.json "$out/share/gnome-shell/extensions/aggregate-menu-left@allegedly.works/metadata.json"
    runHook postInstall
  '';

  meta = {
    description = "Move GNOME Shell's aggregate menu to the left panel box";
    homepage = "https://github.com/agentydragon/ducktape";
    license = lib.licenses.agpl3Only;
    platforms = lib.platforms.linux;
  };
}
