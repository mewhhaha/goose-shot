// wtime x64 forks share read-only world data through copy-on-write. Only
// whole pages inside a shared slice are mapped, so reserve a page of
// padding on both ends. The parent joins all children before reading pixels.
import os;
import vec;

extern fn wt_fork() -> i64;
extern fn wt_fork_wait(handle: i64) -> i64;
extern fn share_rgb(buf: float3[:], stride: i64) -> i32 = "wt_memory_share";
extern fn share_depth(buf: f32[:], stride: i64) -> i32 = "wt_memory_share";

let GUARD = 1024;

fn workers<F>(count: i64) {
    if count <= 1 {
        F(0, 1);
        return;
    }
    assert(count <= 64);
    flush_stdout();
    var children: i64[..64] = [];
    for i in 1..count {
        let handle = wt_fork();
        if handle == 0 {
            F(i, count);
            exit(0);
        }
        if handle < 0 { break; }
        children.push(handle);
    }
    // A denied or failed fork simply leaves its share for the parent.
    // When no child started, a single pass avoids repeating per-worker
    // setup such as projection through every aperture sample.
    if children.len == 0 { F(0, 1); return; }
    F(0, count);
    for i in children.len + 1..count { F(i, count); }
    var ok = true;
    for child in children {
        if wt_fork_wait(child) != 0 { ok = false; }
    }
    if !ok { abort("render worker exited before completing its pixels"); }
}

// An atomic ticket distributes complete strips among the workers.
// No strip can be visited by two workers, and samples accumulate in order.
extern fn wt_word_cas(buf: i32[:], old: i64, next: i64) -> i64;
extern fn share_tickets(buf: i32[:], stride: i64) -> i32 = "wt_memory_share";
var worklist: i32[>..] = [];

fn reset_worklist() -> bool {
    if worklist.len == 0 {
        worklist.resize(3*GUARD,0);
        if share_tickets(worklist,4) == 0 {
            worklist.clear();
            return false;
        }
    }
    worklist[GUARD] = 0;
    return true;
}

fn take_tile() -> i64 {
    let slot = worklist[GUARD..GUARD+1];
    var old: i64 = slot[0];
    while true {
        let v = wt_word_cas(slot,old,old+1);
        if v == old { return old; }
        old = v;
    }
}

// Use Wasm's bulk copy instead of a scalar store loop. A modest block
// fits in L1 and the same zero bytes can serve the entire frame.
fn grow_blank<T>(dst: T[>..]&, length: i64, blank: const T[:]) {
    assert(blank.len > 0);
    while dst.len < length {
        dst.append(blank[..min(length-dst.len,blank.len)]);
    }
}

fn clear_blank<T>(dst: T[:], blank: const T[:]) {
    assert(blank.len > 0);
    var i = 0;
    while i < dst.len {
        let n = min(dst.len-i,blank.len);
        dst[i..i+n].move_from(blank[..n]);
        i += n;
    }
}
