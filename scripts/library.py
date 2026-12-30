"""Search the bundled prop generators without a compiler or network."""
import argparse
import json


def control(name, default, low, high, kind):
    return {"name": name, "default": default, "min": low, "max": high, "kind": kind}


def prop(name, category, description, tags, seed, count, shape):
    film = f"library/{name}"
    out = f"build/headland-{name}"
    return {
        "id": name, "category": category, "description": description, "tags": tags,
        "generator": f"headland::{name}", "module": "library/headland.goose",
        "film": film, "source": f"examples/{film}.goose", "preview": f"docs/{film}.png",
        "controls": [control("seed", seed, 0, 65535, "integer"),
                     control(*count, "integer"), control(*shape, "number")],
        "commands": {
            "preview": ["./goose-shot", film, "--at", "f0", "--still", out+".png"],
            "turntable": ["./goose-shot", "movie", film, out+".mp4", "--draft"],
            "export": ["./goose-shot", film, "--export", out+".glb",
                       "--asset-report", out+"-cost.json", "--budgets", "library/budgets.json",
                       "--profile", "prop", "--budget-strict"],
        },
    }


ASSETS = [
    prop("cairn", "rock", "Stack chipped slate, ochre and chalk stones with a shared width multiplier.",
         ["stone", "stack", "trail", "marker", "boulder"], 31,
         ("stones", 5, 3, 6), ("width", 1, 0.75, 1.25)),
    prop("lantern", "crafted", "Shape the canopy and enamel of a brass-trimmed lamp. Globe sets its lit height.",
         ["lamp", "light", "metal", "emissive", "storm"], 59,
         ("posts", 5, 4, 8), ("globe", 0.62, 0.45, 0.9)),
    prop("rosette", "vegetation", "Grow folded jade leaves with coral tips. Spread scales their reach.",
         ["plant", "succulent", "agave", "foliage", "flora"], 17,
         ("leaves", 30, 12, 32), ("spread", 1, 0.65, 1.4)),
]


def matches(asset, terms):
    words = [asset[key] for key in ("id", "category", "description", "generator")]
    words.extend(asset["tags"])
    words.extend(c["name"] for c in asset["controls"])
    text = " ".join(words).casefold()
    return all(term in text for term in terms)


def main():
    parser = argparse.ArgumentParser(prog="goose-shot library", description=__doc__)
    parser.add_argument("query", nargs="*", help="match every word against names, tags and controls")
    parser.add_argument("--json", action="store_true", help="print versioned metadata and argument arrays")
    args = parser.parse_args()
    terms = " ".join(args.query).casefold().split()
    results = [asset for asset in ASSETS if matches(asset, terms)]
    if args.json:
        print(json.dumps({"version": 1, "assets": results, "manifest": "library-assets.json",
                          "composition": "library/headland"}))
        return
    if not results:
        print("No matching props. Run ./goose-shot library to list them all.")
        return
    for asset in results:
        print(f"{asset['id']}  [{asset['category']}]  {asset['description']}")
        print(f"  {asset['generator']} in {asset['module']}  |  {asset['source']}")
        print("  " + "  ".join(f"{c['name']}={c['default']} [{c['min']}..{c['max']}]"
                               for c in asset["controls"]))
        for command in asset["commands"].values():
            print("  " + " ".join(command))
        print()
    print("Combine props in examples/library/headland.goose")
    print("Build the set with ./goose-shot assets library-assets.json")


if __name__ == "__main__":
    main()
