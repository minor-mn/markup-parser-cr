require "./spec_helper"

private def body(source : String) : String
  html = MarkupParser.parse_html(source).body.not_nil!.to_html
  html.lchop("<body>").rchop("</body>")
end

describe "MarkupParser.parse_html" do
  it "parses a complete document" do
    doc = MarkupParser.parse_html(<<-HTML)
      <!DOCTYPE html>
      <html lang="ja">
      <head><meta charset="utf-8"><title>T &amp; t</title></head>
      <body class=main><h1 id="top">見出し</h1><p>本文</p></body>
      </html>
      HTML
    doc.html?.should be_true
    doc.doctype.not_nil!.name.should eq("html")
    doc.root.not_nil!["lang"].should eq("ja")
    doc.head.not_nil!.find("title").not_nil!.text.should eq("T & t")
    doc.find("meta").not_nil!["charset"].should eq("utf-8")
    doc.body.not_nil!["class"].should eq("main")
    doc.find_by_id("top").not_nil!.text.should eq("見出し")
    doc.find { |e| e.name == "p" }.not_nil!.text.should eq("本文")
  end

  it "creates the missing document structure" do
    doc = MarkupParser.parse_html("<p>Hello")
    doc.to_html.should eq("<html><head></head><body><p>Hello</p></body></html>\n")
    MarkupParser.parse_html("").to_html.should eq("<html><head></head><body></body></html>\n")
    MarkupParser.parse_html("text").body.not_nil!.text.should eq("text")
  end

  it "puts head content in the head" do
    doc = MarkupParser.parse_html("<title>t</title><link rel=x><p>b</p>")
    doc.head.not_nil!.elements.map(&.name).should eq(["title", "link"])
    doc.body.not_nil!.elements.map(&.name).should eq(["p"])

    doc = MarkupParser.parse_html("<head></head><script>1</script><body>b")
    doc.head.not_nil!.elements.map(&.name).should eq(["script"])
  end

  it "merges attributes of repeated html and body tags" do
    doc = MarkupParser.parse_html("<html a=1><body b=2><html a=9 c=3><body d=4>")
    doc.root.not_nil!.attributes.map { |a| {a.name, a.value} }.should eq([{"a", "1"}, {"c", "3"}])
    doc.body.not_nil!.attributes.map(&.name).should eq(["b", "d"])
    doc.find_all("body").size.should eq(1)
  end

  it "lowercases names and reads every attribute syntax" do
    doc = MarkupParser.parse_html(%(<DIV ID=a Class='b c' data-x="1 > 0" hidden title = t ID=dup>x</DIV>))
    div = doc.find("div").not_nil!
    div.attributes.map { |a| {a.name, a.value} }.should eq([
      {"id", "a"}, {"class", "b c"}, {"data-x", "1 > 0"}, {"hidden", ""}, {"title", "t"},
    ])
  end

  it "handles void elements" do
    body("a<br>b<img src=x>c<hr/>d<input></input>").should eq(%(a<br>b<img src="x">c<hr>d<input>))
    body("<div/>x").should eq("<div>x</div>")
  end

  it "closes elements implicitly" do
    body("<p>a<p>b<div>c</div>").should eq("<p>a</p><p>b</p><div>c</div>")
    body("<ul><li>a<li>b<ul><li>c</ul><li>d</ul>").should eq("<ul><li>a</li><li>b<ul><li>c</li></ul></li><li>d</li></ul>")
    body("<dl><dt>a<dd>b<dt>c</dl>").should eq("<dl><dt>a</dt><dd>b</dd><dt>c</dt></dl>")
    body("<select><option>a<option>b</select>").should eq("<select><option>a</option><option>b</option></select>")
    body("<h1>a<h2>b</h1>c").should eq("<h1>a</h1><h2>b</h2>c")
    body("<a href=1>x<a href=2>y").should eq(%(<a href="1">x</a><a href="2">y</a>))
    body("<p><b>x<p>y").should eq("<p><b>x</b></p><p>y</p>")
  end

  it "builds tables" do
    body("<table><tr><td>a<td>b<tr><th>c</table>x").should eq(
      "<table><tbody><tr><td>a</td><td>b</td></tr><tr><th>c</th></tr></tbody></table>x")
    body("<table><thead><tr><th>h<tbody><tr><td><p>a<td>b</table>").should eq(
      "<table><thead><tr><th>h</th></tr></thead><tbody><tr><td><p>a</p></td><td>b</td></tr></tbody></table>")
    body("<table><tr><td><table><tr><td>in</table>out</table>").should eq(
      "<table><tbody><tr><td><table><tbody><tr><td>in</td></tr></tbody></table>out</td></tr></tbody></table>")
  end

  it "ignores stray end tags" do
    body("a</div>b</span>c").should eq("abc")
    body("<div><table><tr><td>a</div>b</table>c</div>d").should eq(
      "<div><table><tbody><tr><td>ab</td></tr></tbody></table>c</div>d")
    body("a</p>b</br>c").should eq("a<p></p>b<br>c")
    body("<b><i>x</b>y").should eq("<b><i>x</i></b>y")
    body("x</body></html>y").should eq("xy")
  end

  it "keeps raw text elements raw" do
    doc = MarkupParser.parse_html(%(<script>if (a < b && c) { x = "</p>" }</SCRIPT><style>a > b { }</style><textarea>\n<b>&lt;</b></textarea>))
    doc.find("script").not_nil!.text.should eq(%(if (a < b && c) { x = "</p>" }))
    doc.find("style").not_nil!.text.should eq("a > b { }")
    doc.find("textarea").not_nil!.text.should eq("<b><</b>")
    doc.find("script").not_nil!.to_html.should eq(%(<script>if (a < b && c) { x = "</p>" }</script>))
    doc.find("textarea").not_nil!.to_html.should eq("<textarea>&lt;b&gt;&lt;&lt;/b&gt;</textarea>")
    MarkupParser.parse_html("<script>never closed").find("script").not_nil!.text.should eq("never closed")
  end

  it "drops the newline after <pre>" do
    doc = MarkupParser.parse_html("<pre>\n\na\n</pre>")
    doc.find("pre").not_nil!.text.should eq("\na\n")
    doc.find("pre").not_nil!.to_html.should eq("<pre>\n\na\n</pre>")
  end

  it "decodes character references" do
    body("&lt;&gt;&amp;&quot;&copy;&eacute;&hellip;&euro;&#65;&#x3042;&#X42;").should eq(%(&lt;&gt;&amp;"©é…€AあB))
    body("a &amp b &copy2024 &zzz; &notit; &#; &# & &;").should eq("a &amp; b ©2024 &amp;zzz; ¬it; &amp;#; &amp;# &amp; &amp;;")
    body("&#150;&#0;&#x110000;").should eq("–\ufffd\ufffd")
    body("a&nbsp;b").should eq("a&nbsp;b")
    MarkupParser.parse_html("a&nbsp;b").body.not_nil!.text.should eq("a\u00a0b")
  end

  it "decodes character references in attributes" do
    a = MarkupParser.parse_html(%(<a href="?a=1&amp;b=2&copy=3&lang=ja&ltx&lt;" title='&quot;q&quot;'>)).find("a").not_nil!
    a["href"].should eq("?a=1&b=2&copy=3&lang=ja&ltx<")
    a["title"].should eq(%("q"))
    a.to_html.should eq(%(<a href="?a=1&amp;b=2&amp;copy=3&amp;lang=ja&amp;ltx<" title="&quot;q&quot;"></a>))
  end

  it "parses comments and bogus markup" do
    doc = MarkupParser.parse_html("<!-- top --><html><body>a<!--b-->c<!-->d<!x>e<?php f ?>g</ >h< i<!--unclosed")
    doc.children.first.as(MarkupParser::Comment).content.should eq(" top ")
    comments = [] of String
    doc.body.not_nil!.each_descendant { |n| comments << n.content if n.is_a?(MarkupParser::Comment) }
    comments.should eq(["b", "", "x", "?php f ?", " ", "unclosed"])
    doc.body.not_nil!.text.should eq("acdegh< i")
  end

  it "parses legacy doctypes" do
    doc = MarkupParser.parse_html(%(<!doctype HTML PUBLIC "-//W3C//DTD HTML 4.01//EN" "http://www.w3.org/TR/html4/strict.dtd"><p>))
    doctype = doc.doctype.not_nil!
    doctype.name.should eq("html")
    doctype.public_id.should eq("-//W3C//DTD HTML 4.01//EN")
    doctype.system_id.should eq("http://www.w3.org/TR/html4/strict.dtd")
    doc.to_html.should start_with(%(<!DOCTYPE html PUBLIC "-//W3C//DTD HTML 4.01//EN" "http://www.w3.org/TR/html4/strict.dtd">\n<html>))
  end

  it "honors self-closing tags inside svg" do
    body(%(<svg viewBox="0 0 1 1"><g><circle r="1"/><title>t<b>x</b></title></g></svg><p>after)).should eq(
      %(<svg viewbox="0 0 1 1"><g><circle r="1"></circle><title>t<b>x</b></title></g></svg><p>after</p>))
  end

  it "survives hostile input" do
    doc = MarkupParser.parse_html("<div>" * 20_000 + "x")
    doc.body.not_nil!.text.should eq("x")
    doc.to_html.size.should be > 20_000

    MarkupParser.parse_html("<").body.not_nil!.text.should eq("<")
    MarkupParser.parse_html("</").body.not_nil!.text.should eq("</")
    MarkupParser.parse_html("<a href='x").find("a").not_nil!["href"].should eq("x")
    MarkupParser.parse_html("<p a=\"\xff\">\xfe").find("p").not_nil!.text.should eq("\ufffd")
    MarkupParser.parse_html("<!DOCTYPE").doctype.not_nil!.name.should eq("")
    MarkupParser.parse_html("a\u0000b").body.not_nil!.text.should eq("a\u0000b")
  end

  it "decodes bytes using the declared charset" do
    sjis = %(<meta charset="Shift_JIS"><p>).to_slice + Bytes[0x93, 0xfa, 0x96, 0x7b] + "</p>".to_slice
    MarkupParser.parse_html(sjis).find("p").not_nil!.text.should eq("日本")
    MarkupParser.parse_html(IO::Memory.new("<p>é</p>")).find("p").not_nil!.text.should eq("é")
  end

  it "serializes as HTML by default and as XML on request" do
    doc = MarkupParser.parse_html("<p>a<br>b")
    doc.find("p").not_nil!.to_s.should eq("<p>a<br>b</p>")
    doc.find("p").not_nil!.to_xml.should eq("<p>a<br/>b</p>")
  end
end
