# llama.cpp HTTP router for local GGUF models (missingno).
#
# Runs in upstream "router mode" (no -m/--model): each INI preset section
# backs a lazily-spawned llama-server child, and requests are routed by the
# "model" field. Only ONE model is resident at a time (models-max = 1) to
# protect the 128 GiB unified memory shared with
# services.halogen-flash-server (which now only WARNS when both are
# enabled — see options/modules/halogen-flash-server).
#
# STATUS 2026-12-28: the router STANDS DOWN as a model server. Its sole
# preset (MiniMax-H3) is retired: H3 is a diffusion-transformer VIDEO
# generation model that llama-server cannot load — the settled diagnosis
# behind the crash-loop (see modules/minimax-h3 and the plan report in
# .tmp/h3-plan/REPORT.md). The service definition, ROCm wiring, port
# plumbing and the archived preset catalogue are kept INTACT for future
# genuine LLM use; an empty preset renders the router inert rather than
# crash-looping. Do NOT re-add any H3 preset here.
#
# Validated against llama.cpp v1.2.0 (the version pinned by this flake's
# nixpkgs) tools/server/README.md: notably --models-preset takes a PATH to
# an INI file (not inline content), and the former --no-mmap/--mlock flags
# have been folded into --load-mode.
{
  lib,
  pkgs,
  self,
  ...
}:
let
  # Port from the shared host inventory (common/config.nix). It deliberately
  # avoids 8080 (headscale), 11434 (ollama client convention in
  # home-manager-modules/ollama) and 11435 (halogen-flash-server). The
  # inventory entry also carries a modelName placeholder that is consumed
  # nowhere since the H3 preset retirement — reconcile it with
  # home-manager-modules/opencode when a genuine LLM preset returns.
  port = self.common.config.services.llama-cpp.port;

  # Materialise the router preset in the store so --models-preset receives
  # a real path (upstream rejects inline INI content). Currently EMPTY by
  # design — see the tombstone below.
  modelsPreset = pkgs.writeText "llama-cpp-models.ini" (
    lib.generators.toINI { } {
      # ── RETIRED 2026-12-28: "minimax-h3" ───────────────────────────────
      # Former sole preset, serving
      # minimax_h3_ref2va_pruned-Q8_0.gguf (eager load-on-startup, fit =
      # on, alias sourced from self.common.config.services.llama-cpp.
      # modelName). Retired because MiniMax-H3 is a diffusion-transformer
      # VIDEO generation model that llama-server cannot load — it
      # repeatedly crashed at startup instead of serving tokens. Residency
      # migrates to modules/minimax-h3 (thin stable-diffusion.cpp sd-server
      # wrapper, disabled by default); see .tmp/h3-plan/REPORT.md for the
      # diagnosis. Do NOT re-add any H3 preset here.
      #
      # Historical presets below remain ARCHIVED for quick reinstatement
      # when a genuine LLM/VL checkpoint is adopted. Note these predate
      # the v1.2.0 router semantics used here; review before re-enabling.
      # gemma-4-E2B = {
      #   hf-repo = "unsloth/gemma-4-E2B-it-GGUF";
      #   hf-file = "gemma-4-E2B-it-UD-Q5_K_XL.gguf";
      #   alias = "unsloth/gemma-4-E2B-it-GGUF";
      #   fit = "on";
      #   seed = "3407";
      #   temp = "1.0";
      #   top-p = "0.95";
      #   min-p = "0.01";
      #   top-k = "40";
      #   jinja = "on";
      # };

      # gemma-4-E4B = {
      #   hf-repo = "unsloth/gemma-4-E4B-it-GGUF";
      #   hf-file = "gemma-4-E4B-it-UD-Q8_K_XL.gguf";
      #   alias = "unsloth/gemma-4-E4B";
      #   fit = "on";
      #   temp = "1.0";
      #   top-p = "0.95";
      #   min-p = "0.01";
      #   top-k = "40";
      #   jinja = "on";
      # };

      # gemma-4-26B-A4B = {
      #   hf-repo = "unsloth/gemma-4-26B-A4B-it-GGUF";
      #   hf-file = "gemma-4-26B-A4B-it-UD-IQ2_XXS.gguf";
      #   alias = "unsloth/gemma-4-26B-A4B";
      #   fit = "on";
      #   temp = "1.0";
      #   top-p = "0.95";
      #   min-p = "0.01";
      #   top-k = "64";
      #   jinja = "on";
      # };

      # qwen3-6-27b = {
      #   hf-repo = "unsloth/Qwen3.6-27B-GGUF";
      #   hf-file = "Qwen3.6-27B-UD-IQ2_XXS.gguf";
      #   alias = "unsloth/Qwen3.6-27B";
      #   fit = "on";
      #   temp = "1.0";
      #   top-p = "0.95";
      #   min-p = "0.01";
      #   top-k = "64";
      #   jinja = "on";
      # };

      # "deepseek-r1-8b" = {
      #   hf-repo = "unsloth/DeepSeek-R1-0528-Qwen3-8B-GGUF";
      #   hf-file = "DeepSeek-R1-0528-Qwen3-8B-Q8_0.gguf";
      #   alias = "unsloth/DeepSeek-R1-0528-Qwen3-8B";
      #   fit = "on";
      #   temp = "0.6";
      #   top-p = "0.95";
      #   jinja = "on";
      # };

      # "qwen3.6-35b-a3b" = {
      #   hf-repo = "unsloth/Qwen3.6-35B-A3B-GGUF";
      #   hf-file = "Qwen3.6-35B-A3B-UD-IQ2_XXS.gguf";
      #   alias = "unsloth/Qwen3.6-35B-A3B";
      #   fit = "on";
      #   temp = "0.6";
      #   top-p = "0.8";
      #   top-k = "20";
      #   min-p = "0.0";
      #   jinja = "on";
      # };

      # "qwen3-coder-30b-a3b" = {
      #   hf-repo = "unsloth/Qwen3-Coder-30B-A3B-Instruct-GGUF";
      #   hf-file = "Qwen3-Coder-30B-A3B-Instruct-UD-IQ2_XXS.gguf";
      #   alias = "unsloth/Qwen3-Coder-30B-A3B";
      #   fit = "on";
      #   temp = "0.7";
      #   top-p = "0.8";
      #   top-k = "20";
      #   min-p = "0.0";
      #   jinja = "on";
      # };

      # gemma-4-31B = {
      #   hf-repo = "unsloth/gemma-4-31B-it-GGUF:UD-IQ2_XXS";
      #   hf-file = "gemma-4-31B-it-UD-IQ2_XXS.gguf";
      #   alias = "unsloth/gemma-4-31B-it-GGUF";
      #   temp = "1.0";
      #   top-p = "0.95";
      #   min-p = "0.01";
      #   top-k = "64";
      #   jinja = "on";
      # };
    }
  );
in
{
  services.llama-cpp = {
    enable = true;

    # ROCm build: this repo's nixpkgs config enables no rocmSupport, so the
    # stock pkgs.llama-cpp is CPU-only; gfx1151 needs the HIP backend for
    # any meaningful offload. HSA_OVERRIDE_GFX_VERSION comes from the
    # strix-halo baseline module.
    package = pkgs.llama-cpp-rocm;

    settings = {
      inherit port;

      # Loopback only — the API has no auth, so the bind address IS the
      # access control (mirrors halogen-flash-server's stance). No
      # firewall rule needed; TODO revisit if this moves behind tailscale.
      host = "127.0.0.1";

      # ── Router behaviour ─────────────────────────────────────────────
      # One model resident at a time; auto-swap on demand.
      models-max = 1;
      models-autoload = true;
      models-preset = "${modelsPreset}";

      # ── Idle model unload ────────────────────────────────────────────
      # Unload model weights from GPU VRAM after 3h of no requests.
      sleep-idle-seconds = 10800; # 3h

      # ── Context window ────────────────────────────────────────────────
      # 262144 = 256k tokens; --fit may size the instance lower.
      ctx-size = 262144;

      # ── API ───────────────────────────────────────────────────────────
      # enable jinja2 chat template support
      jinja = true;

      # Enable reasoning/thinking mode
      reasoning = "on";

      # ── Concurrency ───────────────────────────────────────────────────
      # Number of parallel request slots. 1 = sequential (safest for VRAM).
      parallel = 1;

      # quantised KV cache (Q4_0) to save VRAM
      cache-type-k = "q4_0";
      # quantised KV cache (Q4_0) to save VRAM
      cache-type-v = "q4_0";

      # offload all layers to GPU
      n-gpu-layers = 999;

      # NOTE: the former no-mmap/mlock settings no longer exist as flags in
      # llama.cpp v1.2.0 — they were replaced by --load-mode (default
      # "auto": mmap unless a device forbids it). Intentionally unset.
    };
  };
}
