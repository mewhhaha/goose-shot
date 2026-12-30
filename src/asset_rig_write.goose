namespace asset;
import .asset_tracks;
import .rig;

// The dedicated rig writer emits a single mesh in model coordinates.
// Node 0 is the common armature, then one node per joint in palette order.
struct SkinData {
    inverse: const float4x4[:] = [],
    sets: const rig::Weights[:] = [], // one complete vertex array per set
    count: i64 = 0,
    exact: bool = false,
}

fn write_skin(text: u8[>..]&, bin: u8[>..]&, views: u8[>..]&, acc: u8[>..]&,
              data: SkinData, view: i64&) -> const u8[:] {
    let count = data.count;
    let joints = data.inverse.len;
    if count <= 0 || data.sets.len == 0 || data.sets.len % count != 0 {
        return "need a complete weight set for every bind vertex";
    }
    let streams = data.sets.len/count;
    if streams > 4 { return "glTF rig export supports at most 16 influences per vertex"; }
    if bin.len + 64*joints + 24*count*streams > 1500000000 { return "skin exceeds glTF buffer limit"; }
    var sums: f64[>..] = [];
    for i in count {
        var used: i32[..16] = [];
        var sum: f64 = 0;
        for stream in streams {
            for link in data.sets[stream*count+i].links {
                if !finite(link.weight) || link.weight < 0 { return "invalid skin weight"; }
                if link.weight == 0 { continue; }
                if link.joint < 0 || link.joint >= joints { return "invalid skin joint index"; }
                for id in used { if id == link.joint { return "duplicate nonzero skin joint"; } }
                used.push(link.joint);
                sum += link.weight;
            }
        }
        if sum <= 0 { return "skin vertex has no positive influence"; }
        if data.exact && used.len > 1 {
            return "glTF matrix blending cannot guarantee exact dual-quaternion skinning";
        }
        sums.push(sum);
    }
    // One accessor per view after geometry. Two extra accessors are the
    // normal and UV within the single interleaved geometry buffer.
    format(text,",\"skins\":[{\"skeleton\":0,\"inverseBindMatrices\":",view+2,",\"joints\":[");
    for j in joints {
        if j != 0 { text.push(','); }
        format(text,j+1);
    }
    text.append("]}]");
    format(views,",{\"buffer\":0,\"byteOffset\":",bin.len,",\"byteLength\":",64*joints,"}");
    format(acc,",{\"bufferView\":",view,",\"componentType\":5126,\"count\":",joints,",\"type\":\"MAT4\"}");
    bin.append(bytes_of(data.inverse));
    view++;
    for stream in streams {
        let group = data.sets[stream*count..(stream+1)*count];
        for column in 2 {
            let ids = column == 0;
            let size = count * (if ids { 8 } else { 16 });
            format(views,",{\"buffer\":0,\"byteOffset\":",bin.len,",\"byteLength\":",size,",\"target\":34962}");
            format(acc,",{\"bufferView\":",view,",\"componentType\":",if ids { 5123 } else { 5126 },
                   ",\"count\":",count,",\"type\":\"VEC4\"}");
            view++;
            for &w,i in group {
                for k in 4 {
                    let link = if k < w.links.len { w.links[k] } else { rig::Influence { 0,0 } };
                    if ids {
                        let j = if link.weight > 0 { link.joint as u16 } else { 0 as u16 };
                        binary::write_u16le(bin,j);
                    } else {
                        let weight = ((link.weight)/sums[i]) as f32;
                        if link.weight > 0 && weight == 0 { return "skin weight underflows after normalization"; }
                        binary::write_f32le(bin,weight);
                    }
                }
            }
        }
    }
    return "";
}
