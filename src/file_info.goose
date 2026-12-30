import std;

// wtime writes mode, size, mtime, ctime, inode and device for a path
// within the current file grant.
extern fn wt_stat(path: const u8[:], out: i64[6]&) -> i32;

fn regular_or_missing(path: const u8[:]) -> bool {
    var info: i64[6] = [0;6];
    wt_stat(path,info) == 0 || (info[0] & 61440) == 32768
}
