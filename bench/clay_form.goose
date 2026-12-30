// Terracotta cub. Save this project to edit a stroke by index.
namespace portrait;
import shot from "../src";

let mirror = clay::Plane { float3 { 1,0,0 } };

fn sculpt(s: clay::Session&, voxel: f32) {
    let grid = clay::Grid { voxel: voxel,feature: 0.075 };
    assert(clay::sphere(s,grid,float3_0,0.8) == "");
    // Cheeks, ears and muzzle.
    let cheek = clay::Brush { tool: clay::Tool.Add,radius: 0.38,strength: 0.34,mirror: mirror };
    assert(clay::stroke(s,cheek,[v(0.39,-0.17,0.69)]) == "");
    let ear = clay::Brush { tool: clay::Tool.Add,radius: 0.42,strength: 1,mirror: mirror };
    assert(clay::stroke(s,ear,[v(0.69,0.56,0)]) == "");
    let bowl = clay::Brush { tool: clay::Tool.Carve,radius: 0.25,strength: 0.97,mirror: mirror };
    assert(clay::stroke(s,bowl,[v(0.73,0.604,0.218)]) == "");
    assert(clay::stroke(s,clay::Brush { tool: clay::Tool.Add,radius: 0.4,strength: 0.32 },
                        [v(0,-0.175,0.79)]) == "");
    let nose = clay::Brush { tool: clay::Tool.Pull,radius: 0.235,strength: 0.94,spacing: 0.2 };
    assert(clay::stroke(s,nose,[v(0,-0.06,0.84),v(0,-0.072,1.04)]) == "");
    let protect = clay::Brush { tool: clay::Tool.Mask,radius: 0.22,strength: 1,falloff: 0.42 };
    assert(clay::stroke(s,protect,[v(0,-0.06,1)]) == "");
    // Eye sockets, smile and a final polish.
    let eyes = clay::Brush { tool: clay::Tool.Carve,radius: 0.21,strength: 0.82,mirror: mirror };
    assert(clay::stroke(s,eyes,[v(0.311,0.174,0.72)]) == "");
    let smile = clay::Brush { tool: clay::Tool.Carve,radius: 0.087,strength: 0.32,mirror: mirror };
    assert(clay::stroke(s,smile,[v(0,-0.282,0.838),v(0.105,-0.31,0.812),
                                 v(0.19,-0.307,0.78),v(0.28,-0.26,0.78),v(0.323,-0.208,0.806)]) == "");
    let polish = clay::Brush { mirror: mirror, tool: clay::Tool.Smooth,radius: 0.43,strength: 1,falloff: 0.55,spacing: 0.22 };
    assert(clay::stroke(s,polish,[v(0,-0.04,0.73),v(0.4,-0.04,0.73)]) == "");
}
