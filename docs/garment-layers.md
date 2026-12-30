# Let cloth fold and slide

[Scarf fold](../examples/cloth/scarf.goose) holds the lower half of a
plaid scarf against a table, lifts the other end through an arc and lays it
over the first layer. Gravity and cloth contact settle the loose fabric.
The [study](../studies/fold.goose) defines the panel, handle motion and
fixed-step solve. The gold trim and tassels follow the finished surface.

| Spread out | In the fold | At rest |
| --- | --- | --- |
| ![Plaid scarf on a green table](gallery/scarf-rest.png) | ![Turning the free end over](gallery/scarf-fold.png) | ![Separated layers and folded edge](gallery/scarf-flat.png) |

```sh
./goose-shot examples/cloth/scarf.goose --at f0,f20,f35 --size 480x320 --spp 28 --stills build/scarf
./goose-shot examples/cloth/scarf.goose --export-vat build/scarf.gsvat --vat-substeps 4
```

The [bake](vat.md) records the fabric at 120 Hz. The separately drawn
trim is outside the simulated surface and the single-instance bake.

## Configure the layers

Append panels to one mesh. Keep independent surfaces as distinct vertex
slots, including where two layers touch. Bind the combined [triangle
garment](garment.md) once, configure the contact pass and keep both states
alive for every fixed tick. This example drops a small sheet onto a fixed
one. The upper panel starts with sideways motion.

```goose
import shot from "../src";

fn main() {
    var layers = Mesh {};
    plane(layers,1,1);
    rectangle(layers,v(0,0.04,0),v(0.18,0,0),v(0,0,-0.23));
    let fixed: i32[4] = [0,1,2,3];
    var cloth = garment::State {};
    assert(garment::bind(cloth,layers,garment::Settings {},[],[],fixed).status == garment::Status.Ok);
    for &p in cloth.particles[4..] { p.velocity.x = 0.6; }

    var contacts = garment::Contacts {};
    let lower = garment::Filter { group:1,mask:2 };
    let upper = garment::Filter { group:2,mask:1 };
    let filters = [lower,lower,lower,lower,upper,upper,upper,upper];
    let cfg = garment::ContactSettings { thickness:0.005,friction:0.24 };
    assert(garment::configure(contacts,cloth,cfg,filters).status == garment::Status.Ok);
    for i in 48 { assert(garment::step(cloth,contacts).status == garment::Status.Ok); }
    for p in cloth.sample[4..] { assert(p.y > 0.0049); }
}
```

- **Thickness** sets the desired gap in metres between two simulated
  surfaces. The default is 3 mm. Keep it small compared with the shortest
  local triangle edges to avoid repelling nearby folds.
- **Friction** limits how much relative tangential motion can be removed
  per unit of normal correction. Zero gives free sliding.
- **Groups and masks** are 32-bit sets supplied per render vertex. A pair
  interacts when each mask includes a group bit of the other participant.
  Omit filters for self-contact and layer contact everywhere. A mask that
  excludes a panel's own group disables self-contact on that panel.
  All vertices on a connected panel must agree, including welded copies.
- **Iterations** sets the alternating passes over the contact list, six
  by default. Raise it when multiple folds press together. Structural
  iterations remain in the garment settings.

Configure again when changing topology, welds, seams or filters. The
solver excludes immediate mesh neighbors, including the neighborhoods
on the other side of a sewn pair. A completed hard seam stays together
under an asymmetric load. Start with distinct, correctly ordered layers.
An already intersecting rest surface has no unambiguous original side.

For [rig-driven clothing](garment-motion.md), initialize with
`garment::drive(cloth,driver,contacts,rig0,true)`. Call
`garment::drive(cloth,driver,contacts,rig0)` after posing the rig at each
solver tick. Supply a moving support mesh after the rig argument when
using surface pins. The initial pose establishes sidedness. For other
custom solvers, `garment::resolve(cloth,contacts)` acts on the prediction
in `cloth.work` after the structural passes and before `garment::commit`.
Check its status before committing.

Use `step(cloth)` for the existing free solve. Setting
`contacts.settings.enabled = false` bypasses the extra stage. Motion
replay uses the same fixed tick sequence. After a rewind, reset the
cloth and replay all external targets and impulses. The contact workspace
holds scratch data only.

## Crossing checks and limits

Each step builds swept bounding volume hierarchies for triangles and
edges. Queries use each vertex path or edge sweep expanded by the contact
gap. Candidate pairs use closest points on two segments or a point and
a triangle. The separating plane at those points bounds the next safe
advance in time. Repeating this test catches crossings even if both
endpoints of a tick are clear. A crossing keeps the entry side. A
projection shares the correction across up to four particles according
to inverse mass, with a tangential friction limit.

Read `contacts.stats` after each step.

| Field | Meaning |
| --- | --- |
| `candidates` | Pairs reaching the geometric test after spatial and neighborhood filtering |
| `vertex_faces`, `edge_pairs` | Contact constraints of each type, including multiple witnesses near shared edges |
| `crossings` | Constraints whose proposed end positions passed through the entry plane |
| `residual` | Largest remaining gap deficit in metres along the recorded contact normals |
| `overflow`, `truncated` | Contacts beyond capacity or a candidate scan stopped at its cap |
| `exhausted` | Pairs that reached the 256-step conservative advancement limit or stalled at floating-point precision |

The defaults allow 65,536 contacts and 524,288 candidates per tick.
A candidate overflow stops scanning and counts the first unprocessed
pair. An incomplete scan, exhausted sweep or contact overflow returns
`Status.ContactLimit`. The built-in steps keep the last accepted pose and
velocities, so adjust the budgets or shorten the timestep and retry.

Contact projection runs after body and structural prediction. A correction
can create another contact beyond the original swept boxes. With dense
folds or contradictory hard pins, inspect the residual, seam gap and body
penetration. Reduce the timestep and leave more space for stacked layers.
The method assumes linear particle paths within each tick.

## Reproduce the measurements

```sh
scripts/build tests/garment_layers.goose
build/garment_layers --allow-files . --
```

Two release runs through goose-to-wasm and wtime on the development
machine averaged the following costs over 156 ticks at 120 Hz. Each tick
included 16 structural and six contact passes, state checks and a replay
digest. The timing excludes compilation and rendering. Memory is the
peak logical size of the active contact arrays.

| Grid | Particles | Triangles | ms/tick | Peak candidates | Peak contacts | Contact bytes | Smallest gap over lower half |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 16 × 5 | 102 | 160 | 1.32 | 2,012 | 1,256 | 79,640 | 8.990 mm |
| 32 × 10 | 363 | 640 | 6.49 | 9,293 | 6,525 | 381,845 | 8.986 mm |

The target gap was 9 mm. The dense grid has 733,821 possible vertex-face
and unordered edge-edge pairs before filtering. The two replays of each
grid produced identical position digests. Additional checks cover free
sliding, friction, masks, a pressure-loaded seam, a stationary flat sheet,
a moving lower panel and two-metre crossings in 10 ms. The edge crossing
uses two narrow triangles whose vertices miss the opposite surface.
The tests also construct 2,048 known intersections inside a tick with
independently moving endpoints, including nearly tangential approaches.
