# FadedAI user requirements

- Every feature that downloads, imports or creates persistent content must offer a visible way to delete it again. This applies to iPhone and Windows, models, partial downloads, generated media, imported files, games, voices and saved AI results.
- Put deletion next to the item or in its clearly labelled management view. Hiding an item without removing the owned files does not satisfy this requirement.
- Explain the exact deletion scope. Preserve original files outside FadedAI, unrelated items, saved copies and model dependencies still used elsewhere. Do not remove a model while it is downloading, preparing or being used.
- Treat download/create, use, delete and download/create again as one complete feature. Check error and cancellation paths too. See `docs/DELETION-UX.md` for the reviewed paths and verification limits.
