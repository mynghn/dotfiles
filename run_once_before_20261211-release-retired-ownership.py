#!/usr/bin/env python3
"""One-time release of what chezmoi stopped owning on 2026-12-11.

FROZEN: run_once_ re-runs when this file's content changes, so never edit it
after it ships; a later release gets a new script. See
docs/features/0005-portable-peripheral-config/design.md ("Retiring ownership").

Removes only what chezmoi itself put there and nobody changed since:
- files whose sha256 equals a version chezmoi once deployed (MANIFEST, built by
  docs/features/0005-*/tools/gen-release-manifest.py), and links whose target
  chezmoi set; then directories this leaves empty;
- Skills CLI skills installed from chezmoi's old lock, if the lock entry still
  names the source chezmoi pinned;
- settings.json keys and the dispatch hook entry, if they hold chezmoi's value;
- ~/.codex/config.toml lines the old modifier wrote, if they hold its value.
Anything that differs is left alone and becomes peripheral. Idempotent.
"""
import json, os, re, shutil, hashlib
from pathlib import Path

HOME = Path(os.environ.get("HOME", str(Path.home())))
MANIFEST = json.loads(r'''
{
 "files": {
  ".agents/skills/chezmoi-freshness/SKILL.md": [
   "86f6be2c3ec8fd21ce8857121c64d8ca1ba00b1ed60c1e1fc234fc5ec6970c30",
   "990d620c533d3f29a4de5ac668384f10a7c640960640a9e293adb5e50f862900",
   "9fb96ae1b8591241d2a9551d5ed1fae287c9c9beab2fb4bcfb160fda706421c7",
   "b9d7edb423b48da7ab86f684e54edb04b9235c932aa828d0a6cf810a5897ed56"
  ],
  ".agents/skills/chezmoi-freshness/scripts/check.sh": [
   "b7868e2b339f38d6e53c676f63524b1e7e2afe4c18444511013914e8a87abd34",
   "e36e871dd4cb956fa01a432ac428cc6738e15401cc4548100eddde3780377a0e",
   "ebbf1cc50a63d28ae253bfddc020034fa012252dca06a902804174fab284887c"
  ],
  ".agents/skills/code-review-mp/SKILL.md": [
   "9aaf4640e7d0a963e0cef57c6b9d893036a40109220d60de6c54d8ec6f58904f",
   "c5385078bae67fc3b9d896ff051eaa4da66d31777985c66eee383e2ede982cb8",
   "f027ca65af8f07694e893262f12dd3d529dc4678c3f9b6c097ed605eed8e7127"
  ],
  ".agents/skills/grill-me/SKILL.md": [
   "a0ec94f81f50851c757f310afcb6b64c6497980ddb071bbad10271d91901f6ca"
  ],
  ".agents/skills/illustrated-explainer/SKILL.md": [
   "7aa8cd04eb650e974eec61694de0e9ed5edbafcb0f60d6a9dead4924b592b464",
   "f211cf2bf985ccc75ac910ba2c260d6727de13a20e8a5bd4fca6aaab6d3aa8db",
   "fc0135891829290ed9d2b2ecf8f92eafd5f6328819f12ef37f877abc4a0301f5"
  ],
  ".agents/skills/illustrated-explainer/references/playbook.md": [
   "0758a6e329d51b86debc365d58f660d5f8c95b735f3c7df98a5e2814196dc7cc",
   "460281ed17b32630098cbccb721eee93371ea21ea123eb6c7024d8840b3296e5",
   "52b44e7a47f40ec825b6ec02a40309e482aae09b9bbd6c8cf1e2550dcf5c8019"
  ],
  ".agents/skills/ko-quality/README.md": [
   "3cd3db3151b6a46db03b3b6f919394da3a2627c67fbd2eb71b1b2fb1c4af9c32",
   "94512f7bfcd533b73b13138b36fcd7795f94c07dbc98f994e53fa806a34e4d2e"
  ],
  ".agents/skills/ko-quality/SKILL.md": [
   "343e9baaf004ffd25c65ddb2782b9e59c83ef3e810267a745f7285587c72f22d",
   "3ceaa05fea3c41e60d5b4f772306439b65584ef54da0ff9dc39f4acc0a116ad3",
   "3e27f48be8a2835b0cc6166a926d03f0b2d2f9d2b8ca34f329cc0bf04efa0fbc",
   "7f3f79b83e239a8940b054074faa00a031e1e7b3d9b71af4a16a3767ecfddfd0",
   "c59265802f640bb2d7bd3be1621663c0b243533cdce6dc499202e162592d5e55"
  ],
  ".agents/skills/ko-quality/evals/cases.md": [
   "cbfac4db306e645708b8ea2c126f79c6870b1217b6fa34e9aabd46acfc4d29f9"
  ],
  ".agents/skills/ko-quality/references/principles.md": [
   "1838321e2c476b2ab82056f486899e17082ba4fe71f9fae6d871823613cd6ce6",
   "6615e1717b01890605a3e2f842f8cb7307703d1dc559f19d45f9d01a0d84f524",
   "71a2afd8a502a1dcaa63a51c33cf4e92cebcdf31b578baf9cf39a4f6ec9d3181",
   "81d6c27020840374aa7a2a77f8dab71371ea16213f6a48f766692855a174602e"
  ],
  ".agents/skills/software-digest-ko/SKILL.md": [
   "19a5bde4844d2a86e3d9469723fb24f86549786324f8644f595e27d47ec5052f",
   "4ade764ae23d75bd135c21e002ec58e8a59aafa5bff316525dc230332fa9ce6a",
   "6ced2dfe2a464f22388417389676f7efdd59334978e047695778120c2ccb2fc1",
   "706dc40fe78de6cac4967dc3807a0d8dfc8b99d19e1f5d54b597f5304c13b716",
   "bd1ebb9984a5ad90c3cb9e63c729ebcfa27e061ea3b64079dec327d17cc7c6d0",
   "de637e8e1c8e19dc0714b8150023c6f97138a89e9e4f7205333dbbacae9c4ffc"
  ],
  ".agents/skills/software-digest-ko/references/code-guide-types.md": [
   "3bb0d8a37e85bd800830dea1a330f91bf7a26f415ba5e048a05460ecbc32389a",
   "5e12d5e53cfa698f734e478f410a5b9939de5b3d868a42886faddd7a54c5be33"
  ],
  ".agents/skills/software-digest-ko/references/diagram-craft.md": [
   "a48de53e7b16ac61eab343a6bcb1c0978ece7f5f45be799969ff4ca982cde84f",
   "e3eeb1aae4cb5aceaa298b4437a8c000ced465a43477ca536d784db86b40225e"
  ],
  ".agents/skills/software-digest-ko/references/page-craft.md": [
   "4c1dd7a9ec8df9b32d65376b9903c432660004c3ce0b7b1900f3d08440682562",
   "7a5eec37ff42854e1f5e37112e6726d44b1c2ce413262a65f95d3a091675b897"
  ],
  ".agents/skills/software-digest-ko/references/session-craft.md": [
   "52114c776b2a729691dcd75a3eb3041ea938b8f07d61e200a42f223a0004ee9c",
   "5e333d561452fd6c197469f42408535721ff215834e39364168e90f3acf87519"
  ],
  ".agents/skills/software-digest/SKILL.md": [
   "12c166e274b83f68386e84707bd05b1e7cca59615d8a78c127032b19a8a80490",
   "6f1ca0c80e10a51a3406113508f2d2a007e6d022cddee9ce3f395d27462acf32",
   "7c3d1a2d4c0a6663649a81d2992e367519275da40922904798bf7d33ea4abc6b",
   "86376b1318ef261238be3e22d2ceaf8ce4789a9082cf7511eac09161af051749",
   "87a74abc287f834a73c5152690724a2b627989a3de9d723057f8fa88bd7a1f17",
   "94956334c538ed91dc024ab7b1faba3f48be8d44c363c0a9b911d2a3ecf3c10c",
   "c53c6c6f171f440909db2f1b177281b1114e81a77bde6f96f81f552b957ec512",
   "d51deb359cf5b5678bff234fd8f68e29b3aae1ad3a7d1d6888a3164f6f09a8a7",
   "e398a86476ff77ed1d200350e7921cdba4dae0ec5e26dddd6ec865187b362c59",
   "ec9b4505c6ba0fdb5b74df05199dc262736762c780e4f26bee6fb5e5b00b8503"
  ],
  ".agents/skills/software-digest/references/code-guide-types.md": [
   "8677fb033edb59691a071de1dc24965165d99b6e3f70f7a1c5b6d2fb5e3f650d"
  ],
  ".agents/skills/software-digest/references/diagram-craft.md": [
   "b3032cc3e8ea8ccc980ec40195f1314e9c947ca771bbf6cc5da10405d0ea2fc3"
  ],
  ".agents/skills/software-digest/references/page-craft.md": [
   "bbcba6859bb509d77c3357f624432bc4366258dfdb4c26774bb732104fc78878"
  ],
  ".agents/skills/software-digest/references/session-craft.md": [
   "9ce8393623364e9acc34439ccbacaeaa1b7841b1af3023da63af30db9dfe14d3",
   "a5ea975c64d538ffb1a048ad7360ce0e393000ef6ee13deb4be5dbd0d7a84cd9",
   "d48ec65fa30b81ecdfbdf87637d0f138db67439aebdaca8025e0fdd4d34dbb86"
  ],
  ".claude/hooks/dispatch-model-choice.sh": [
   "44e7d106eb5d3a726fa16e163750de7b42a3da61ddb63446f1eb1a388ad881a3",
   "4fbddbb9b68e35656fdd2eb5e449bf6092ce85c97d4fc770afdf96af28c5e6bd",
   "73411906f6d2c8364dc3659f1feff4bd50f153e84d96f51b710011c3e53eb012"
  ],
  ".claude/skills/chezmoi-freshness/SKILL.md": [
   "61e95a243656c32e688ea4bba3487a8ee73d05fc8c91802ee342942a4116a682",
   "86f6be2c3ec8fd21ce8857121c64d8ca1ba00b1ed60c1e1fc234fc5ec6970c30",
   "990d620c533d3f29a4de5ac668384f10a7c640960640a9e293adb5e50f862900",
   "b9d7edb423b48da7ab86f684e54edb04b9235c932aa828d0a6cf810a5897ed56",
   "fd29f2013aca0849ea8922cbde8f9d0419d7383a577ee9dd04f09728538e86c2"
  ],
  ".claude/skills/chezmoi-freshness/scripts/check.sh": [
   "b7868e2b339f38d6e53c676f63524b1e7e2afe4c18444511013914e8a87abd34",
   "e36e871dd4cb956fa01a432ac428cc6738e15401cc4548100eddde3780377a0e",
   "ebbf1cc50a63d28ae253bfddc020034fa012252dca06a902804174fab284887c"
  ],
  ".claude/skills/code-review-mp/SKILL.md": [
   "9aaf4640e7d0a963e0cef57c6b9d893036a40109220d60de6c54d8ec6f58904f"
  ],
  ".claude/skills/grill-me/SKILL.md": [
   "a0ec94f81f50851c757f310afcb6b64c6497980ddb071bbad10271d91901f6ca",
   "ba1d29f76946be3b3dbd65a14541db201a9c526be752bc60df6d8973781fdde5"
  ],
  ".claude/skills/illustrated-explainer/SKILL.md": [
   "8fc536c1cd67e71a9152860c31b538ce280afe80132f1f08a1c22a0e35cc2188",
   "f211cf2bf985ccc75ac910ba2c260d6727de13a20e8a5bd4fca6aaab6d3aa8db"
  ],
  ".claude/skills/illustrated-explainer/references/playbook.md": [
   "52b44e7a47f40ec825b6ec02a40309e482aae09b9bbd6c8cf1e2550dcf5c8019",
   "8762585fbf2b59591ab3e66a0885bd93cbd12db3714cadf837e26cfa2795260e"
  ]
 },
 "links": {
  ".claude/skills/chezmoi-freshness": [
   "../../.agents/skills/chezmoi-freshness"
  ],
  ".claude/skills/chezmoi-freshness/scripts": [
   "../../../.agents/skills/chezmoi-freshness/scripts"
  ],
  ".claude/skills/code-review-mp": [
   "../../.agents/skills/code-review-mp"
  ],
  ".claude/skills/grill-me": [
   "../../.agents/skills/grill-me"
  ],
  ".claude/skills/illustrated-explainer": [
   "../../.agents/skills/illustrated-explainer"
  ],
  ".claude/skills/ko-quality": [
   "../../.agents/skills/ko-quality"
  ],
  ".claude/skills/software-digest": [
   "../../.agents/skills/software-digest"
  ],
  ".claude/skills/software-digest-ko": [
   "../../.agents/skills/software-digest-ko"
  ]
 }
}''')
LOCK_SKILLS = {  # name -> source chezmoi's lock pinned
    "grilling": "mattpocock/skills", "requesting-code-review": "obra/superpowers",
    "receiving-code-review": "obra/superpowers", "grammar-checker": "daleseo/korean-skills",
    "humanizer": "daleseo/korean-skills", "style-guide": "daleseo/korean-skills",
    "eli5": "dreambigou/eli5", "archify-pr": "archify.si",
}
SETTINGS_KEYS = {"alwaysThinkingEnabled": True, "includeGitInstructions": False,
                 "permissionMode": "auto", "autoConnectIde": True}
DISPATCH = "~/.claude/hooks/dispatch-model-choice.sh"
CODEX = {  # (table or "" for root, key) -> value chezmoi wrote
    ("", "approvals_reviewer"): ["auto_review"],
    ("features", "memories"): True,
    ("desktop", "show-context-window-usage"): True,
    ("desktop", "enabled-reasoning-efforts"): ["low", "medium", "high", "xhigh", "ultra", "persistent", "max"],
    ("memories", "generate_memories"): True,
    ("memories", "use_memories"): True,
    ("tui", "status_line"): ["model-with-reasoning", "approval-mode", "current-dir", "git-branch",
                              "context-remaining", "context-window-size", "used-tokens",
                              "total-input-tokens", "total-output-tokens", "five-hour-limit",
                              "weekly-limit", "run-state", "task-progress"],
    ("tui", "status_line_use_colors"): True,
}
CODEX_COMMENT = re.compile(r"^\s*# chezmoi-managed: (portable Codex defaults|context-engineering compaction policy)\s*$")
log = lambda *a: print("[release]", *a)


def prune_empty(path, stop):
    while path != stop and path.is_dir() and not any(path.iterdir()):
        path.rmdir()
        path = path.parent


def release_files():
    for rel, targets in MANIFEST["links"].items():
        p = HOME / rel
        if p.is_symlink() and os.readlink(p) in targets:
            p.unlink(); log("unlink", rel)
    for rel, hashes in MANIFEST["files"].items():
        p = HOME / rel
        if p.is_file() and not p.is_symlink() and hashlib.sha256(p.read_bytes()).hexdigest() in hashes:
            p.unlink(); log("rm", rel)
            root = HOME / rel.split("/")[0] / rel.split("/")[1]
            prune_empty(p.parent, root)


def release_lock_skills():
    lock_path = HOME / ".agents/.skill-lock.json"
    if not lock_path.is_file():
        return
    lock = json.loads(lock_path.read_text())
    changed = False
    for name, source in LOCK_SKILLS.items():
        entry = lock.get("skills", {}).get(name)
        if not entry or entry.get("source") != source:
            continue
        del lock["skills"][name]; changed = True
        d = HOME / ".agents/skills" / name
        if d.is_dir() and not d.is_symlink():
            shutil.rmtree(d)
        link = HOME / ".claude/skills" / name
        if link.is_symlink() and os.readlink(link).rstrip("/").endswith(".agents/skills/" + name):
            link.unlink()
        log("released skill", name)
    if changed:
        lock_path.write_text(json.dumps(lock, indent=2) + "\n")


def release_settings():
    p = HOME / ".claude/settings.json"
    if not p.is_file():
        return
    raw = p.read_text()
    if not raw.strip():
        return
    d = json.loads(raw)
    changed = False
    for k, v in SETTINGS_KEYS.items():
        if k in d and d[k] == v and type(d[k]) is type(v):
            del d[k]; changed = True; log("settings: released", k)
    pre = d.get("hooks", {}).get("PreToolUse")
    if isinstance(pre, list):
        keep = [e for e in pre if [h.get("command") for h in e.get("hooks", [])] != [DISPATCH]]
        if len(keep) != len(pre):
            d["hooks"]["PreToolUse"] = keep; changed = True; log("settings: released dispatch hook")
    if changed:
        p.write_text(json.dumps(d, indent=2, ensure_ascii=False) + ("\n" if raw.endswith("\n") else ""))


def toml_value(text):
    t = text.strip()
    if t in ("true", "false"):
        return t == "true"
    return re.findall(r'"((?:[^"\\]|\\.)*)"', t)  # strings, alone or in an array


def release_codex():
    p = HOME / ".codex/config.toml"
    if not p.is_file():
        return
    lines = p.read_text().splitlines(keepends=True)
    out, table, i, changed = [], "", 0, False
    while i < len(lines):
        line = lines[i]
        m = re.match(r"^\s*\[([^\]]+)\]\s*(#.*)?$", line)
        if m:
            table = m.group(1).strip()
        if CODEX_COMMENT.match(line):
            i += 1; changed = True; continue
        kv = re.match(r"^\s*([A-Za-z0-9_-]+)\s*=\s*(.*)$", line)
        if kv and (table, kv.group(1)) in CODEX:
            j, value = i, kv.group(2)
            if value.lstrip().startswith("[") and "]" not in value:
                while j + 1 < len(lines) and "]" not in lines[j]:
                    j += 1; value += lines[j]
            if toml_value(value) == CODEX[(table, kv.group(1))]:
                log("codex: released", f"[{table}] {kv.group(1)}" if table else kv.group(1))
                i = j + 1; changed = True; continue
        out.append(line); i += 1
    if not changed:
        return
    # Drop owned tables the release left empty (header then only blank lines).
    text, result = "".join(out), []
    blocks = re.split(r"(?m)^(?=\s*\[)", text)
    for b in blocks:
        head = re.match(r"^\s*\[([^\]]+)\]", b)
        body = b.split("\n", 1)[1] if "\n" in b else ""
        if head and head.group(1).strip() in {"features", "desktop", "memories", "tui"} and not body.strip():
            continue
        result.append(b)
    shutil.copy2(p, p.with_name("config.toml.bak-release-20261211"))
    p.write_text(re.sub(r"\n{3,}", "\n\n", "".join(result)).lstrip("\n"))


release_files()
release_lock_skills()
release_settings()
release_codex()
