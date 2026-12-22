# markup-parser-cr

A lightweight XML/HTML parser written in pure Crystal. It does not link against libxml2 or any other C library.

## Installation

Add it to your `shard.yml`:

```yaml
dependencies:
  markup_parser:
    github: minor-mn/markup-parser-cr
```

## Usage

```crystal
require "markup_parser"

# XML (raises MarkupParser::ParseError unless well-formed)
doc = MarkupParser.parse_xml(%(<feed><entry id="1">Hello</entry></feed>))
entry = doc.root.not_nil!.find("entry").not_nil!
entry["id"]  # => "1"
entry.text   # => "Hello"
doc.to_xml   # => "<feed><entry id=\"1\">Hello</entry></feed>\n"

# HTML (builds a tree from broken markup without raising)
doc = MarkupParser.parse_html("<title>t</title><p>Hello<p>World")
doc.find_all("p").map(&.text) # => ["Hello", "World"]
doc.head.not_nil!.find("title").not_nil!.text # => "t"
doc.to_html
# => "<html><head><title>t</title></head><body><p>Hello</p><p>World</p></body></html>\n"
```

`parse_xml` and `parse_html` accept a `String`, `Bytes` or `IO`. For `Bytes` and `IO` the encoding is detected from the byte order mark, the XML declaration or `<meta charset>`. Text labelled Shift_JIS or EUC-JP is read with its Windows extensions (`①`, `髙`, ...).

### Nodes

| Class | Members |
| --- | --- |
| `Document` | `root` `doctype` `head` `body` `version` `encoding` `html?` |
| `Element` | `name` `attributes` `[]` `[]?` `[]=` `prefix` `local_name` `namespace_uri` |
| `Text` / `CData` / `Comment` | `content` |
| `ProcessingInstruction` | `target` `content` |
| `DocumentType` | `name` `public_id` `system_id` `internal_subset` |
| `EntityReference` | `name` (a reference to an external entity that was not expanded) |

All nodes: `parent` `document` `next_sibling` `previous_sibling` `text` `remove` `to_xml` `to_html` `to_s`

`Document` and `Element`: `children` `elements` `<<` `insert` `delete` `each_descendant` `each_element` `find` `find_all` `find_by_id`

## Scope

- XML: XML 1.0 well-formedness checking, internal entity expansion and namespace resolution. There is no DTD validation, and namespace constraints are not enforced: an undeclared prefix is accepted and has a `namespace_uri` of `nil`.
- Bytes that are invalid in the declared encoding raise `ParseError` in XML and are dropped or replaced in HTML.
- External entities and external DTDs are never loaded. Entity expansion size and nesting depth are limited.
- HTML: a lenient parser that creates missing `<html>`, `<head>` and `<body>` elements and handles void elements, omitted end tags (`p`, `li`, `td`, ...) and raw text elements such as `script` and `style`. It does not implement the full HTML5 tree construction algorithm (adoption agency, foster parenting, ...).
- `to_xml` always writes well-formed XML for a parsed HTML document. What XML cannot express is adapted: invalid characters become U+FFFD, invalid name characters `UXXXXXX`, and `--` in comments `- -`.
- HTML named character references cover the 252 entities of HTML 4.
- There is no XPath or CSS selector support.
- Encodings other than UTF-8 and UTF-16 are converted with the Crystal standard library (iconv).

## Development

```bash
crystal spec
```

## License

[MIT](LICENSE)
