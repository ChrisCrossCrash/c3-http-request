---
description: Regenerate the Godot Asset Store detailed description from README.md
---

Generate (or update) the Godot Asset Store detailed description at `build/asset-store-detailed-description.md` by running:

```
python scripts/minify_markdown.py README.md build/asset-store-detailed-description.md --emphasis=asterisks
```

After running the script, inspect the output file for correctness, and report your findings. In particular, verify the link-rewriting behavior:

- Links into `docs/` (e.g. `docs/api/C3Http.Response.md`, `docs/guides/sse.md`) must resolve to the mkdocs site at `https://chriscrosscrash.github.io/c3-http-request/`, using directory-style URLs with the `.md` extension stripped (e.g. `docs/api/C3Http.Response.md` → `https://chriscrosscrash.github.io/c3-http-request/api/C3Http.Response/`). `docs/index.md` should map to the site root.
- All other relative links (e.g. `tests/test_public_api.gd`, `examples/benchmark/`, `BENCHMARK.md`) must resolve to GitHub blob/tree URLs on `main`, not the docs site.
- Links that are already absolute (`http(s)://...`) must be left unchanged.
