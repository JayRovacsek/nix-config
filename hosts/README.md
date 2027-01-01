# Hosts

They're all named after [characters from the GOAT RPG](https://www.youtube.com/watch?v=xFU2HL-PQNo)

NixOS hosts are defined in [`linux/default.nix`](../linux/default.nix) and nix-darwin hosts in
[`darwin/default.nix`](../darwin/default.nix). Most of the self-contained services run as
ephemeral NixOS containers on Dragonite, with each guest's configuration living in its own
directory here.

## Alakazam

Personal workstation; uses an older Xeon processor and Nvidia GPU

Generally acts as my testing ground before modules get shipped to other hosts where possible

![Alakazam](https://archives.bulbagarden.net/media/upload/5/50/Spr_2c_065.png?raw=true)

## Bellsprout

Instance hosting sonarr

![Bellsprout](https://archives.bulbagarden.net/media/upload/a/a3/Spr_2c_069.png?raw=true)

## Butterfree

Work in progress declarative AWS AMI instance - could be beautiful if I could give it more care

![Butterfree](https://archives.bulbagarden.net/media/upload/c/c4/Spr_2c_012.png?raw=true)

## Clefairy

Instance hosting the unifi network controller

![Clefairy](https://archives.bulbagarden.net/media/upload/8/82/Spr_2c_035.png?raw=true)

## Diglett

Small Linode instance for running openvpn to provide a tunnel upstream for networks

![Diglett](https://archives.bulbagarden.net/media/upload/1/13/Spr_2c_050.png?raw=true)

## Ditto

A genesis instance - intended to be the base of a reconfigurable and pluggable
cloud deployment model: ditto deploys and then transforms into another instance
as it's first task once online

![Ditto](https://archives.bulbagarden.net/media/upload/9/96/Spr_2c_132.png?raw=true)

## Dragonite

Personal server; using a modern Ryzen processor and Nvidia GPU

Primary container host for the service fleet, and home to jellyfin, jellyseerr,
harmonia (binary cache) and blocky DNS

![Dragonite](https://archives.bulbagarden.net/media/upload/b/ba/Spr_2c_149.png?raw=true)

## Gastly

Personal laptop; a secondary testing ground when I'm on the move

![Gastly](https://archives.bulbagarden.net/media/upload/5/59/Spr_2c_092.png?raw=true)

## Grimer

Graphical installer image (Cinnamon + Calamares) used as the base install host
for migrating a machine off Windows 10

![Grimer](https://archives.bulbagarden.net/media/upload/3/3a/Spr_2c_088.png?raw=true)

## Hoothoot

Instance hosting ntfy - the HTTP pub-sub notification service the fleet uses
to hoot about downloads, builds and general happenings

![Hoothoot](https://archives.bulbagarden.net/media/upload/9/92/Spr_2c_163.png?raw=true)

## Igglybuff

An instance providing DNS services

![Igglybuff](https://archives.bulbagarden.net/media/upload/e/e7/Spr_2c_174.png?raw=true)

## Ivysaur

A raspberry pi 5 that runs DNS services

![Ivysaur](https://archives.bulbagarden.net/media/upload/2/2a/Spr_2c_002.png?raw=true)

## Jigglypuff

A raspberry pi 3b+ that runs DNS services as a fallback for fully virtualised
failure

![Jigglypuff](https://archives.bulbagarden.net/media/upload/f/fc/Spr_2c_039.png?raw=true)

## Machop

Instance hosting lidarr

![Machop](https://archives.bulbagarden.net/media/upload/3/33/Spr_2c_066.png?raw=true)

## Magikarp

An instance providing the headscale control server instance for overlay networks

![Magikarp](https://archives.bulbagarden.net/media/upload/f/f2/Spr_2c_129.png?raw=true)

## Magnemite

Instance running blocky DNS; the unifi controller it once hosted now lives on Clefairy

![Magnemite](https://archives.bulbagarden.net/media/upload/a/a0/Spr_2c_081.png?raw=true)

## Magneton

Instance running blocky DNS and hosting nixbot - the CI service that builds
GitHub repositories by topic, replacing the old buildbot worker

![Magneton](https://archives.bulbagarden.net/media/upload/2/26/Spr_2c_082.png?raw=true)

## Mankey

Instance hosting deluge

![Mankey](https://archives.bulbagarden.net/media/upload/1/1e/Spr_2c_056.png?raw=true)

## Meowth

Instance hosting prowlarr

![Meowth](https://archives.bulbagarden.net/media/upload/b/b3/Spr_2c_052.png?raw=true)

## Mew

Testing ground for configuration suitability - intended to be simply virtual via the `nixos-rebuild build-vm` command;

![Mew](https://archives.bulbagarden.net/media/upload/f/f3/Spr_2c_151.png?raw=true)

## Missingno

An AI-centric workstation - a Framework Desktop (AMD Ryzen AI Max 300 series, "Strix Halo")
where the line between traditional compute and AI compute is gloriously blurred; a Hyprland
desktop, ROCm playground and remote-build client in one

Named after the infamous glitch Pokemon, because of course it was

Once deployed, it joins the tailnet as `tag:ai` and runs `services.opencode-serve-jail`:
an OpenCode server sandboxed by ai-jail (open-yolo posture), bound to
loopback and fronted tailnet-only via `tailscale serve` (HTTPS, never
public), pairing the official OpenCode mobile app against
`https://missingno.<tailnet suffix>.ts.net`. Operator runbook:
`docs/runbooks/opencode-serve-jail-deploy.md`; design record:
`docs/superpowers/plans/2026-12-14-opencode-serve-jail-case-a.md`.

![Missingno](https://archives.bulbagarden.net/media/upload/b/b7/Missingno.png?raw=true)

## Mr Mime

Instance hosting the observability stack (Grafana, Loki, Prometheus)

![Mr Mime](https://archives.bulbagarden.net/media/upload/7/70/Spr_2c_122.png?raw=true)

## Natu

Instance providing anubis - the anti-bot protection proxy that fronts public services

![Natu](https://archives.bulbagarden.net/media/upload/6/6a/Spr_2c_177.png?raw=true)

## Nidoking

Instance running Nextcloud

![Nidoking](https://archives.bulbagarden.net/media/upload/9/9c/Spr_2c_034.png?raw=true)

## Nidorina

Instance acting as the primary reverse proxy

![Nidorina](https://archives.bulbagarden.net/media/upload/6/6e/Spr_2c_030.png?raw=true)

## Nidorino

Instance hosting Authelia authentication service

![Nidorino](https://archives.bulbagarden.net/media/upload/1/13/Spr_2c_033.png?raw=true)

## Ninetales

Personal aarch64 Macbook

![Ninetales](https://archives.bulbagarden.net/media/upload/3/32/Spr_2c_038.png?raw=true)

## Oddish

Instance hosting bazarr

![Oddish](https://archives.bulbagarden.net/media/upload/c/cd/Spr_2c_043.png?raw=true)

## Onix

Orange Pi 5 Plus running blocky DNS

![Onix](https://archives.bulbagarden.net/media/upload/8/85/Spr_2c_095.png?raw=true)

## Poliwag

Instance running radarr

![Poliwag](https://archives.bulbagarden.net/media/upload/4/48/Spr_2c_060.png?raw=true)

## Porygon

Instance running various game servers (minecraft, palworld, terraria, valheim)

![Porygon](https://archives.bulbagarden.net/media/upload/5/57/Spr_2c_137.png?raw=true)

## Slowpoke

Instance running flare-solverrr

![Slowpoke](https://archives.bulbagarden.net/media/upload/9/92/Spr_2c_079.png?raw=true)

## Tentacruel

Instance hosting Home Assistant

![Tentacruel](https://archives.bulbagarden.net/media/upload/9/9e/Spr_2c_073.png?raw=true)

## Victreebel

Work aarch64 Macbook

![Victreebel](https://archives.bulbagarden.net/media/upload/3/3f/Spr_2c_071.png?raw=true)

## Vileplume

Work aarch64 Macbook

![Vileplume](https://archives.bulbagarden.net/media/upload/7/73/Spr_2c_045.png?raw=true)

## Wartortle

A raspberry pi 5 that runs DNS services

![Wartortle](https://archives.bulbagarden.net/media/upload/5/5d/Spr_2c_008.png?raw=true)

## Wigglytuff

A raspberry pi 4 that acts as a music box over the 3.5mm headphone jack for the home gym

![Wigglytuff](https://archives.bulbagarden.net/media/upload/5/5a/Spr_2c_040.png?raw=true)

## Zubat

A configuration that is leveraged within WSL settings. Yep, everyone hates Zubat and the feeling
isn't so far from WSL :cry:

![Zubat](https://archives.bulbagarden.net/media/upload/b/be/Spr_4h_041_m.png?raw=true)

## Lavender Tower

Sometimes Pokemon pass on. While we're source controlled, retired hosts aren't deleted but
moved to [`lavender-tower/`](lavender-tower/) - maybe one day we'll buy a Revive for them.

Current residents: Cloyster (a former Macbook, later reimagined as a Hyprland laptop) and the
original Ninetales configuration.

![Cloyster](https://archives.bulbagarden.net/media/upload/c/c0/Spr_2c_091.png?raw=true)
