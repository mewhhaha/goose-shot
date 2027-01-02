// Motion on top of the anatomical rig. Each ear pivots about its base.
// The markings and eyes follow the same head as the skinned muzzle.
namespace footfall;
import .footfall_coat;
import .footfall_dog;
import .footfall_horse;
import .footfall_trail;
import shot from "../src";

fn sculpt(m: Mesh&, binding: weights::Binding&, actor: const rig::Skeleton&,
          shape: quad::Shape, ids: quad::Ids, kind: i64) {
    if kind == DOG { dog_sculpt(m,binding,actor,shape,ids); }
    else if kind == CAT { cat_sculpt(m,binding,actor,shape,ids); }
    else { horse_sculpt(m,binding,actor,shape,ids); }
}

// Keep the expensive work in the standing pose. Only the joint matrices
// change between frames of the same film.
fn prepare(s: Scene&, mesh: Mesh&, binding: weights::Binding&, pixels: float3[>..]&,
           actor: const rig::Skeleton&, shape: quad::Shape, ids: quad::Ids, kind: i64) -> i32 {
    if mesh.positions.len == 0 {
        sculpt(mesh,binding,actor,shape,ids,kind);
        dress(mesh,binding,actor,shape,ids,kind,pixels);
    }
    let image = texture::image(s,coat_size,coat_size);
    s.texels.append(pixels);
    image
}

fn portrait(s: Scene&, kind: i64, ids: quad::Ids, h: f32, t: f32, take: const Take&) {
    let head = add_node(s,ids.head,Transform { scale:rgb(if kind == CAT { cat_face_scale*h } else { h }) },"Portrait");
    let blink = fade(min(abs(t-0.87),abs(t-3.18)),0.081,0.009);
    if kind == DOG { dog_portrait(s,head,blink,take); }
    else if kind == CAT { cat_portrait(s,head,blink,take); }
    else { horse_portrait(s,head,ids,h,blink,take); }
}

fn show(s: Scene&, m: const Mesh&, binding: const weights::Binding&, actor: const rig::Skeleton&,
        shape: quad::Shape, image: i32 = -1, fill: bool = false) {
    let names = quad::labels(shape);
    for &joint,i in actor.joints {
        let pose0 = rig::combine(joint.bind,joint.delta);
        assert(add_node(s,joint.parent,Transform { pose0.translation,pose0.rotation },names[i]) == i);
    }
    let fur = finish(s,"Markings",float3_1,if shape.hoof { 0.539 } else { 0.724 });
    s.materials[fur].texture = image;
    // A broad white reflection can wash out the greyhound's black legs.
    if !shape.hoof && !quad::feline(shape) { s.materials[fur].specular = 0.39; }
    if fill {
        // Soft light reflected from the dry grass, tinted by the coat.
        s.materials[fur].emission = v(0.149,0.122,0.097);
        s.materials[fur].emission_texture = image;
    }
    let issue = rig::attach(s,actor,m,binding.weights,fur,"Coat");
    if issue != "" { fail(issue); }
}
