module MarkupParser
  # :nodoc:
  module Serializer
    VOID_ELEMENTS = Set{
      "area", "base", "basefont", "bgsound", "br", "col", "embed", "frame", "hr", "img",
      "input", "keygen", "link", "meta", "param", "source", "track", "wbr",
    }
    RAW_TEXT_ELEMENTS = Set{"script", "style", "xmp", "iframe", "noembed", "noframes", "plaintext"}
    NEWLINE_EATING    = Set{"pre", "textarea", "listing"}

    def self.xml(node : Node, io : IO) : Nil
      case node
      when Document
        if version = node.version
          io << %(<?xml version=") << version << '"'
          io << %( encoding="UTF-8") if node.encoding
          unless (standalone = node.standalone).nil?
            io << %( standalone=") << (standalone ? "yes" : "no") << '"'
          end
          io << "?>\n"
        end
        node.children.each do |child|
          # `<!DOCTYPE>` without a name cannot be written in XML.
          next if child.is_a?(DocumentType) && child.name.empty?
          xml(child, io)
          io << '\n'
        end
      when Element
        name = xml_name(node.name)
        io << '<' << name
        node.attributes.each do |attribute|
          io << ' ' << xml_name(attribute.name) << %(=")
          attribute_value(attribute, io) { |text| escape_xml(text, io, attribute: true) }
          io << '"'
        end
        if node.children.empty?
          io << "/>"
        else
          io << '>'
          node.children.each { |child| xml(child, io) }
          io << "</" << name << '>'
        end
      when CData
        io << "<![CDATA[" << xml_chars(node.content).gsub("]]>", "]]]]><![CDATA[>") << "]]>"
      when Text
        escape_xml(node.content, io, attribute: false)
      when Comment
        io << "<!--" << xml_comment(node.content) << "-->"
      when ProcessingInstruction
        io << "<?" << node.target
        io << ' ' << xml_chars(node.content) unless node.content.empty?
        io << "?>"
      when DocumentType
        doctype(node, io, xml: true)
      when EntityReference
        io << '&' << node.name << ';'
      end
    end

    def self.html(node : Node, io : IO) : Nil
      html(node, io, Foreign.around(node))
    end

    # *context* is the kind of content *node* is placed in.
    private def self.html(node : Node, io : IO, context : Foreign::Context) : Nil
      case node
      when Document
        node.children.each do |child|
          html(child, io, context)
          io << '\n'
        end
      when Element
        io << '<' << node.name
        node.attributes.each do |attribute|
          io << ' ' << attribute.name << %(=")
          attribute_value(attribute, io) { |text| escape_html(text, io, attribute: true) }
          io << '"'
        end
        io << '>'
        name = node.name.downcase
        own = Foreign.own(context, name)
        content = Foreign.content(own, name)
        return if own.html? && VOID_ELEMENTS.includes?(name) && node.children.empty?
        if own.html? && RAW_TEXT_ELEMENTS.includes?(name)
          node.children.each do |child|
            child.is_a?(Text) ? io << child.content : html(child, io, content)
          end
        else
          first = node.children.first?
          if first.is_a?(Text) && first.content.starts_with?('\n') && own.html? && NEWLINE_EATING.includes?(name)
            io << '\n'
          end
          node.children.each { |child| html(child, io, content) }
        end
        io << "</" << node.name << '>'
      when Text
        escape_html(node.content, io, attribute: false)
      when Comment
        io << "<!--" << node.content << "-->"
      when ProcessingInstruction
        io << "<?" << node.target
        io << ' ' << node.content unless node.content.empty?
        io << '>'
      when DocumentType
        doctype(node, io, xml: false)
      when EntityReference
        io << '&' << node.name << ';'
      end
    end

    private def self.doctype(node : DocumentType, io : IO, xml : Bool) : Nil
      name = node.name
      public_id = node.public_id
      system_id = node.system_id
      if xml
        name = xml_name(name)
        public_id = public_id.try { |id| xml_chars(id) }
        system_id = system_id.try { |id| xml_chars(id) }
        # Unlike in HTML, a public identifier needs a system identifier.
        system_id ||= "" if public_id
      end
      io << "<!DOCTYPE " << name
      if public_id
        io << " PUBLIC "
        quote(public_id, io)
      elsif system_id
        io << " SYSTEM"
      end
      if system_id
        io << ' '
        quote(system_id, io)
      end
      if subset = node.internal_subset
        io << " [" << subset << ']'
      end
      io << '>'
    end

    private def self.quote(value : String, io : IO) : Nil
      quote = value.includes?('"') ? '\'' : '"'
      io << quote << value << quote
    end

    # Yields the text of the value for escaping and writes unexpanded entity
    # references as they are.
    private def self.attribute_value(attribute : Attribute, io : IO, & : String ->) : Nil
      value = attribute.value
      references = attribute.references
      return yield value unless references
      position = 0
      references.each do |(offset, size)|
        yield value.byte_slice(position, offset - position)
        io << value.byte_slice(offset, size)
        position = offset + size
      end
      yield value.byte_slice(position)
    end

    # The helpers below adapt what an HTML tree may hold but XML cannot
    # express, so that the output stays well-formed.

    # Characters not allowed in names become `UXXXXXX`, as the HTML standard
    # suggests for mapping HTML to XML.
    private def self.xml_name(name : String) : String
      first = true
      valid = name.each_char.all? do |char|
        ok = first ? Chars.name_start?(char) : Chars.name?(char)
        first = false
        ok
      end
      return name if valid && !name.empty?
      String.build do |io|
        io << '_' if name.empty?
        name.each_char_with_index do |char, index|
          if index == 0 ? Chars.name_start?(char) : Chars.name?(char)
            io << char
          else
            io << 'U' << char.ord.to_s(16, upcase: true).rjust(6, '0')
          end
        end
      end
    end

    private def self.xml_chars(value : String) : String
      return value if value.each_char.all? { |char| Chars.xml?(char) }
      value.gsub { |char| Chars.xml?(char) ? char : '\ufffd' }
    end

    private def self.xml_comment(value : String) : String
      value = xml_chars(value)
      value = value.gsub(/-(?=-)/, "- ") if value.includes?("--")
      value.ends_with?('-') ? value + ' ' : value
    end

    private def self.escape_xml(value : String, io : IO, attribute : Bool) : Nil
      value.each_char do |char|
        case char
        when '&'  then io << "&amp;"
        when '<'  then io << "&lt;"
        when '>'  then io << "&gt;"
        when '\r' then io << "&#13;"
        when '"'
          attribute ? io << "&quot;" : io << char
        when '\t'
          attribute ? io << "&#9;" : io << char
        when '\n'
          attribute ? io << "&#10;" : io << char
        else io << (Chars.xml?(char) ? char : '\ufffd')
        end
      end
    end

    private def self.escape_html(value : String, io : IO, attribute : Bool) : Nil
      value.each_char do |char|
        case char
        when '&'      then io << "&amp;"
        when '\u00a0' then io << "&nbsp;"
        when '"'
          attribute ? io << "&quot;" : io << char
        when '<'
          attribute ? io << char : io << "&lt;"
        when '>'
          attribute ? io << char : io << "&gt;"
        else io << char
        end
      end
    end
  end
end
