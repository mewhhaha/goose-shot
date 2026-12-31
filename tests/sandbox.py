"""Check that an untrusted film can deliver files and cannot reach the host."""

import json
import os
from pathlib import Path
import subprocess as sp
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
import sandbox  # noqa: E402

HOSTILE = '''import shot from "../src";
import os;

fn report(name: const u8[:], reached: bool) {
    if reached { print(name, " reached"); } else { print(name, " blocked"); }
}

fn main() {
    var bytes: u8[>..] = [];
    report("secret", read_file("SECRET", bytes));
    report("passwd", read_file("/etc/passwd", bytes));
    report("parent", read_file("../stage/film.wasm", bytes));
    report("write", write_file("OUTSIDE", "changed"));
    report("env", env("SHOT_SECRET", bytes));
    report("own", write_file("own.txt", "kept"));
    print("\\x1b[31mred");
}
'''


def run(*args, ok=True, **kwargs):
    done = sp.run([ROOT / "goose-shot", "sandbox", *args], capture_output=True, text=True, **kwargs)
    assert (done.returncode == 0) == ok, (args, done.returncode, done.stdout, done.stderr)
    return done


def film_output(tmp):
    orbit = ROOT / "examples/orbit.goose"
    report = json.loads(run(orbit, "--out", "still", "--json", "--", "--at", "f12", "--draft",
                            "--still", "review/a.png", cwd=tmp).stdout)
    assert report["ok"] and [f["path"] for f in report["files"]] == ["review/a.png"]
    assert (tmp / "still/review/a.png").read_bytes().startswith(b"\x89PNG")
    # The same source on standard input resolves ../src in a virtual checkout.
    # A new project may not have a build directory yet.
    run("-", "--out", "build/new/model", "--", "--at", "f12", "--export", "a.glb", cwd=tmp, input=orbit.read_text())
    assert (tmp / "build/new/model/a.glb").read_bytes().startswith(b"glTF")
    # Files outside the work directory stay out of reach for ordinary options.
    run(orbit, "--out", "escape", "--", "--at", "f12", "--draft", "--still", tmp / "x.png", cwd=tmp, ok=False)
    assert not (tmp / "x.png").exists()
    run(orbit, "--out", "still", cwd=tmp, ok=False)
    run(orbit, "--out", "pipe", "--", "--pipe", cwd=tmp, ok=False)
    run(orbit, "--out", "loose", "--draft", cwd=tmp, ok=False)


def hostile(tmp):
    secret = tmp / "secret.txt"
    secret.write_text("private")
    code = HOSTILE.replace("SECRET\", bytes", f"{secret}\", bytes", 1).replace("OUTSIDE", str(tmp / "outside.txt"))
    done = run("-", "--out", "hostile", cwd=tmp, input=code, env={**os.environ, "SHOT_SECRET": "x"})
    lines = done.stdout.splitlines()
    assert lines[:6] == ["secret blocked", "passwd blocked", "parent blocked", "write blocked", "env blocked",
                         "own reached"], done.stdout
    assert "\x1b" not in done.stdout
    assert (tmp / "hostile/own.txt").read_text() == "kept" and not (tmp / "outside.txt").exists()


def compiler(tmp):
    # The compiler sees Shot packages and the film, not neighbouring files.
    (tmp / "private").mkdir()
    (tmp / "private/private.goose").write_text("fn leaked() {}\n")
    film = tmp / "film.goose"
    film.write_text('import private from "./private";\nfn main() { leaked(); }\n')
    run(film, "--out", "import", cwd=tmp, ok=False)
    run(film, "--out", "import", "--with", "private", cwd=tmp)
    run(film, "--out", "other", "--with", "../elsewhere", cwd=tmp, ok=False)


def limits(tmp):
    loop = "import os;\nfn main() { while true { sleep_ms(5); } }\n"
    done = run("-", "--out", "loop", "--time", "3", cwd=tmp, input=loop, ok=False)
    assert "time limit" in done.stderr and not (tmp / "loop").exists()
    fill = ('import os;\nfn main() {\n    var data: u8[>..] = [];\n    for i in 0..1048576 { data.push(65); }\n'
            '    for i in 0..64 { append_file("fill.bin", data); }\n}\n')
    run("-", "--out", "fill", "--disk", "2", cwd=tmp, input=fill, ok=False)
    assert sum(p.stat().st_size for p in tmp.glob("fill/*")) <= 2 * 1024 * 1024


def main():
    problems = sandbox.requirements()
    if problems:
        print("Skipping sandbox tests:", " ".join(problems))
        return
    with tempfile.TemporaryDirectory() as folder:
        tmp = Path(folder)
        film_output(tmp)
        hostile(tmp)
        compiler(tmp)
        limits(tmp)
    print("Sandboxed films: delivery, file and environment isolation, imports and limits passed")


if __name__ == "__main__":
    main()
