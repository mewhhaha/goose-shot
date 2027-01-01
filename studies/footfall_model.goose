// Motion on top of the anatomical rig. Each ear pivots about its base.
// The markings and eyes follow the same head as the skinned muzzle.
namespace footfall;
import .footfall_cat;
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

fn portrait(s: Scene&, kind: i64, ids: quad::Ids, h: f32, t: f32, take: const Take&) {
    let head = add_node(s,ids.head,Transform { scale:rgb(if kind == CAT { cat_face_scale*h } else { h }) },"Portrait");
    let blink = fade(min(abs(t-0.87),abs(t-3.18)),0.081,0.009);
    if kind == DOG { dog_portrait(s,head,blink,take); }
    else if kind == CAT { cat_portrait(s,head,blink,take); }
    else { horse_portrait(s,head,ids,h,blink,take); }
}

fn show(s: Scene&, m: const Mesh&, binding: const weights::Binding&, actor: const rig::Skeleton&, shape: quad::Shape) {
    let names = quad::labels(shape);
    for &joint,i in actor.joints {
        let pose0 = rig::combine(joint.bind,joint.delta);
        assert(add_node(s,joint.parent,Transform { pose0.translation,pose0.rotation },names[i]) == i);
    }
    let fur = finish(s,"Markings",float3_1);
    let issue = rig::attach(s,actor,m,binding.weights,fur,"Coat");
    if issue != "" { fail(issue); }
}
