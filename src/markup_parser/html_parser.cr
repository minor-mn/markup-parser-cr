module MarkupParser
  # :nodoc:
  #
  # Lenient HTML parser. It follows the spirit of the HTML tree construction
  # rules (implied `<html>`/`<head>`/`<body>`, void elements, implied end
  # tags, raw text elements) without implementing the full HTML5 algorithm.
  class HTMLParser
    MAX_DEPTH = 512

    VOID_ELEMENTS     = Serializer::VOID_ELEMENTS
    RAW_TEXT_ELEMENTS = Serializer::RAW_TEXT_ELEMENTS
    RCDATA_ELEMENTS   = Set{"title", "textarea"}
    HEAD_ELEMENTS     = Set{
      "base", "basefont", "bgsound", "link", "meta", "title", "script", "style", "noscript", "noframes", "template",
    }
    HEADINGS = Set{"h1", "h2", "h3", "h4", "h5", "h6"}

    # Start tags that close an open `<p>`.
    P_CLOSERS = Set{
      "address", "article", "aside", "blockquote", "center", "details", "dialog", "dir", "div", "dl",
      "fieldset", "figcaption", "figure", "footer", "header", "hgroup", "main", "menu", "nav", "ol",
      "p", "section", "summary", "ul", "h1", "h2", "h3", "h4", "h5", "h6", "pre", "listing", "form",
      "table", "hr", "xmp", "plaintext", "li", "dd", "dt",
    }

    # Elements that implied end tags and stray end tags never reach across.
    SCOPE_BOUNDARIES = Set{"html", "table", "td", "th", "caption", "template", "object", "applet", "marquee"} +
                       Foreign::SVG_INTEGRATION + Foreign::MATHML_INTEGRATION
    TABLE_BOUNDARIES = Set{"html", "table", "template"}
    TABLE_PARTS      = Set{"table", "caption", "colgroup", "thead", "tbody", "tfoot", "tr", "td", "th"}
    TABLE_SECTIONS   = Set{"thead", "tbody", "tfoot"}

    # End tags that only `TABLE_BOUNDARIES` stop.
    WIDE_SCOPE_ENDS = TABLE_PARTS + Set{"svg", "math"}

    NO_NAMES = [] of String

    # An open element. *name* is the lowercase tag name, *content* the kind of
    # content its children are.
    private record Open, element : Element, name : String, content : Foreign::Context

    private enum Mode
      BeforeHead
      InHead
      AfterHead
      InBody
    end

    @s : Scanner
    @html : Element?
    @head : Element?
    @body : Element?

    def initialize(source : String)
      source = source.scrub unless source.valid_encoding?
      source = source.gsub("\r\n", "\n").tr("\r", "\n") if source.includes?('\r')
      @s = Scanner.new(source)
      @doc = Document.new(html: true)
      @stack = [] of Open
      @mode = Mode::BeforeHead
      # Whether </html> was seen with nothing but whitespace and comments since.
      @after_html = false
      # Character data waiting to be added to the current element. Buffering
      # keeps text that arrives in pieces linear to build.
      @text = IO::Memory.new
      @html_names = AttributeNames.new
      @body_names = AttributeNames.new
      # How many elements of each name are on the stack, so that looking for
      # an element that is not open costs nothing.
      @open = Hash(String, Int32).new(0)
    end

    def parse : Document
      @s.advance if @s.peek == '\ufeff'
      until @s.eof?
        if @s.peek == '<'
          parse_markup
        else
          handle_text(read_text(stop_at_tag: true))
        end
      end
      open_head if @mode.before_head?
      close_head if @mode.in_head?
      open_body if @mode.after_head?
      flush_text
      @doc
    end

    # --- tokenizer --------------------------------------------------------

    private def parse_markup : Nil
      following = @s.byte_at?(@s.pos + 1)
      if following == 0x21 # !
        if @s.starts_with?("<!--")
          handle_comment(scan_comment)
        elsif @s.starts_with_ci?("<!doctype")
          parse_doctype
        elsif !content.html? && @s.starts_with?("<![CDATA[")
          @s.skip(9)
          close = @s.index("]]>")
          handle_text(@s.slice(@s.pos, close || @s.size))
          @s.pos = close ? close + 3 : @s.size
        else
          @s.skip(2)
          handle_comment(scan_bogus_comment)
        end
      elsif following == 0x2f # /
        after = @s.byte_at?(@s.pos + 2)
        if ascii_letter?(after)
          @s.skip(2)
          name = read_tag_name
          close = @s.index(">")
          @s.pos = close ? close + 1 : @s.size
          handle_end(name)
        elsif after == 0x3e
          @s.skip(3)
        elsif after.nil?
          @s.skip(2)
          handle_text("</")
        else
          @s.skip(2)
          handle_comment(scan_bogus_comment)
        end
      elsif following == 0x3f # ?
        @s.skip(1)
        handle_comment(scan_bogus_comment)
      elsif ascii_letter?(following)
        parse_start_tag
      else
        @s.skip(1)
        handle_text("<")
      end
    end

    private def parse_start_tag : Nil
      @s.skip(1)
      name = read_tag_name
      attributes = [] of Attribute
      names = AttributeNames.new
      self_closing = false
      loop do
        skip_space
        break if @s.eof?
        char = @s.peek
        if char == '>'
          @s.skip(1)
          break
        end
        if char == '/'
          @s.skip(1)
          if @s.peek == '>'
            @s.skip(1)
            self_closing = true
            break
          end
          next
        end
        attribute_name = read_attribute_name
        skip_space
        value = ""
        if @s.peek == '='
          @s.skip(1)
          skip_space
          value = read_attribute_value
        end
        # The first occurrence of an attribute wins.
        attributes << Attribute.new(attribute_name, value) if names.add?(attribute_name, attributes)
      end
      handle_start(name, attributes, self_closing)
    end

    private def read_tag_name : String
      start = @s.pos
      until @s.eof?
        char = @s.peek
        break if space?(char) || char == '/' || char == '>'
        @s.advance
      end
      ascii_downcase(@s.slice(start, @s.pos))
    end

    private def read_attribute_name : String
      start = @s.pos
      # A leading '=' is part of the name.
      @s.advance
      until @s.eof?
        char = @s.peek
        break if space?(char) || char == '/' || char == '>' || char == '='
        @s.advance
      end
      ascii_downcase(@s.slice(start, @s.pos))
    end

    private def read_attribute_value : String
      quote = @s.peek
      quoted = quote == '"' || quote == '\''
      @s.skip(1) if quoted
      String.build do |io|
        until @s.eof?
          char = @s.peek
          if quoted
            if char == quote
              @s.skip(1)
              break
            end
          elsif space?(char) || char == '>'
            break
          end
          if char == '&'
            read_char_reference(io, in_attribute: true)
          else
            io << char
            @s.advance
          end
        end
      end
    end

    # Reads text with character references decoded, up to the next `<`
    # (or to the end of input when *stop_at_tag* is false).
    private def read_text(stop_at_tag : Bool) : String
      String.build do |io|
        until @s.eof?
          char = @s.peek
          break if stop_at_tag && char == '<'
          if char == '&'
            read_char_reference(io, in_attribute: false)
          else
            io << char
            @s.advance
          end
        end
      end
    end

    private def read_char_reference(io : IO, in_attribute : Bool) : Nil
      start = @s.pos
      @s.skip(1)
      if @s.peek == '#'
        @s.skip(1)
        base = 10
        if @s.peek == 'x' || @s.peek == 'X'
          @s.skip(1)
          base = 16
        end
        code = 0_i64
        digits = 0
        while digit = @s.peek.to_i?(base)
          code = code * base + digit if code <= 0x10ffff
          digits += 1
          @s.skip(1)
        end
        if digits == 0
          @s.pos = start + 1
          io << '&'
        else
          @s.skip(1) if @s.peek == ';'
          io << Entities.numeric(code)
        end
        return
      end

      name_start = @s.pos
      while @s.peek.ascii_alphanumeric?
        @s.skip(1)
      end
      name = @s.slice(name_start, @s.pos)
      if @s.peek == ';' && (char = Entities.named(name))
        @s.skip(1)
        io << char
        return
      end

      # Legacy references may omit the semicolon: take the longest known name.
      size = Math.min(name.bytesize, Entities::LEGACY_MAX_SIZE)
      while size >= 2
        if char = Entities.legacy(name.byte_slice(0, size))
          # In attributes "&copy=1" and "&copyright" are left alone.
          break if in_attribute && (size < name.bytesize || @s.peek == '=')
          @s.pos = name_start + size
          @s.skip(1) if @s.peek == ';'
          io << char
          return
        end
        size -= 1
      end
      @s.pos = start + 1
      io << '&'
    end

    private def scan_comment : String
      @s.skip(4)
      if @s.starts_with?(">")
        @s.skip(1)
        return ""
      elsif @s.starts_with?("->")
        @s.skip(2)
        return ""
      end
      start = from = @s.pos
      # Ends at "-->" or "--!>", whichever comes first.
      while dashes = @s.index("--", from)
        if @s.starts_with?(">", dashes + 2)
          @s.pos = dashes + 3
          return @s.slice(start, dashes)
        elsif @s.starts_with?("!>", dashes + 2)
          @s.pos = dashes + 4
          return @s.slice(start, dashes)
        end
        from = dashes + 1
      end
      @s.pos = @s.size
      @s.slice(start, @s.size)
    end

    private def scan_bogus_comment : String
      close = @s.index(">")
      content = @s.slice(@s.pos, close || @s.size)
      @s.pos = close ? close + 1 : @s.size
      content
    end

    private def parse_doctype : Nil
      @s.skip(9)
      skip_space
      start = @s.pos
      until @s.eof? || space?(@s.peek) || @s.peek == '>'
        @s.advance
      end
      name = ascii_downcase(@s.slice(start, @s.pos))
      skip_space
      public_id = system_id = nil
      if @s.starts_with_ci?("public")
        @s.skip(6)
        skip_space
        public_id = read_doctype_literal
        skip_space
        system_id = read_doctype_literal
      elsif @s.starts_with_ci?("system")
        @s.skip(6)
        skip_space
        system_id = read_doctype_literal
      end
      close = @s.index(">")
      @s.pos = close ? close + 1 : @s.size
      if @mode.before_head? && @html.nil? && @doc.doctype.nil?
        @doc << DocumentType.new(name, public_id, system_id)
      end
    end

    private def read_doctype_literal : String?
      quote = @s.peek
      return nil unless quote == '"' || quote == '\''
      @s.skip(1)
      start = @s.pos
      until @s.eof? || @s.peek == quote || @s.peek == '>'
        @s.advance
      end
      value = @s.slice(start, @s.pos)
      @s.skip(1) if @s.peek == quote
      value
    end

    # Reads the content of a raw text element through its end tag.
    private def read_raw_text(name : String, decode : Bool) : String
      start = @s.pos
      stop = after = @s.size
      unless name == "plaintext"
        from = start
        while found = @s.index("</", from)
          terminator = @s.byte_at?(found + 2 + name.bytesize)
          if @s.starts_with_ci?(name, found + 2) && (terminator.nil? || terminator == 0x3e || terminator == 0x2f || space_byte?(terminator))
            stop = found
            close = @s.index(">", found)
            after = close ? close + 1 : @s.size
            break
          end
          from = found + 2
        end
      end
      raw = @s.slice(start, stop)
      @s.pos = after
      return raw unless decode && raw.includes?('&')

      saved = @s
      @s = Scanner.new(raw)
      decoded = read_text(stop_at_tag: false)
      @s = saved
      decoded
    end

    # --- tree construction ------------------------------------------------

    private def handle_text(text : String) : Nil
      return if text.empty?
      if @mode.in_body? || in_template?
        if @after_html
          # Not part of the body, so that serializing and parsing again does
          # not add whitespace to it.
          return if text.each_byte.all? { |byte| space_byte?(byte) }
          @after_html = false
        end
        @text << text
        return
      end

      # Outside <body> only whitespace stays where it is; anything else moves
      # the parser forward.
      leading = 0
      while leading < text.bytesize && space_byte?(text.to_unsafe[leading])
        leading += 1
      end
      @text << text.byte_slice(0, leading) unless @mode.before_head?
      rest = text.byte_slice(leading)
      return if rest.empty?
      case @mode
      in .before_head? then open_head
      in .in_head?     then close_head
      in .after_head?  then open_body
      in .in_body?
      end
      handle_text(rest)
    end

    private def handle_comment(content : String) : Nil
      if @stack.empty? || @after_html
        @doc << Comment.new(content)
      else
        append(Comment.new(content))
      end
    end

    private def handle_start(name : String, attributes : Array(Attribute), self_closing : Bool) : Nil
      return in_body_start(name, attributes, self_closing) if in_template?
      case @mode
      in .before_head?
        case name
        when "html"
          open_html(attributes)
        when "head"
          open_head(attributes)
        else
          open_head
          handle_start(name, attributes, self_closing)
        end
      in .in_head?
        if name == "html"
          merge_attributes(@html, @html_names, attributes)
        elsif name == "head"
          # ignored
        elsif HEAD_ELEMENTS.includes?(name)
          insert_element(name, attributes, self_closing)
        else
          close_head
          handle_start(name, attributes, self_closing)
        end
      in .after_head?
        case name
        when "html"
          merge_attributes(@html, @html_names, attributes)
        when "head"
          # ignored
        when "body", "frameset"
          open_body(name, attributes)
        else
          if HEAD_ELEMENTS.includes?(name) && name != "noscript" && (head = @head)
            # Head content after </head> still belongs to the head.
            push(head, "head")
            insert_element(name, attributes, self_closing)
            # A template stays open until its end tag.
            truncate(1) unless in_template?
          else
            open_body
            handle_start(name, attributes, self_closing)
          end
        end
      in .in_body?
        in_body_start(name, attributes, self_closing)
      end
    end

    private def handle_end(name : String) : Nil
      if in_template?
        in_body_end(name)
        truncate(1) if @mode.after_head? && !in_template?
        return
      end
      case @mode
      in .before_head?
        if name.in?("head", "body", "html", "br")
          open_head
          handle_end(name)
        end
      in .in_head?
        case name
        when "head"
          close_head
        when "noscript"
          truncate(@stack.size - 1) if current_name == "noscript"
        when "body", "html", "br"
          close_head
          handle_end(name)
        end
      in .after_head?
        if name.in?("body", "html", "br")
          open_body
          handle_end(name)
        end
      in .in_body?
        in_body_end(name)
      end
    end

    private def in_body_start(name : String, attributes : Array(Attribute), self_closing : Bool) : Nil
      @after_html = false
      case name
      when "html"
        merge_attributes(@html, @html_names, attributes)
        return
      when "body"
        body = @body
        merge_attributes(body, @body_names, attributes) if body && body.name == "body"
        return
      when "head", "frameset"
        return
      end

      if content.html?
        close_implied(name)
        parent_name = current_name
        case name
        when "tr"
          push_new("tbody") if parent_name == "table"
        when "td", "th"
          if parent_name == "table"
            push_new("tbody")
            push_new("tr")
          elsif TABLE_SECTIONS.includes?(parent_name)
            push_new("tr")
          end
        when "col"
          push_new("colgroup") if parent_name == "table"
        end
      end
      insert_element(name, attributes, self_closing)
    end

    private def in_body_end(name : String) : Nil
      case name
      when "body", "html"
        # Later content still goes into the body.
        @after_html = true if name == "html" && @open["template"] == 0
        return
      when "br"
        if content.html?
          in_body_start("br", [] of Attribute, false)
          return
        end
      when "p"
        in_body_start("p", [] of Attribute, false) unless open_in_scope?("p")
      end

      heading = HEADINGS.includes?(name)
      return unless heading ? HEADINGS.any? { |h| @open[h] > 0 } : @open[name] > 0
      boundaries = WIDE_SCOPE_ENDS.includes?(name) ? TABLE_BOUNDARIES : SCOPE_BOUNDARIES
      index = @stack.size - 1
      while index >= 2
        open_name = @stack[index].name
        if open_name == name || (heading && HEADINGS.includes?(open_name))
          truncate(index)
          return
        end
        # A stray end tag does not close anything outside its scope.
        return if boundaries.includes?(open_name)
        index -= 1
      end
    end

    # Closes the elements a start tag implicitly ends, e.g. a new `<li>`
    # closes the previous one.
    private def close_implied(name : String) : Nil
      case name
      when "li"
        close_open({"li"}, {"ul", "ol"})
      when "dd", "dt"
        close_open({"dd", "dt"}, {"dl"})
      when "option"
        truncate(@stack.size - 1) if current_name == "option"
      when "optgroup"
        truncate(@stack.size - 1) if current_name == "option"
        truncate(@stack.size - 1) if current_name == "optgroup"
      when "a", "nobr", "button"
        close_open({name}, NO_NAMES)
      when "rb", "rp", "rt", "rtc"
        close_open({"rb", "rp", "rt"}, {"ruby"})
      when "caption", "colgroup", "thead", "tbody", "tfoot"
        close_open({"caption", "colgroup", "thead", "tbody", "tfoot", "tr", "td", "th"}, NO_NAMES)
      when "tr"
        close_open({"caption", "colgroup", "tr", "td", "th"}, NO_NAMES)
      when "td", "th"
        close_open({"caption", "colgroup", "td", "th"}, NO_NAMES)
      when "col"
        close_open({"caption", "thead", "tbody", "tfoot", "tr", "td", "th"}, NO_NAMES)
      end
      close_open({"p"}, {"button"}) if P_CLOSERS.includes?(name)
      truncate(@stack.size - 1) if HEADINGS.includes?(name) && HEADINGS.includes?(current_name)
    end

    # Pops through the outermost open element named in *names*, looking no
    # further than the nearest scope boundary.
    private def close_open(names : Enumerable(String), extra_boundaries : Enumerable(String)) : Nil
      return unless names.any? { |candidate| @open[candidate] > 0 }
      target = nil
      index = @stack.size - 1
      while index >= 2
        open_name = @stack[index].name
        if names.includes?(open_name)
          target = index
        elsif SCOPE_BOUNDARIES.includes?(open_name) || extra_boundaries.includes?(open_name)
          break
        end
        index -= 1
      end
      truncate(target) if target
    end

    private def open_in_scope?(name : String) : Bool
      return false unless @open[name] > 0
      index = @stack.size - 1
      while index >= 2
        open_name = @stack[index].name
        return true if open_name == name
        return false if SCOPE_BOUNDARIES.includes?(open_name) || open_name == "button"
        index -= 1
      end
      false
    end

    private def insert_element(name : String, attributes : Array(Attribute), self_closing : Bool) : Nil
      own = Foreign.own(content, name)
      element = Element.new(own.svg? ? Foreign::SVG_ELEMENTS.fetch(name, name) : name)
      element.attributes.concat(attributes)
      append(element)

      unless own.html?
        restore_case(element, own.svg? ? Foreign::SVG_ATTRIBUTES : Foreign::MATHML_ATTRIBUTES)
        push(element, name) unless self_closing
        return
      end
      return if VOID_ELEMENTS.includes?(name)

      if RAW_TEXT_ELEMENTS.includes?(name)
        element.append_text(read_raw_text(name, decode: false))
      elsif RCDATA_ELEMENTS.includes?(name)
        skip_newline if name == "textarea"
        element.append_text(read_raw_text(name, decode: true))
      else
        push(element, name)
        skip_newline if name == "pre" || name == "listing"
      end
    end

    # The tokenizer lowercases all names, SVG and MathML have mixed-case ones.
    private def restore_case(element : Element, names : Hash(String, String)) : Nil
      element.attributes.each do |attribute|
        if name = names[attribute.name]?
          attribute.name = name
        end
      end
    end

    private def open_html(attributes : Array(Attribute)? = nil) : Element
      if html = @html
        merge_attributes(html, @html_names, attributes) if attributes
        return html
      end
      html = Element.new("html")
      html.attributes.concat(attributes) if attributes
      @doc << html
      @stack << Open.new(html, "html", Foreign::Context::HTML)
      @html = html
    end

    private def open_head(attributes : Array(Attribute)? = nil) : Nil
      open_html
      head = Element.new("head")
      head.attributes.concat(attributes) if attributes
      append(head)
      @stack << Open.new(head, "head", Foreign::Context::HTML)
      @head = head
      @mode = Mode::InHead
    end

    private def close_head : Nil
      truncate(1)
      @mode = Mode::AfterHead
    end

    private def open_body(name : String = "body", attributes : Array(Attribute)? = nil) : Nil
      # An unclosed template after </head> may still be open.
      truncate(1)
      body = Element.new(name)
      body.attributes.concat(attributes) if attributes
      append(body)
      @stack << Open.new(body, name, Foreign::Context::HTML)
      @body = body
      @mode = Mode::InBody
    end

    private def merge_attributes(element : Element?, names : AttributeNames, attributes : Array(Attribute)) : Nil
      return unless element
      attributes.each do |attribute|
        element.attributes << attribute if names.add?(attribute.name, element.attributes)
      end
    end

    private def current : Element
      @stack.last.element
    end

    private def current_name : String
      @stack.last.name
    end

    # Kind of content the parser is in.
    private def content : Foreign::Context
      @stack.last?.try(&.content) || Foreign::Context::HTML
    end

    # Whether a `<template>` in the head is open. Its content follows the rules
    # of the body.
    private def in_template? : Bool
      !@mode.in_body? && @open["template"] > 0
    end

    private def append(node : Node) : Nil
      flush_text
      current << node
    end

    private def flush_text : Nil
      return if @text.empty?
      current.append_text(@text.to_s)
      @text.clear
    end

    private def push_new(name : String) : Nil
      element = Element.new(name)
      append(element)
      push(element, name)
    end

    # Past the depth limit elements are still added to the tree, as siblings.
    private def push(element : Element, name : String) : Nil
      return if @stack.size >= MAX_DEPTH
      flush_text
      own = Foreign.own(content, name)
      @stack << Open.new(element, name, Foreign.content(own, name))
      @open[name] += 1
    end

    private def truncate(size : Int32) : Nil
      flush_text if @stack.size > size
      while @stack.size > size
        name = @stack.pop.name
        @open[name] -= 1 if @open[name] > 0
      end
    end

    # --- lexical helpers --------------------------------------------------

    private def skip_space : Nil
      while space_byte?(@s.byte_at?(@s.pos))
        @s.skip(1)
      end
    end

    private def skip_newline : Nil
      @s.skip(1) if @s.peek == '\n'
    end

    private def space?(char : Char) : Bool
      char == ' ' || char == '\n' || char == '\t' || char == '\f' || char == '\r'
    end

    private def space_byte?(byte : UInt8?) : Bool
      byte == 0x20 || byte == 0x0a || byte == 0x09 || byte == 0x0c || byte == 0x0d
    end

    private def ascii_letter?(byte : UInt8?) : Bool
      !byte.nil? && (0x41 <= byte <= 0x5a || 0x61 <= byte <= 0x7a)
    end

    private def ascii_downcase(string : String) : String
      return string unless string.each_byte.any? { |byte| 0x41 <= byte <= 0x5a }
      String.build(string.bytesize) do |io|
        string.each_char { |char| io << (char.ascii_uppercase? ? char.downcase : char) }
      end
    end
  end
end
