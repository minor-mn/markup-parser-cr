require "./spec_helper"

private def root(source : String) : MarkupParser::Element
  MarkupParser.parse_xml(source).root.not_nil!
end

private def error(source : String) : MarkupParser::ParseError
  expect_raises(MarkupParser::ParseError) { MarkupParser.parse_xml(source) }
end

describe "MarkupParser.parse_xml" do
  it "parses elements, attributes and text" do
    doc = MarkupParser.parse_xml(%(<?xml version="1.0" encoding="UTF-8"?>\n<feed lang='ja'><entry id="1">Hello</entry><entry id="2"/></feed>\n))
    doc.html?.should be_false
    doc.version.should eq("1.0")
    doc.encoding.should eq("UTF-8")

    feed = doc.root.not_nil!
    feed.name.should eq("feed")
    feed["lang"].should eq("ja")
    feed["missing"]?.should be_nil
    expect_raises(KeyError) { feed["missing"] }

    entries = feed.find_all("entry")
    entries.map(&.["id"]).should eq(["1", "2"])
    entries[0].text.should eq("Hello")
    entries[1].children.should be_empty
    entries[0].parent.should be(feed)
    entries[0].next_sibling.should be(entries[1])
    entries[1].previous_sibling.should be(entries[0])
    entries[0].document.should be(doc)
  end

  it "keeps whitespace and multibyte text" do
    node = root("<a>  日本語 <b>𝄞</b>\n</a>")
    node.text.should eq("  日本語 𝄞\n")
    node.children.size.should eq(3)
  end

  it "decodes predefined entities and character references" do
    node = root(%(<a t="&lt;&amp;&#x41;&#66;&quot;">&lt;b&gt; &amp; &apos;&#x3042;&#12356;</a>))
    node["t"].should eq(%(<&AB"))
    node.text.should eq("<b> & 'あい")
    node.children.size.should eq(1)
  end

  it "normalizes line endings and attribute whitespace" do
    node = root("<a t=\"x\r\ny\tz\">l1\r\nl2\rl3&#13;</a>")
    node["t"].should eq("x y z")
    node.text.should eq("l1\nl2\nl3\r")
  end

  it "parses CDATA, comments and processing instructions" do
    doc = MarkupParser.parse_xml("<!-- top --><?style href='a.css'?><a>x<![CDATA[<raw> & ]]>y<!--c--><?pi?></a><!--end-->")
    doc.children.map(&.class).should eq([MarkupParser::Comment, MarkupParser::ProcessingInstruction, MarkupParser::Element, MarkupParser::Comment])
    pi = doc.children[1].as(MarkupParser::ProcessingInstruction)
    pi.target.should eq("style")
    pi.content.should eq("href='a.css'")

    a = doc.root.not_nil!
    a.text.should eq("x<raw> & y")
    a.children[1].cdata?.should be_true
    a.children[3].as(MarkupParser::Comment).content.should eq("c")
    a.children[4].as(MarkupParser::ProcessingInstruction).content.should eq("")
  end

  it "parses the doctype and expands internal entities" do
    doc = MarkupParser.parse_xml(<<-XML)
      <!DOCTYPE note PUBLIC "-//X//Y" "note.dtd" [
        <!ELEMENT note (#PCDATA|b)*>
        <!ATTLIST note a CDATA "]>">
        <!-- <!ENTITY ignored "x"> -->
        <!ENTITY name "World">
        <!ENTITY name "ignored">
        <!ENTITY greet "Hello, &name;&#33; <b>bold</b>">
      ]>
      <note title="&name; &amp; co">&greet;</note>
      XML
    doctype = doc.doctype.not_nil!
    doctype.name.should eq("note")
    doctype.public_id.should eq("-//X//Y")
    doctype.system_id.should eq("note.dtd")
    doctype.internal_subset.not_nil!.should contain("<!ENTITY name")

    note = doc.root.not_nil!
    note["title"].should eq("World & co")
    note.text.should eq("Hello, World! bold")
    note.find("b").not_nil!.text.should eq("bold")
  end

  it "keeps references to entities it cannot see" do
    doc = MarkupParser.parse_xml(%(<!DOCTYPE a SYSTEM "a.dtd"><a>x&ext;y</a>))
    a = doc.root.not_nil!
    a.children[1].as(MarkupParser::EntityReference).name.should eq("ext")
    a.to_xml.should eq("<a>x&ext;y</a>")
  end

  it "never loads external entities" do
    doc = MarkupParser.parse_xml(%(<!DOCTYPE a [<!ENTITY xxe SYSTEM "file:///etc/passwd">]><a>&xxe;</a>))
    doc.root.not_nil!.text.should eq("")
    error(%(<!DOCTYPE a [<!ENTITY xxe SYSTEM "file:///etc/passwd">]><a b="&xxe;"/>))
  end

  it "resolves namespaces" do
    node = root(%(<a xmlns="urn:default" xmlns:x="urn:x"><x:b xml:lang="en"><c xmlns=""/></x:b></a>))
    node.namespace_uri.should eq("urn:default")
    b = node.find("x:b").not_nil!
    b.prefix.should eq("x")
    b.local_name.should eq("b")
    b.namespace_uri.should eq("urn:x")
    b.lookup_namespace("xml").should eq(MarkupParser::XML_NAMESPACE)
    node.find("c").not_nil!.namespace_uri.should be_nil
  end

  it "accepts String, Bytes and IO" do
    MarkupParser.parse_xml("<a>é</a>".to_slice).root.not_nil!.text.should eq("é")
    MarkupParser.parse_xml(IO::Memory.new("\uFEFF<a>é</a>")).root.not_nil!.text.should eq("é")
  end

  it "decodes other encodings from bytes" do
    latin1 = %(<?xml version="1.0" encoding="ISO-8859-1"?><a>caf).to_slice + Bytes[0xe9] + "</a>".to_slice
    MarkupParser.parse_xml(latin1).root.not_nil!.text.should eq("café")

    utf16 = "\uFEFF<a>日本</a>".encode("UTF-16LE")
    MarkupParser.parse_xml(utf16).root.not_nil!.text.should eq("日本")
  end

  it "decodes vendor characters in Shift_JIS" do
    head = %(<?xml version="1.0" encoding="Shift_JIS"?><a>).to_slice
    MarkupParser.parse_xml(head + Bytes[0x87, 0x40] + "</a>".to_slice).root.not_nil!.text.should eq("①")
    expect_raises(MarkupParser::ParseError, "not valid shift_jis") do
      MarkupParser.parse_xml(head + Bytes[0x87, 0x20] + "</a>".to_slice)
    end
  end

  it "accepts every kind of declaration" do
    MarkupParser.parse_xml(<<-XML).root.not_nil!.name.should eq("a")
      <!DOCTYPE a [
        <!ELEMENT a (b, (c | d)+, e?)*>
        <!ELEMENT b ( #PCDATA )><!ELEMENT c (#PCDATA)*><!ELEMENT d EMPTY><!ELEMENT e ANY >
        <!ATTLIST a>
        <!ATTLIST a x CDATA #IMPLIED y (1|two | 3) "1" z NOTATION (n) #REQUIRED
                    w NMTOKENS #FIXED 'p &amp; &#65;'>
        <!NOTATION n SYSTEM "n"><!NOTATION m PUBLIC "m"><!NOTATION o PUBLIC "o" "o">
        <!ENTITY % p "x"><!ENTITY % q SYSTEM "q">
        <!ENTITY img SYSTEM "i.png" NDATA n>
      ]><a/>
      XML
  end

  it "allows a carriage return from a character reference in an entity" do
    root(%(<!DOCTYPE a [<!ENTITY e "x&#13;">]><a>&e;</a>)).text.should eq("x\r")
  end

  it "keeps unexpanded references in attributes" do
    a = root(%(<!DOCTYPE a SYSTEM "a.dtd" [<!ENTITY i "[&ext;]">]><a b="1 &amp; &i; é &two;" c="&amp;ext;"/>))
    a["b"].should eq("1 & [&ext;] é &two;")
    a.to_xml.should eq(%(<a b="1 &amp; [&ext;] é &two;" c="&amp;ext;"/>))
    a["b"] = "&ext;"
    a.to_xml.should start_with(%(<a b="&amp;ext;"))
  end

  it "reads many attributes in linear time" do
    many = String.build { |io| 100_000.times { |i| io << " a" << i << "='1'" } }
    root("<a#{many}/>").attributes.size.should eq(100_000)
    error("<a#{many} a5='2'/>")
  end

  describe "errors" do
    it "reports the position" do
      e = error("<a>\n  <b>text</c>\n</a>")
      e.line_number.should eq(2)
      e.column_number.should eq(10)
      e.message.not_nil!.should contain("Expected </b> but found </c>")
    end

    it "rejects malformed documents" do
      error("")
      error("just text")
      error("<a>")
      error("<a></a><b></b>")
      error("<a></a>text")
      error("<a b=1/>")
      error("<a b='1' b='2'/>")
      error("<a b='1'c='2'/>")
      error("<a b='<'/>")
      error("<a>&undefined;</a>")
      error("<a>&#0;</a>")
      error("<a>&#xD800;</a>")
      error("<a>a & b</a>")
      error("<a>]]></a>")
      error("<a><!-- a -- b --></a>")
      error("<a><![CDATA[x</a>")
      error("<a>\u0001</a>")
      error("<1a/>")
      error("<a><?xml version='1.0'?></a>")
      error(" <?xml version='1.0'?><a/>")
      error("<?xml encoding='UTF-8'?><a/>")
      error("\xff<a/>")
    end

    it "rejects invalid characters everywhere" do
      ["\u0001", "\uffff"].each do |char|
        error("<a>#{char}</a>")
        error("<a><![CDATA[#{char}]]></a>")
        error("<a><!--#{char}--></a>")
        error("<a><?p #{char}?></a>")
        error("<a b='#{char}'/>")
        error(%(<!DOCTYPE a SYSTEM "#{char}"><a/>))
      end
      root("<a>\ufffd\uff01</a>").text.should eq("\ufffd\uff01")
    end

    it "rejects a malformed XML declaration" do
      error(%(<?xml encoding="UTF-8" version="1.0"?><a/>))
      error(%(<?xml version="1.0" standalone="yes" encoding="UTF-8"?><a/>))
      error(%(<?xml version="1.0" version="1.0"?><a/>))
      error(%(<?xml version="1.0" encoding="!!"?><a/>))
    end

    it "rejects malformed declarations in the DOCTYPE" do
      [
        "<!ELEMENT !!!>", "<!ELEMENT a>", "<!ELEMENT a FOO>", "<!ELEMENT a (b,c|d)>", "<!ELEMENT a (b>",
        "<!ELEMENT a (#PCDATA|b)>", "<!ELEMENT a ()>", "<!ATTLIST a b>", "<!ATTLIST a b FOO #IMPLIED>",
        "<!ATTLIST a b CDATA '<'>", "<!ATTLIST a b CDATA #FOO>", "<!ATTLIST a b (x", "<!NOTATION n>",
        %(<!ENTITY e "a & b">), %(<!ENTITY e "100%">), "<!ENTITY e FOO>", %(<!ENTITY e PUBLIC "x">),
        %(<!ENTITY % p "x" y>),
      ].each { |declaration| error("<!DOCTYPE a [#{declaration}]><a/>") }
    end

    it "rejects recursive entities" do
      error(%(<!DOCTYPE a [<!ENTITY x "&y;"><!ENTITY y "&x;">]><a>&x;</a>))
      error(%(<!DOCTYPE a [<!ENTITY x "&x;">]><a b="&x;"/>))
    end

    it "rejects entities with unbalanced markup" do
      error(%(<!DOCTYPE a [<!ENTITY x "<b>">]><a>&x;</b></a>))
      error(%(<!DOCTYPE a [<!ENTITY x "</a><a>">]><a>&x;</a>))
    end

    it "stops exponential entity expansion" do
      entities = (1..12).join { |i| %(<!ENTITY e#{i} "#{"&e#{i - 1};" * 10}">) }
      e = error(%(<!DOCTYPE a [<!ENTITY e0 "0123456789">#{entities}]><a>&e12;</a>))
      e.message.not_nil!.should contain("expansion limit")
    end

    it "limits nesting depth" do
      error("<a>" * 5000 + "</a>" * 5000)
    end
  end

  describe "serialization" do
    it "round-trips a document" do
      source = %(<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<!DOCTYPE a SYSTEM "a.dtd">\n<!--c-->\n<a x="1 &amp; &quot;2&quot;&#10;"><b/>t &lt; u<![CDATA[<&>]]><?p q?></a>\n)
      doc = MarkupParser.parse_xml(source)
      doc.to_xml.should eq(source)
      doc.to_s.should eq(source)
      MarkupParser.parse_xml(doc.to_xml).to_xml.should eq(source)
    end

    it "serializes a subtree" do
      root("<a><b c='d'>e</b></a>").find("b").not_nil!.to_xml.should eq(%(<b c="d">e</b>))
    end
  end

  describe "tree editing" do
    it "moves, inserts and removes nodes" do
      a = root("<a><b/><c/></a>")
      b, c = a.elements
      a << b
      a.to_xml.should eq("<a><c/><b/></a>")

      d = MarkupParser::Element.new("d")
      d["k"] = "v"
      d << MarkupParser::Text.new("t")
      a.insert(1, d)
      a.to_xml.should eq(%(<a><c/><d k="v">t</d><b/></a>))

      c.remove
      c.parent.should be_nil
      d.delete_attribute("k").should eq("v")
      a.to_xml.should eq("<a><d>t</d><b/></a>")

      expect_raises(ArgumentError) { d << a }
    end

    it "leaves the tree alone when the index is out of range" do
      a = root("<a><b/><c/></a>")
      b = a.elements[0]
      expect_raises(IndexError) { a.insert(3, b) }
      expect_raises(IndexError) { a.insert(-4, b) }
      a.to_xml.should eq("<a><b/><c/></a>")
      a.insert(-1, b)
      a.to_xml.should eq("<a><c/><b/></a>")
      a.insert(-2, MarkupParser::Element.new("d"))
      a.to_xml.should eq("<a><c/><d/><b/></a>")
    end
  end
end
