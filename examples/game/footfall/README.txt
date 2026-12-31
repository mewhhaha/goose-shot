FOOTFALL  /  Goose Shot

Unzip this folder, import project.godot into Godot 4.7.2 and press F5.
You can also run godot --path . here. The project reads the three GLBs
directly. Keep them beside project.godot when sharing the folder.

Choose a dog, cat or horse with 1, 2 or 3. The animal changes without
losing your place in the clip. Space pauses or plays. Drag the slider
to scrub or step one frame at a time with the arrow keys. R replays.
V switches between trail, profile and front views. S cycles normal,
half and quarter speed. C highlights the feet near the ground.

To try a different performance, run this in the Goose Shot checkout.

./goose-shot rig/footfall --set stage=0 --set animal=0 --set strength=0.4 --set impact=0.8 --export-animation build/dip.glb

Copy dip.glb here. Open main.tscn and select the Footfall root. Set
Dog Clip in the inspector to dip.glb and run again. Choose animal=1
for Cat Clip or animal=2 for Horse Clip. Use a single animation on
the Footfall rig with the original joint names, coat and proportions.
The controls read the clip duration and step at 60 frames per second.

The GLBs also work separately. Rigid socket nodes such as ForeL or
Head follow the skinned joints. Attach props to those sockets. The
contact rings are a height guide for this flat trail.

Code and models are distributed under the enclosed LICENSE.
