"""Source-adapter checks; synthesis and publication are covered by the native integration tests."""
import sys
import tempfile
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / '../../epub-to-m4b/src'))
from epub_to_m4b.text_reader import inspect_text


class TextInputTests(unittest.TestCase):
    def test_unicode_and_paragraphs(self):
        text = 'First paragraph, café and naïve.\n\nSecond paragraph.\nA deliberate line break.'
        for encoding in ('utf-8', 'utf-8-sig', 'utf-16'):
            with self.subTest(encoding=encoding), tempfile.TemporaryDirectory() as directory:
                path = Path(directory) / 'My article.TXT'
                path.write_bytes(text.encode(encoding))
                book = inspect_text(path)
                self.assertEqual(book.title, 'My article')
                self.assertEqual(book.full_text, text)
                self.assertEqual(book.character_count, len(text))
                self.assertEqual(len(book.chapters), 1)
                self.assertEqual(len(book.chapters[0].segments), 2)

    def test_rejects_empty_binary_and_undecodable_input(self):
        for data in (b'', b' \n\t', b'\x00binary', b'\x81\x82'):
            with self.subTest(data=data), tempfile.TemporaryDirectory() as directory:
                path = Path(directory) / 'invalid.txt'
                path.write_bytes(data)
                with self.assertRaises(ValueError):
                    inspect_text(path)

    def test_filename_title_whitespace_matches_audio_metadata(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'My   article.txt'
            path.write_text('One paragraph.', encoding='utf-8')
            book = inspect_text(path)
            self.assertEqual(book.title, 'My article')
            self.assertEqual(book.chapters[0].title, 'My article')


if __name__ == '__main__':
    unittest.main()
