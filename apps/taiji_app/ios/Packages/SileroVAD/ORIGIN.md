# SileroVAD vendored source

Upstream: https://github.com/paean-ai/silero-vad-swift
Revision: 9f03b552e8131b37498495cbc6f0a6e2a47e58c8
License: MIT; see LICENSE and THIRD_PARTY_NOTICES.

Copied from the existing project-local reviewed copy on 2026-11-06. Only the required package files, sources, model, and upstream tests are included. No build products or Git metadata are copied.

Packaging adaptations: explicitly copy the existing reviewed CoreML model into the Swift package resources; use Bundle.module by default while retaining explicit bundle/model URL loading; bundle the license notices. Upstream detection implementation is unchanged. This is a vendored adaptation, not an unmodified upstream release.

Model: Silero v6 CoreML conversion attributed by upstream to FluidInference/silero-vad-coreml (MIT). The reviewed compiled model is bundled for offline startup. Model loading on each target must be verified; macOS tests alone do not prove iPhone operation.
