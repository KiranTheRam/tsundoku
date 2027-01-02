import Testing
@testable import Tsundoku

struct CatalogDescriptionTests {
    @Test("The inline reveal opens slowly for long text and retraces the same heights on collapse")
    func descriptionReveal() {
        let heights = [0.0, 0.25, 0.5, 0.75, 1.0].map {
            SeriesDescriptionReveal.height(preview: 80, full: 1280, progress: $0)
        }
        #expect(heights == [80, 160, 320, 640, 1280])
        #expect(SeriesDescriptionReveal.height(preview: 80, full: 60, progress: 0.5) == 60)
        #expect(SeriesDescriptionReveal.height(preview: 0, full: 60, progress: 0) == 60)
    }

    @Test("Kavita's wrapped book description displays as prose")
    func kavitaDescription() {
        let prose = "Jane Austen's first published novel, \"Sense and Sensibility\" teaches a balance of reason and emotion."
        #expect(CatalogDescription.plainText("<div>\n<p>\(prose)</p></div>") == prose)
    }

    @Test("Paragraphs, breaks, lists, inline emphasis and links retain readable text")
    func structure() {
        #expect(CatalogDescription.plainText("<p>First <b>bold</b> and <i>italic</i>.</p><p>Second<br>line.</p>")
                == "First bold and italic.\n\nSecond\nline.")
        #expect(CatalogDescription.plainText("<ul><li>One</li><li><a href='https://example.com'>Two</a></li></ul>")
                == "One\n\nTwo")
        #expect(CatalogDescription.plainText("<table><tr><td>One</td><td>Two</td></tr></table>") == "One Two")
    }

    @Test("Named and numeric entities decode once, including Unicode")
    func entities() {
        #expect(CatalogDescription.plainText("<p>A&nbsp;&amp; B &mdash; &ldquo;C&rdquo; &#39; &#x1F4DA;</p>")
                == "A & B — “C” ' 📚")
        #expect(CatalogDescription.plainText("Fish &amp; chips\n\n2 < 3 &amp; 4 > 1")
                == "Fish & chips\n\n2 < 3 & 4 > 1")
        #expect(CatalogDescription.plainText("<p>&lt;b&gt;literal&lt;/b&gt; &amp;amp;</p>")
                == "<b>literal</b> &amp;")
    }

    @Test("Plain descriptions preserve their original line breaks and punctuation")
    func plainText() {
        let prose = "One line.\nAnother line.\n\n日本語 *stars* 2 < 3 and 4 > 1."
        #expect(CatalogDescription.plainText(prose) == prose)
        #expect(CatalogDescription.plainText("").isEmpty)
        #expect(CatalogDescription.plainText(" \n ").isEmpty)
    }

    @Test("Malformed fragments and attributes containing angle brackets are tolerated")
    func fragments() {
        #expect(CatalogDescription.plainText("<DIV><p>One <strong>two</DIV>") == "One two")
        #expect(CatalogDescription.plainText("<p title='a > b'>Text</p><!-- hidden -->") == "Text")
        #expect(CatalogDescription.plainText("<p>One\n   two\t three</p><p>Four</p>") == "One two three\n\nFour")
    }

    @Test("Non-content HTML and remote resources do not become description text")
    func nonContent() {
        let html = """
        <html><head><title>Hidden title</title><style>p { color: red }</style></head>
        <body><p>Visible<script>alert('hidden')</script> text<img src="https://invalid.example/cover"></p>
        <iframe src="https://invalid.example">Hidden frame</iframe><template>Hidden template</template></body></html>
        """
        #expect(CatalogDescription.plainText(html) == "Visible text")
        #expect(CatalogDescription.plainText("<div><br>&nbsp;</div>").isEmpty)
    }
}
