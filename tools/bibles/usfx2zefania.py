#!/usr/bin/env python3
"""Convert an eBible.org USFX file to the Zefania XML that Bible.swift reads.

    python3 -I tools/bibles/usfx2zefania.py <id>_usfx.xml "<Bible name>" Resources/Bibles/<ID>.xml [BookNames.xml]

Only the 66 protestant books are kept; footnotes and cross references are dropped.
BookNames.xml (from the same eBible zip) gives non-Latin book names, which Bible.swift keeps.
Check the translation's licence on its eBible.org copyright page and add it to Resources/Bibles/ALLOWED.txt.
"""
import sys
import xml.etree.ElementTree as ET
from xml.sax.saxutils import escape, quoteattr

BOOKS = ("GEN EXO LEV NUM DEU JOS JDG RUT 1SA 2SA 1KI 2KI 1CH 2CH EZR NEH EST JOB PSA PRO ECC SNG ISA JER LAM EZK "
         "DAN HOS JOL AMO OBA JON MIC NAM HAB ZEP HAG ZEC MAL MAT MRK LUK JHN ACT ROM 1CO 2CO GAL EPH PHP COL 1TH "
         "2TH 1TI 2TI TIT PHM HEB JAS 1PE 2PE 1JN 2JN 3JN JUD REV").split()
SKIP = {"f", "x", "fe", "h", "toc", "id", "ide", "s", "rem", "fig"}   # not part of a verse's text


def convert(src, name, names_file=None):
    names = {}
    if names_file:
        for b in ET.parse(names_file).getroot():
            names[b.get("code")] = b.get("long") or b.get("short") or ""
    out = {}   # book number -> chapter -> verse -> text
    state = {"book": 0, "chapter": 0, "verse": 0, "buf": []}

    def flush():
        if state["book"] and state["chapter"] and state["verse"]:
            text = " ".join("".join(state["buf"]).split())
            if text:
                out.setdefault(state["book"], {}).setdefault(state["chapter"], {})[state["verse"]] = text
        state["verse"], state["buf"] = 0, []

    def walk(el):
        tag = el.tag
        if tag == "book":
            flush()
            code = el.get("id")
            state["book"] = BOOKS.index(code) + 1 if code in BOOKS else 0
            state["chapter"] = 0
        elif tag == "c":
            flush()
            state["chapter"] = int(el.get("id").split("-")[0])
        elif tag == "v":
            flush()
            # shortcut: a combined verse ("3-4") is stored under its first number only; split it if a later reader needs both.
            state["verse"] = int(el.get("id").split("-")[0])
        elif tag == "ve":
            flush()
        if tag in SKIP:
            pass
        else:
            if el.text and state["verse"]:
                state["buf"].append(el.text)
            for child in el:
                walk(child)
        if el.tail and state["verse"]:
            state["buf"].append(el.tail)
        if tag == "book":
            flush()

    walk(ET.parse(src).getroot())
    lines = ['<?xml version="1.0" encoding="UTF-8"?>', f"<XMLBIBLE biblename={quoteattr(name)}>"]
    for b in sorted(out):
        code = BOOKS[b - 1]
        lines.append(f'<BIBLEBOOK bnumber="{b}" bname={quoteattr(names.get(code) or code)}>')
        for c in sorted(out[b]):
            lines.append(f'<CHAPTER cnumber="{c}">')
            lines += [f'<VERS vnumber="{v}">{escape(t)}</VERS>' for v, t in sorted(out[b][c].items())]
            lines.append("</CHAPTER>")
        lines.append("</BIBLEBOOK>")
    lines.append("</XMLBIBLE>")
    return out, "\n".join(lines) + "\n"


if __name__ == "__main__":
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    out, xml = convert(sys.argv[1], sys.argv[2], sys.argv[4] if len(sys.argv) > 4 else None)
    # Self-check: a whole protestant Bible, with John 3:16 present.
    verses = sum(len(v) for ch in out.values() for v in ch.values())
    assert len(out) == 66, f"expected 66 books, got {len(out)}"
    assert out[43][3].get(16), "John 3:16 missing"
    assert verses > 30000, f"only {verses} verses"
    open(sys.argv[3], "w", encoding="utf-8").write(xml)
    print(f"{sys.argv[3]}: 66 books, {verses} verses")
