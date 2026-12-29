// The same static film as bloodshot/pottery.blood. Decode the shared
// geometry once, then let the regular film CLI validate and render it.
import .fixture;
import shot from "../src";

var pottery = Scene {};

fn draw(s: Scene&, f: Frame) {
    s.positions.append(pottery.positions);
    s.normals.append(pottery.normals);
    s.uvs.append(pottery.uvs);
    s.faces.append(pottery.faces);
    s.meshes.append(pottery.meshes);
    s.materials.append(pottery.materials);
    s.instances.append(pottery.instances);
    s.lights.append(pottery.lights);
    s.camera = pottery.camera;
    s.environment = pottery.environment;
    s.materials[0].roughness = 0.55;
}

fn main() {
    fixture(pottery, "build/bloodshot/pottery.mesh", false);
    film(Film {
        title: "Pottery", frames: 60, fps: 60,
        render: Render { width: 1920, height: 1080, jobs: 4, spp: 4, bounces: 1 }
    }, draw);
}
