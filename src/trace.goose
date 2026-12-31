// Turn a binary image into two rounded sheets sharing a closed contour.
// Image rows run down the screen, model Y points up and the front is +Z.
namespace trace;
import .mesh;

const MAX_SIDE: i64 = 4096;
const MAX_PIXELS: i64 = 4194304;

fn valid_size(width: i64, height: i64) -> bool {
    width > 0 && width <= MAX_SIDE && height > 0 && height <= MAX_SIDE && width*height <= MAX_PIXELS
}

struct Site {
    coverage: f32 = 0,
    row: f32 = 0,
    column: f32 = 0,
    inside: bool = false,
    front: i32 = -1,
    right: i32 = -1,
    down: i32 = -1,
}

// A weakly covered cell may carry the only connection to a thin limb.
// Remove it only when its occupied neighbours form a single unbroken
// arc around it. Preserve endpoints and isolated components.
fn removable(sites: const Site[:], i: i64, w: i64) -> bool {
    // A diagonal gap alone is not an exit. Creating a background
    // pixel here would punch a new hole through the mesh.
    if sites[i-w].inside && sites[i+w].inside && sites[i-1].inside && sites[i+1].inside { return false; }
    let offsets = [-w,-w+1,1,w+1,w,w-1,-1,-w-1];
    var prev = sites[i-w-1].inside;
    var arcs: i64 = 0;
    var count: i64 = 0;
    for offset in offsets {
        let next = sites[i+offset].inside;
        if next {
            count += 1;
            if !prev { arcs += 1; }
        }
        prev = next;
    }
    arcs == 1 && count > 1
}

// Bin source pixels once, then trim the least covered cells first.
// An empty border closes masks cropped by any edge of the image.
fn sample(sites: Site[:], mask: const u8[:], w: i64, h: i64, nx: i64, ny: i64) -> i64 {
    let pitch = nx+2;
    for y in ny {
        let y0 = (y*h+ny/2)/ny;
        let y1 = ((y+1)*h+ny/2)/ny;
        for x in nx {
            let x0 = (x*w+nx/2)/nx;
            let x1 = ((x+1)*w+nx/2)/nx;
            var count: i64 = 0;
            for row in y0..y1 {
                for v in mask[row*w+x0..row*w+x1] {
                    if v > 1 { return -1; }
                    count += v;
                }
            }
            let i = (y+1)*pitch+x+1;
            sites[i].coverage = (count as f32)/((x1-x0)*(y1-y0));
            sites[i].inside = count > 0;
        }
    }
    var active: i64 = 0;
    for cutoff in [0.125,0.25,0.5] {
        active = 0;
        for i in sites.len {
            if !sites[i].inside { continue; }
            if sites[i].coverage < cutoff && removable(sites,i,pitch) { sites[i].inside = false; }
            else { active += 1; }
        }
    }
    // Filter along the contour to reduce stair steps. Preserve isolated
    // samples at full width.
    for a,i in sites {
        if i >= pitch && i+pitch < sites.len {
            let x = sites[i-1].coverage+sites[i+1].coverage;
            let y = sites[i-pitch].coverage+sites[i+pitch].coverage;
            sites[i].row = if x == 0 { a.coverage } else { 0.5*a.coverage+0.25*x };
            sites[i].column = if y == 0 { a.coverage } else { 0.5*a.coverage+0.25*y };
        }
    }
    active
}

// Fraction of one grid interval from an occupied centre to the outline.
// Partial coverage locates the edge within the cell. Leave room around
// every occupied site so the smallest feature still has positive volume.
fn span(a: Site, b: Site, x: bool = true) -> f32 {
    if b.inside { return 1; }
    let coverage = if x { a.column+b.column } else { a.row+b.row };
    clamp(coverage-0.5,0.25,0.75)
}

struct Row {
    i: i64,
    left: f32, right: f32, top: f32, bottom: f32,
    bias: f32,
}

// Solve -Laplacian(p) = 3 with p = 0 on the contour, then z = sqrt(p).
// The solution is quadratic on a disc or strip. Rounded lobes blend
// together and a thin branch tapers without a medial-axis crease.
fn torsion(p: f32[:], sites: const Site[:], pitch: i64, aspect: f32, count: i64) {
    var rows: Row[>..] = [];
    for a,i in sites {
        if !a.inside { continue; }
        let l = span(a,sites[i-1]);
        let r = span(a,sites[i+1]);
        let t = span(a,sites[i-pitch],false);
        let b = span(a,sites[i+pitch],false);
        let x = 2/((l+r)*aspect*aspect);
        let y = 2/(t+b);
        let s = 1/(x/l+x/r+y/t+y/b);
        rows.push(Row { i,s*x/l,s*x/r,s*y/t,s*y/b,3*s });
    }
    // Successive over-relaxation. Bound work even on a full square.
    let side = sqrt(count as f32);
    let omega = max(1.0,2.0/(1+3.5/(side+2)));
    for sweep in (12+2*(floor(side) as i64)) {
        var change: f32 = 0;
        for row in rows {
            let i = row.i;
            let q = row.bias+row.left*p[i-1]+row.right*p[i+1]+row.top*p[i-pitch]+row.bottom*p[i+pitch];
            let d = omega*(q-p[i]);
            p[i] += d;
            change = max(change,abs(d));
        }
        if change < 0.0001*min(1.0,aspect*aspect) { break; }
    }
}

struct Grid { nx: i64, ny: i64, w: f32, h: f32 }

fn point(m: Mesh&, grid: Grid, x: f32, y: f32, z: f32) -> i32 {
    let uv = float2 { (x-0.5)/grid.nx,(y-0.5)/grid.ny };
    let id = m.positions.len as i32;
    mesh_vertex(m,v((uv.x-0.5)*grid.w,(0.5-uv.y)*grid.h,z),float3_0,float2 { uv.x,1-uv.y });
    id
}

fn cut(a: Site, b: Site, x: bool) -> f32 {
    if a.inside { span(a,b,x) } else { 1-span(b,a,x) }
}

fn vertices(m: Mesh&, grid: Grid, sites: Site[:], p: const f32[:], depth: f32) {
    let pitch = grid.nx+2;
    for y in (grid.ny+2) {
        for x in (grid.nx+2) {
            let i = y*pitch+x;
            let a = sites[i];
            if a.inside {
                let z = depth*(grid.h/grid.ny)*sqrt(p[i]);
                sites[i].front = point(m,grid,x,y,z);
                point(m,grid,x,y,-z);
            }
            if x+1 < pitch && a.inside != sites[i+1].inside {
                sites[i].right = point(m,grid,x+cut(a,sites[i+1],true),y,0);
            }
            if y+1 < grid.ny+2 && a.inside != sites[i+pitch].inside {
                sites[i].down = point(m,grid,x,y+cut(a,sites[i+pitch],false),0);
            }
        }
    }
}

struct Pair { front: i32, back: i32 }

// Walk each clipped square CCW, starting at an interior vertex. The back
// uses the very same rim indices in reverse order. Joining occupied
// diagonals keeps one-pixel strokes connected without a point contact.
fn square(m: Mesh&, s: const Site[:], i: i64, pitch: i64, odd: bool) {
    let corners = [s[i].front,s[i+pitch].front,s[i+pitch+1].front,s[i+1].front];
    let cuts = [s[i].down,s[i+pitch].right,s[i+1].down,s[i].right];
    var start: i64 = 0;
    while start < 4 && corners[start] < 0 { start += 1; }
    if start == 4 { return; }
    if odd && start == 0 && corners[1] >= 0 { start = 1; }
    var rim: Pair[8] = [Pair { -1,-1 };8];
    var n: i64 = 0;
    for offset in 4 {
        let j = (start+offset)%4;
        if corners[j] >= 0 {
            rim[n] = Pair { corners[j],corners[j]+1 };
            n += 1;
        }
        if cuts[j] >= 0 {
            rim[n] = Pair { cuts[j],cuts[j] };
            n += 1;
        }
    }
    for j in 2..n {
        mesh_face(m,rim[0].front,rim[j-1].front,rim[j].front);
        mesh_face(m,rim[0].back,rim[j].back,rim[j-1].back);
    }
}

fn shade(m: Mesh&, first: i64, face: i64, sites: const Site[:], p: const f32[:],
         pitch: i64, aspect: f32, depth: f32) {
    // At the rim, front and back contributions cancel along Z.
    for f in m.faces[face..] {
        let a = m.positions[f.x];
        let normal = cross(m.positions[f.y]-a,m.positions[f.z]-a);
        m.normals[f.x] += normal;
        m.normals[f.y] += normal;
        m.normals[f.z] += normal;
    }
    for &normal in m.normals[first..] { normal = normalize(normal); }
    // Differentiate the squared-depth field. This avoids narrow rim
    // triangles biasing the direction of the adjacent smooth surface.
    for a,i in sites {
        if !a.inside { continue; }
        let l = span(a,sites[i-1]);
        let r = span(a,sites[i+1]);
        let t = span(a,sites[i-pitch],false);
        let b = span(a,sites[i+pitch],false);
        let dx = ((p[i+1]-p[i])*l/r+(p[i]-p[i-1])*r/l)/(l+r);
        let dy = ((p[i+pitch]-p[i])*t/b+(p[i]-p[i-pitch])*b/t)/(t+b);
        let n = normalize(v(-dx/aspect,dy,2*sqrt(p[i])/depth));
        m.normals[a.front] = n;
        m.normals[a.front+1] = v(n.x,n.y,-n.z);
    }
}

fn smooth(m: Mesh&, first: i64, face: i64, sites: const Site[:]) {
    // Average compatible directions. Give the opposite sides of a
    // narrow limb zero influence on one another.
    var sums: float3[>..] = [];
    sums.resize(m.positions.len-first,float3_0);
    for pass in 4 {
        for &s in sums { s = float3_0; }
        for f in m.faces[face..] {
            let a = m.normals[f.x];
            let b = m.normals[f.y];
            let c = m.normals[f.z];
            let ab = max(0.0,dot(a,b));
            let bc = max(0.0,dot(b,c));
            let ca = max(0.0,dot(c,a));
            sums[f.x-first] += b*ab+c*ca;
            sums[f.y-first] += c*bc+a*ab;
            sums[f.z-first] += a*ca+b*bc;
        }
        for &n,j in m.normals[first..] {
            n = mesh_unit(6*n+sums[j],n);
        }
    }

    // Reuse the workspace for one safe direction per vertex.
    // A vertex at a very narrow crease may see two nearly opposing
    // faces. Tilt its normal towards the fan's common outward axis.
    // Use +/-Z on the sheets and the edge from foreground to background on
    // the rim. Every face in this fan projects positively on that axis.
    for a in sites {
        if a.front >= 0 {
            sums[a.front-first] = v(0,0,1);
            sums[a.front+1-first] = v(0,0,-1);
        }
        let sign: f32 = if a.inside { 1 } else { -1 };
        if a.right >= 0 { sums[a.right-first] = v(sign,0,0); }
        if a.down >= 0 { sums[a.down-first] = v(0,-sign,0); }
    }
    for f in m.faces[face..] {
        let a = m.positions[f.x];
        let normal = cross(m.positions[f.y]-a,m.positions[f.z]-a);
        for id in [f.x,f.y,f.z] {
            let axis = sums[id-first];
            let tilt = dot(axis,normal);
            let d = dot(m.normals[id],normal);
            if d <= 0 { m.normals[id] += axis*(0.01-d/tilt); }
        }
    }
    for &normal in m.normals[first..] { normal = normalize(normal); }
}

// Append one closed surface per retained component. UVs follow the source
// image on both sides. A failed request leaves the destination unchanged.
fn inflate(m: Mesh&, mask: const u8[:], width: i64, height: i64, height_m: f32,
           depth: f32 = 1, resolution: i64 = 128) -> const u8[:] {
    if !valid_size(width,height) || mask.len != width*height { return "invalid silhouette dimensions"; }
    if !(height_m >= 0.0001 && height_m <= 10000) { return "invalid image height in metres"; }
    if !(depth >= 0.25 && depth <= 2) { return "depth must be between 0.25 and 2"; }
    if resolution < 48 || resolution > 192 { return "resolution must be between 48 and 192"; }
    let first = m.positions.len;
    if first != m.normals.len || first != m.uvs.len ||
       (m.uvs1.len > 0 && first != m.uvs1.len) || (m.colors.len > 0 && first != m.colors.len) {
        return "each destination vertex needs a normal and a UV";
    }
    let longest = max(width,height);
    let n = min(longest,resolution);
    let nx = max(1,(width*n+longest/2)/longest);
    let ny = max(1,(height*n+longest/2)/longest);
    let pitch = nx+2;
    var sites: Site[>..] = [];
    sites.resize(pitch*(ny+2),Site {});
    let count = sample(sites[..],mask,width,height,nx,ny);
    if count < 0 { return "expected a binary mask"; }
    if count == 0 { return "empty silhouette"; }
    var p: f32[>..] = [];
    p.resize(sites.len,0);
    let grid = Grid { nx,ny,height_m*width/height,height_m };
    let aspect = (grid.w/nx)/(grid.h/ny);
    torsion(p[..],sites[..],pitch,aspect,count);
    for a,i in sites {
        if a.inside && !mesh_positive(p[i]) { return "invalid silhouette depth"; }
    }
    let face = m.faces.len;
    vertices(m,grid,sites[..],p[..],depth);
    for y in (ny+1) {
        for x in (nx+1) { square(m,sites[..],y*pitch+x,pitch,(x+y)%2 == 1); }
    }
    shade(m,first,face,sites[..],p[..],pitch,aspect,depth);
    smooth(m,first,face,sites[..]);
    ""
}
