namespace triplanar;

import vec;

enum Space { UV, Object, World }

struct Mapping {
    space: Space = Space.UV, tiles: f32 = 1, sharpness: f32 = 4,
    offset: float3 = float3_0,
    // Optional base color images for each pair of faces. -1 inherits the
    // material's common base color image (or its constant factor).
    x_color: i32 = -1, y_color: i32 = -1, z_color: i32 = -1,
}
