from __future__ import annotations

import re
from pathlib import Path

from pypdf import PdfReader


def main() -> int:
    pdf_path = Path("docs") / "caravanparking-all.pdf"
    if not pdf_path.exists():
        raise SystemExit(f"PDF not found: {pdf_path}")

    reader = PdfReader(str(pdf_path))

    # Heuristic: hyphen used as discretionary hyphen at end-of-line
    # in extracted text often appears as "<letters>-\n<letters>".
    letters = "A-Za-zÁÉÍÓÚÜÑáéíóúüñ"
    pattern = re.compile(rf"[{letters}]{{2,}}-\n[{letters}]{{2,}}")

    hits: list[tuple[int, str, str]] = []
    soft_hyphen_hits: list[tuple[int, int]] = []
    for page_number, page in enumerate(reader.pages, start=1):
        text = page.extract_text() or ""

        # Soft hyphens (U+00AD) may not render like normal '-' in extraction.
        soft_count = text.count("\u00ad")
        if soft_count:
            soft_hyphen_hits.append((page_number, soft_count))

        for match in pattern.finditer(text):
            snippet = text[max(0, match.start() - 60) : match.end() + 60]
            hits.append((page_number, match.group(0), snippet.replace("\n", "\\n")))

    print(f"PDF: {pdf_path}")
    print(f"Pages: {len(reader.pages)}")
    print(f"Hyphen+newline hits: {len(hits)}")
    print(
        "Soft hyphen (U+00AD) hits: "
        + str(sum(count for _, count in soft_hyphen_hits))
        + ("" if not soft_hyphen_hits else f" across {len(soft_hyphen_hits)} pages")
    )

    for idx, (page_number, group, snippet) in enumerate(hits[:50], start=1):
        print(f"{idx:02d}. p{page_number}: {group!r} | ...{snippet}...")

    if len(hits) > 50:
        print(f"... plus {len(hits) - 50} more")

    if soft_hyphen_hits:
        print("Soft hyphen pages (page: count):")
        for page_number, count in soft_hyphen_hits[:50]:
            print(f"- p{page_number}: {count}")
        if len(soft_hyphen_hits) > 50:
            print(f"... plus {len(soft_hyphen_hits) - 50} more")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
