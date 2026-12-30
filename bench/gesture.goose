import shot from "../src";
import inspect_arm from "../studies";

fn check(low: bool) {
    gesture::build(low);
    var audit = inspect_arm::Audit {};
    var pose: u64 = 0;
    for tick in gesture::LAST+1 {
        assert(gesture::seek(tick,low));
        inspect_arm::observe(audit);
        if tick == 36 { pose = inspect_arm::fingerprint(); }
    }
    print("Reduced ",low);
    inspect_arm::describe(audit);
    assert(gesture::seek(36,low) && inspect_arm::fingerprint() == pose);
}

fn main() {
    check(true);
    check(false);
}
