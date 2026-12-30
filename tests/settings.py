"""Film settings validate the complete command and never execute its outputs."""

import json
from pathlib import Path
import subprocess
import tempfile


def check(project):
    def run(*args, film="orbit", error=False):
        exe = Path("build/tests", film).resolve()
        result = subprocess.run([exe, "--allow-files", ".", "--allow-fork", "--", *args],
                                cwd=project, text=True, capture_output=True)
        assert result.returncode == (2 if error else 0), (args, result)
        if error:
            assert not result.stdout and "goose-shot:" in result.stderr, (args, result)
        else:
            assert not result.stderr, (args, result)
        return result.stdout

    def info(*args):
        return json.loads(run(*args))

    default = info("--info")
    draft = dict(default, width=320, height=180, spp=1, bounces=1)
    assert info("--info", "--draft") == info("--draft", "--info") == draft
    preview = dict(default, bounces=5, shade_block=4, balanced_preview=True)
    assert info("--info", "--preview") == info("--preview", "--info") == preview
    assert info("--info", "--pass", "depth", "--spp", "7") == dict(default, spp=1)
    custom = ("--size", "450x240", "--crop", "390,200,40,30", "--spp", "3", "--bounces", "2")
    for preset in ("--draft", "--preview"):
        expected = dict(default, width=450, height=240, crop=[390, 200, 40, 30], spp=3, bounces=2)
        assert info("--info", preset, "--exact", *custom) == expected
        assert info(*custom, "--info", "--exact", preset) == expected
        assert info("--exact", *custom, preset, "--info") == expected

    value = ("--set", "glaze=0.16")
    params = run("--params", *value, film="celadon")
    assert params == run(*value, "--params", film="celadon") and "glaze=0.16 " in params
    for query in ("--info", "--params", "--help", "-h", "--readers"):
        for bad in [("--unknown",), ("--unknown", "value"), ("--spp",), ("--spp", "0"),
                    ("--set", "glaze=4"), ("--set", "unknown=0"), ("--draft", "--preview"),
                    ("--size", "0x100"), ("--range", "10:1"), ("--reader-option", "k=v"),
                    ("--crop", "320,0,1,1", "--draft"), ("--still", "no.png", "--stills", "no")]:
            run(query, *bad, film="celadon", error=True)
            run(*bad, query, film="celadon", error=True)
        run("--stills", query, error=True)
    for conflict in [("--params",), ("--help",), ("--readers",), ("--scout",), ("--qa",),
                     ("--measure", "1"), ("--lint",), ("--pipe",), ("--pick", "0,0")]:
        run("--info", *conflict, error=True)
        run(*conflict, "--info", error=True)
    for second in ("0", "1"):
        run("--qa", "--qa-object", "0", "--qa-object", second, error=True)

    # A query may validate an output specification, including exporters
    # with a dedicated parse path. Do not open the model or write anything.
    for output in [("--still", "a.png"), ("--stills", "frames"), ("--export", "a.obj"),
                   ("--export-animation", "a.glb"), ("--export-vat", "a.gsvat"),
                   ("--atlas", "a.png")]:
        assert info("--info", "--input", "missing.glb", *output) == default
        assert info(*output, "--info") == default
    assert not list(project.iterdir()), list(project.iterdir())


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="build") as directory:
        check(Path(directory))
    print("film settings tests passed")
