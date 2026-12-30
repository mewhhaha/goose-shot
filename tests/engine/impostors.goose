import shot from "../../src";

// An asymmetric orchard prop with an offset root and a gap in its crown.
fn main() {
    var s = Scene {};
    let pivot = v(0.23,0.12,-0.17);
    var trunk = Mesh {};
    cylinder(trunk,0.14,1.58,12,true);
    let wood = add_mesh(s,trunk);
    let bark = add_material(s,Material { albedo: v(0.65,0.32,0.14),roughness: 1,emission: v(0.05,0.03,0.01) });
    instance(s,wood,at(pivot+v(0,0.79,0)),bark);
    instance(s,wood,Transform { pivot+v(-0.25,1.15,0),spin(v(0,0,1),0.83),v(0.64,0.59,0.64) },bark);
    instance(s,wood,Transform { pivot+v(0.27,0.94,0.10),spin(v(0,0,1),-0.89),v(0.56,0.61,0.56) },bark);
    var crown = Mesh {};
    sphere(crown,1,3);
    let leaf = add_mesh(s,crown);
    instance(s,leaf,Transform { translation: pivot+v(-0.43,1.56,0.08),scale: v(0.55,0.46,0.54) },
             Material { albedo: v(0.30,0.66,0.08),roughness: 1,emission: v(0.024,0.05,0.007) });
    instance(s,leaf,Transform { translation: pivot+v(0.16,1.92,-0.17),scale: v(0.56,0.55,0.64) },
             Material { albedo: v(0.50,0.83,0.13),roughness: 1,emission: v(0.04,0.065,0.01) });
    instance(s,leaf,Transform { translation: pivot+v(0.69,1.25,0.18),scale: v(0.38,0.26,0.40) },
             Material { albedo: v(0.88,0.41,0.06),roughness: 1,emission: v(0.07,0.033,0.005) });
    assert(save_scene(s,"build/engine/impostors/orchard.glb") == "");
    directional(s,v(-0.35,-0.7,-0.65),0,rgb(3.0));
    directional(s,v(0.46,-0.32,0.7),0,rgb(1.2));
    var image = sprite::Sheet {};
    var normal = sprite::Sheet {};
    var depth = sprite::Sheet {};
    var ring = impostor::RingBake { image };
    for count in [1,12] {
        let options = impostor::Ring { views: count,size: 128,pivot: pivot,spp: 4,jobs: 2 };
        assert(impostor::bake_ring(ring,s,[],options) == "");
        assert(impostor::save_ring(ring,if count == 1 { "build/engine/impostors/single.png" }
                                       else { "build/engine/impostors/ring.png" }) == "");
    }
    var oct = impostor::OctBake { image,normal,depth };
    for hemi in [false,true] {
        let config = impostor::Octahedral { grid: 9,size: 128,pivot: pivot,hemisphere: hemi,spp: 4 };
        assert(impostor::bake_oct(oct,s,[],config) == "");
        assert(impostor::save_oct(oct,if hemi { "build/engine/impostors/upper.png" }
                                      else { "build/engine/impostors/full.png" }) == "");
    }
}
