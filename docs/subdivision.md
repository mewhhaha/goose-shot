# Smooth a polygon cage

Use `subdivision::evaluate` to derive a smooth cage from a
[polygon model](cage.md). Evaluate preview and final levels from the
same control points. Level zero returns a copy. Editing or triangulating
the output leaves the source untouched.

![The same cube at level three with four different edge sharpness settings](subdivision.png)

The [comparison scene](../bench/subdivision.goose) uses level three for
all four objects. Every original edge has sharpness 0, 0.83, 1.67 or 3
from left to right. The first object has no crease constraint and the
last holds the original cube corners and flat sides.

Use [multiresolution detail](multires.md) to keep sculpted features attached
when you change the control cage.

## Reinforce an elbow

The upper support loop below starts as a cut 86% along the lower tube
segment. Each crease lasts two complete subdivision steps and blends
25% toward the sharp rule on the third.

```goose
import shot from "../src";

fn main() {
    var arm = cage::Model {};
    let rings = [cage::Section { v(0,0,0),0.38 },
                 cage::Section { v(0,1,0),0.47 },
                 cage::Section { v(0.35,2,0),0.41 }];
    assert(cage::tube(arm,rings) == "");
    var bend = cage::Selection {};
    assert(cage::cut(arm,bend,cage::Pair { 0,12 },0.86) == "");
    var edges: subdivision::Crease[>..] = [];
    for key in bend.edges { edges.push(subdivision::Crease { key,2.25 }); }

    var smooth = cage::Model {};
    var result = subdivision::Result {};
    for level in [1,2] {
        let config = subdivision::Settings {
            level: level,boundary: subdivision::Boundary.Pinned,max_triangles: 1200,
        };
        let cost,ok = subdivision::estimate(arm,level);
        assert(ok && subdivision::fits(cost,config));
        assert(subdivision::evaluate(smooth,result,arm,config,edges) == "");
        assert(result.cost == cost);
    }
    var mesh = Mesh {};
    var map = cage::RenderMap {};
    assert(cage::triangulate(mesh,map,smooth) == "");
    assert(save_mesh(mesh,"build/elbow.glb") == "");
}
```

## Estimate the output before building

Each face adds a center point. Every old edge adds an edge point. One
quad is emitted per old corner. For P points, E edges, F faces and C
corners, the next level has P + E + F points, 2E + C edges, C faces,
4C corners and 2C triangles. The estimate applies to triangles, quads
and larger polygons in a sealed cage.

| Control cage | Level | Logical points | Quads | Render triangles |
| --- | ---: | ---: | ---: | ---: |
| Six-sided cube | 1 | 26 | 24 | 48 |
| Six-sided cube | 2 | 98 | 96 | 192 |
| Open elbow with support loop | 1 | 168 | 144 | 288 |
| Open elbow with support loop | 2 | 624 | 576 | 1,152 |

`Settings` bounds points, faces, render triangles and payload bytes.
The evaluator checks all four limits and index overflow before allocating
a subdivision level. An invalid crease, geometry error or exceeded
budget preserves both outputs. `Cost.bytes` counts the logical payload
of the resulting cage arrays, including adjacency and triangulation.
Allow extra space for intermediate cages, allocator capacity, crease
lists, the parent map and any render mesh with split vertices.

## Geometry and shading rules

- Face points average their logical corners. A smooth interior edge point
  averages its endpoints and two neighboring face points. A boundary
  edge always uses its midpoint.
- For an interior point P of valence n, let F be the mean adjacent face
  point and R the mean adjacent edge midpoint. The smooth position is
  `(F + 2R + (n − 3)P) / n`. This also handles extraordinary vertices.
- The default open-boundary rule is `(left + 6P + right) / 8`.
  `Boundary.Pinned` retains all original boundary positions. A boundary
  counts as two sharp edges at a vertex.
- Each step clamps edge sharpness to 0–1 to blend the smooth edge point
  toward the midpoint. For a vertex, the second strongest incident
  weight controls the transition from smooth to the two-neighbor crease
  rule. The third strongest controls how much of that crease becomes
  pinned. A single isolated sharp edge leaves its endpoint smooth.
- Each child half-edge inherits its parent sharpness minus one, floored
  at zero. New edges toward face centers start smooth. The result lists
  the remaining positive edge weights. To hold a crease through a final
  render, set its sharpness at least as high as the requested level.
- Both UV sets and vertex colors interpolate within each parent polygon. Split corners on
  a shared edge remain independent. Explicit normals interpolate and
  normalize within a face. Missing normals smooth automatically, with
  separate fans across fully sharp edges at the last step. Reevaluate
  the original cage for each new level so generated normals stay derived.
- Each child inherits the parent's material. `Result.parents` maps every
  final face to the original polygon. The old logical IDs remain at the
  beginning of each new point array, followed by new edge points in
  edge order, then face centers in polygon order.
