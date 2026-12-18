"""Gives the overworld characters Oryx sprites in place of GDQuest's 16px Kenney art.

The Oryx creature sheet is a 24px grid; every creature has two animation frames, the second one row
below the first, and faces one way only. For each character this writes:

  assets/units/field/<name>.tres          the two frames side by side, as a text ImageTexture
  overworld/characters/<scene>.tscn       the GamepieceAnimation scene a gamepiece points at

and once, overworld/characters/default_animations/oryx_animations.tres: idle and run for each
facing, stepping between the two frames, mirrored for the facing the art does not draw.

Textures are text resources rather than PNGs because a new PNG needs Godot's editor to import it
before the game can load it, and the editor is not run from here. A .tres loads as it is.

The source sheet is the licensed pack in resoursces/ (gitignored); only the frames used are
written into the repository, as with assets/units/.

    python tools/make_field_sprites.py
"""
import os
import re
import sys

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SHEET = os.path.join(ROOT, "resoursces", "oryx_16bit_fantasy_creatures_trans.png")
TEX_DIR = os.path.join(ROOT, "assets", "units", "field")
CHAR_DIR = os.path.join(ROOT, "overworld", "characters")
LIBRARY = os.path.join(CHAR_DIR, "default_animations", "oryx_animations.tres")
T = 24

# The art faces west; east is drawn mirrored.
ART_FACES_WEST = True

# scene file -> (texture name, (row, column) of the first frame on the sheet).
# Party sprites in combat (soldier 1,1 / archer 1,2 / cleric 1,5) are kept off the field so nobody
# here is mistaken for Wilhelm, Olister or Rena before they are met.
CHARACTERS = {
    # The player: the inn's barhand, an ordinary villager.
    "player_gfx": ("player", (3, 3)),
    # The Emberlight Inn.
    "quinn_gfx": ("quinn", (3, 4)),
    "captain_gfx": ("captain", (5, 13)),
    "warrior_gfx": ("warrior", (3, 6)),
    "medic_gfx": ("medic", (3, 10)),
    # Town, from the OpenRPG demo.
    "knight_gfx": ("knight", (3, 17)),
    "monk_gfx": ("monk", (5, 2)),
    "thief_gfx": ("thief", (3, 1)),
    "smith_gfx": ("smith", (3, 7)),
    "wizard_gfx": ("wizard", (17, 17)),
    "generic_character_gfx": ("villager", (3, 11)),
    # The roaming encounters start a fight with a Xeno Watcher, so they look like one.
    "ghost_gfx": ("xeno_watcher", (13, 5)),
}

# Seconds per frame.
IDLE_STEP = 0.5
RUN_STEP = 0.15


def frames(sheet, row, col):
    strip = Image.new("RGBA", (T * 2, T))
    for i in range(2):
        strip.paste(sheet.crop((col * T, (row + i) * T, col * T + T, (row + i) * T + T)), (i * T, 0))
    return strip


def write_texture(name, strip):
    data = ", ".join(str(b) for b in strip.tobytes())
    path = os.path.join(TEX_DIR, name + ".tres")
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write('[gd_resource type="ImageTexture" load_steps=2 format=3]\n\n'
                '[sub_resource type="Image" id="Image_frames"]\n'
                'data = {\n"data": PackedByteArray(%s),\n"format": "RGBA8",\n'
                '"height": %d,\n"mipmaps": false,\n"width": %d\n}\n\n'
                '[resource]\nimage = SubResource("Image_frames")\n' % (data, T, T * 2))
    return "res://assets/units/field/%s.tres" % name


def animation(anim_id, name, step, flip):
    frame_a = "Rect2(0, 0, %d, %d)" % (T, T)
    frame_b = "Rect2(%d, 0, %d, %d)" % (T, T, T)
    return ('[sub_resource type="Animation" id="%s"]\nresource_name = "%s"\nlength = %s\n'
            'loop_mode = 1\n'
            'tracks/0/type = "value"\ntracks/0/imported = false\ntracks/0/enabled = true\n'
            'tracks/0/path = NodePath("Anchor/Sprite:region_rect")\ntracks/0/interp = 0\n'
            'tracks/0/loop_wrap = true\ntracks/0/keys = {\n"times": PackedFloat32Array(0, %s),\n'
            '"transitions": PackedFloat32Array(1, 1),\n"update": 1,\n"values": [%s, %s]\n}\n'
            'tracks/1/type = "value"\ntracks/1/imported = false\ntracks/1/enabled = true\n'
            'tracks/1/path = NodePath("Anchor/Sprite:flip_h")\ntracks/1/interp = 0\n'
            'tracks/1/loop_wrap = true\ntracks/1/keys = {\n"times": PackedFloat32Array(0),\n'
            '"transitions": PackedFloat32Array(1),\n"update": 1,\n"values": [%s]\n}\n\n'
            % (anim_id, name, step * 2, step, frame_a, frame_b, "true" if flip else "false"))


def write_library():
    parts = []
    names = []
    # Facing east shows the art mirrored when it is drawn facing west, and the other way round.
    for kind, step in (("idle", IDLE_STEP), ("run", RUN_STEP)):
        for suffix in ("n", "e", "s", "w"):
            flip = (suffix == "e") if ART_FACES_WEST else (suffix == "w")
            anim_id = "%s_%s" % (kind, suffix)
            parts.append(animation(anim_id, anim_id, step, flip))
            names.append(anim_id)
    reset = animation("RESET", "RESET", 0.0005, False).replace("loop_mode = 1\n", "")
    parts.insert(0, reset)
    names.insert(0, "RESET")
    data = ",\n".join('&"%s": SubResource("%s")' % (n, n) for n in names)
    with open(LIBRARY, "w", encoding="utf-8", newline="\n") as f:
        f.write('[gd_resource type="AnimationLibrary" load_steps=%d format=3]\n\n' % (len(parts) + 1))
        f.write("".join(parts))
        f.write("[resource]\n_data = {\n%s\n}\n" % data)


def existing_uid(scene_path):
    if not os.path.exists(scene_path):
        return None
    with open(scene_path, encoding="utf-8") as f:
        match = re.search(r'uid="(uid://[^"]+)"', f.readline())
    return match.group(1) if match else None


def write_scene(scene, texture_path):
    path = os.path.join(CHAR_DIR, scene + ".tscn")
    uid = existing_uid(path)
    header = '[gd_scene load_steps=4 format=3%s]\n\n' % (' uid="%s"' % uid if uid else "")
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(header +
                '[ext_resource type="PackedScene" uid="uid://caxhff6by5nqu" '
                'path="res://src/field/gamepieces/animation/gamepiece_animation.tscn" id="1_anim"]\n'
                '[ext_resource type="AnimationLibrary" '
                'path="res://overworld/characters/default_animations/oryx_animations.tres" '
                'id="2_lib"]\n'
                '[ext_resource type="Texture2D" path="%s" id="3_tex"]\n\n'
                '[node name="%s" instance=ExtResource("1_anim")]\n\n'
                '[node name="AnimationPlayer" parent="." index="0"]\n'
                'libraries = {\n&"": ExtResource("2_lib")\n}\nautoplay = "idle_s"\n\n'
                '[node name="Sprite" parent="Anchor" index="0"]\n'
                'texture = ExtResource("3_tex")\nregion_enabled = true\n'
                'region_rect = Rect2(0, 0, %d, %d)\n'
                % (texture_path, "".join(w.capitalize() for w in scene.split("_")), T, T))


def main():
    if not os.path.exists(SHEET):
        sys.exit("Missing %s: the Oryx pack is not in resoursces/." % SHEET)
    sheet = Image.open(SHEET).convert("RGBA")
    os.makedirs(TEX_DIR, exist_ok=True)
    write_library()
    for scene, (name, (row, col)) in CHARACTERS.items():
        write_scene(scene, write_texture(name, frames(sheet, row, col)))
        print("%-24s %-14s row %d col %d" % (scene, name, row, col))


if __name__ == "__main__":
    main()
