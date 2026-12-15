"""Export the portrait artwork's pixel coordinates as a Tiled object map."""
import argparse
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
WIDTH, HEIGHT = 864, 1821
ANCHORS = {
    "plaza": (435, 688),
    "cemetery": (582, 1490),
    "creator": (436, 543),
    "research": (244, 323),
    "video": (673, 333),
    "cafe": (195, 1170),
    "sleep": (216, 702),
    "building.research": (219, 193),
    "building.video": (670, 194),
    "building.cafe": (185, 1034),
    "building.sleep": (153, 555),
}

# In artwork pixels, between the door and the shared meeting point.
WAYPOINTS = {
    "research": [
        (248, 356), (260, 386), (278, 416), (299, 446), (319, 481), (327, 499),
        (332, 516), (335, 532), (337, 550), (340, 570), (344, 588), (352, 606),
        (363, 623), (374, 637), (387, 650), (401, 663), (417, 675),
    ],
    "video": [
        (662, 358), (645, 380), (624, 399), (602, 420), (580, 444), (562, 473),
        (551, 495), (542, 516), (535, 536), (530, 555), (525, 576), (518, 595),
        (509, 613), (496, 632), (483, 647), (469, 662), (452, 675),
    ],
    "cafe": [
        (204, 1186), (221, 1199), (243, 1208), (270, 1214), (301, 1216), (332, 1214),
        (362, 1209), (390, 1200), (416, 1188), (439, 1172), (458, 1153), (472, 1131),
        (479, 1109), (479, 1085), (472, 1061), (459, 1037), (443, 1015), (427, 993),
        (415, 969), (410, 941), (413, 911), (421, 883), (432, 856), (443, 829),
        (453, 800), (458, 775), (458, 753), (455, 731), (447, 710),
    ],
    "sleep": [
        (237, 706), (257, 712), (279, 719), (304, 724), (333, 725), (356, 722),
        (378, 717), (398, 710), (417, 700),
    ],
}


def stage_map():
    objects = [
        dict(id=i, name=name, x=x, y=y, point=True, type="", rotation=0,
             visible=True, width=0, height=0)
        for i, (name, (x, y)) in enumerate(ANCHORS.items(), 1)
    ]
    paths = []
    for i, (name, via) in enumerate(WAYPOINTS.items(), len(objects) + 1):
        x, y = ANCHORS[name]
        route = [ANCHORS[name], *via, ANCHORS["plaza"]]
        if not 2 <= len(route) <= 64 or any(
            not (0 <= px <= WIDTH and 0 <= py <= HEIGHT) for px, py in route
        ):
            raise ValueError(f"Invalid route: {name}")
        paths.append(dict(
            id=i, name=name, x=x, y=y, type="", rotation=0, visible=True, width=0, height=0,
            polyline=[dict(x=px - x, y=py - y) for px, py in route],
        ))

    return dict(
        type="map", version="1.10", tiledversion="1.11.2", orientation="orthogonal",
        renderorder="right-down", width=WIDTH, height=HEIGHT, tilewidth=1, tileheight=1,
        infinite=False, nextlayerid=4, nextobjectid=len(objects) + len(paths) + 1,
        tilesets=[], layers=[
            dict(id=1, name="Artwork", type="imagelayer", image="../final/map-day.png",
                 x=0, y=0, opacity=1, visible=True),
            dict(id=2, name="anchors", type="objectgroup", draworder="topdown",
                 opacity=1, visible=True, objects=objects),
            dict(id=3, name="paths", type="objectgroup", draworder="topdown",
                 opacity=1, visible=True, objects=paths),
        ],
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "App/Assets/Village/layout/village.tmj")
    target = parser.parse_args().output
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes((json.dumps(stage_map(), indent=2) + "\n").encode("utf-8"))
    print("Tiled map written:", target.name)
