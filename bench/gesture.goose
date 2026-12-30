import shot from "../src";
import inspect_arm from "../studies";

fn check(low: bool) {
    gesture::build(low);
    var audit = inspect_arm::Audit {};
    var pose: u64 = 0;
    var padding_gap: f32 = 1e6;
    var skin_gap: f32 = 1e6;
    for tick in gesture::LAST+1 {
        assert(gesture::seek(tick,low));
        inspect_arm::observe(audit);
        // A solver probe can be farther from the next layer than an
        // intervening triangle. Keep this dense check out of timed solves.
        let padding = inspect_arm::distance_between(gesture::support,gesture::padded);
        let skin = inspect_arm::distance_between(gesture::padded,gesture::visible);
        assert(padding.inner >= 0 && skin.inner >= 0);
        padding_gap = min(padding_gap,padding.distance);
        skin_gap = min(skin_gap,skin.distance);
        if tick == 36 { pose = inspect_arm::fingerprint(); }
    }
    print("Reduced ",low);
    inspect_arm::describe(audit);
    print("minimum triangle gaps in m, support-padding ",padding_gap," padding-skin ",skin_gap);
    assert(padding_gap > 0.0017 && skin_gap > 0.0012);
    assert(gesture::seek(36,low) && inspect_arm::fingerprint() == pose);
    assert(gesture::seek(36,!low) && inspect_arm::fingerprint() != pose);
    assert(gesture::seek(36,low) && inspect_arm::fingerprint() == pose);
}

fn main() {
    check(true);
    check(false);
}
