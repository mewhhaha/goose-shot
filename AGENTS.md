# Working on Goose Shot

- Start with the [authoring skill](skills/goose-shot/SKILL.md) and
  [runnable recipes](docs/recipes.md). Try `./goose-shot recipes visibility`
  for a task or `./goose-shot catalog name_material` for usage sites.
- Run `./goose-shot probe --json` before building. Use `./goose-shot setup`
  for the pinned compilers. Run films from untrusted sources with
  `./goose-shot sandbox` and only build trusted manifests.
- Keep generated files under `build/`. Parallel jobs need distinct
  `SHOT_WORKER` names and output paths. Preserve existing project files.
- Animate characters from [key poses](docs/poses.md) and run
  `./goose-shot motion FILM` after each change to find snaps and slides.
- For a film change, lint the affected frames, open a preview, check the
  named subject and verify the exported result in its intended consumer.
  Report the commands, evidence and any untested steps.
- For tool changes, add a focused regression test to `scripts/test`.
  Run `./goose-shot test` for the normal suite and `./goose-shot test --full`
  for all poses and guide snippets. Run [engine checks](docs/engine_checks.md)
  separately because they share output files.
- Keep `scripts/catalog.py`, `scripts/recipes.py`, guides and the skill
  aligned with changed interfaces. `python3 tests/recipes.py` checks the
  first-project workflow, negative control and links.
