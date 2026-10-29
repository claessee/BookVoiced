# BookVoiced icon

A warm ivory open book resolves into sound bars against a deep muted teal tile. The single sculptural mark ties reading to narration and uses restrained Scandinavian geometry, subtle depth, and generous negative space. No letters, headphones, or decorative objects.

`scripts/make-icon.swift` draws the current vector master and exports the ten macOS icon sizes, as well as the matching welcome-screen and fallback-cover mark. It uses transparent margins around a shaded rounded tile, with an ivory open book and seven sound strokes. The asset catalog is the production app resource. `BookVoiced-icon-source.png` is the earlier generated artwork, retained as a design reference.

To regenerate the production assets, run `swift scripts/make-icon.swift "$PWD"` from the repository root. Compare the small sizes against both light and dark Docks when reviewing a change.
