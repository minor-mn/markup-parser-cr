module MarkupParser
  XML_NAMESPACE   = "http://www.w3.org/XML/1998/namespace"
  XMLNS_NAMESPACE = "http://www.w3.org/2000/xmlns/"

  # Base class of every node in a parsed tree.
  abstract class Node
    getter parent : ParentNode?

    # :nodoc:
    def parent=(@parent : ParentNode?)
    end

    # Text content of this node (for elements: of all descendants).
    abstract def text : String

    # The document this node belongs to, if it is attached to one.
    def document : Document?
      node : Node = self
      while up = node.parent
        node = up
      end
      node.as?(Document)
    end

    def next_sibling : Node?
      siblings = parent.try(&.children) || return nil
      index = siblings.index(&.same?(self)) || return nil
      siblings[index + 1]?
    end

    def previous_sibling : Node?
      siblings = parent.try(&.children) || return nil
      index = siblings.index(&.same?(self)) || return nil
      index > 0 ? siblings[index - 1] : nil
    end

    # Detaches this node from its parent.
    def remove : self
      parent.try(&.delete(self))
      self
    end

    def element? : Bool
      is_a?(Element)
    end

    def text? : Bool
      is_a?(Text)
    end

    def cdata? : Bool
      is_a?(CData)
    end

    def comment? : Bool
      is_a?(Comment)
    end

    def document? : Bool
      is_a?(Document)
    end

    def to_xml(io : IO) : Nil
      Serializer.xml(self, io)
    end

    def to_xml : String
      String.build { |io| to_xml(io) }
    end

    def to_html(io : IO) : Nil
      Serializer.html(self, io)
    end

    def to_html : String
      String.build { |io| to_html(io) }
    end

    # Serializes as HTML inside an HTML document, as XML otherwise.
    def to_s(io : IO) : Nil
      if document.try(&.html?)
        to_html(io)
      else
        to_xml(io)
      end
    end

    def inspect(io : IO) : Nil
      io << "#<" << self.class.name << '>'
    end
  end

  # A node that can have children: `Document` and `Element`.
  abstract class ParentNode < Node
    getter children = [] of Node

    # Appends *node*, detaching it from its previous parent first.
    def <<(node : Node) : self
      insert(@children.size, node)
    end

    # Inserts *node* before the child at *index*. A negative index counts from
    # the end, `-1` appends. Raises `IndexError` when *index* is out of range.
    def insert(index : Int32, node : Node) : self
      ancestor : Node? = self
      while ancestor
        raise ArgumentError.new("Cannot insert a node into itself or its own descendant") if ancestor.same?(node)
        ancestor = ancestor.parent
      end
      index += @children.size + 1 if index < 0
      raise IndexError.new unless 0 <= index <= @children.size
      if node.parent.same?(self)
        current = @children.index!(&.same?(node))
        index -= 1 if current < index
      end
      node.remove
      @children.insert(index, node)
      node.parent = self
      self
    end

    # Removes the child *node*. Returns it, or `nil` if it is not a child.
    def delete(node : Node) : Node?
      index = @children.index(&.same?(node)) || return nil
      @children.delete_at(index)
      node.parent = nil
      node
    end

    # :nodoc:
    #
    # Appends character data, merging it into a trailing text node.
    def append_text(content : String) : Nil
      return if content.empty?
      last = @children.last?
      if last.is_a?(Text) && !last.is_a?(CData)
        last.content += content
      else
        self << Text.new(content)
      end
    end

    # Direct child elements.
    def elements : Array(Element)
      @children.compact_map(&.as?(Element))
    end

    # Yields every descendant node in document order.
    def each_descendant(& : Node ->) : Nil
      pending = @children.reverse
      while node = pending.pop?
        yield node
        if node.is_a?(ParentNode)
          node.children.reverse_each { |child| pending << child }
        end
      end
    end

    # Yields every descendant element in document order.
    def each_element(& : Element ->) : Nil
      each_descendant do |node|
        yield node if node.is_a?(Element)
      end
    end

    # First descendant element named *name*.
    def find(name : String) : Element?
      each_element { |element| return element if element.name == name }
      nil
    end

    # First descendant element for which the block is truthy.
    def find(& : Element ->) : Element?
      each_element { |element| return element if yield element }
      nil
    end

    # All descendant elements named *name*, in document order.
    def find_all(name : String) : Array(Element)
      result = [] of Element
      each_element { |element| result << element if element.name == name }
      result
    end

    # All descendant elements for which the block is truthy.
    def find_all(& : Element ->) : Array(Element)
      result = [] of Element
      each_element { |element| result << element if yield element }
      result
    end

    # First descendant element whose `id` attribute equals *id*.
    def find_by_id(id : String) : Element?
      each_element { |element| return element if element["id"]? == id }
      nil
    end

    def text : String
      String.build do |io|
        each_descendant do |node|
          io << node.content if node.is_a?(Text)
        end
      end
    end
  end

  class Document < ParentNode
    # `version` of the XML declaration, `nil` when there was none.
    property version : String?
    # `encoding` of the XML declaration.
    property encoding : String?
    # `standalone` of the XML declaration.
    property standalone : Bool?
    # Whether this document was produced by the HTML parser.
    getter? html : Bool

    def initialize(@html : Bool = false)
    end

    # The document element.
    def root : Element?
      @children.each { |child| return child if child.is_a?(Element) }
      nil
    end

    def doctype : DocumentType?
      @children.each { |child| return child if child.is_a?(DocumentType) }
      nil
    end

    # The `<head>` element of an HTML document.
    def head : Element?
      root.try(&.elements.find { |element| element.name == "head" })
    end

    # The `<body>` element of an HTML document.
    def body : Element?
      root.try(&.elements.find { |element| element.name == "body" })
    end

    def inspect(io : IO) : Nil
      io << "#<" << self.class.name << (html? ? " html" : " xml") << '>'
    end
  end

  class Attribute
    property name : String
    getter value : String

    # :nodoc:
    #
    # Byte ranges (offset, size) of *value* holding references to entities that
    # could not be expanded. They are serialized as references, not as text.
    getter references : Array({Int32, Int32})?

    def initialize(@name : String, @value : String, @references : Array({Int32, Int32})? = nil)
    end

    def value=(@value : String) : String
      @references = nil
      @value
    end

    def_equals_and_hash name, value

    def inspect(io : IO) : Nil
      io << "#<" << self.class.name << ' ' << @name << '='
      @value.inspect(io)
      io << '>'
    end
  end

  class Element < ParentNode
    # Tag name as written, including a namespace prefix (`svg:rect`).
    property name : String
    getter attributes = [] of Attribute

    def initialize(@name : String)
    end

    # Value of attribute *name*. Raises `KeyError` if it is missing.
    def [](name : String) : String
      self[name]? || raise KeyError.new("Missing attribute: #{name}")
    end

    def []?(name : String) : String?
      @attributes.each { |attribute| return attribute.value if attribute.name == name }
      nil
    end

    def []=(name : String, value : String) : String
      if attribute = @attributes.find { |candidate| candidate.name == name }
        attribute.value = value
      else
        @attributes << Attribute.new(name, value)
      end
      value
    end

    def has_attribute?(name : String) : Bool
      @attributes.any? { |attribute| attribute.name == name }
    end

    # Removes attribute *name* and returns its value.
    def delete_attribute(name : String) : String?
      index = @attributes.index { |attribute| attribute.name == name } || return nil
      @attributes.delete_at(index).value
    end

    # Namespace prefix of the tag name, if any.
    def prefix : String?
      index = @name.index(':')
      index ? @name[0, index] : nil
    end

    # Tag name without its namespace prefix.
    def local_name : String
      index = @name.index(':')
      index ? @name[index + 1..] : @name
    end

    # Namespace URI this element is in, resolved from `xmlns` declarations.
    def namespace_uri : String?
      lookup_namespace(prefix)
    end

    # URI bound to *prefix* (`nil` for the default namespace) at this element.
    def lookup_namespace(prefix : String?) : String?
      return XML_NAMESPACE if prefix == "xml"
      return XMLNS_NAMESPACE if prefix == "xmlns"
      declaration = prefix ? "xmlns:#{prefix}" : "xmlns"
      element : Element? = self
      while element
        if uri = element[declaration]?
          return uri.empty? ? nil : uri
        end
        element = element.parent.as?(Element)
      end
      nil
    end

    def inspect(io : IO) : Nil
      io << "#<" << self.class.name << ' ' << @name << '>'
    end
  end

  class Text < Node
    property content : String

    def initialize(@content : String)
    end

    def text : String
      @content
    end

    def inspect(io : IO) : Nil
      io << "#<" << self.class.name << ' '
      @content.inspect(io)
      io << '>'
    end
  end

  # A `<![CDATA[...]]>` section.
  class CData < Text
  end

  class Comment < Node
    property content : String

    def initialize(@content : String)
    end

    def text : String
      @content
    end

    def inspect(io : IO) : Nil
      io << "#<" << self.class.name << ' '
      @content.inspect(io)
      io << '>'
    end
  end

  class ProcessingInstruction < Node
    property target : String
    property content : String

    def initialize(@target : String, @content : String = "")
    end

    def text : String
      @content
    end

    def inspect(io : IO) : Nil
      io << "#<" << self.class.name << ' ' << @target << '>'
    end
  end

  class DocumentType < Node
    property name : String
    property public_id : String?
    property system_id : String?
    # Raw text between `[` and `]`.
    property internal_subset : String?

    def initialize(@name : String, @public_id : String? = nil, @system_id : String? = nil, @internal_subset : String? = nil)
    end

    def text : String
      ""
    end

    def inspect(io : IO) : Nil
      io << "#<" << self.class.name << ' ' << @name << '>'
    end
  end

  # A reference to an entity that could not be expanded because it is declared
  # outside the document (external entities and DTDs are never loaded).
  class EntityReference < Node
    property name : String

    def initialize(@name : String)
    end

    def text : String
      ""
    end

    def inspect(io : IO) : Nil
      io << "#<" << self.class.name << " &" << @name << ";>"
    end
  end
end
