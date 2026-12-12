"""Rebuild ForeverAH's embedded recipe index from a local LibProfessionDB archive.

Download ProfessionDB-ProfessionDB-v1.10.1.zip from
https://www.curseforge.com/wow/addons/libprofessiondb/files/9653856
Run: python scripts/recipe_index.py ProfessionDB-ProfessionDB-v1.10.1.zip recipe-index.lua
Replace the matching generated block in Tooltip.lua with that file's contents.
"""

import argparse
import hashlib
import io
from pathlib import Path
import re
import zipfile


SHA256 = "fa3add2bf667b1499cdac7f9c0abe323571620536ec72ee26c6dec26d3ae98d6"
CORE = "ProfessionDB/Data/Forever/_core/"
SOURCE = "https://www.curseforge.com/wow/addons/libprofessiondb/files/9653856"


def build(archive: bytes) -> str:
    if hashlib.sha256(archive).hexdigest() != SHA256:
        raise ValueError("Expected the pinned ProfessionDB v1.10.1 release archive.")
    recipes = {}
    with zipfile.ZipFile(io.BytesIO(archive)) as package:
        license_text = package.read("ProfessionDB/LICENSE").decode().replace("\r", "").strip()
        teaching = package.read(CORE + "RecipeItems.lua").decode().replace("\r", "")
        mapping = teaching.split("lib:LoadRecipeItems({", 1)[1].split("})", 1)[0]
        pairs = re.findall(r"^\[(\d+)\]=(\d+),", mapping, re.M)
        taught = dict(pairs)
        if len(pairs) != 1832 or len(taught) != len(pairs) or len(set(taught.values())) != len(pairs):
            raise ValueError("Unexpected or ambiguous teaching-item mappings.")
        for path in package.namelist():
            if not path.startswith(CORE) or not path.endswith(".lua"):
                continue
            text = package.read(path).decode().replace("\r", "")
            if "lib:LoadCore(" not in text:
                continue
            for spell, row in re.findall(r"^\t\t\[(\d+)\] = \{\n(.*?)^\t\t\},", text, re.M | re.S):
                if spell not in taught:
                    continue
                fields = dict(re.findall(r'^\t\t\t\["(\w+)"\] = ([^,\n]+)', row, re.M))
                if fields.get("teaches") != spell:
                    continue
                if spell in recipes:
                    raise ValueError(f"Ambiguous craft spell {spell}.")
                recipes[spell] = fields

    entries = []
    for spell, scroll in sorted(pairs, key=lambda pair: int(pair[1])):
        fields = recipes[spell]
        output = fields.get("craftedItemId")
        if not output and not fields.get("enchantId"):
            continue
        ids = f"{int(spell)},{int(output)}" if output else str(int(spell))
        entries.append(f"[{int(scroll)}]={{{ids}}},")
    if len(entries) != 1802 or "[6325]={7751,6290}," not in entries:
        raise ValueError("Unexpected Forever recipe data.")
    lines = [
        "-- BEGIN generated recipe index (scripts/recipe_index.py)",
        "--[=[",
        "LibProfessionDB v1.10.1, WoW Forever 1.60.1.70938, teaching items and crafted IDs",
        SOURCE,
        "",
        license_text,
        "]=]",
        "ns.recipeIndex = {",
    ]
    lines.extend("    " + " ".join(entries[n:n + 4]) for n in range(0, len(entries), 4))
    lines.extend(("}", "-- END generated recipe index", ""))
    return "\n".join(lines)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    args.output.write_bytes(build(args.archive.read_bytes()).encode("utf-8"))
