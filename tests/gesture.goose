import shot from "../src";
import inspect_arm from "../studies";
import binary;
import os;

fn capture(bytes: u8[>..]&, mesh: const Mesh&) {
    bytes.append(bytes_of(mesh.positions[..]));
    bytes.append(bytes_of(mesh.normals[..]));
}

fn attachments() {
    var count: i64 = 0;
    for &a,i in gesture::driver.attachments {
        assert(a.joint == -1 && a.pin.face >= 0);
        let t,ok = rig::sample_pin(gesture::visible,a.pin);
        assert(ok && gesture::visible.faces[a.pin.face] == a.face);
        let expected = garment::world_point(rig::Pose { t.translation,t.rotation },a.offset);
        assert(distance(expected,gesture::driver.goals[i]) < 0.000001);
        if a.weight == 1 {
            assert(distance(expected,gesture::jacket.positions[a.vertex]) < 0.000001);
            count++;
        }
    }
    assert(count >= 16 && count*2 == gesture::driver.attachments.len);
}

fn check(low: bool) {
    var samples: u8[>..] = [];
    assert(gesture::seek(0,low));
    assert(!gesture::seek(-1,low) && !gesture::seek(gesture::LAST+1,low) && gesture::tick == 0);
    if !low {
        binary::write_u32le(samples,(gesture::LAST+1) as u32);
        binary::write_u32le(samples,gesture::visible.positions.len as u32);
        binary::write_u32le(samples,gesture::jacket.positions.len as u32);
    }
    var a = inspect_arm::Audit {};
    var hashes: u64[>..] = [];
    for tick in gesture::LAST+1 {
        assert(gesture::seek(tick,low));
        inspect_arm::observe(a);
        attachments();
        hashes.push(inspect_arm::fingerprint());
        if !low {
            capture(samples,gesture::visible);
            capture(samples,gesture::jacket);
        }
    }
    assert(a.count == 121 && a.joint < 0.000001 && a.stopped == 0 && a.travel > 0.02 && a.travel < 0.04);
    assert(a.tendon < 0.000001 && a.volume < 0.00001);
    assert(a.start > 0.00035 && a.low > 0.96*a.start && a.high < 1.10*a.start);
    assert(a.fat_gap > 0.0019 && a.skin_gap > 0.0018 && a.cloth_gap > 0.0015 && a.cloth_gap < 0.005);
    assert(a.fat_motion > 0.001 && a.skin_slide > 0.001 && a.seams < 0.000001);
    assert(a.cuff < 0.000001 && a.lag < 0.003 && a.strain < 0.30 && a.rebound > 0.1);
    // The wrist is still after the stop. Dynamic layers keep moving.
    assert(hashes[gesture::STOP] != hashes[gesture::STOP+1]);
    for tick in [36,36,54,96,0] {
        assert(gesture::seek(tick,low) && inspect_arm::fingerprint() == hashes[tick]);
    }
    if !low { assert(write_file("build/tests/gesture.bin",samples)); }
}

fn main() {
    check(true);
    check(false);
}
