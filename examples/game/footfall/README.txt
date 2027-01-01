FOOTFALL  /  Goose Shot

Unzip this folder, import project.godot into Godot 4.7.2 and press F5.
You can also run godot --path . here.

Choose a dog, cat or horse with 1, 2 or 3. Press G to switch between
Walk + trot and Gallop. Both switches keep your place in the clip.
Space pauses or plays. Drag the slider to scrub or step one frame at
a time with the arrow keys. R replays. V switches between trail, side
and front views. S cycles normal, half and quarter speed. C highlights
the feet near the ground.

To try other performances, run either command in a Goose Shot checkout.

./goose-shot rig/footfall --set stage=0 --set animal=0 --set strength=0.4 --set impact=0.8 --export-animation build/dip.glb
./goose-shot rig/footfall --set stage=0 --set animal=0 --set gait=3 --set lead_left=1 --export-animation build/left.glb

Copy the new GLB here under its own name. Open main.tscn and select the
Footfall root. Set Dog Clip to dip.glb or Dog Gallop to left.glb in the
inspector. Enable Start Galloping to play the run first. Choose animal=1
for the cat or animal=2 for the horse. Use one animation on the Footfall
rig with the original joint names, coat and proportions. The controls
read the clip duration and step at 60 frames per second.

Each original GLB works on its own. Each -gallop.gltf reads the matching
GLB for its mesh, skin and coat texture. Keep this pair under the original
names. For a self-contained gallop, export with gait=3 as shown above.

Rigid socket nodes such as ForeL or Head follow the skinned joints.
Attach props to those sockets. The contact rings are a height guide for
this flat trail. On the galloping horse, each ring sits under the front
edge of the hoof so the heel can lift over a planted toe. In other clips
the ring follows the centre of the sole. Between gallop keys the player
corrects foot placement during slow motion. Standalone files use standard glTF interpolation.

The paws are solid. Toe lines and pads are painted in the coat texture.
Keep meadow.jpg in the project folder for the trail background.

Code, textures and models are distributed under the enclosed LICENSE.
