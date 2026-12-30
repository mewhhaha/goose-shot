namespace fracture;
import .fracture;
import .rigid_bonds;

// Each shared face occurs once, in stable site order. Accumulate a fan of
// triangles in the normalized double-precision coordinates used by the
// cutter. Multiply by the scale only after taking the area-weighted mean.
fn bonds(out: rigid::Bond[>..]&, stone: const Block&, strength: f32, first: i64 = 0) -> bool {
    if !mesh_positive(strength) || first < 0 || first > 2147483647-stone.pieces.len ||
       stone.pieces.len < 1 || stone.pieces.len > 128 || !(stone.scale > 0) { return false; }
    var built: rigid::Bond[>..] = [];
    for f in stone.faces {
        if f.neighbor == -1 { continue; }
        if f.owner < 0 || f.neighbor <= f.owner || f.neighbor >= stone.pieces.len ||
           f.count < 3 || f.first < 0 || f.count > stone.corners.len-f.first { return false; }
        let ids = stone.corners[f.first..f.first+f.count];
        for id in ids { if id < 0 || id >= stone.points.len { return false; } }
        let x = stone.points[ids[0]];
        var moment = double3_0;
        var total: f64 = 0;
        for i in 2..ids.len {
            let y = stone.points[ids[i-1]];
            let z = stone.points[ids[i]];
            let twice = length(cross(y-x,z-x));
            moment += (x+y+z)*twice;
            total += twice;
        }
        let area = (0.5*total*stone.scale*stone.scale) as f32;
        if !mesh_positive(area) || !mesh_positive(area*strength) { return false; }
        let point = moment*(stone.scale/(3*total));
        let a = rigid::Anchor { narrow(point-wide(stone.pieces[f.owner].center)) };
        let b = rigid::Anchor { narrow(point-wide(stone.pieces[f.neighbor].center)) };
        if !rigid::valid_anchor(a) || !rigid::valid_anchor(b) { return false; }
        built.push(rigid::Bond { first+f.owner,first+f.neighbor,a,b,area,strength,first });
    }
    out.append(built[..]);
    true
}
