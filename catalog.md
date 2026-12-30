# Find a Goose Shot API

Start with [recipes](recipes.md) for a whole task such as checking a
character's movement or exporting a prop. Use `./goose-shot catalog` to
browse the functions and types available in a film.
This optional command uses Python 3 and its standard library. Run
it before setup or while another film renders. It reads the local sources
without downloading tools, compiling a film or writing a cache.

```sh
./goose-shot catalog
./goose-shot catalog area light
./goose-shot catalog Material.roughness
./goose-shot catalog glb import
./goose-shot catalog sim::cloth --kind fn
./goose-shot catalog volume::splat --limit 1
```

With no query, the catalog lists names grouped by source module. A search
shows signatures, source lines, a related guide and, when available,
concrete uses. For example, `volume::splat` links to a call in the
[flare study](../studies/flare.goose) and a shorter [volume example](volume.md).
Each search word must match.
Matching ignores case and accepts parts of names, argument types, fields,
descriptions and module names. Start with `rig::` to search only that
namespace. Exact spellings come first. Use `--kind fn`,
`--kind struct` or `--kind enum` to narrow the results. Text searches show up
to ten declarations by default. Change that with `--limit 20`.

## Read a result

For example, searching for `sim::cloth` shows two functions. The version
with a `ClothState&` parameter can reuse simulation state between frames.
The shorter overload works for a single pose. See
[Silk](../examples/silk.goose) for a complete film.

Use the name at the top of each result in your film. The signature
preserves the source module's local type names. In a film's `draw`
function, qualify namespace members as in this
[cloth example](simulation.md). Here `f` is the current `Frame`.

```goose
var fabric = Mesh {};
let sheet = sim::Cloth {};
let physics = sim::Physics {};
sim::cloth(fabric, sheet, physics, f.time);
```

For names without a namespace, call the function directly. The
`area_light` result points to `src/world.goose`. Its last argument defaults
to `false`. Pass `true` for a panel that emits on both sides.

## Use the index from a tool

```sh
./goose-shot catalog --json
./goose-shot catalog sdf::surface --kind fn --json
./goose-shot catalog --json --kind enum --limit 3
```

JSON output is an array with one record per declaration, including each
overload. An empty query returns the whole index. A search with no
matches returns `[]`. Only an explicit `--limit` truncates JSON output.

| Field | Meaning |
| --- | --- |
| `name` | Name as used by a film, including any namespace |
| `kind` | `fn`, `struct` or `enum` |
| `module`, `namespace` | Source module and namespace. The namespace is empty for global names |
| `signature` | Function declaration or complete type including fields, defaults and variants |
| `source`, `line` | Repository-relative path and one-based declaration line |
| `guide` | Related guide path relative to the repository |
| `description` | Short usage note or source comment when available |
| `example` | Example film path and line for this name, or `null`. Overloads share the same example |
| `usages` | Array of `kind`, checkout-relative `path`, one-based `line` and trimmed `code`. Empty if no use was found |

The index looks for calls, struct literals and enum selections in Goose
source and fenced Goose snippets. It shows the first use per kind
(`example`, `study` or `guide`), falling back to a `test` when necessary.
These are spelling matches. Check the signature for the overload and
context that apply to your film.

The [catalog script](../scripts/catalog.py) selects film authoring symbols
and reads declarations directly from the current checkout. It skips
renderer internals and the Goose standard library. When adding an API,
include its name in the module list there. The CLI tests check source
locations and guide paths.
