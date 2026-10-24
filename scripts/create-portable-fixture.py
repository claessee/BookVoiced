"""Small valid EPUB with PNG cover for the bundled FFmpeg acceptance check."""
from ebooklib import epub
import struct
import zlib

book = epub.EpubBook()
book.set_identifier('portable-cover-fixture')
book.set_title('Portable Cover Fixture')
book.set_language('en')
book.add_author('BookVoiced Test')
sections = []
for index in (1, 2):
    chapter = epub.EpubHtml(title=f'Chapter {index}', file_name=f'chapter{index}.xhtml', lang='en')
    chapter.content = f'''<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Chapter {index}</title></head><body><h1>Chapter {index}</h1><p>The old storyteller settled into his chair. Outside, the wind moved quietly through the trees. This is chapter {index} of our short book.</p></body></html>'''
    book.add_item(chapter)
    sections.append(chapter)
book.toc = tuple(epub.Link(c.file_name, c.title, f'chapter{i}') for i, c in enumerate(sections, 1))
book.spine = ['nav'] + sections
book.add_item(epub.EpubNav())
book.add_item(epub.EpubNcx())
def chunk(kind, data):
    return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data) & 0xffffffff)
png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 8, 8, 8, 2, 0, 0, 0)) + chunk(b'IDAT', zlib.compress((b'\x00' + b'\x40\x60\x70' * 8) * 8)) + chunk(b'IEND', b'')
book.set_cover('cover.png', png, create_page=False)
epub.write_epub('build/portable/covered-fixture.epub', book)
