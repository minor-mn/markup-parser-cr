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
          xml(child, io)
          io << '\n'
        end
      when Element
        io << '<' << node.name
        node.attributes.each do |attribute|
          io << ' ' << attribute.name << %(=")
          escape_xml(attribute.value, io, attribute: true)
          io << '"'
        end
        if node.children.empty?
          io << "/>"
        else
          io << '>'
          node.children.each { |child| xml(child, io) }
          io << "</" << node.name << '>'
        end
      when CData
        io << "<![CDATA[" << node.content.gsub("]]>", "]]]]><![CDATA[>") << "]]>"
      when Text
        escape_xml(node.content, io, attribute: false)
      when Comment
        io << "<!--" << node.content << "-->"
      when ProcessingInstruction
        io << "<?" << node.target
        io << ' ' << node.content unless node.content.empty?
        io << "?>"
      when DocumentType
        doctype(node, io)
      when EntityReference
        io << '&' << node.name << ';'
      end
    end

    def self.html(node : Node, io : IO) : Nil
      case node
      when Document
        node.children.each do |child|
          html(child, io)
          io << '\n'
        end
      when Element
        io << '<' << node.name
        node.attributes.each do |attribute|
          io << ' ' << attribute.name << %(=")
          escape_html(attribute.value, io, attribute: true)
          io << '"'
        end
        io << '>'
        return if VOID_ELEMENTS.includes?(node.name) && node.children.empty?
        if RAW_TEXT_ELEMENTS.includes?(node.name)
          node.children.each do |child|
            child.is_a?(Text) ? io << child.content : html(child, io)
          end
        else
          first = node.children.first?
          if first.is_a?(Text) && first.content.starts_with?('\n') && NEWLINE_EATING.includes?(node.name)
            io << '\n'
          end
          node.children.each { |child| html(child, io) }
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
        doctype(node, io)
      when EntityReference
        io << '&' << node.name << ';'
      end
    end

    private def self.doctype(node : DocumentType, io : IO) : Nil
      io << "<!DOCTYPE " << node.name
      public_id = node.public_id
      system_id = node.system_id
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
        else io << char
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
