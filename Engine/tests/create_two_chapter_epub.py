from pathlib import Path

from ebooklib import epub


ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "tests" / "fixtures" / "two-chapter.epub"

book = epub.EpubBook()
book.set_identifier("luna-two-chapter-fixture")
book.set_title("Two Chapter Reading Order Fixture")
book.set_language("en")
book.add_author("Converter Acceptance Test")

first = epub.EpubHtml(title="First Chapter", file_name="chapter_one.xhtml", lang="en")
first.content = (
    "<html xmlns='http://www.w3.org/1999/xhtml'><head><title>First Chapter</title></head><body>"
    "<h1 id='first-heading'>First Chapter</h1>"
    "<p>First chapter begins with the alpha passage.</p>"
    "<p>The second paragraph ends the opening chapter.</p>"
    "</body></html>"
)
second = epub.EpubHtml(title="Second Chapter", file_name="chapter_two.xhtml", lang="en")
second.content = (
    "<html xmlns='http://www.w3.org/1999/xhtml'><head><title>Second Chapter</title></head><body>"
    "<h1 id='second-heading'>Second Chapter</h1>"
    "<p>Second chapter starts after the first chapter has ended.</p>"
    "<p>The final passage closes the fixture book.</p>"
    "</body></html>"
)
book.add_item(first)
book.add_item(second)
book.add_item(epub.EpubNav())
book.add_item(epub.EpubNcx())
book.toc = (
    epub.Link("chapter_one.xhtml", "First Chapter", "first"),
    epub.Link("chapter_two.xhtml", "Second Chapter", "second"),
)
book.spine = ["nav", first, second]
OUTPUT.parent.mkdir(parents=True, exist_ok=True)
epub.write_epub(str(OUTPUT), book, options={"raise_exceptions": True})
print(OUTPUT)

