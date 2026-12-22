require "./markup_parser/error"
require "./markup_parser/chars"
require "./markup_parser/foreign"
require "./markup_parser/node"
require "./markup_parser/attribute_names"
require "./markup_parser/scanner"
require "./markup_parser/encoding"
require "./markup_parser/entities"
require "./markup_parser/serializer"
require "./markup_parser/xml_parser"
require "./markup_parser/html_parser"

# Lightweight XML/HTML parser written in pure Crystal.
#
# ```
# doc = MarkupParser.parse_xml(%(<feed><entry id="1">Hello</entry></feed>))
# doc.root.not_nil!.find("entry").not_nil!["id"] # => "1"
#
# doc = MarkupParser.parse_html("<p>Hello<p>World")
# doc.find_all("p").map(&.text) # => ["Hello", "World"]
# ```
module MarkupParser
  VERSION = "0.0.1"

  # Parses a well-formed XML document.
  #
  # Raises `ParseError` when the input is not well-formed.
  def self.parse_xml(source : String) : Document
    XMLParser.new(source).parse
  end

  # Parses XML from raw bytes. The encoding is taken from the byte order mark
  # or the XML declaration (UTF-8 when neither is present). Raises `ParseError`
  # when the bytes are not valid in that encoding.
  def self.parse_xml(source : Bytes) : Document
    parse_xml(Encoding.decode(source, html: false))
  end

  # :ditto:
  def self.parse_xml(source : IO) : Document
    parse_xml(source.getb_to_end)
  end

  # Parses an HTML document leniently. Never raises on malformed markup:
  # missing `<html>`, `<head>` and `<body>` are created and unclosed elements
  # are closed implicitly.
  def self.parse_html(source : String) : Document
    HTMLParser.new(source).parse
  end

  # Parses HTML from raw bytes. The encoding is taken from the byte order mark
  # or a `<meta charset>` declaration (UTF-8 when neither is present).
  def self.parse_html(source : Bytes) : Document
    parse_html(Encoding.decode(source, html: true))
  end

  # :ditto:
  def self.parse_html(source : IO) : Document
    parse_html(source.getb_to_end)
  end
end
