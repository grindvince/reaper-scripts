#!/usr/bin/env python3
"""Génère index.xml (dépôt ReaPack) à partir des en-têtes des scripts.

Usage : python tools/gen_index.py <sha_du_commit>
Chaque dossier à la racine (sauf tools, .git, .github) est une catégorie ReaPack.
Les versions déjà publiées dans index.xml sont conservées ; une version n'est ajoutée
que si son numéro (@version) n'existe pas encore pour ce paquet.

Scripts (.lua, .eel, .py) : en-tête en commentaires « -- @tag valeur ».
Effets JSFX (.jsfx) : en-tête au format ReaPack « clé: valeur » (desc, author, version,
link, changelog, provides) ; ils sont publiés avec le type « effect ».
"""
import os
import re
import sys
import datetime
import urllib.parse
import xml.etree.ElementTree as ET
from xml.sax.saxutils import escape, quoteattr

USER, REPO, INDEX_NAME = "grindvince", "reaper-scripts", "grindvince"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SKIP = {"tools", ".git", ".github"}


JSFX_KEYS = {"desc", "author", "version", "link", "changelog", "provides", "noindex"}


def parse_jsfx_header(path):
    """En-tête JSFX : « clé: valeur » en début de ligne, lignes suivantes indentées = suite."""
    tags, cur = {}, None
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.rstrip("\n")
            if line.startswith("@"):
                break
            m = re.match(r"([A-Za-z_]\w*)\s*:\s*(.*)$", line)
            if m:
                key = m.group(1).lower()
                cur = key if key in JSFX_KEYS else None
                if cur:
                    tags[cur] = m.group(2).strip()
            elif cur and line.startswith(" "):
                tags[cur] = (tags[cur] + "\n" + line.strip()).strip()
    if "desc" in tags and "description" not in tags:
        tags["description"] = tags["desc"]
    return tags


def parse_header(path):
    if path.endswith(".jsfx"):
        return parse_jsfx_header(path)
    tags, cur = {}, None
    with open(path, encoding="utf-8") as f:
        for line in f:
            if not line.startswith("--"):
                break
            body = line[2:].rstrip("\n")
            m = re.match(r"\s*@(\w+)\s*(.*)$", body)
            if m:
                cur = m.group(1).lower()
                tags[cur] = m.group(2).strip()
            elif cur and body.startswith("   "):
                tags[cur] = (tags[cur] + "\n" + body.strip()).strip()
    return tags


def existing_versions(index_path):
    """{(categorie, paquet): [ (version, xml_texte) ]}"""
    out = {}
    if not os.path.exists(index_path):
        return out
    tree = ET.parse(index_path)
    for cat in tree.getroot().findall("category"):
        for pkg in cat.findall("reapack"):
            key = (cat.get("name"), pkg.get("name"))
            for v in pkg.findall("version"):
                out.setdefault(key, []).append((v.get("name"), v))
    return out


def version_xml(v):
    attrs = " ".join("%s=%s" % (k, quoteattr(v.get(k))) for k in ("name", "author", "time") if v.get(k))
    parts = ["      <version %s>" % attrs]
    cl = v.find("changelog")
    if cl is not None and cl.text:
        parts.append("        <changelog><![CDATA[%s]]></changelog>" % cl.text)
    for s in v.findall("source"):
        attrs = ""
        if s.get("file"):
            attrs += " file=%s" % quoteattr(s.get("file"))
        if s.get("main"):
            attrs += ' main="%s"' % s.get("main")
        parts.append("        <source%s>%s</source>" % (attrs, escape(s.text.strip())))
    parts.append("      </version>")
    return "\n".join(parts)


def main():
    if len(sys.argv) < 2:
        sys.exit("usage: gen_index.py <commit_sha>")
    sha = sys.argv[1]
    index_path = os.path.join(ROOT, "index.xml")
    old = existing_versions(index_path)
    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    lines = ['<?xml version="1.0" encoding="utf-8"?>',
             '<index version="1" name=%s commit=%s>' % (quoteattr(INDEX_NAME), quoteattr(sha))]
    for cat in sorted(d for d in os.listdir(ROOT) if os.path.isdir(os.path.join(ROOT, d)) and d not in SKIP):
        files = sorted(f for f in os.listdir(os.path.join(ROOT, cat)) if f.endswith((".lua", ".eel", ".py", ".jsfx")))
        if not files:
            continue
        lines.append("  <category name=%s>" % quoteattr(cat))
        for fn in files:
            tags = parse_header(os.path.join(ROOT, cat, fn))
            if "version" not in tags or "noindex" in tags:
                continue
            is_fx = fn.endswith(".jsfx")
            lines.append('    <reapack name=%s type=%s desc=%s>'
                         % (quoteattr(fn), quoteattr("effect" if is_fx else "script"),
                            quoteattr(tags.get("description", fn))))
            if tags.get("link"):
                lines.append("      <metadata>")
                lines.append('        <link rel="website">%s</link>' % escape(tags["link"]))
                lines.append("      </metadata>")
            versions = old.get((cat, fn), [])
            for name, v in versions:
                lines.append(version_xml(v))
            if tags["version"] not in [n for n, _ in versions]:
                url = "https://github.com/%s/%s/raw/%s/%s" % (
                    USER, REPO, sha, urllib.parse.quote("%s/%s" % (cat, fn), safe="/()"))
                v = ['      <version name=%s author=%s time=%s>'
                     % (quoteattr(tags["version"]), quoteattr(tags.get("author", USER)), quoteattr(now))]
                if tags.get("changelog"):
                    v.append("        <changelog><![CDATA[%s]]></changelog>" % tags["changelog"])
                # main="main" = action à enregistrer : seulement pour les scripts
                v.append('        <source%s>%s</source>' % ("" if is_fx else ' main="main"', escape(url)))
                # fichiers supplémentaires (@provides), relatifs au dossier du paquet ; [main] = action
                for line in tags.get("provides", "").splitlines():
                    line = line.strip()
                    if not line:
                        continue
                    is_main = line.startswith("[main]")
                    rel = line[len("[main]"):].strip() if is_main else line
                    purl = "https://github.com/%s/%s/raw/%s/%s" % (
                        USER, REPO, sha, urllib.parse.quote("%s/%s" % (cat, rel), safe="/()"))
                    v.append('        <source file=%s%s>%s</source>'
                             % (quoteattr(rel), ' main="main"' if is_main else "", escape(purl)))
                v.append("      </version>")
                lines.append("\n".join(v))
            lines.append("    </reapack>")
        lines.append("  </category>")
    lines.append("  <metadata>")
    lines.append('    <link rel="website">https://github.com/%s/%s</link>' % (USER, REPO))
    lines.append("  </metadata>")
    lines.append("</index>")
    with open(index_path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print("index.xml écrit (commit %s)" % sha)


if __name__ == "__main__":
    main()
