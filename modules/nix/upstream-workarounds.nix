# Local workarounds for nixpkgs-unstable regressions.
# Each entry: what breaks, the upstream state, and when to remove it.
{ ... }:
{
  nixpkgs.overlays = [
    (final: prev: {
      python314Packages = prev.python314Packages.overrideScope (
        final': prev': {
          sentence-transformers =
            prev'.sentence-transformers.overridePythonAttrs (old: {
              # 2026-11: nixpkgs master, torch update makes the LSTM
              # empty-tokens batch-invariance test fail numerically
              # ("Tensor-likes are not close!"). 1 failed / 2232 passed.
              # Upstream has no fix/disabled-test commit yet — remove this
              # once nixpkgs deselects it or bumps a fixed version.
              disabledTests = (old.disabledTests or [ ]) ++ [
                "test_word_embeddings_encode_empty_tokens_batch_invariance"
              ];
            });
        }
      );
    })
  ];
}
