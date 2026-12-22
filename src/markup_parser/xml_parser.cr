module MarkupParser
  # :nodoc:
  #
  # Non-validating XML 1.0 parser. Checks well-formedness, expands internal
  # entities and never loads anything external.
  class XMLParser
    MAX_DEPTH            =       2048
    MAX_ENTITY_DEPTH     =         40
    MAX_ENTITY_EXPANSION = 10_000_000

    ATTRIBUTE_TYPES = Set{"CDATA", "ID", "IDREF", "IDREFS", "ENTITY", "ENTITIES", "NMTOKEN", "NMTOKENS"}

    PREDEFINED = {"lt" => "<", "gt" => ">", "amp" => "&", "apos" => "'", "quot" => "\""}

    @s : Scanner
    @main : Scanner

    def initialize(source : String)
      raise ParseError.new("Input is not valid UTF-8", 1, 1) unless source.valid_encoding?
      source = source.gsub("\r\n", "\n").tr("\r", "\n") if source.includes?('\r')
      @main = @s = Scanner.new(source)
      @doc = Document.new
      @entities = {} of String => String
      @external_entities = Set(String).new
      # True when declarations may exist that this parser does not read, in
      # which case an unknown entity is not a well-formedness error.
      @unread_declarations = false
      @entity_stack = [] of String
      @entity_ref_pos = 0
      @expanded = 0
      @depth = 0
      # Character data waiting to be added to the element being parsed.
      @text = IO::Memory.new
      # Unexpanded entity references in the attribute value being parsed.
      @attribute_references = [] of {Int32, Int32}
    end

    def parse : Document
      @s.advance if @s.peek == '\ufeff'
      parse_xml_declaration
      parse_misc
      if @s.starts_with?("<!DOCTYPE")
        parse_doctype
        parse_misc
      end
      fail "Document has no root element" if @s.eof?
      fail "Expected the root element" unless @s.peek == '<' && Chars.name_start?(char_at(@s.pos + 1))
      parse_element(@doc)
      parse_misc
      fail "Unexpected content after the root element" unless @s.eof?
      @doc
    end

    # --- prolog -----------------------------------------------------------

    private def parse_xml_declaration : Nil
      return unless @s.starts_with?("<?xml") && space_byte?(@s.byte_at?(@s.pos + 5))
      @s.skip(5)
      # Position of the last pseudo-attribute; they have a fixed order.
      last = -1
      loop do
        had_space = skip_space
        break if @s.starts_with?("?>")
        fail "Malformed XML declaration" unless had_space
        at = @s.pos
        name = parse_name
        skip_space
        expect('=')
        skip_space
        value = parse_literal
        order = {"version", "encoding", "standalone"}.index(name)
        fail("Unknown '#{name}' in XML declaration", at) unless order
        fail("Misplaced '#{name}' in XML declaration", at) if order <= last || (last < 0 && order > 0)
        last = order
        case name
        when "version"
          fail("Unsupported XML version '#{value}'", at) unless value.matches?(/\A1\.\d+\z/)
          @doc.version = value
        when "encoding"
          fail("Invalid encoding name '#{value}'", at) unless value.matches?(/\A[A-Za-z][A-Za-z0-9._-]*\z/)
          @doc.encoding = value
        when "standalone"
          fail("standalone must be 'yes' or 'no'", at) unless value.in?("yes", "no")
          @doc.standalone = value == "yes"
        end
      end
      @s.skip(2)
      fail("XML declaration has no version", 0) unless @doc.version
    end

    # Comments, processing instructions and whitespace around the root.
    private def parse_misc : Nil
      loop do
        skip_space
        if @s.starts_with?("<!--")
          @doc << Comment.new(scan_comment)
        elsif @s.starts_with?("<?")
          @doc << scan_processing_instruction
        else
          break
        end
      end
    end

    private def parse_doctype : Nil
      @s.skip(9)
      require_space
      name = parse_name
      skip_space
      public_id = system_id = nil
      if @s.starts_with?("PUBLIC") || @s.starts_with?("SYSTEM")
        public_id, system_id = parse_external_id
        skip_space
      end
      @unread_declarations = true if system_id

      internal_subset = nil
      if @s.peek == '['
        @s.skip(1)
        start = @s.pos
        parse_internal_subset
        internal_subset = @s.slice(start, @s.pos)
        expect(']')
        skip_space
      end
      expect('>')
      @doc << DocumentType.new(name, public_id, system_id, internal_subset)
    end

    # Reads the internal DTD subset up to (not including) the closing `]`.
    # Only general entity declarations are interpreted.
    private def parse_internal_subset : Nil
      loop do
        skip_space
        fail "Unterminated DOCTYPE" if @s.eof?
        case
        when @s.peek == ']'
          return
        when @s.starts_with?("<!--")
          scan_comment
        when @s.starts_with?("<?")
          scan_processing_instruction
        when @s.peek == '%'
          @s.skip(1)
          parse_name
          expect(';')
          @unread_declarations = true
        when @s.starts_with?("<!ENTITY")
          parse_entity_declaration
        when @s.starts_with?("<!ELEMENT")
          parse_element_declaration
        when @s.starts_with?("<!ATTLIST")
          parse_attribute_list_declaration
        when @s.starts_with?("<!NOTATION")
          parse_notation_declaration
        else
          fail "Unexpected content in DOCTYPE"
        end
      end
    end

    private def parse_entity_declaration : Nil
      @s.skip(8)
      require_space
      if @s.peek == '%'
        # Parameter entities are not expanded.
        @s.skip(1)
        require_space
        parse_name
        require_space
        if @s.peek == '"' || @s.peek == '\''
          parse_entity_value
        else
          parse_external_id
        end
        finish_declaration
        return
      end
      name = parse_name
      require_space
      if @s.peek == '"' || @s.peek == '\''
        value = parse_entity_value
        finish_declaration
        # The first declaration of an entity is the binding one.
        @entities[name] = value unless declared?(name)
      else
        parse_external_id
        if skip_space && @s.starts_with?("NDATA")
          @s.skip(5)
          require_space
          parse_name
        end
        finish_declaration
        @external_entities << name unless declared?(name)
      end
    end

    private def declared?(name : String) : Bool
      @entities.has_key?(name) || @external_entities.includes?(name)
    end

    # Literal entity value: character references are resolved now, general
    # entity references are kept for when the entity is used.
    private def parse_entity_value : String
      quote = @s.advance
      String.build do |io|
        loop do
          fail "Unterminated entity value" if @s.eof?
          at = @s.pos
          char = @s.advance
          break if char == quote
          if char == '&' && @s.peek == '#'
            io << parse_char_reference
          elsif char == '&'
            name = parse_name
            expect(';')
            io << '&' << name << ';'
          elsif char == '%'
            fail("'%' is not allowed in entity values here", at)
          else
            fail("Invalid character", at) unless Chars.xml?(char)
            io << char
          end
        end
      end
    end

    private def finish_declaration : Nil
      skip_space
      expect('>')
    end

    # `SYSTEM "..."` or `PUBLIC "..." "..."`. Returns the public and system
    # identifiers. The latter may only be missing in notation declarations.
    private def parse_external_id(notation : Bool = false) : {String?, String?}
      if @s.starts_with?("SYSTEM")
        @s.skip(6)
        require_space
        {nil, parse_literal}
      elsif @s.starts_with?("PUBLIC")
        @s.skip(6)
        require_space
        public_id = parse_literal
        had_space = skip_space
        return {public_id, nil} if notation && @s.peek == '>'
        fail "Expected whitespace" unless had_space
        {public_id, parse_literal}
      else
        fail "Expected SYSTEM or PUBLIC"
      end
    end

    private def parse_notation_declaration : Nil
      @s.skip(10)
      require_space
      parse_name
      require_space
      parse_external_id(notation: true)
      finish_declaration
    end

    private def parse_element_declaration : Nil
      @s.skip(9)
      require_space
      parse_name
      require_space
      if @s.peek == '('
        parse_content_model
      else
        at = @s.pos
        fail("Invalid content specification", at) unless parse_name.in?("EMPTY", "ANY")
      end
      finish_declaration
    end

    # `(#PCDATA | a | b)*`, `(a, (b | c)+, d?)`
    private def parse_content_model : Nil
      @s.skip(1)
      skip_space
      unless @s.starts_with?("#PCDATA")
        parse_content_group(1)
        return
      end
      @s.skip(7)
      skip_space
      names = false
      while @s.peek == '|'
        @s.skip(1)
        skip_space
        parse_name
        skip_space
        names = true
      end
      expect(')')
      if names
        expect('*')
      elsif @s.peek == '*'
        @s.skip(1)
      end
    end

    # A sequence or choice whose opening parenthesis is already consumed.
    private def parse_content_group(depth : Int32) : Nil
      fail "Content model is nested too deeply" if depth > MAX_DEPTH
      separator = nil
      loop do
        skip_space
        if @s.peek == '('
          @s.skip(1)
          parse_content_group(depth + 1)
        else
          parse_name
          skip_occurrence
        end
        skip_space
        break if @s.peek == ')'
        separator ||= @s.peek
        fail "Expected ',', '|' or ')'" unless separator.in?(',', '|')
        expect(separator)
      end
      @s.skip(1)
      skip_occurrence
    end

    private def skip_occurrence : Nil
      @s.skip(1) if @s.peek.in?('?', '*', '+')
    end

    private def parse_attribute_list_declaration : Nil
      @s.skip(9)
      require_space
      parse_name
      loop do
        had_space = skip_space
        break if @s.peek == '>'
        fail "Expected whitespace" unless had_space
        parse_name
        require_space
        parse_attribute_type
        require_space
        parse_attribute_default
      end
      @s.skip(1)
    end

    private def parse_attribute_type : Nil
      if @s.peek == '('
        parse_enumeration(names: false)
        return
      end
      at = @s.pos
      type = parse_name
      if type == "NOTATION"
        require_space
        parse_enumeration(names: true)
      elsif !ATTRIBUTE_TYPES.includes?(type)
        fail("Invalid attribute type '#{type}'", at)
      end
    end

    # `(a | b | c)`, of names or of name tokens.
    private def parse_enumeration(names : Bool) : Nil
      expect('(')
      loop do
        skip_space
        if names
          parse_name
        else
          fail "Expected a name token" unless Chars.name?(@s.peek)
          while Chars.name?(@s.peek)
            @s.advance
          end
        end
        skip_space
        break if @s.peek == ')'
        expect('|')
      end
      @s.skip(1)
    end

    private def parse_attribute_default : Nil
      if @s.peek == '#'
        @s.skip(1)
        at = @s.pos
        case parse_name
        when "REQUIRED", "IMPLIED"
          return
        when "FIXED"
          require_space
        else
          fail("Invalid attribute default", at)
        end
      end
      check_default_value
    end

    # Default values are not applied, only their syntax is checked.
    private def check_default_value : Nil
      quote = @s.peek
      fail "Expected a quoted attribute value" unless quote == '"' || quote == '\''
      @s.skip(1)
      loop do
        fail "Unterminated attribute value" if @s.eof?
        at = @s.pos
        char = @s.advance
        case char
        when quote
          return
        when '<'
          fail("'<' is not allowed in attribute values", at)
        when '&'
          if @s.peek == '#'
            parse_char_reference
          else
            parse_name
            expect(';')
          end
        else
          fail("Invalid character", at) unless Chars.xml?(char)
        end
      end
    end

    # --- content ----------------------------------------------------------

    private def parse_element(parent : ParentNode) : Nil
      open_at = @s.pos
      @depth += 1
      fail "Elements are nested too deeply" if @depth > MAX_DEPTH
      @s.skip(1)
      name = parse_name
      element = Element.new(name)
      names = AttributeNames.new
      loop do
        had_space = skip_space
        fail("Unclosed tag <#{name}>", open_at) if @s.eof?
        case @s.peek
        when '>'
          @s.skip(1)
          parent << element
          parse_content(element)
          flush_text(element)
          fail("Unclosed element <#{name}>", open_at) if @s.eof?
          parse_end_tag(name)
          break
        when '/'
          @s.skip(1)
          expect('>')
          parent << element
          break
        else
          fail "Expected whitespace before attribute" unless had_space
          at = @s.pos
          attribute_name = parse_name
          skip_space
          expect('=')
          skip_space
          value = parse_attribute_value
          fail("Duplicate attribute '#{attribute_name}'", at) unless names.add?(attribute_name, element.attributes)
          references = @attribute_references.empty? ? nil : @attribute_references.dup
          element.attributes << Attribute.new(attribute_name, value, references)
        end
      end
      @depth -= 1
    end

    private def parse_end_tag(expected : String) : Nil
      at = @s.pos
      @s.skip(2)
      name = parse_name
      fail("Expected </#{expected}> but found </#{name}>", at) unless name == expected
      skip_space
      expect('>')
    end

    # Parses element content until an end tag or the end of input.
    private def parse_content(parent : ParentNode) : Nil
      loop do
        parse_text(parent)
        return if @s.eof?
        if @s.peek == '&'
          parse_reference(parent)
        elsif @s.starts_with?("</")
          return
        elsif @s.starts_with?("<!--")
          flush_text(parent)
          parent << Comment.new(scan_comment)
        elsif @s.starts_with?("<![CDATA[")
          flush_text(parent)
          parse_cdata(parent)
        elsif @s.starts_with?("<?")
          flush_text(parent)
          parent << scan_processing_instruction
        elsif Chars.name_start?(char_at(@s.pos + 1))
          flush_text(parent)
          parse_element(parent)
        else
          fail "Invalid markup"
        end
      end
    end

    # Adds the buffered character data to *parent* as a single text node.
    # Buffering keeps text that is split by references linear to build.
    private def flush_text(parent : ParentNode) : Nil
      return if @text.empty?
      parent.append_text(@text.to_s)
      @text.clear
    end

    # Character data up to the next `<` or `&`.
    private def parse_text(parent : ParentNode) : Nil
      start = @s.pos
      index = start
      size = @s.size
      while index < size
        byte = @s.byte_at(index)
        break if byte == 0x3c || byte == 0x26
        fail("Invalid character", index) if invalid_char_at?(index, byte)
        if byte == 0x3e && index >= start + 2 && @s.byte_at(index - 1) == 0x5d && @s.byte_at(index - 2) == 0x5d
          fail("']]>' is not allowed in text", index - 2)
        end
        index += 1
      end
      return if index == start
      @s.pos = index
      @text.write(@s.source.to_slice[start, index - start])
    end

    private def parse_cdata(parent : ParentNode) : Nil
      at = @s.pos
      @s.skip(9)
      close = @s.index("]]>") || fail("Unterminated CDATA section", at)
      check_chars(@s.pos, close)
      parent << CData.new(@s.slice(@s.pos, close))
      @s.pos = close + 3
    end

    private def parse_reference(parent : ParentNode) : Nil
      at = @s.pos
      @s.skip(1)
      if @s.peek == '#'
        @text << parse_char_reference
        return
      end
      name = parse_name
      expect(';')
      if text = PREDEFINED[name]?
        @text << text
      elsif text = @entities[name]?
        within_entity(name, text, at) do
          parse_content(parent)
          fail "Entity &#{name}; is not well-formed" unless @s.eof?
        end
      elsif @unread_declarations || @external_entities.includes?(name)
        flush_text(parent)
        parent << EntityReference.new(name)
      else
        fail("Undefined entity &#{name};", at)
      end
    end

    private def parse_attribute_value : String
      quote = @s.peek
      fail "Expected a quoted attribute value" unless quote == '"' || quote == '\''
      @s.skip(1)
      @attribute_references.clear
      String.build { |io| read_attribute_chars(io, quote) }
    end

    # Reads normalized attribute text up to *quote*, or to the end of the
    # current entity when *quote* is nil.
    private def read_attribute_chars(io : String::Builder, quote : Char?) : Nil
      loop do
        if @s.eof?
          return if quote.nil?
          fail "Unterminated attribute value"
        end
        at = @s.pos
        char = @s.advance
        case char
        when quote
          return
        when '<'
          fail("'<' is not allowed in attribute values", at)
        when '&'
          if @s.peek == '#'
            io << parse_char_reference
          else
            name = parse_name
            expect(';')
            expand_attribute_entity(name, io, at)
          end
        when '\t', '\n'
          io << ' '
        else
          fail("Invalid character", at) unless Chars.xml?(char)
          io << char
        end
      end
    end

    private def expand_attribute_entity(name : String, io : String::Builder, at : Int32) : Nil
      if text = PREDEFINED[name]?
        io << text
      elsif text = @entities[name]?
        within_entity(name, text, at) { read_attribute_chars(io, nil) }
      elsif @external_entities.includes?(name)
        fail("External entity &#{name}; is not allowed in attribute values", at)
      elsif @unread_declarations
        offset = io.bytesize
        io << '&' << name << ';'
        @attribute_references << {offset, io.bytesize - offset}
      else
        fail("Undefined entity &#{name};", at)
      end
    end

    # Runs the block with the scanner switched to the replacement text of
    # entity *name*, guarding against recursion and runaway expansion.
    private def within_entity(name : String, text : String, at : Int32, &) : Nil
      fail("Entity &#{name}; references itself", at) if @entity_stack.includes?(name)
      fail("Entities are nested too deeply", at) if @entity_stack.size >= MAX_ENTITY_DEPTH
      @expanded += text.bytesize
      fail("Entity expansion limit exceeded", at) if @expanded > MAX_ENTITY_EXPANSION
      @entity_ref_pos = at if @entity_stack.empty?
      saved = @s
      @s = Scanner.new(text)
      @entity_stack << name
      yield
      @entity_stack.pop
      @s = saved
    end

    # Parses `#123;` or `#x7B;` (the `&` is already consumed).
    private def parse_char_reference : Char
      at = @s.pos - 1
      @s.skip(1)
      base = 10
      if @s.peek == 'x'
        @s.skip(1)
        base = 16
      end
      code = 0
      digits = 0
      while digit = @s.peek.to_i?(base)
        code = code * base + digit if code <= 0x10ffff
        digits += 1
        @s.skip(1)
      end
      fail("Malformed character reference", at) if digits == 0
      expect(';')
      valid = code <= 0x10ffff && !(0xd800 <= code <= 0xdfff)
      char = valid ? code.chr : '\0'
      fail("Character reference to an invalid character", at) unless valid && Chars.xml?(char)
      char
    end

    private def scan_comment : String
      at = @s.pos
      @s.skip(4)
      close = @s.index("--") || fail("Unterminated comment", at)
      fail("'--' is not allowed inside a comment", close) unless @s.byte_at?(close + 2) == 0x3e
      check_chars(@s.pos, close)
      content = @s.slice(@s.pos, close)
      @s.pos = close + 3
      content
    end

    private def scan_processing_instruction : ProcessingInstruction
      at = @s.pos
      @s.skip(2)
      target = parse_name
      fail("Processing instruction target '#{target}' is reserved", at) if target.compare("xml", case_insensitive: true) == 0
      if @s.starts_with?("?>")
        @s.skip(2)
        return ProcessingInstruction.new(target)
      end
      require_space
      close = @s.index("?>") || fail("Unterminated processing instruction", at)
      check_chars(@s.pos, close)
      content = @s.slice(@s.pos, close)
      @s.pos = close + 2
      ProcessingInstruction.new(target, content)
    end

    # --- lexical helpers --------------------------------------------------

    private def parse_name : String
      start = @s.pos
      fail "Expected a name" unless Chars.name_start?(@s.peek)
      @s.advance
      while Chars.name?(@s.peek)
        @s.advance
      end
      @s.slice(start, @s.pos)
    end

    # A quoted literal without reference processing.
    private def parse_literal : String
      quote = @s.peek
      fail "Expected a quoted string" unless quote == '"' || quote == '\''
      @s.skip(1)
      close = @s.index(quote.to_s) || fail "Unterminated string"
      check_chars(@s.pos, close)
      value = @s.slice(@s.pos, close)
      @s.pos = close + 1
      value
    end

    private def check_chars(from : Int32, to : Int32) : Nil
      (from...to).each do |index|
        fail("Invalid character", index) if invalid_char_at?(index, @s.byte_at(index))
      end
    end

    # Whether *byte* at *index* starts a character that XML does not allow.
    # Checking bytes is enough: U+FFFE and U+FFFF are EF BF BE and EF BF BF.
    # A carriage return can only stem from a character reference here.
    private def invalid_char_at?(index : Int32, byte : UInt8) : Bool
      return byte != 0x09 && byte != 0x0a && byte != 0x0d if byte < 0x20
      return false unless byte == 0xef && @s.byte_at?(index + 1) == 0xbf
      last = @s.byte_at?(index + 2)
      last == 0xbe || last == 0xbf
    end

    private def expect(char : Char) : Nil
      fail "Expected '#{char}'" unless @s.peek == char && !@s.eof?
      @s.skip(1)
    end

    private def skip_space : Bool
      start = @s.pos
      while space_byte?(@s.byte_at?(@s.pos))
        @s.skip(1)
      end
      @s.pos > start
    end

    private def require_space : Nil
      fail "Expected whitespace" unless skip_space
    end

    private def space_byte?(byte : UInt8?) : Bool
      byte == 0x20 || byte == 0x09 || byte == 0x0a || byte == 0x0d
    end

    private def char_at(index : Int32) : Char
      return '\0' if index >= @s.size
      Char::Reader.new(@s.source, index).current_char
    end

    private def fail(message : String, at : Int32? = nil) : NoReturn
      # Inside an entity, report where the document references it.
      line, column = @entity_stack.empty? ? @s.location(at || @s.pos) : @main.location(@entity_ref_pos)
      raise ParseError.new(message, line, column)
    end
  end
end
