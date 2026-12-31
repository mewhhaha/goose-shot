# Game asset features and pull requests

The [game asset roadmap](https://github.com/mewhhaha/goose-shot/issues/1) began with a row of
dominoes. Its 88 feature issues cover the work between building a scene in
Goose and using it in a game. Choose a guide to try the feature, an issue
to see the acceptance checks or a pull request to inspect the code and review.

[Start with a playable project](game_pipeline.md) · [Agent workflows](agent_features.md) · [Run the engine checks](engine_checks.md) · [See the combined examples](#combined-examples-and-follow-up-fixes)

- [Character animation in 0.3.0](#character-animation-in-030)
- [Bring a scene into a game](#bring-a-scene-into-a-game)
- [Rig and animate a character](#rig-and-animate-a-character)
- [Model and sculpt](#model-and-sculpt)
- [Build a body and fit clothing](#build-a-body-and-fit-clothing)
- [Paint and bake a prop](#paint-and-bake-a-prop)
- [Write shaders and preview lighting](#write-shaders-and-preview-lighting)
- [Generate and stream a landscape](#generate-and-stream-a-landscape)
- [Simulate movement and impacts](#simulate-movement-and-impacts)
- [Deliver sprites and cutscenes](#deliver-sprites-and-cutscenes)

## Character animation in 0.3.0

[Try the strength controls](https://mewhhaha.github.io/goose-shot/postmark.html)
on Postmark’s waving arm. The browser runs the film’s Goose pose solver.
Choose **Save GLB** to take all 181 poses into a game. The downloadable
[Godot replay](postmark.md) includes the compact and tall walks.

[Animate from key poses in JSON](poses.md) with planted feet and hands
that reach a point. [Review the motion](motion.md) for snaps, slides and
loop seams before exporting it.

[Compare the Footfall gallops](https://mewhhaha.github.io/goose-shot/footfall.html).
The dog and cat use a rotary gallop. The horse leads on the same side
at the front and back. Check [the recordings and limitations](gallop.md#compare-with-moving-animals)
before adapting any of the three to a different animal.

| Guide | Issue | Pull request |
| --- | ---: | ---: |
| [Build a biped, pin a foot and drive a joint against a load](body.md) | [#236](https://github.com/mewhhaha/goose-shot/issues/236) | [#242](https://github.com/mewhhaha/goose-shot/pull/242) |
| [Shape the courier’s face and expressions](postmark.md) | [#238](https://github.com/mewhhaha/goose-shot/issues/238) | [#243](https://github.com/mewhhaha/goose-shot/pull/243) |
| [Animate weighted surfaces alongside rigid props](rigging.md#animate-weighted-surfaces-and-rigid-props) | [#237](https://github.com/mewhhaha/goose-shot/issues/237) | [#244](https://github.com/mewhhaha/goose-shot/pull/244) |
| [Watch opposing muscles lift and brake a weight](catch.md) | [#241](https://github.com/mewhhaha/goose-shot/issues/241) | [#245](https://github.com/mewhhaha/goose-shot/pull/245) |
| [Measure a stride, a lift and a hit from agent recipes](recipes.md#pose-a-character-and-measure-effort) | [#240](https://github.com/mewhhaha/goose-shot/issues/240) | [#246](https://github.com/mewhhaha/goose-shot/pull/246) |
| [Keep a hand clear of the head](body.md#keep-a-hand-clear-of-an-obstacle) | [#247](https://github.com/mewhhaha/goose-shot/issues/247) | [#249](https://github.com/mewhhaha/goose-shot/pull/249) |
| [Limit shoulder swing and twist](body.md#limit-a-shoulder-in-its-bind-frame) | [#248](https://github.com/mewhhaha/goose-shot/issues/248) | [#250](https://github.com/mewhhaha/goose-shot/pull/250) |
| [Fit clothing and animate two courier builds](postmark.md) | [#239](https://github.com/mewhhaha/goose-shot/issues/239) | [#251](https://github.com/mewhhaha/goose-shot/pull/251) |
| [Generate editable biped skin weights](body_weights.md) | [#252](https://github.com/mewhhaha/goose-shot/issues/252) | [#253](https://github.com/mewhhaha/goose-shot/pull/253) |
| [Change a pose in the browser and export the clip](postmark.md) | [#240](https://github.com/mewhhaha/goose-shot/issues/240) | [#257](https://github.com/mewhhaha/goose-shot/pull/257) |
| [Measure a four-legged skeleton and pin a foot](quad.md) | [#254](https://github.com/mewhhaha/goose-shot/issues/254) | [#261](https://github.com/mewhhaha/goose-shot/pull/261) |
| [Change from a walk to a trot with planted feet](gait.md) | [#255](https://github.com/mewhhaha/goose-shot/issues/255) | [#262](https://github.com/mewhhaha/goose-shot/pull/262) |
| [Absorb an impulse through a four-legged stance](gait.md#absorb-a-timed-impact) | [#259](https://github.com/mewhhaha/goose-shot/issues/259) | [#263](https://github.com/mewhhaha/goose-shot/pull/263) |
| [Generate editable weights for a quadruped](quad_weights.md) | [#258](https://github.com/mewhhaha/goose-shot/issues/258) | [#265](https://github.com/mewhhaha/goose-shot/pull/265) |
| [Fit a continuous skin to a dog, a cat and a horse](footfall.md) | [#256](https://github.com/mewhhaha/goose-shot/issues/256) | [#266](https://github.com/mewhhaha/goose-shot/pull/266) |
| [Play three different builds in Godot](footfall.md#replay-a-clip-in-godot) | [#264](https://github.com/mewhhaha/goose-shot/issues/264) | [#269](https://github.com/mewhhaha/goose-shot/pull/269) |
| [Solve rotary and transverse gallops](gallop.md) | [#268](https://github.com/mewhhaha/goose-shot/issues/268) | [#271](https://github.com/mewhhaha/goose-shot/pull/271) |
| [Shape the running poses on both leads](footfall.md#examine-a-stride) | [#268](https://github.com/mewhhaha/goose-shot/issues/268) | [#273](https://github.com/mewhhaha/goose-shot/pull/273) |
| [Sample dense animation keys for slow motion](footfall.md#export-for-slow-motion) | [#272](https://github.com/mewhhaha/goose-shot/issues/272) | [#274](https://github.com/mewhhaha/goose-shot/pull/274) |
| [Compare the exported soles and coat with recorded strides](run_measurements.md) | [#267](https://github.com/mewhhaha/goose-shot/issues/267) | [#275](https://github.com/mewhhaha/goose-shot/pull/275) |
| [Run the same motion code in WebAssembly](footfall.md#inspect-a-pose-in-the-browser) | [#260](https://github.com/mewhhaha/goose-shot/issues/260) | [#276](https://github.com/mewhhaha/goose-shot/pull/276) |
| [Change gaits in a running Godot scene](footfall.md#replay-a-clip-in-godot) | [#270](https://github.com/mewhhaha/goose-shot/issues/270) | [#277](https://github.com/mewhhaha/goose-shot/pull/277) |
| [Save a custom run and its contact data](footfall.md#inspect-a-pose-in-the-browser) | [#260](https://github.com/mewhhaha/goose-shot/issues/260) | [#278](https://github.com/mewhhaha/goose-shot/pull/278) |
| [Inspect contacts and compare recorded strides](footfall.md#inspect-a-pose-in-the-browser) | [#260](https://github.com/mewhhaha/goose-shot/issues/260) | [#279](https://github.com/mewhhaha/goose-shot/pull/279) |
| [Measure slide at and between keys in Blender](run_measurements.md#check-playback-in-blender) | [#267](https://github.com/mewhhaha/goose-shot/issues/267) | [#280](https://github.com/mewhhaha/goose-shot/pull/280) |
| [See how a silhouette measurement is drawn](https://mewhhaha.github.io/goose-shot/footfall.html#dog-209-crossover) | [#260](https://github.com/mewhhaha/goose-shot/issues/260) | [#281](https://github.com/mewhhaha/goose-shot/pull/281) |
| [Check footfalls on an earlier stride](run_measurements.md#check-an-earlier-stride-in-each-recording) | [#282](https://github.com/mewhhaha/goose-shot/issues/282) | [#283](https://github.com/mewhhaha/goose-shot/pull/283) |
| [Compare a local recording and a new render side by side](run_measurements.md#step-through-the-footage-beside-the-render) | [#282](https://github.com/mewhhaha/goose-shot/issues/282) | [#285](https://github.com/mewhhaha/goose-shot/pull/285) |
| [Trace a cat’s tail, back and stride through 26 images](run_measurements.md#trace-the-cat-in-26-images) | [#284](https://github.com/mewhhaha/goose-shot/issues/284) | [#287](https://github.com/mewhhaha/goose-shot/pull/287) |
| [Choose the lead and check the left and right limbs](gallop.md) | [#288](https://github.com/mewhhaha/goose-shot/issues/288) | [#290](https://github.com/mewhhaha/goose-shot/pull/290) |
| [Tune the weights around a running animal’s joints](quad_weights.md#fit-a-running-animal) | [#289](https://github.com/mewhhaha/goose-shot/issues/289) | [#291](https://github.com/mewhhaha/goose-shot/pull/291) |
| [Find holes or intersections in an animated skin](engine_checks.md#inspect-the-footfall-coat-in-blender) | [#292](https://github.com/mewhhaha/goose-shot/issues/292) | [#293](https://github.com/mewhhaha/goose-shot/pull/293) |
| [Model a greyhound, tabby and racehorse around shared joints](footfall.md#change-the-body-plan) | [#286](https://github.com/mewhhaha/goose-shot/issues/286) | [#296](https://github.com/mewhhaha/goose-shot/pull/296) |
| [Time dense animation exports and compare exact GLBs](https://github.com/mewhhaha/goose-shot/blob/main/bench/results/skin-export.md) | [#294](https://github.com/mewhhaha/goose-shot/issues/294) | [#297](https://github.com/mewhhaha/goose-shot/pull/297) |

## Bring a scene into a game

| Guide | Issue | Pull request |
| --- | ---: | ---: |
| [Check an exported scene in Godot](interchange.md#test-cascade-in-a-game-engine) | [#2](https://github.com/mewhhaha/goose-shot/issues/2) | [#90](https://github.com/mewhhaha/goose-shot/pull/90) |
| [Keep the hierarchy, pivots and empty sockets](interchange.md#named-nodes-and-sockets) | [#3](https://github.com/mewhhaha/goose-shot/issues/3) | [#93](https://github.com/mewhhaha/goose-shot/pull/93) |
| [Bind collision shapes to game objects](rigid.md#collision-shapes-in-game-engines) | [#4](https://github.com/mewhhaha/goose-shot/issues/4) | [#96](https://github.com/mewhhaha/goose-shot/pull/96) |
| [Reduce triangle counts at a distance](lod.md) | [#10](https://github.com/mewhhaha/goose-shot/issues/10) | [#161](https://github.com/mewhhaha/goose-shot/pull/161) |
| [Report costs and enforce platform budgets](budgets.md) | [#11](https://github.com/mewhhaha/goose-shot/issues/11) | [#129](https://github.com/mewhhaha/goose-shot/pull/129) |
| [Rebuild only the assets that changed](assets.md) | [#12](https://github.com/mewhhaha/goose-shot/issues/12) | [#132](https://github.com/mewhhaha/goose-shot/pull/132) |
| [Register a custom Goose importer](readers.md) | [#70](https://github.com/mewhhaha/goose-shot/issues/70) | [#135](https://github.com/mewhhaha/goose-shot/pull/135) |
| [Convert units, coordinate systems and mesh data](mesh_convert.md) | [#71](https://github.com/mewhhaha/goose-shot/issues/71) | [#137](https://github.com/mewhhaha/goose-shot/pull/137) |

## Rig and animate a character

| Guide | Issue | Pull request |
| --- | ---: | ---: |
| [Import an editable skeleton and its bind mesh](characters.md#select-a-skin-and-inspect-the-bind) | [#20](https://github.com/mewhhaha/goose-shot/issues/20) | [#115](https://github.com/mewhhaha/goose-shot/pull/115) |
| [Transfer weights to another mesh](rigging.md#transfer-a-binding-to-a-new-mesh) | [#21](https://github.com/mewhhaha/goose-shot/issues/21) | [#95](https://github.com/mewhhaha/goose-shot/pull/95) |
| [Reach a target within joint limits](rigging.md#reach-with-joint-limits) | [#22](https://github.com/mewhhaha/goose-shot/issues/22) | [#92](https://github.com/mewhhaha/goose-shot/pull/92) |
| [Read BVH motion capture](bvh.md) | [#24](https://github.com/mewhhaha/goose-shot/issues/24) | [#108](https://github.com/mewhhaha/goose-shot/pull/108) |
| [Retarget a walk and pin the feet](retarget.md) | [#23](https://github.com/mewhhaha/goose-shot/issues/23) | [#111](https://github.com/mewhhaha/goose-shot/pull/111) |
| [Export skinned animation and inverse bind matrices](interchange.md#export-an-editable-rig) | [#5](https://github.com/mewhhaha/goose-shot/issues/5) | [#99](https://github.com/mewhhaha/goose-shot/pull/99) |
| [Save named clips and root motion](interchange.md#named-actions-and-root-motion) | [#6](https://github.com/mewhhaha/goose-shot/issues/6) | [#101](https://github.com/mewhhaha/goose-shot/pull/101) |
| [Layer a masked action over a walk](actions.md) | [#16](https://github.com/mewhhaha/goose-shot/issues/16) | [#102](https://github.com/mewhhaha/goose-shot/pull/102) |
| [Key translation, rotation and scale independently](interchange.md#independent-keyframe-tracks) | [#18](https://github.com/mewhhaha/goose-shot/issues/18) | [#103](https://github.com/mewhhaha/goose-shot/pull/103) |
| [Trigger events and track active intervals](events.md) | [#17](https://github.com/mewhhaha/goose-shot/issues/17) | [#98](https://github.com/mewhhaha/goose-shot/pull/98) |
| [Animate editable morph targets](interchange.md#export-editable-shapes) | [#7](https://github.com/mewhhaha/goose-shot/issues/7) | [#105](https://github.com/mewhhaha/goose-shot/pull/105) |
| [Time mouth shapes to dialogue](dialogue.md) | [#19](https://github.com/mewhhaha/goose-shot/issues/19) | [#107](https://github.com/mewhhaha/goose-shot/pull/107) |

## Model and sculpt

| Guide | Issue | Pull request |
| --- | ---: | ---: |
| [Cut, slide, bridge and dissolve edge loops](cage.md) | [#61](https://github.com/mewhhaha/goose-shot/issues/61) | [#133](https://github.com/mewhhaha/goose-shot/pull/133) |
| [Extrude, mirror and apply proportional edits](cage_shape.md) | [#62](https://github.com/mewhhaha/goose-shot/issues/62) | [#136](https://github.com/mewhhaha/goose-shot/pull/136) |
| [Subdivide a quad cage and control creases](subdivision.md) | [#63](https://github.com/mewhhaha/goose-shot/issues/63) | [#138](https://github.com/mewhhaha/goose-shot/pull/138) |
| [Sculpt and remesh digital clay](clay.md) | [#64](https://github.com/mewhhaha/goose-shot/issues/64) | [#142](https://github.com/mewhhaha/goose-shot/pull/142) |
| [Project a new quad layout onto a sculpt](retopo.md) | [#65](https://github.com/mewhhaha/goose-shot/issues/65) | [#151](https://github.com/mewhhaha/goose-shot/pull/151) |
| [Edit broad forms while preserving fine relief](multires.md) | [#66](https://github.com/mewhhaha/goose-shot/issues/66) | [#154](https://github.com/mewhhaha/goose-shot/pull/154) |
| [Bevel selected edges](bevel.md) | [#40](https://github.com/mewhhaha/goose-shot/issues/40) | [#157](https://github.com/mewhhaha/goose-shot/pull/157) |
| [Generate UV islands and pack an atlas](unwrap.md) | [#39](https://github.com/mewhhaha/goose-shot/issues/39) | [#145](https://github.com/mewhhaha/goose-shot/pull/145) |

## Build a body and fit clothing

| Guide | Issue | Pull request |
| --- | ---: | ---: |
| [Place bone landmarks and joint axes](bones.md) | [#50](https://github.com/mewhhaha/goose-shot/issues/50) | [#117](https://github.com/mewhhaha/goose-shot/pull/117) |
| [Attach muscles and tendons](muscle.md) | [#51](https://github.com/mewhhaha/goose-shot/issues/51) | [#124](https://github.com/mewhhaha/goose-shot/pull/124) |
| [Preserve local volume in a deformable solid](solid.md) | [#52](https://github.com/mewhhaha/goose-shot/issues/52) | [#120](https://github.com/mewhhaha/goose-shot/pull/120) |
| [Model regional fat and contact](fat.md) | [#53](https://github.com/mewhhaha/goose-shot/issues/53) | [#127](https://github.com/mewhhaha/goose-shot/pull/127) |
| [Slide the skin and apply pose corrections](skin.md) | [#54](https://github.com/mewhhaha/goose-shot/issues/54) | [#131](https://github.com/mewhhaha/goose-shot/pull/131) |
| [Sew panels into a garment](garment.md) | [#46](https://github.com/mewhhaha/goose-shot/issues/46) | [#134](https://github.com/mewhhaha/goose-shot/pull/134) |
| [Set fabric grain, stretch and bending](weave.md) | [#49](https://github.com/mewhhaha/goose-shot/issues/49) | [#149](https://github.com/mewhhaha/goose-shot/pull/149) |
| [Pin a garment to a moving body](garment-motion.md) | [#47](https://github.com/mewhhaha/goose-shot/issues/47) | [#141](https://github.com/mewhhaha/goose-shot/pull/141) |
| [Handle self-contact and overlapping layers](garment-layers.md) | [#48](https://github.com/mewhhaha/goose-shot/issues/48) | [#146](https://github.com/mewhhaha/goose-shot/pull/146) |
| [Inspect and export the layered arm and sleeve](gesture.md) | [#55](https://github.com/mewhhaha/goose-shot/issues/55) | [#153](https://github.com/mewhhaha/goose-shot/pull/153) |
| [Move hair guides with the scalp](locks.md) | [#57](https://github.com/mewhhaha/goose-shot/issues/57) | [#159](https://github.com/mewhhaha/goose-shot/pull/159) |

## Paint and bake a prop

| Guide | Issue | Pull request |
| --- | ---: | ---: |
| [Mask leaves and fences with alpha](textures.md#cutout-materials) | [#8](https://github.com/mewhhaha/goose-shot/issues/8) | [#109](https://github.com/mewhhaha/goose-shot/pull/109) |
| [Preserve lightmap UVs and packed occlusion](interchange.md#lightmap-uvs-and-packed-occlusion) | [#9](https://github.com/mewhhaha/goose-shot/issues/9) | [#113](https://github.com/mewhhaha/goose-shot/pull/113) |
| [Export vertex colors and painted masks](vertex_colors.md) | [#25](https://github.com/mewhhaha/goose-shot/issues/25) | [#140](https://github.com/mewhhaha/goose-shot/pull/140) |
| [Switch team colors on a shared mesh](variants.md) | [#26](https://github.com/mewhhaha/goose-shot/issues/26) | [#143](https://github.com/mewhhaha/goose-shot/pull/143) |
| [Mix surface materials with masks](wear.md) | [#29](https://github.com/mewhhaha/goose-shot/issues/29) | [#150](https://github.com/mewhhaha/goose-shot/pull/150) |
| [Bake and pack material channels](channel_bake.md) | [#27](https://github.com/mewhhaha/goose-shot/issues/27) | [#147](https://github.com/mewhhaha/goose-shot/pull/147) |
| [Bake sculpt detail into a normal map](normal_bake.md) | [#28](https://github.com/mewhhaha/goose-shot/issues/28) | [#148](https://github.com/mewhhaha/goose-shot/pull/148) |
| [Animate material properties](material_keys.md) | [#30](https://github.com/mewhhaha/goose-shot/issues/30) | [#152](https://github.com/mewhhaha/goose-shot/pull/152) |
| [Use a standalone roughness or smoothness map](roughness.md) | [#72](https://github.com/mewhhaha/goose-shot/issues/72) | [#144](https://github.com/mewhhaha/goose-shot/pull/144) |
| [Blur transmission through frosted glass](frost.md) | [#73](https://github.com/mewhhaha/goose-shot/issues/73) | [#170](https://github.com/mewhhaha/goose-shot/pull/170) |
| [Filter distant highlights](gloss.md) | [#74](https://github.com/mewhhaha/goose-shot/issues/74) | [#172](https://github.com/mewhhaha/goose-shot/pull/172) |
| [Project a decal over UV seams](decals.md) | [#75](https://github.com/mewhhaha/goose-shot/issues/75) | [#174](https://github.com/mewhhaha/goose-shot/pull/174) |
| [Let footprints and wet patches fade](marks.md) | [#76](https://github.com/mewhhaha/goose-shot/issues/76) | [#176](https://github.com/mewhhaha/goose-shot/pull/176) |
| [Choose editable or baked decals](decal_delivery.md) | [#77](https://github.com/mewhhaha/goose-shot/issues/77) | [#177](https://github.com/mewhhaha/goose-shot/pull/177) |

## Write shaders and preview lighting

| Guide | Issue | Pull request |
| --- | ---: | ---: |
| [Write reusable surface programs](shader.md) | [#31](https://github.com/mewhhaha/goose-shot/issues/31) | [#155](https://github.com/mewhhaha/goose-shot/pull/155) |
| [Export editable Godot shaders](shader_godot.md) | [#32](https://github.com/mewhhaha/goose-shot/issues/32) | [#158](https://github.com/mewhhaha/goose-shot/pull/158) |
| [Chain screen effects](screen.md) | [#33](https://github.com/mewhhaha/goose-shot/issues/33) | [#160](https://github.com/mewhhaha/goose-shot/pull/160) |
| [Render brushed metal and fabric sheen](fibers.md) | [#34](https://github.com/mewhhaha/goose-shot/issues/34) | [#163](https://github.com/mewhhaha/goose-shot/pull/163) |
| [Scatter light below the surface](subsurface.md) | [#35](https://github.com/mewhhaha/goose-shot/issues/35) | [#166](https://github.com/mewhhaha/goose-shot/pull/166) |
| [Cover a rock without UVs](triplanar.md) | [#36](https://github.com/mewhhaha/goose-shot/issues/36) | [#168](https://github.com/mewhhaha/goose-shot/pull/168) |
| [Compare OpenGL preview and CPU rendering](gpu_preview.md) | [#37](https://github.com/mewhhaha/goose-shot/issues/37) | [#173](https://github.com/mewhhaha/goose-shot/pull/173) |

## Generate and stream a landscape

| Guide | Issue | Pull request |
| --- | ---: | ---: |
| [Generate terrain tiles from seeds and heightmaps](terrain.md) | [#78](https://github.com/mewhhaha/goose-shot/issues/78) | [#91](https://github.com/mewhhaha/goose-shot/pull/91) |
| [Erode a watershed](erosion.md) | [#79](https://github.com/mewhhaha/goose-shot/issues/79) | [#104](https://github.com/mewhhaha/goose-shot/pull/104) |
| [Grade roads, paths and riverbeds](corridor.md) | [#80](https://github.com/mewhhaha/goose-shot/issues/80) | [#106](https://github.com/mewhhaha/goose-shot/pull/106) |
| [Blend biomes by moisture and slope](biome.md) | [#81](https://github.com/mewhhaha/goose-shot/issues/81) | [#110](https://github.com/mewhhaha/goose-shot/pull/110) |
| [Generate boulders, cliffs and scree](rock.md) | [#82](https://github.com/mewhhaha/goose-shot/issues/82) | [#94](https://github.com/mewhhaha/goose-shot/pull/94) |
| [Grow grass, reeds and flowers](grass.md) | [#83](https://github.com/mewhhaha/goose-shot/issues/83) | [#97](https://github.com/mewhhaha/goose-shot/pull/97) |
| [Vary tree species and growth stages](species.md) | [#84](https://github.com/mewhhaha/goose-shot/issues/84) | [#112](https://github.com/mewhhaha/goose-shot/pull/112) |
| [Scatter instances through density masks](scatter.md) | [#41](https://github.com/mewhhaha/goose-shot/issues/41) | [#100](https://github.com/mewhhaha/goose-shot/pull/100) |
| [Place vegetation with repeatable rules](ecology.md) | [#85](https://github.com/mewhhaha/goose-shot/issues/85) | [#114](https://github.com/mewhhaha/goose-shot/pull/114) |
| [Drive trees and grass with one wind field](wind.md) | [#86](https://github.com/mewhhaha/goose-shot/issues/86) | [#118](https://github.com/mewhhaha/goose-shot/pull/118) |
| [Change the sky, sunlight and haze](daylight.md) | [#87](https://github.com/mewhhaha/goose-shot/issues/87) | [#122](https://github.com/mewhhaha/goose-shot/pull/122) |
| [Stream terrain, vegetation and collision](chunks.md) | [#88](https://github.com/mewhhaha/goose-shot/issues/88) | [#125](https://github.com/mewhhaha/goose-shot/pull/125) |
| [Bake a single billboard or a ring of views](impostors.md#bake-one-card-or-a-ring-of-views) | [#67](https://github.com/mewhhaha/goose-shot/issues/67) | [#123](https://github.com/mewhhaha/goose-shot/pull/123) |
| [Bake full and hemispherical octahedral atlases](impostors.md#full-sphere-and-hemisphere-octahedral-views) | [#68](https://github.com/mewhhaha/goose-shot/issues/68) | [#126](https://github.com/mewhhaha/goose-shot/pull/126) |
| [Blend, relight and place impostors in Godot](impostors.md#play-and-light-a-prop-in-godot-4) | [#69](https://github.com/mewhhaha/goose-shot/issues/69) | [#128](https://github.com/mewhhaha/goose-shot/pull/128) |
| [Walk through Alder Ford and edit its trail](valley.md) | [#89](https://github.com/mewhhaha/goose-shot/issues/89) | [#130](https://github.com/mewhhaha/goose-shot/pull/130) |

## Simulate movement and impacts

| Guide | Issue | Pull request |
| --- | ---: | ---: |
| [Switch to articulated rigid bodies](joints.md) | [#56](https://github.com/mewhhaha/goose-shot/issues/56) | [#156](https://github.com/mewhhaha/goose-shot/pull/156) |
| [Break bonded pieces on impact](bonds.md) | [#58](https://github.com/mewhhaha/goose-shot/issues/58) | [#162](https://github.com/mewhhaha/goose-shot/pull/162) |
| [Pour liquid into a moving container](liquid.md) | [#59](https://github.com/mewhhaha/goose-shot/issues/59) | [#169](https://github.com/mewhhaha/goose-shot/pull/169) |
| [Leave tracks in sand or snow](granular.md) | [#60](https://github.com/mewhhaha/goose-shot/issues/60) | [#171](https://github.com/mewhhaha/goose-shot/pull/171) |
| [Add spray and surface foam](splash.md) | [#45](https://github.com/mewhhaha/goose-shot/issues/45) | [#164](https://github.com/mewhhaha/goose-shot/pull/164) |
| [Render bounded smoke, dust and flame](volume.md) | [#38](https://github.com/mewhhaha/goose-shot/issues/38) | [#175](https://github.com/mewhhaha/goose-shot/pull/175) |

## Deliver sprites and cutscenes

| Guide | Issue | Pull request |
| --- | ---: | ---: |
| [Render transparent, antialiased PNGs](images.md#transparent-sprites) | [#13](https://github.com/mewhhaha/goose-shot/issues/13) | [#119](https://github.com/mewhhaha/goose-shot/pull/119) |
| [Keep an isometric projection at a fixed scale](films.md#fixed-scale-isometric-tiles) | [#14](https://github.com/mewhhaha/goose-shot/issues/14) | [#116](https://github.com/mewhhaha/goose-shot/pull/116) |
| [Pack frames with playback timing and pivots](sprites.md) | [#15](https://github.com/mewhhaha/goose-shot/issues/15) | [#121](https://github.com/mewhhaha/goose-shot/pull/121) |
| [Exchange cameras and lights with Blender](cutscene.md) | [#42](https://github.com/mewhhaha/goose-shot/issues/42) | [#165](https://github.com/mewhhaha/goose-shot/pull/165) |
| [Play baked deformation from vertex textures](vat.md) | [#43](https://github.com/mewhhaha/goose-shot/issues/43) | [#139](https://github.com/mewhhaha/goose-shot/pull/139) |
| [Composite EXR passes and object mattes](layers.md) | [#44](https://github.com/mewhhaha/goose-shot/issues/44) | [#167](https://github.com/mewhhaha/goose-shot/pull/167) |

## Combined examples and follow-up fixes

These pull requests connect features across the roadmap. For example,
Postmark uses the same clock for foot contacts, a wave and mouth shapes.
Breakwater combines a camera move with vertex textures and spray.

| Example or check | Pull request |
| --- | ---: |
| [Switch between live dominoes and clip playback](cascade.md) | [#178](https://github.com/mewhhaha/goose-shot/pull/178) |
| [Combine walking, a wave, delivery and dialogue](postmark.md) | [#179](https://github.com/mewhhaha/goose-shot/pull/179) |
| [Switch shield paint in Godot and compare lighting in Goose Shot and Blender](wayfinder.md) | [#180](https://github.com/mewhhaha/goose-shot/pull/180) |
| [Publish effects from one manifest](assets.md#effects-bundles) | [#181](https://github.com/mewhhaha/goose-shot/pull/181) |
| [Match screen effects to the final camera](volume.md#light-and-occlusion) | [#182](https://github.com/mewhhaha/goose-shot/pull/182) |
| [Compare loop modeling and clay under the same bend](pinna.md) | [#183](https://github.com/mewhhaha/goose-shot/pull/183) |
| [Inspect the exported shield in the browser](https://mewhhaha.github.io/goose-shot/#game-assets) | [#184](https://github.com/mewhhaha/goose-shot/pull/184) |
| [Play a Blender camera move and a splash in Godot](breakwater.md) | [#185](https://github.com/mewhhaha/goose-shot/pull/185) |
| [Play the courier animation and walk through the valley](game_pipeline.md) | [#186](https://github.com/mewhhaha/goose-shot/pull/186) |
| [Check exports in Godot, Blender and two glTF readers](engine_checks.md) | [#187](https://github.com/mewhhaha/goose-shot/pull/187) |
| [Make a new film from a nested example](game_pipeline.md#finish-a-prop) | [#188](https://github.com/mewhhaha/goose-shot/pull/188) |
| [Change the opening push and replay the result](game_pipeline.md#make-a-change) | [#189](https://github.com/mewhhaha/goose-shot/pull/189) |
| [Sample garments](garment.md#choose-a-material-and-timing) and [deformable solids](solid.md#direct-the-motion) between ticks | [#190](https://github.com/mewhhaha/goose-shot/pull/190) |
| [Protect embedded files when rebuilding assets](assets.md#incremental-builds-and-recovery) | [#191](https://github.com/mewhhaha/goose-shot/pull/191) |
| [Keep scaled plants visible as they sway](chunks.md#prepare-a-reusable-library) | [#192](https://github.com/mewhhaha/goose-shot/pull/192) |
| [Compare render times with and without setup](https://mewhhaha.github.io/goose-shot/#performance) | [#193](https://github.com/mewhhaha/goose-shot/pull/193) |
| [Reuse compiled Wasm on repeat launches](films.md) | [#194](https://github.com/mewhhaha/goose-shot/pull/194) |
